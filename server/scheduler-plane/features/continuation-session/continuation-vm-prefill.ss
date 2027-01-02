;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuation VM Global-Spine, Tier-3 SHA-256 Disk KV-Cartridge & Coalesced
;;; Multi-Sequence Feedback Prefill (`server/scheduler-plane/features/continuation-session/continuation-vm-prefill.ss`):
;;;   Pure inference-engine prefix sharing and batched feedback prefill for
;;;   `server/scheduler-plane/features/continuation-session/continuation-vm.ss` (strictly preserving the pure-engine boundary):
;;;     1. State-aware (`paged-kv` / `mla-latent` / `ssm-snapshot`) HBM Global
;;;        Spine COW fork (`s.spine-seqs`) & Tier-3 SHA-256 Disk KV-Cartridge
;;;        hydration (`kv-disk-restore-prefix!`) with immediate HBM re-pinning.
;;;     2. Lockstep coalesced multi-sequence GPU wave feedback prefill across
;;;        all active multi-turn RLVR trajectories (0-ULP batch-invariant).
;;; Typed AOT hot-path module (consumes POO-lowered snapshots), zero untyped wildcards.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects encode-to-vector)
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/server/wire/agent-context-shield
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm-spec)

(export vm-exec-wave!
        vm-prefill-range!
        vm-acquire-shared-prefix-seq!
        vm-prepare-feedback-delta
        vm-coalesced-feedback-prefill!
        continuation-vm-prefill-metrics
        reset-continuation-vm-prefill-metrics!)

(def %vm-spine-hits              (make-atomic-fxbox 0))
(def %vm-disk-hydrations         (make-atomic-fxbox 0))
(def %vm-spine-cached-tokens     (make-atomic-fxbox 0))
(def %vm-coalesced-fb-waves      (make-atomic-fxbox 0))
(def %vm-coalesced-fb-tokens     (make-atomic-fxbox 0))
(def %vm-prefill-pressure-denials (make-atomic-fxbox 0))

(def (reset-continuation-vm-prefill-metrics!)
  => :void
  (for-each (lambda (b) (atomic-fxbox-set! b 0 (memory-order release)))
    (list %vm-spine-hits %vm-disk-hydrations %vm-spine-cached-tokens
          %vm-coalesced-fb-waves %vm-coalesced-fb-tokens %vm-prefill-pressure-denials))
  (void))

(def (continuation-vm-prefill-metrics)
  (hash ("spine_hits" (atomic-fxbox-ref %vm-spine-hits (memory-order acquire)))
        ("disk_hydrations" (atomic-fxbox-ref %vm-disk-hydrations (memory-order acquire)))
        ("spine_cached_tokens_total" (atomic-fxbox-ref %vm-spine-cached-tokens (memory-order acquire)))
        ("coalesced_feedback_waves" (atomic-fxbox-ref %vm-coalesced-fb-waves (memory-order acquire)))
        ("coalesced_feedback_tokens" (atomic-fxbox-ref %vm-coalesced-fb-tokens (memory-order acquire)))
        ("pressure_denials" (atomic-fxbox-ref %vm-prefill-pressure-denials (memory-order acquire)))))

(def (vm-exec-wave! (s : server-state) (compute-logits : :fixnum))
  => :fixnum
  (if (fx= (c-kont-engine-supports-async-pipeline s.engine) 1)
    (let ((ticket (c-kont-engine-batch-submit-async
                    s.engine s.bctx s.deterministic-gemm compute-logits)))
      (if ticket
        (await-engine-ticket-coop! s ticket s.bctx)
        -1))
    (c-kont-engine-batch-exec s.engine s.bctx s.deterministic-gemm compute-logits)))

(def (vm-prefill-range! (s : server-state) (seq : :t)
                        (pvec : :vector) (start-pos : :fixnum) (end-pos : :fixnum)
                        (direct? : :boolean := #t))
  => :boolean
  (let lp ((pos start-pos :- :fixnum))
    => :boolean
    (cond
     ((fx>= pos end-pos) #t)
     ((and (not direct?) (server-shutting-down?)) #f)
     (else
      ;; Per-chunk live residency firewall & antitone chunk contraction.
      (let ((chunk
             (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                   (vm-residency-prefill-chunk-cap
                     (fxmax 1 (fxmin 64 s.prefill-chunk)) ag? ma? lvl))
                 :fixnum)))
        (if (fx<= chunk 0)
          (begin
            (atomic-fxbox-fetch-add! %vm-prefill-pressure-denials 1 (memory-order relaxed))
            (vm-residency-governor-record-prefill-denial!)
            #f)
          (let* ((hi (fxmin end-pos (fx+ pos chunk)))
                 (rc (:- (vm-run-quantum! s direct?
                           (lambda ()
                             (c-kont-batch-reset s.bctx)
                             (let push ((i pos :- :fixnum))
                               (when (fx< i hi)
                                 (c-kont-batch-push-unmasked s.bctx seq i (vector-ref pvec i))
                                 (push (fx+ i 1))))
                             (vm-exec-wave! s 0)))
                         :fixnum)))
            (if (fx> rc 0)
              (lp hi)
              #f))))))))

(def (%vector-prefix-copy (v : :vector) (n : :fixnum))
  => :vector
  (let* ((lim (fxmin n (vector-length v)))
         (out (make-vector lim 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i lim)
        (vector-set! out i (vector-ref v i))
        (lp (fx+ i 1))))
    out))

(def (%vm-pin-one-spine! (s : server-state) (seq : :t) (pvec : :vector)
                         (phash : :integer) (tok-len : :fixnum) (cur-pos : :fixnum)
                         (producer-key : :string) (scope : kv-scope)
                         (ttl-ms : :fixnum) (now : :integer))
  => :fixnum
  (let ((pin-ok? (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                       (vm-residency-spine-pin-admissible? ag? ma? lvl))
                     :boolean)))
    (if (or (not pin-ok?) (<= phash 0) (fx<= tok-len 0) (fx<= ttl-ms 0))
      0
      (let* ((decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
           (raw-pub (prefix-stratum-publish-tokens s.model tok-len s.tokens-per-block))
           (pub-toks (if decoupled-ssm?
                       (if (and (fx> raw-pub 0) (fx= cur-pos raw-pub)) raw-pub 0)
                       raw-pub))
           (avail-blks (emmu-seq-block-count seq))
           (keep-blks (cond
                       ((fx<= pub-toks 0) 0)
                       (decoupled-ssm? avail-blks)
                       (else (model-prefix-keep-blocks s.model pub-toks)))))
      (if (or (fx<= keep-blks 0) (fx> keep-blks avail-blks))
        0
        (let ((existing (hash-get s.spine-seqs phash)))
          (cond
           ((and existing
                 (using (ps existing :- pinned-session)
                   (and (< now ps.expire-ms)
                        (or (not decoupled-ssm?) (fx= (vector-length ps.pvec) pub-toks))
                        (let-values (((ok? _r) (kv-scope-admit-prefix ps.gov scope "" "" #f))) ok?)
                        ps.seq)))
            (using (ps existing :- pinned-session)
              (set! ps.expire-ms (+ now ttl-ms))
              (set! ps.last-access-ms now))
            0)
           (else
            (when existing
              (release-pinned-entry! s existing #f)
              (hash-remove! s.spine-seqs phash))
            (if (and decoupled-ssm? (not (ensure-ssm-spine-headroom! s phash)))
              0
              (let ((forked (if decoupled-ssm?
                              (emmu-seq-fork seq)
                              (emmu-seq-fork-prefix seq keep-blks))))
                (if (not forked)
                  0
                  (let ((blks (emmu-seq-block-count forked)))
                    (hash-put! s.spine-seqs phash
                               (make-hbm-pinned-session
                                 forked
                                 (%vector-prefix-copy pvec pub-toks)
                                 phash
                                 (+ now ttl-ms)
                                 producer-key
                                 now
                                 blks
                                 phash
                                 scope))
                    blks))))))))))))

(def (%vm-lookup-hbm-spine (s : server-state) (pvec : :vector) (plen : :fixnum)
                           (spine-hash : :integer) (prefix-entries : :list)
                           (scope : kv-scope) (now : :integer))
  (let ((best #f)
        (best-len 0)
        (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1)))
    (def (consider! phash)
      (when (> phash 0)
        (let ((cand (hash-get s.spine-seqs phash)))
          (when cand
            (using (ps cand :- pinned-session)
              (when (and (< now ps.expire-ms) ps.seq)
                (let-values (((ok? _r) (kv-scope-admit-prefix ps.gov scope "" "" #f)))
                  (when ok?
                    (let ((m (shared-prefix-len ps.pvec pvec)))
                      (when (and (fx> m best-len)
                                 (or (not decoupled-ssm?)
                                     (and (fx= m (vector-length ps.pvec)) (fx< m plen))))
                        (set! best cand)
                        (set! best-len m)))))))))))
    (for-each (lambda (e) (when (pair? e) (consider! (car e)))) prefix-entries)
    (consider! spine-hash)
    (values best best-len)))

(def (%vm-sorted-strata (s : server-state) (s-hash : :integer) (s-tlen : :fixnum)
                        (p-entries : :list) (max-tok : :fixnum))
  => :list
  (let ((raw '()))
    (def (add! ph tl)
      (let ((ptl (prefix-stratum-publish-tokens s.model tl s.tokens-per-block)))
        (when (and (> ph 0) (fx> ptl 0) (fx<= ptl max-tok))
          (unless (let dup? ((xs raw :- :list))
                    => :boolean
                    (cond ((null? xs) #f)
                          ((= (caar xs) ph) #t)
                          (else (dup? (cdr xs)))))
            (set! raw (cons (cons ph ptl) raw))))))
    (for-each (lambda (e) (when (pair? e) (add! (car e) (:- (cdr e) :fixnum)))) p-entries)
    (when (and (> s-hash 0) (fx> s-tlen 0))
      (add! s-hash s-tlen))
    (let slp ((xs raw :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        acc
        (let* ((it (car xs))
               (tl (:- (cdr it) :fixnum)))
          (slp (cdr xs)
               (let ins ((ys acc :- :list))
                 => :list
                 (if (or (null? ys) (fx< tl (:- (cdar ys) :fixnum)))
                   (cons it ys)
                   (cons (car ys) (ins (cdr ys)))))))))))

;; Stage 1 prefix acquisition for Continuation VM & 0-ULP RLVR:
;; probes HBM Global Spine (`s.spine-seqs`) and Tier-3 SHA-256 Disk Cartridge
;; (`kv-disk-restore-prefix!`, including `.kssm` decoupled SSM snapshots),
;; prefills ONLY the uncached delta `[cached..plen-2]` (halting at exact stratum
;; boundaries on decoupled SSM pools to pin exact recurrent states in O(1)),
;; and pins newly materialized C4 spines into HBM + Tier-3 Disk.
;; Returns `(values work-seq cached-toks prefilled-toks spine-hit? disk-restored? net-pinned-slabs)`.
(def (vm-acquire-shared-prefix-seq! (s : server-state)
                                    (prompt-str : :string)
                                    (pvec-safe : :vector)
                                    (plen : :fixnum)
                                    (c4-receipt :~ opt-hash-table?)
                                    (producer-key : :string)
                                    (scope : kv-scope)
                                    (max-blks : :fixnum)
                                    (direct? : :boolean := #t))
  ;; Pure CPU tokenization of Spine boundaries runs OUTSIDE scheduler quantum!
  (let* ((now (now-ms))
         (scope-key (kv-scope-composite-scope-key scope))
         (s-hash (if (and c4-receipt (integer? (json-get c4-receipt "spine_hash")))
                   (json-get c4-receipt "spine_hash") 0))
         (s-clen (if (and c4-receipt (fixnum? (json-get c4-receipt "spine_char_len")))
                   (json-get c4-receipt "spine_char_len") 0))
         (s-tlen (if (and (> s-hash 0) (fx> s-clen 0) (fx<= s-clen (string-length prompt-str)))
                   (vector-length (encode-to-vector s.tok (substring prompt-str 0 s-clen)))
                   0))
         (p-entries (extract-stratum-prefix-entries s.tok prompt-str c4-receipt))
         (has-c4? (or (and (> s-hash 0) (fx> s-tlen 0)) (pair? p-entries)))
         (ttl-ms (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                       (vm-residency-spine-ttl-ms +vrg-spine-ttl-normal-ms+ ag? ma? lvl))
                     :fixnum))
         (end-pos (fx- plen 1))
         (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
         (strata (if has-c4? (%vm-sorted-strata s s-hash s-tlen p-entries end-pos) '()))
         ;; Step 1A-1C: atomic micro-quantum probe of HBM Global Spine & Tier-3 Disk Cartridge
         (probe-res
          (:- (vm-run-quantum! s direct?
                (lambda ()
                  (let ((work-seq #f)
                        (cached-toks 0)
                        (spine-hit? #f)
                        (disk-restored? #f)
                        (hbm-blks-out 0)
                        (hyd-pin-mx 0))
                    (let-values (((best-ps best-lcp)
                                  (if has-c4?
                                    (%vm-lookup-hbm-spine s pvec-safe plen s-hash p-entries scope now)
                                    (values #f 0))))
                      (let* ((decoupled-ok?
                              (and decoupled-ssm? best-ps
                                   (using (ps best-ps :- pinned-session)
                                     (and ps.seq (fx> best-lcp 0)
                                          (fx= best-lcp (vector-length ps.pvec))
                                          (fx< best-lcp plen)))))
                             (hbm-start (cond
                                         (decoupled-ssm? (if decoupled-ok? best-lcp 0))
                                         ((fx> best-lcp 0) (model-prefix-align-pos s.model best-lcp plen))
                                         (else 0)))
                             (hbm-blks (cond
                                        (decoupled-ssm?
                                         (if decoupled-ok?
                                           (using (ps best-ps :- pinned-session) (emmu-seq-block-count ps.seq))
                                           0))
                                        ((fx> hbm-start 0) (model-prefix-keep-blocks s.model hbm-start))
                                        (else 0)))
                             (target-toks
                              (let lp ((xs strata :- :list) (mx 0 :- :fixnum))
                                => :fixnum
                                (if (null? xs) mx (lp (cdr xs) (fxmax mx (:- (cdar xs) :fixnum))))))
                             (probe-disk? (and has-c4? (kv-disk-store-enabled?)
                                               (fx> plen s.tokens-per-block)
                                               (or (fx= hbm-start 0)
                                                   (and (fx> target-toks hbm-start)
                                                        (fx>= (fx- target-toks hbm-start) s.tokens-per-block))))))
                        (set! hbm-blks-out hbm-blks)
                        (when probe-disk?
                          (let-values (((dseq dblocks _dms)
                                        (kv-disk-restore-prefix! s.arena max-blks pvec-safe plen scope-key)))
                            (let ((dtoks (if (and dseq (fx> dblocks 0)) (fx* dblocks s.tokens-per-block) 0)))
                              (if (and dseq (fx> dtoks hbm-start))
                                (begin
                                  (set! work-seq dseq)
                                  (set! cached-toks dtoks)
                                  (set! disk-restored? #t)
                                  (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                                  (atomic-fxbox-fetch-add! %vm-disk-hydrations 1 (memory-order relaxed))
                                  (atomic-fxbox-fetch-add! %vm-spine-cached-tokens dtoks (memory-order relaxed))
                                  (record-disk-cartridge-hit! dtoks)
                                  ;; Immediately re-pin exact hydrated stratum in HBM on decoupled SSM
                                  ;; before tail prefill mutates `work-seq`'s recurrent SSM slot.
                                  (when decoupled-ssm?
                                    (for-each
                                      (lambda (e)
                                        (when (fx= (:- (cdr e) :fixnum) dtoks)
                                          (let ((pb (%vm-pin-one-spine!
                                                      s dseq pvec-safe (car e) dtoks dtoks
                                                      producer-key scope ttl-ms now)))
                                            (when (fx> pb hyd-pin-mx) (set! hyd-pin-mx pb)))))
                                      strata)))
                                (when dseq (emmu-seq-release-all! dseq))))))
                        (when (and (not work-seq) best-ps (fx> hbm-start 0) (fx> hbm-blks 0))
                          (using (ps best-ps :- pinned-session)
                            (let ((forked (if decoupled-ssm?
                                            (emmu-seq-fork ps.seq)
                                            (emmu-seq-fork-prefix ps.seq hbm-blks))))
                              (when forked
                                (set! work-seq forked)
                                (set! cached-toks hbm-start)
                                (set! spine-hit? #t)
                                (set! ps.last-access-ms now)
                                (atomic-fxbox-fetch-add! s.global-spine-hits 1 (memory-order relaxed))
                                (atomic-fxbox-fetch-add! %vm-spine-hits 1 (memory-order relaxed))
                                (atomic-fxbox-fetch-add! %vm-spine-cached-tokens hbm-start (memory-order relaxed))))))
                        (unless work-seq
                          (set! work-seq (emmu-seq-create s.arena max-blks))
                          (set! cached-toks 0))))
                    (vector work-seq cached-toks spine-hit? disk-restored? hbm-blks-out hyd-pin-mx))))
              :vector))
         (work-seq (vector-ref probe-res 0))
         (cached-toks (:- (vector-ref probe-res 1) :fixnum))
         (spine-hit? (:- (vector-ref probe-res 2) :boolean))
         (disk-restored? (:- (vector-ref probe-res 3) :boolean))
         (hbm-blks (:- (vector-ref probe-res 4) :fixnum))
         (hyd-pin-mx (:- (vector-ref probe-res 5) :fixnum))
         (max-new-pin-blks hyd-pin-mx))
    ;; Chunked cooperative prefill of ONLY `[cached-toks .. plen-2]` (yields every <= 64 tok!).
    ;; On decoupled SSM pools, halt at each uncached C4 stratum boundary `ptl` to pin the
    ;; exact recurrent state in O(1) HBM + Tier-3 SHA-256 `.kslab`/`.kssm` disk cartridge.
    (if (and decoupled-ssm? (pair? strata))
      (let seg-lp ((cur cached-toks :- :fixnum) (rem strata :- :list))
        (cond
         ((null? rem)
          (unless (and work-seq (vm-prefill-range! s work-seq pvec-safe cur end-pos direct?))
            (when work-seq
              (vm-run-quantum! s direct? (lambda () (emmu-seq-release-all! work-seq) #t)))
            (error "Continuation VM shared-prefix tail prefill failed" cur plen)))
         ((fx<= (:- (cdar rem) :fixnum) cur)
          (seg-lp cur (cdr rem)))
         (else
          (let ((stop-tl (:- (cdar rem) :fixnum)))
            (unless (and work-seq (vm-prefill-range! s work-seq pvec-safe cur stop-tl direct?))
              (when work-seq
                (vm-run-quantum! s direct? (lambda () (emmu-seq-release-all! work-seq) #t)))
              (error "Continuation VM decoupled-SSM stratum prefill failed" cur stop-tl))
            (let ((pb (:- (vm-run-quantum! s direct?
                            (lambda ()
                              (let ((mx 0))
                                (let plp ((xs rem :- :list))
                                  (when (and (pair? xs) (fx= (:- (cdar xs) :fixnum) stop-tl))
                                    (let ((b (%vm-pin-one-spine!
                                               s work-seq pvec-safe (caar xs) stop-tl stop-tl
                                               producer-key scope ttl-ms now)))
                                      (when (fx> b mx) (set! mx b)))
                                    (plp (cdr xs))))
                                (when (and (kv-disk-store-enabled?)
                                           (fx>= stop-tl s.tokens-per-block)
                                           (fx= (fxmodulo stop-tl s.tokens-per-block) 0))
                                  (let ((written (kv-disk-persist-prefix!
                                                   work-seq pvec-safe stop-tl scope-key)))
                                    (when (fx> written 0)
                                      (record-disk-cartridge-persist!))))
                                mx)))
                          :fixnum)))
              (when (fx> pb max-new-pin-blks) (set! max-new-pin-blks pb)))
            (let skip ((xs rem :- :list))
              (if (and (pair? xs) (fx= (:- (cdar xs) :fixnum) stop-tl))
                (skip (cdr xs))
                (seg-lp stop-tl xs)))))))
      (begin
        (unless (and work-seq (vm-prefill-range! s work-seq pvec-safe cached-toks end-pos direct?))
          (when work-seq
            (vm-run-quantum! s direct? (lambda () (emmu-seq-release-all! work-seq) #t)))
          (error "Continuation VM shared-prefix prefill failed" cached-toks plen))
        (when (and has-c4? (not decoupled-ssm?))
          (let ((pb (:- (vm-run-quantum! s direct?
                          (lambda ()
                            (let ((mx 0))
                              (when (and (> s-hash 0) (fx> s-tlen 0))
                                (let ((b (%vm-pin-one-spine! s work-seq pvec-safe s-hash s-tlen end-pos
                                                             producer-key scope ttl-ms now)))
                                  (when (fx> b mx) (set! mx b))))
                              (for-each
                                (lambda (e)
                                  (when (pair? e)
                                    (let ((b (%vm-pin-one-spine! s work-seq pvec-safe (car e) (cdr e) end-pos
                                                                 producer-key scope ttl-ms now)))
                                      (when (fx> b mx) (set! mx b)))))
                                p-entries)
                              (when (and (kv-disk-store-enabled?) (fx>= plen s.tokens-per-block))
                                (let ((written (kv-disk-persist-prefix! work-seq pvec-safe plen scope-key)))
                                  (when (fx> written 0)
                                    (record-disk-cartridge-persist!))))
                              mx)))
                        :fixnum)))
            (when (fx> pb max-new-pin-blks) (set! max-new-pin-blks pb))))))
    (let* ((shared-hbm-blks (if spine-hit? hbm-blks 0))
           (newly-pinned (fxmax 0 (fx- max-new-pin-blks shared-hbm-blks)))
           (prefilled-toks (fxmax 0 (fx- end-pos cached-toks))))
      (values work-seq cached-toks prefilled-toks spine-hit? disk-restored? newly-pinned))))

;; Encode one multi-turn RLVR verifier feedback delta for a suspended branch.
;; Returns `#f` when empty or exceeding `max-seq-len`, else `#(job-or-#f new-pos new-in-tok fb-vec)`.
(def (vm-prepare-feedback-delta (s : server-state) (seq : :t) (pos : :fixnum)
                                (in-tok : :fixnum) (fb-prefix : :string) (diag : :string))
  (let* ((fb-vec (encode-to-vector s.tok (string-append fb-prefix diag "\n")))
         (fb-len (vector-length fb-vec)))
    (if (not (and (fx> fb-len 0) (fx< (fx+ pos fb-len 2) s.max-seq-len)))
      #f
      (if (fx>= in-tok 0)
        (let ((delta (make-vector (fx+ 1 fb-len) 0)))
          (vector-set! delta 0 in-tok)
          (let cp ((j 0 :- :fixnum))
            (when (fx< j fb-len)
              (vector-set! delta (fx+ j 1) (vector-ref fb-vec j))
              (cp (fx+ j 1))))
          (vector (vector seq pos delta fb-len) (fx+ pos fb-len) (vector-ref delta fb-len) fb-vec))
        (let ((n-push (fx- fb-len 1)))
          (vector (and (fx> n-push 0) (vector seq pos fb-vec n-push))
                  (fx+ pos n-push) (vector-ref fb-vec n-push) fb-vec))))))

;; Lockstep coalesced multi-sequence GPU wave feedback prefill for multi-turn RLVR.
;; Yields cooperatively between every column wave so live SSE streams interleave cleanly.
;; Returns `(values ok? waves-executed tokens-pushed)`.
(def (vm-coalesced-feedback-prefill! (s : server-state) (items : :list)
                                     (direct? : :boolean := #t))
  (let* ((max-n (let lp ((xs items :- :list) (mx 0 :- :fixnum))
                  => :fixnum
                  (if (null? xs) mx
                    (lp (cdr xs) (fxmax mx (:- (vector-ref (car xs) 3) :fixnum))))))
         (bcap (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                     (vm-residency-coalesced-batch-cap (fxmax 1 s.max-batch) ag? ma? lvl))
                   :fixnum))
         (waves 0)
         (toks 0)
         (ok? (fx> bcap 0)))
    (unless ok?
      (atomic-fxbox-fetch-add! %vm-prefill-pressure-denials 1 (memory-order relaxed))
      (vm-residency-governor-record-prefill-denial!))
    (let col-lp ((j 0 :- :fixnum))
      (when (and ok? (fx< j max-n) (or direct? (not (server-shutting-down?))))
        (let ((col-cap (:- (let-values (((ag? ma? lvl) (vm-residency-state)))
                             (vm-residency-coalesced-batch-cap (fxmax 1 s.max-batch) ag? ma? lvl))
                           :fixnum)))
          (if (fx<= col-cap 0)
            (begin
              (atomic-fxbox-fetch-add! %vm-prefill-pressure-denials 1 (memory-order relaxed))
              (vm-residency-governor-record-prefill-denial!)
              (set! ok? #f))
            (let ((col-items
                   (filter (lambda (it) (fx< j (:- (vector-ref it 3) :fixnum))) items)))
              (let sub-lp ((rem col-items :- :list))
                (when (and ok? (pair? rem))
                  (let ((res
                         (:- (vm-run-quantum! s direct?
                               (lambda ()
                                 (c-kont-batch-reset s.bctx)
                                 (let fill ((xs rem :- :list) (cnt 0 :- :fixnum))
                                   (if (or (null? xs) (fx>= cnt col-cap))
                                     (let ((rc (vm-exec-wave! s 0)))
                                       (vector (fx= rc cnt) cnt xs))
                                     (let* ((it (car xs))
                                            (seq (vector-ref it 0))
                                            (bp (:- (vector-ref it 1) :fixnum))
                                            (dv (:- (vector-ref it 2) :vector)))
                                       (c-kont-batch-push-unmasked s.bctx seq (fx+ bp j) (vector-ref dv j))
                                       (fill (cdr xs) (fx+ cnt 1)))))))
                             :vector)))
                    (if (vector-ref res 0)
                      (begin
                        (set! waves (fx+ waves 1))
                        (set! toks (fx+ toks (:- (vector-ref res 1) :fixnum)))
                        (sub-lp (:- (vector-ref res 2) :list)))
                      (set! ok? #f))))))))
        (col-lp (fx+ j 1))))
    (when (fx> waves 0)
      (atomic-fxbox-fetch-add! %vm-coalesced-fb-waves waves (memory-order relaxed))
      (atomic-fxbox-fetch-add! %vm-coalesced-fb-tokens toks (memory-order relaxed)))
    (values ok? waves toks)))
