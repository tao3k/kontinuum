;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0006 Step C & ADR-0008 Serving Pipeline Modules:
;;;   1. P4 Multi-Core Zero-Bubble True-SMP Post-Step Worker over lock-free
;;;      Vyukov `:std/sync/channel` (Quint Spec #7 `invSmpFifoTokenOrder`,
;;;      Lean Theorem 28 `smp_zero_bubble_pipeline_order_conservation`).
;;;   2. Graph-Guided 0-ULP COW Speculative Decode Step (`kont_spec_propose_ngram`
;;;      + `kont_engine_spec_verify_step`, Lean Theorems 18 & 26).
;;;   3. Hierarchical Multi-Stratum C4 Prefix-Tree Token Boundary Extractor
;;;      (ADR-0008 Model 1 & Lean Theorems 24--25).
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :std/sync/channel
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/serve-types)

(export opt-hash-table?
        start-smp-post-worker!
        smp-post-emit-token!
        smp-post-emit-done!
        sweep-expired-sessions!
        admit-req!
        extract-stratum-prefix-entries
        run-speculative-decode-step!)

(def (opt-hash-table? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

;; ============================================================================
;; 1. P4 True-SMP Zero-Bubble Post-Step Async Worker (`:std/sync/channel`)
;; ============================================================================

(def (start-smp-post-worker! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((ch (make-channel 4096)))
      (set! s.post-chan ch)
      (spawn
        (lambda ()
          (let loop ()
            (let ((msg (channel-get ch)))
              (when (vector? msg)
                (let ((tag (vector-ref msg 0))
                      (req (vector-ref msg 1))
                      (arg (vector-ref msg 2)))
                  (cond
                   ((eq? tag 'token)
                    ;; Lock-free stateless detokenize runs on dedicated SMP worker core
                    ;; concurrently while GPU executes the next batch!
                    (let ((piece (c-kont-tok-decode-piece s.tok arg)))
                      (req-push-event! req (cons 'token piece))))
                   ((eq? tag 'done)
                    ;; Strict FIFO barrier guarantees all preceding tokens deliver before done.
                    (req-push-event! req (cons 'done arg))))))
              (loop)))))
      (void))))

(def (smp-post-emit-token! (st : server-state) (req : gen-req) (tok-id : :fixnum))
  => :void
  (using (s st :- server-state)
    (if (Channel? s.post-chan)
      (channel-put s.post-chan (vector 'token req tok-id))
      (req-push-event! req (cons 'token (c-kont-tok-decode-piece s.tok tok-id))))
    (void)))

(def (smp-post-emit-done! (st : server-state) (req : gen-req) (payload : :list))
  => :void
  (using (s st :- server-state)
    (if (Channel? s.post-chan)
      (channel-put s.post-chan (vector 'done req payload))
      (req-push-event! req (cons 'done payload)))
    (void)))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (let ((now (now-ms))
          (tbl s.session-seqs)
          (to-del '()))
      (hash-for-each
        (lambda (sid (entry :- pinned-session))
          (when (or force-all? (>= now entry.expire-ms))
            (set! to-del (cons (cons sid entry.seq) to-del))))
        tbl)
      (for-each
        (lambda (pair)
          (c-kont-seq-release-all (cdr pair))
          (hash-remove! tbl (car pair)))
        to-del)
      (sweep-global-spines! s now force-all?)
      (c-kont-radix-evict-lru s.radix (if force-all? (+ now 86400000) now) 256)
      (void))))

(def (admit-req! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (reused (and r.session-id (hash-get s.session-seqs r.session-id)))
           (g-spine (lookup-longest-shared-prefix s r now)))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (c-kont-bitset-create V)))
          (c-kont-bitset-set-all bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let* ((lcp-sess
              (if (and reused
                       (using (ps reused :- pinned-session)
                         (and (< now ps.expire-ms)
                              (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0))))
                (using (ps reused :- pinned-session) (shared-prefix-len ps.pvec r.pvec))
                0))
             (lcp-glob
              (if (and g-spine (using (gp g-spine :- pinned-session) (< now gp.expire-ms)))
                (using (gp g-spine :- pinned-session) (shared-prefix-len gp.pvec r.pvec))
                0))
             (use-glob? (and (fx> lcp-glob 0) (fx> lcp-glob lcp-sess)))
             (best-lcp (if use-glob? lcp-glob lcp-sess))
             (best-ps (if use-glob? g-spine reused)))
        (if (fx> best-lcp 0)
          (using (ps best-ps :- pinned-session)
            (let* ((start-pos (if (fx= best-lcp r.plen) (fxmax 0 (fx- best-lcp 1)) best-lcp))
                   (tpb s.tokens-per-block)
                   (keep-blks (fxquotient (fx+ start-pos (fx- tpb 1)) tpb)))
              (set! r.ttl-hit? #t)
              (set! r.ttl-cached start-pos)
              (set! r.global-spine-hit? use-glob?)
              (set! r.seq (c-kont-seq-fork-prefix ps.seq keep-blks))
              (set! r.prefill-pos start-pos)
              (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
              (when use-glob?
                (atomic-fxbox-fetch-add! s.global-spine-hits 1 (memory-order relaxed)))))
          (begin
            (set! r.seq (c-kont-seq-create s.arena max-blks))
            (set! r.prefill-pos 0)))
        (bind-contract-watch-facts! s r)))))

;; ============================================================================
;; 2. Hierarchical C4 Stratum Prefix-Tree Boundary Tokenizer (ADR-0008 Model 1)
;; ============================================================================

(def (extract-stratum-prefix-entries (tok : :foreign)
                                     (prompt-str : :string)
                                     (c4-receipt :~ opt-hash-table?))
  => :list
  (if (not c4-receipt)
    '()
    (let ((raw (json-get c4-receipt "stratum_prefixes"))
          (plen-chars (string-length prompt-str)))
      (if (not (list? raw))
        '()
        (let lp ((xs raw) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((entry (car xs)))
              (if (hash-table? entry)
                (let ((ph (json-get entry "hash"))
                      (cl (json-get entry "char_len")))
                  (if (and (integer? ph) (> ph 0) (fixnum? cl) (fx> cl 0) (fx<= cl plen-chars))
                    (let ((tlen (vector-length (encode-to-vector tok (substring prompt-str 0 cl)))))
                      (lp (cdr xs)
                          (if (fx> tlen 0) (cons (cons ph tlen) acc) acc)))
                    (lp (cdr xs) acc)))
                (lp (cdr xs) acc)))))))))

;; ============================================================================
;; 3. Graph-Guided 0-ULP COW Speculative Decode Step (Lean Thms 18 & 26)
;; ============================================================================

(def (build-history-s32 (pvec : :vector) (gen-ids-rev : :list))
  (let* ((plen (vector-length pvec))
         (glen (length gen-ids-rev))
         (tot (fx+ plen glen))
         (buf (make-s32vector tot 0)))
    (let lp1 ((i 0))
      (when (fx< i plen)
        (s32vector-set! buf i (vector-ref pvec i))
        (lp1 (fx+ i 1))))
    (let lp2 ((xs (reverse gen-ids-rev)) (idx plen))
      (when (pair? xs)
        (s32vector-set! buf idx (car xs))
        (lp2 (cdr xs) (fx+ idx 1))))
    (values buf tot)))

;; Executes one Graph-Guided 0-ULP Speculative COW Verification pass for `req`.
;; Returns `'continue`, `'stop`, `'length`, or `'oom`.
(def (run-speculative-decode-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((cur-pos (fx+ r.plen r.decode-step -1))
           (rem-room (fx- s.max-seq-len cur-pos 1))
           (rem-gen (fx- r.max-tokens r.decode-step 1))
           (max-k (fxmin (fxmin r.speculative-k 6) (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))))
      (if (or (fx>= cur-pos s.max-seq-len) (not r.seq))
        'length
        (let-values (((hist hlen) (build-history-s32 r.pvec r.gen-ids)))
          (let* ((drafts (make-s32vector (fxmax 1 max-k) 0))
                 (out-acc (make-s32vector (fx+ max-k 2) 0))
                 (dlen (if (fx> max-k 0)
                         (c-kont-spec-propose-ngram-s32 hist hlen max-k 2 drafts)
                         0))
                 (acc (c-kont-engine-spec-verify-s32
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        drafts dlen 1 out-acc)))
            (if (fx<= acc 0)
              'oom
              (begin
                (set! r.spec-passes (fx+ r.spec-passes 1))
                (set! r.spec-drafted (fx+ r.spec-drafted dlen))
                (let ((draft-hits (fxmax 0 (fx- acc 1))))
                  (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
                  (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.spec-drafted-t dlen (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed)))
                (let commit-loop ((i 0))
                  (if (fx>= i acc)
                    'continue
                    (let ((nt (s32vector-ref out-acc i)))
                      (cond
                       ((fx= nt eos) 'stop)
                       (else
                        (set! r.gen-ids (cons nt r.gen-ids))
                        (set! r.last-tok nt)
                        (set! r.decode-step (fx+ r.decode-step 1))
                        (when r.stream?
                          (smp-post-emit-token! s r nt))
                        (if (fx>= r.decode-step r.max-tokens)
                          'length
                          (commit-loop (fx+ i 1))))))))))))))))
