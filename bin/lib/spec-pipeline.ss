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
        fnv64-chain
        parse-spec-options
        build-kont-response-meta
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

;; Unsigned 64-bit FNV-1a chain mix across emitted per-token raw FP32 logit digests.
(def (fnv64-chain (acc : :integer) (val : :integer))
  => :integer
  (bitwise-and (* (bitwise-xor acc val) 1099511628211) #xffffffffffffffff))

;; Extracts Step D request options: (values spec-w spec-branches adaptive-cutoff verify-logits? disable-sharing?)
;; Uses canonical notation `speculative_w` (speculative window w) with backward fallback to `speculative_k`.
(def (parse-spec-options (obj :~ hash-table?))
  (let* ((sw-raw (or (json-get obj "speculative_w") (json-get obj "speculative_k")))
         (spec-w (if (and (real? sw-raw) (> sw-raw 0)) (fxmin 6 (inexact->exact (floor sw-raw))) 0))
         (sb-raw (json-get obj "speculative_branches"))
         (spec-b (if (and (real? sb-raw) (> sb-raw 1)) (fxmin 4 (inexact->exact (floor sb-raw))) 1))
         (ac-raw (json-get obj "adaptive_cutoff_milli"))
         (ad-flag (eq? (json-get obj "adaptive_spec") #t))
         (adaptive-cut (cond
                        ((and (real? ac-raw) (> ac-raw 0)) (inexact->exact (floor ac-raw)))
                        (ad-flag 1350)
                        (else 0)))
         (verify-logits? (eq? (json-get obj "verify_logits_hash") #t))
         (disable-sharing? (eq? (json-get obj "disable_sharing") #t)))
    (values spec-w spec-b adaptive-cut verify-logits? disable-sharing?)))

(def (build-kont-response-meta (info : :list) (plen : :fixnum)
                               (c4-receipt :~ opt-hash-table?)
                               (sse-flush-ms : :flonum))
  (let* ((ttl-hit? (cdr (assq 'ttl-hit? info)))
         (ttl-cached (cdr (assq 'ttl-cached info)))
         (global-spine-hit? (cdr (assq 'global-spine-hit? info)))
         (spec-w (cdr (assq 'spec-w info)))
         (spec-b (cdr (assq 'spec-branches info)))
         (ad-cut (cdr (assq 'adaptive-cutoff info)))
         (spec-drafted (cdr (assq 'spec-drafted info)))
         (spec-accepted (cdr (assq 'spec-accepted info)))
         (spec-passes (cdr (assq 'spec-passes info)))
         (spec-tree-hits (cdr (assq 'spec-tree-hits info)))
         (spec-throttled (cdr (assq 'spec-throttled info)))
         (propose-us (cdr (assq 'spec-propose-us info)))
         (propose-calls (cdr (assq 'spec-propose-calls info)))
         (verify-logits? (cdr (assq 'verify-logits? info)))
         (logits-chain (cdr (assq 'logits-chain info)))
         (n-gen (cdr (assq 'n-gen info)))
         (receipt-obj (cdr (assq 'receipt-obj info)))
         (ht (hash ("decoding_mode" "greedy")
                   ("radix_ttl_hit" ttl-hit?)
                   ("radix_ttl_cached_tokens" ttl-cached)
                   ("global_spine_hit" global-spine-hit?)
                   ("batch_invariant_0ulp" #t)
                   ("timeline"
                    (hash ("queue_wait_ms" (cdr (assq 'queue-wait-ms info)))
                          ("gpu_active_ms" (cdr (assq 'gpu-active-ms info)))
                          ("gpu_idle_gap_ms" (cdr (assq 'gpu-gap-ms info)))
                          ("gpu_cmds" (cdr (assq 'gpu-cmds info)))
                          ("cpu_sched_ms" (cdr (assq 'cpu-sched-ms info)))
                          ("sse_flush_ms" sse-flush-ms)
                          ("peak_cow_slabs" (cdr (assq 'peak-slabs info))))))))
    (when verify-logits?
      (hash-put! ht "logits_chain_fnv64" (number->string logits-chain 16)))
    (when (fx> spec-w 0)
      (let* ((mean-toks (if (fx> spec-passes 0)
                          (/ (exact->inexact n-gen) (exact->inexact spec-passes))
                          0.0))
             (avg-prop-us (if (fx> propose-calls 0)
                            (/ propose-us (exact->inexact propose-calls))
                            0.0)))
        (hash-put! ht "speculative"
                   (hash ("w" spec-w)
                         ("branches" spec-b)
                         ("adaptive_cutoff_milli" ad-cut)
                         ("drafted_tokens" spec-drafted)
                         ("accepted_tokens" spec-accepted)
                         ("verify_passes" spec-passes)
                         ("mean_tokens_per_pass" mean-toks)
                         ("tree_branch_hits" spec-tree-hits)
                         ("throttled_steps" spec-throttled)
                         ("propose_avg_us" avg-prop-us)))))
    (when receipt-obj
      (hash-put! ht "plan_verification" receipt-obj))
    (when c4-receipt
      (hash-put! c4-receipt "prompt_tokens" plen)
      (hash-put! c4-receipt "prefix_hit_tokens" ttl-cached)
      (hash-put! c4-receipt "global_spine_hit" global-spine-hit?)
      (hash-put! c4-receipt "prefill_tokens_computed" (fxmax 1 (fx- plen ttl-cached)))
      (hash-put! c4-receipt "prefill_tokens_saved" ttl-cached)
      (hash-put! ht "c4_graph_kv" c4-receipt))
    ht))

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
    (let* ((t-admit (now-s))
           (V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (sharing? (not r.disable-sharing?))
           (reused (and sharing? r.session-id (hash-get s.session-seqs r.session-id)))
           (g-spine (and sharing? (lookup-longest-shared-prefix s r now))))
      (set! r.queue-wait-ms (max 0.0 (* (- t-admit r.t-enqueue-s) 1000.0)))
      (set! r.gpu-active-base (c-kont-engine-gpu-active-ms-total s.engine))
      (set! r.gpu-gap-base (c-kont-engine-gpu-gap-ms-total s.engine))
      (set! r.gpu-cmds-base (c-kont-engine-gpu-cmd-count s.engine))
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

;; Executes one Graph-Guided 0-ULP Multi-Branch COW Speculative Tree verification
;; pass for `req` (supporting active 152k GPU bitset masking, Lean Theorem 33
;; adaptive break-even cutoff, and optional per-token raw FP32 logits FNV64 hashing).
;; Returns `'continue`, `'stop`, `'length`, or `'oom`.
(def (run-speculative-decode-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((t-cpu0 (now-s))
           (cur-pos (fx+ r.plen r.decode-step -1))
           (rem-room (fx- s.max-seq-len cur-pos 1))
           (rem-gen (fx- r.max-tokens r.decode-step 1))
           (max-w (fxmin (fxmin r.speculative-w 6) (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen))))
           (adaptive-on? (fx> r.adaptive-cutoff 0))
           (throttled? (and adaptive-on? (fx> r.spec-cooldown 0))))
      (if (or (fx>= cur-pos s.max-seq-len) (not r.seq))
        'length
        (let* ((max-b (fxmax 1 (fxmin 4 r.spec-branches)))
               (stride (fxmax 1 max-w))
               (btoks (make-s32vector (fx* max-b stride) 0))
               (blens (make-u32vector max-b 0))
               (out-acc (make-s32vector (fx+ stride 2) 0))
               (win-box (make-s32vector 1 -1))
               (out-hashes (make-u64vector (fx+ stride 2) 0))
               (min-ngram (if (and adaptive-on? (fx< r.spec-ewma-milli 1700)) 3 2))
               (num-b
                (cond
                 ((or (fx<= max-w 0) throttled?)
                  (when throttled?
                    (set! r.spec-cooldown (fx- r.spec-cooldown 1))
                    (set! r.spec-throttled (fx+ r.spec-throttled 1))
                    (atomic-fxbox-fetch-add! s.spec-throttled-t 1 (memory-order relaxed)))
                  0)
                 (else
                  (let* ((t-p0 (now-s)))
                    (let-values (((hist hlen) (build-history-s32 r.pvec r.gen-ids)))
                      (let* ((nb (c-kont-spec-propose-tree-s32
                                   hist hlen max-w min-ngram max-b btoks blens))
                             (prop-us (* (- (now-s) t-p0) 1000000.0)))
                        (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                        (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                        nb))))))
               (total-drafted
                (let sum-lp ((b 0 :- :fixnum) (acc-d 0 :- :fixnum))
                  => :fixnum
                  (if (fx>= b num-b) acc-d
                    (sum-lp (fx+ b 1) (fx+ acc-d (u32vector-ref blens b))))))
               (t-gpu0 (now-s))
               (_cpu-pre (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- t-gpu0 t-cpu0) 1000.0))))
               (collect-h (if r.verify-logits? 1 0))
               (acc (if r.bitset
                      (c-kont-engine-spec-tree-verify-masked-s32
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        btoks blens num-b stride r.bitset 1 collect-h
                        out-acc win-box out-hashes)
                      (c-kont-engine-spec-tree-verify-s32
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        btoks blens num-b stride 1 collect-h
                        out-acc win-box out-hashes))))
          (if (fx<= acc 0)
            'oom
            (let* ((t-post0 (now-s))
                   (win-b (s32vector-ref win-box 0))
                   (draft-hits (fxmax 0 (fx- acc 1))))
              (set! r.spec-passes (fx+ r.spec-passes 1))
              (set! r.spec-drafted (fx+ r.spec-drafted total-drafted))
              (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
              (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-drafted-t total-drafted (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed))
              (when (and (fx> num-b 1) (fx> win-b 0))
                (set! r.spec-tree-hits (fx+ r.spec-tree-hits 1))
                (atomic-fxbox-fetch-add! s.spec-tree-hits-t 1 (memory-order relaxed)))
              ;; Lean Theorem 33: Update adaptive break-even EWMA only when speculation was attempted.
              (when (and adaptive-on? (fx> num-b 0))
                (let ((next-ewma (fxquotient (fx+ (fx* r.spec-ewma-milli 3) (fx* acc 1000)) 4)))
                  (set! r.spec-ewma-milli next-ewma)
                  (if (fx> draft-hits 0)
                    (set! r.spec-miss-streak 0)
                    (begin
                      (set! r.spec-miss-streak (fx+ r.spec-miss-streak 1))
                      (when (or (fx< next-ewma r.adaptive-cutoff)
                                (fx>= r.spec-miss-streak 2))
                        (set! r.spec-cooldown (fxmin 12 (fx* r.spec-miss-streak 4))))))))
              (let ((res
                     (let commit-loop ((i 0))
                       (if (fx>= i acc)
                         'continue
                         (let ((nt (s32vector-ref out-acc i)))
                           (cond
                            ((fx= nt eos) 'stop)
                            (else
                             (when r.verify-logits?
                               (set! r.logits-chain
                                     (fnv64-chain r.logits-chain (u64vector-ref out-hashes i))))
                             (set! r.gen-ids (cons nt r.gen-ids))
                             (set! r.last-tok nt)
                             (set! r.decode-step (fx+ r.decode-step 1))
                             (when r.stream?
                               (smp-post-emit-token! s r nt))
                             (if (fx>= r.decode-step r.max-tokens)
                               'length
                               (commit-loop (fx+ i 1))))))))))
                (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- (now-s) t-post0) 1000.0)))
                res))))))))
