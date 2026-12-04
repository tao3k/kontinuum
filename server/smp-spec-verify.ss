;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme-Owned Persistent-Pool True-SMP Coalesced Speculative Co-Execution
;;; & Cooperative Async Verification Engine (`server/smp-spec-verify.ss`,
;;; `Kontinuum.Runtime.SmpSpecCoexecAndCudaLoopedSelective`).
;;;
;;; Elevates Gerbil Scheme to own all three passes of multi-request speculative
;;; verification with zero thread spawn and zero per-wave heap allocation:
;;;   1. Pass 1 (Persistent True-SMP Pool): Byte-DFA per-row mask resolution
;;;      (`M_0 = dfa(s_0) ∩ base_mask`), pre-GPU fail-closed unsat detection
;;;      (`popcount(M_0) == 0`), and EOS/mask/DFA draft prefix pruning.
;;;   2. Pass 2 (Cooperative Async GPU/CPU Dispatch): O(1) COW scratch fork
;;;      staging, SSM step-ring activation when required, and non-blocking
;;;      `c-kont-engine-batch-submit-async` + cooperative `await-fn`.
;;;   3. Pass 3 (Persistent True-SMP Pool): Per-lane zero-allocation parallel
;;;      SplitMix64 keyed host sampling (`152k`–`248k` vocab) with exact
;;;      newest-first `[y_{i-1}..y_0, hist]` penalty history, followed by O(1)
;;;      COW `fork_prefix` + `seq_adopt` commit and `try/finally` zero-leak cleanup.
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t` types.

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/csrc/ffi-verify
        :tao3k/kontinuum/profiles/inference-profiles/spec-profile
        :tao3k/kontinuum/server/runtime-profile
        (only-in :tao3k/kontinuum/models/oracles/spec-batch-oracles
                 oracle-spec-mask-resolve)
        :tao3k/kontinuum/server/smp-executor
        :tao3k/kontinuum/server/layer-slice-continuation
        :tao3k/kontinuum/server/smp-prep
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/serve-types)

(export smp-exec-spec-wave-core!
        smp-exec-coalesced-spec-wave!
        smp-verify-spec-logits-f32!
        smp-spec-resolve-mask-outcome
        smp-parallel-spec-verify-waves-count
        smp-spec-verify-reset-metrics!)

;; Unified 4-state speculative mask resolution rule (ADR-0051) sharing the
;; single canonical decision function `oracle-spec-mask-resolve` with C11
;; `csrc/core/spec_batch.c` Pass 1:
;;   - `'unconstrained`: no DFA and no base mask
;;   - `'mask-failed`:   active DFA enabled yet lookup/state/tok/OOM failed (fail-closed!)
;;   - `'unsat`:         effective mask allows 0 tokens (`popcount == 0`)
;;   - `'ready`:         effective mask allows >= 1 token
(def smp-spec-resolve-mask-outcome oracle-spec-mask-resolve)

(def *smp-spec-verify-waves* (make-fx-counter 0))
(def *smp-spec-lanes-mu* (make-mutex 'kont-smp-spec-lanes))
(def *smp-spec-lanes* (vector))
(def *smp-spec-empty-bids* (make-s32vector 0 0))
(def *smp-spec-empty-bvals* (make-f64vector 0 0.0))

(def (smp-parallel-spec-verify-waves-count) => :fixnum
  (fx-counter-ref *smp-spec-verify-waves*))

(def (smp-spec-verify-reset-metrics!) => :void
  (fx-counter-set! *smp-spec-verify-waves* 0))

;; Per-lane zero-allocation scratch:
;; `#(step-hist-s32-512 fp64-6 meta-f64-2 top-ids-20 top-lps-20)`.
(def (%make-spec-lane) => :vector
  (vector (make-s32vector 512 0)
          (make-f64vector 6 0.0)
          (make-f64vector 2 0.0)
          (make-s32vector 20 0)
          (make-f64vector 20 0.0)))

(def (%ensure-spec-lanes! (n : :fixnum)) => :vector
  (mutex-lock! *smp-spec-lanes-mu*)
  (let ((cur *smp-spec-lanes*))
    (if (fx>= (vector-length cur) n)
      (begin
        (mutex-unlock! *smp-spec-lanes-mu*)
        cur)
      (let ((nv (make-vector n #f)))
        (let cp ((i 0))
          (when (fx< i (vector-length cur))
            (vector-set! nv i (vector-ref cur i))
            (cp (fx+ i 1))))
        (let mk ((i (vector-length cur)))
          (when (fx< i n)
            (vector-set! nv i (%make-spec-lane))
            (mk (fx+ i 1))))
        (set! *smp-spec-lanes* nv)
        (mutex-unlock! *smp-spec-lanes-mu*)
        nv))))

(def (%adopt-committed-fork! dst-seq scratch (keep-blks : :fixnum)) => :boolean
  (let* ((sc-blks (c-kont-seq-block-count scratch))
         (kb (fxmin keep-blks sc-blks))
         (committed (c-kont-seq-fork-prefix scratch kb)))
    (if (not committed)
      #f
      (if (fx= (c-kont-seq-adopt dst-seq committed) 0)
        (begin
          (c-kont-seq-release-all committed)
          #f)
        #t))))

;; Build newest-first `[y_{i-1}..y_0, rev-hist[0..]]` capped at 512 in `step-hist`.
(def (%fill-newest-first-hist! (step-hist : :s32vector)
                               (out-toks : :s32vector)
                               (base : :fixnum)
                               (step-i : :fixnum)
                               (rev-hist : :list))
  => :fixnum
  (let ((k 0))
    (let lp-acc ((p 0))
      (when (and (fx< p step-i) (fx< k 512))
        (s32vector-set! step-hist k
                        (s32vector-ref out-toks (fx+ base (fx- step-i 1 p))))
        (set! k (fx+ k 1))
        (lp-acc (fx+ p 1))))
    (let lp-old ((xs rev-hist))
      (when (and (pair? xs) (fx< k 512))
        (s32vector-set! step-hist k (:- (car xs) :fixnum))
        (set! k (fx+ k 1))
        (lp-old (cdr xs))))
    k))

;; Core descriptor layout (13 elements per request):
;;   0: seq        1: cur-pos     2: last-tok    3: drafts-s32
;;   4: drafts-off 5: dlen        6: base-mask   7: dfa
;;   8: dfa-state  9: rev-hist   10: use-samp?  11: sampling-params (or #f)
;;  12: decode-step
(def (%pass1-prune-desc! (r-idx : :fixnum)
                         (desc : :vector)
                         tok
                         (V : :fixnum)
                         (max-seq-len : :fixnum)
                         (max-w-cap : :fixnum)
                         (eos : :fixnum)
                         (row-masks-vec : :vector)
                         (raw-eff-w : :s32vector)
                         (req-unsat : :vector)
                         (tmp-masks-vec : :vector)
                         pass1-failed)
  => :void
  (let* ((cur-pos    (:- (vector-ref desc 1) :fixnum))
         (drafts     (vector-ref desc 3))
         (drafts-off (:- (vector-ref desc 4) :fixnum))
         (req-dlen   (if drafts (:- (vector-ref desc 5) :fixnum) 0))
         (base-m     (vector-ref desc 6))
         (dfa        (vector-ref desc 7))
         (cur-s      (if dfa (:- (vector-ref desc 8) :fixnum) -1))
         (w0         (fxmin (fxmax 0 req-dlen) max-w-cap))
         (max-seq-w  (fxmax 0 (fx- max-seq-len 1 cur-pos)))
         (w          (fxmin w0 max-seq-w))
         (rmasks     (make-vector (fx+ w 1) #f))
         (tmps       '()))
    ;; Unified 4-state root mask resolution (ADR-0051, matches `spec_batch.c:128-150`):
    ;; active DFA MUST NEVER silently fall back to unconstrained `base-m`!
    (let* ((dfa-bs   (if (and dfa tok (fx>= cur-s 0))
                       (c-kont-dfa-get-state-mask dfa tok V cur-s)
                       #f))
           (inter    (if (and dfa dfa-bs base-m)
                       (let ((bs (c-kont-bitset-create V)))
                         (when bs
                           (c-kont-bitset-intersect bs dfa-bs base-m)
                           (set! tmps (cons bs tmps)))
                         bs)
                       #f))
           (m0       (cond
                      ((and dfa base-m) inter)
                      (dfa dfa-bs)
                      (else base-m)))
           (pop0     (if m0 (c-kont-bitset-popcount m0) 0))
           (outcome0 (smp-spec-resolve-mask-outcome
                       (not (not dfa)) (not (not dfa-bs))
                       (not (not base-m)) (not (not inter))
                       pop0)))
      (vector-set! rmasks 0 m0)
      (cond
       ((eq? outcome0 'mask-failed)
        (fx-counter-set! pass1-failed 1)
        (vector-set! req-unsat r-idx #f)
        (s32vector-set! raw-eff-w r-idx 0)
        (vector-set! row-masks-vec r-idx rmasks)
        (vector-set! tmp-masks-vec r-idx tmps))
       ((eq? outcome0 'unsat)
        (vector-set! req-unsat r-idx #t)
        (s32vector-set! raw-eff-w r-idx 0)
        (vector-set! row-masks-vec r-idx rmasks)
        (vector-set! tmp-masks-vec r-idx tmps))
       (else
        (let ((pruned-w
               (let lp ((j 0) (st cur-s))
                 (if (fx>= j w)
                   j
                   (let ((dj (s32vector-ref (:- drafts :s32vector) (fx+ drafts-off j)))
                         (mj (vector-ref rmasks j)))
                     (cond
                      ((or (fx< dj 0) (fx>= dj V)) j)
                      ((and (fx>= eos 0) (fx= dj eos)) j)
                      ((and mj (fx= (c-kont-bitset-allows mj dj) 0)) j)
                      (dfa
                       (let ((ns (if (and tok (fx>= st 0))
                                   (c-kont-dfa-step-token dfa tok st dj)
                                   -1)))
                         (if (fx< ns 0)
                           j
                           (let* ((dbs   (c-kont-dfa-get-state-mask dfa tok V ns))
                                  (inter1 (if (and dbs base-m)
                                            (let ((bs (c-kont-bitset-create V)))
                                              (when bs
                                                (c-kont-bitset-intersect bs dbs base-m)
                                                (set! tmps (cons bs tmps)))
                                              bs)
                                            #f))
                                  (mj1    (if base-m inter1 dbs))
                                  (pop1   (if mj1 (c-kont-bitset-popcount mj1) 0))
                                  (out1   (smp-spec-resolve-mask-outcome
                                            #t (not (not dbs))
                                            (not (not base-m)) (not (not inter1))
                                            pop1)))
                             (cond
                              ;; Fail closed on OOM bitset_create (matches `if (!inter) goto fail;`)
                              ((and dbs base-m (not inter1))
                               (fx-counter-set! pass1-failed 1)
                               j)
                              ;; Fail closed: prune speculative step on mask lookup failure or unsat
                              ((or (eq? out1 'mask-failed) (eq? out1 'unsat))
                               j)
                              (else
                               (vector-set! rmasks (fx+ j 1) mj1)
                               (lp (fx+ j 1) ns)))))))
                      (else
                       (vector-set! rmasks (fx+ j 1) base-m)
                       (lp (fx+ j 1) st))))))))
          (vector-set! req-unsat r-idx #f)
          (s32vector-set! raw-eff-w r-idx pruned-w)
          (vector-set! row-masks-vec r-idx rmasks)
          (vector-set! tmp-masks-vec r-idx tmps)))))))

(def (%pass3-verify-desc! eng bctx
                          (lane-scratch : :vector)
                          (r-idx : :fixnum)
                          (desc : :vector)
                          (eff-w : :fixnum)
                          (row-off : :fixnum)
                          (rmasks : :vector)
                          (eos : :fixnum)
                          (collect-hash? : :boolean)
                          (out-stride : :fixnum)
                          (out-toks : :s32vector)
                          (out-cnts : :u32vector)
                          (out-hashes : :u64vector)
                          (out-chosen-lps : :f64vector)
                          (out-top-cnts : :s32vector)
                          (out-top-ids : :s32vector)
                          (out-top-lps : :f64vector))
  => :void
  (let* ((drafts     (:- (vector-ref desc 3) :s32vector))
         (drafts-off (:- (vector-ref desc 4) :fixnum))
         (rev-hist   (vector-ref desc 9))
         (use-samp?  (vector-ref desc 10))
         (sp         (vector-ref desc 11))
         (dec-step   (:- (vector-ref desc 12) :fixnum))
         (step-hist  (:- (vector-ref lane-scratch 0) :s32vector))
         (fp64-buf   (:- (vector-ref lane-scratch 1) :f64vector))
         (meta-buf   (:- (vector-ref lane-scratch 2) :f64vector))
         (tids-buf   (:- (vector-ref lane-scratch 3) :s32vector))
         (tlps-buf   (:- (vector-ref lane-scratch 4) :f64vector))
         (want-lp?   (and use-samp? sp (sampling-params-logprobs? sp)))
         (use-hist?  (and use-samp? sp (sampling-params-needs-history? sp)))
         (top-n      (if want-lp? (sampling-params-top-logprobs sp) 0))
         (top-k      (if (and use-samp? sp) (sampling-params-top-k sp) 0))
         (seed       (if (and use-samp? sp) (sampling-params-seed sp) 0))
         (blen       (if (and use-samp? sp) (sampling-params-bias-len sp) 0))
         (bids       (if (and use-samp? sp (fx> blen 0)) (sampling-params-bias-ids sp) *smp-spec-empty-bids*))
         (bvals      (if (and use-samp? sp (fx> blen 0)) (sampling-params-bias-vals sp) *smp-spec-empty-bvals*))
         (base       (fx* r-idx out-stride)))
    (when (and use-samp? sp)
      (f64vector-set! fp64-buf 0 (sampling-params-temperature sp))
      (f64vector-set! fp64-buf 1 (sampling-params-top-p sp))
      (f64vector-set! fp64-buf 2 (sampling-params-min-p sp))
      (f64vector-set! fp64-buf 3 (sampling-params-repetition-penalty sp))
      (f64vector-set! fp64-buf 4 (sampling-params-presence-penalty sp))
      (f64vector-set! fp64-buf 5 (sampling-params-frequency-penalty sp)))
    (let ((accepted
           (let lp ((i 0))
             (let* ((row (fx+ row-off i))
                    (slot-flat (fx+ base i))
                    (mask-i (vector-ref rmasks i))
                    (y-i
                     (if use-samp?
                       (let* ((hlen (if use-hist?
                                      (%fill-newest-first-hist!
                                        step-hist out-toks base i rev-hist)
                                      0))
                              (nt (c-kont-engine-sample-row-ex-s32
                                    eng row mask-i step-hist hlen
                                    fp64-buf top-k seed (fx+ dec-step i) top-n
                                    bids bvals blen
                                    meta-buf tids-buf tlps-buf)))
                         (when want-lp?
                           (f64vector-set! out-chosen-lps slot-flat (f64vector-ref meta-buf 0))
                           (let* ((tcnt (if (and (fx>= nt 0) (fx> top-n 0))
                                          (fxmin 20 (inexact->exact (floor (f64vector-ref meta-buf 1))))
                                          0))
                                  (tbase (fx* slot-flat 20)))
                             (s32vector-set! out-top-cnts slot-flat tcnt)
                             (let cp ((k 0))
                               (when (fx< k tcnt)
                                 (s32vector-set! out-top-ids (fx+ tbase k) (s32vector-ref tids-buf k))
                                 (f64vector-set! out-top-lps (fx+ tbase k) (f64vector-ref tlps-buf k))
                                 (cp (fx+ k 1))))))
                         nt)
                       (c-kont-batch-result-token bctx row))))
               (s32vector-set! out-toks slot-flat y-i)
               (when collect-hash?
                 (u64vector-set! out-hashes slot-flat (c-kont-engine-batch-logits-fnv64 eng row)))
               (let ((next-acc (fx+ i 1)))
                 (if (or (fx< y-i 0)
                         (and (fx>= eos 0) (fx= y-i eos))
                         (fx= i eff-w)
                         (not (fx= y-i (s32vector-ref drafts (fx+ drafts-off i)))))
                   next-acc
                   (lp (fx+ i 1))))))))
      (u32vector-set! out-cnts r-idx accepted))))

;; Engine-level Scheme-owned 3-pass coalesced speculative verification core.
;; Works on both live serving (`server-state`) and standalone engine unit tests.
(def (smp-exec-spec-wave-core! eng model bctx tok
                               (max-batch : :fixnum)
                               (max-seq-len : :fixnum)
                               await-fn
                               (descs-vec : :vector)
                               (eos : :fixnum)
                               (deterministic-gemm : :fixnum)
                               (collect-hash? : :boolean)
                               (out-stride : :fixnum)
                               (out-toks : :s32vector)
                               (out-cnts : :u32vector)
                               (out-eff-w : :u32vector)
                               (out-hashes : :u64vector)
                               (out-chosen-lps : :f64vector)
                               (out-top-cnts : :s32vector)
                               (out-top-ids : :s32vector)
                               (out-top-lps : :f64vector)
                               (max-workers : :fixnum := 4))
  => :fixnum
  (let* ((num-reqs (vector-length descs-vec))
         (V (c-kont-model-vocab-size model))
         (tpb (c-kont-model-tokens-per-block model))
         (max-w-cap (fxmin (spec-policy-desc-max-w (active-spec-policy))
                           (fxmax 0 (fx- out-stride 1))))
         (row-masks-vec (make-vector num-reqs #f))
         (raw-eff-w (make-s32vector num-reqs 0))
         (eff-w (make-s32vector num-reqs 0))
         (row-off (make-s32vector num-reqs 0))
         (req-unsat (make-vector num-reqs #f))
         (tmp-masks-vec (make-vector num-reqs '()))
         (scratches (make-vector num-reqs #f))
         (borrowed-ssm (make-vector num-reqs #f))
         (gpu-started? #f)
         (any-borrowed? #f)
         (any-dfa? #f)
         (n-host-smp 0))
    (if (fx= num-reqs 0)
      0
      (begin
        (let scan ((r 0))
          (when (fx< r num-reqs)
            (let ((d (vector-ref descs-vec r)))
              (when (vector-ref d 7) (set! any-dfa? #t))
              (when (vector-ref d 10) (set! n-host-smp (fx+ n-host-smp 1))))
            (scan (fx+ r 1))))
        (dynamic-wind
          void
          (lambda ()
            ;; ── Pass 1: Byte-DFA masking + draft prefix pruning ──
          (let ((pass1-failed (make-fx-counter 0))
                (w1 (if any-dfa? (smp-adaptive-worker-count num-reqs (smp-exec-cutoff 'spec-verify) max-workers) 1)))
            (smp-exec-parallel-range!
              'spec-verify num-reqs
              (lambda (_tid _sbuf lo hi)
                (let lp1 ((r lo))
                  (when (fx< r hi)
                    (%pass1-prune-desc! r (vector-ref descs-vec r) tok V max-seq-len
                                        max-w-cap eos row-masks-vec raw-eff-w req-unsat tmp-masks-vec pass1-failed)
                    (lp1 (fx+ r 1)))))
              (smp-exec-cutoff 'spec-verify) w1)
            (let ((total-rows 0)
                  (any-dense-logits? (or collect-hash? (fx> n-host-smp 0)))
                  (pack-ok? (fx= (fx-counter-ref pass1-failed) 0)))
            (let pk ((r 0))
              (when (and pack-ok? (fx< r num-reqs))
                (if (vector-ref req-unsat r)
                  (begin
                    (s32vector-set! eff-w r 0)
                    (u32vector-set! out-eff-w r 0)
                    (s32vector-set! out-toks (fx* r out-stride) -1)
                    (u32vector-set! out-cnts r 1))
                  (let ((reserved (fx- num-reqs 1 r)))
                    (if (fx> (fx+ total-rows 1 reserved) max-batch)
                      (set! pack-ok? #f)
                      (let* ((avail-w (fx- max-batch total-rows 1 reserved))
                             (ew (fxmin (s32vector-ref raw-eff-w r) avail-w)))
                        (s32vector-set! eff-w r ew)
                        (u32vector-set! out-eff-w r ew)
                        (s32vector-set! row-off r total-rows)
                        (set! total-rows (fx+ total-rows (fx+ 1 ew)))))))
                (pk (fx+ r 1))))
            (if (not pack-ok?)
              -1
              (begin
                ;; ── Pass 2: COW scratch forks + Cooperative Async GPU/CPU forward ──
                (c-kont-batch-reset bctx)
                (let ((stage-ok? #t)
                      (dec-pool? (and (fx= (c-kont-model-state-kind model) 2)
                                      (fx= (c-kont-model-ssm-decoupled model) 1))))
                  (let stg ((r 0))
                    (when (and stage-ok? (fx< r num-reqs))
                      (unless (vector-ref req-unsat r)
                        (let* ((desc       (vector-ref descs-vec r))
                               (seq        (vector-ref desc 0))
                               (cur-pos    (:- (vector-ref desc 1) :fixnum))
                               (last-tok   (:- (vector-ref desc 2) :fixnum))
                               (drafts     (:- (vector-ref desc 3) :s32vector))
                               (drafts-off (:- (vector-ref desc 4) :fixnum))
                               (rmasks     (:- (vector-ref row-masks-vec r) :vector))
                               (ew         (s32vector-ref eff-w r))
                               (sc         (and seq (c-kont-seq-fork seq))))
                          (if (not sc)
                            (set! stage-ok? #f)
                            (begin
                              (vector-set! scratches r sc)
                              ;; Stage XVIII: O(1) sole-owner decoupled-SSM slot move-borrow
                              ;; eliminates extra 74.8 MiB SSM slot alloc + CPU memcpy per wave!
                              (when (and dec-pool? (fx= (c-kont-seq-take-sole-ssm-slot sc seq) 1))
                                (vector-set! borrowed-ssm r #t)
                                (set! any-borrowed? #t))
                              (let* ((m0 (vector-ref rmasks 0))
                                     (rc0 (if m0
                                            (c-kont-batch-push bctx sc cur-pos last-tok m0)
                                            (c-kont-batch-push-unmasked bctx sc cur-pos last-tok))))
                                (if (fx< rc0 0)
                                  (set! stage-ok? #f)
                                  (let dp ((i 0))
                                    (when (and stage-ok? (fx< i ew))
                                      (let* ((mi (vector-ref rmasks (fx+ i 1)))
                                             (di (s32vector-ref drafts (fx+ drafts-off i)))
                                             (rci (if mi
                                                    (c-kont-batch-push bctx sc (fx+ cur-pos 1 i) di mi)
                                                    (c-kont-batch-push-unmasked bctx sc (fx+ cur-pos 1 i) di))))
                                        (when (fx< rci 0) (set! stage-ok? #f)))
                                      (dp (fx+ i 1))))))))))
                      (stg (fx+ r 1))))
                  (let* ((is-ssm? (fx= (c-kont-model-state-kind model) 2))
                         (dec? (and is-ssm? (fx= (c-kont-model-ssm-decoupled model) 1)))
                         (any-ssm-drafts?
                          (and is-ssm?
                               (let chk ((r 0))
                                 (and (fx< r num-reqs)
                                      (or (and (not (vector-ref req-unsat r))
                                               (fx> (s32vector-ref eff-w r) 0))
                                          (chk (fx+ r 1)))))))
                         ;; ADR-0071 Step 1 (Stage XXI-1): Stride-S=4 sparse per-chain SSM
                         ;; checkpointing on decoupled pools (-78.6% ring RAM, 0-ULP replay).
                         (sparse-stride (if (and any-ssm-drafts? dec?) 4 1))
                         (ckpt-base (make-s32vector num-reqs 0))
                         (skip-tail?
                          (and any-ssm-drafts? dec?
                               (let ((tpb0 (fxmax 1 (c-kont-model-tokens-per-block model))))
                                 (let ok-lp ((r 0))
                                   (or (fx>= r num-reqs)
                                       (and (or (vector-ref req-unsat r)
                                                (let* ((sc   (vector-ref scratches r))
                                                       (cpos (:- (vector-ref (vector-ref descs-vec r) 1) :fixnum))
                                                       (ew   (s32vector-ref eff-w r))
                                                       (need (fxquotient (fx+ cpos ew tpb0) tpb0)))
                                                  (and sc (fx<= (c-kont-seq-block-count sc) need))))
                                            (ok-lp (fx+ r 1))))))))
                         (total-ckpts
                          (if (and any-ssm-drafts? (fx>= sparse-stride 2))
                            (let cp ((r 0) (acc 0))
                              (if (fx>= r num-reqs)
                                acc
                                (if (vector-ref req-unsat r)
                                  (cp (fx+ r 1) acc)
                                  (let* ((clen (fx+ 1 (s32vector-ref eff-w r)))
                                         (eff  (if skip-tail? (fx- clen 1) clen))
                                         (nc   (if (fx<= eff 0)
                                                 0
                                                 (fxquotient (fx+ eff sparse-stride -1) sparse-stride))))
                                    (s32vector-set! ckpt-base r acc)
                                    (cp (fx+ r 1) (fx+ acc nc))))))
                            total-rows))
                         (exec-ok? stage-ok?))
                    (when (and exec-ok? (fx> total-rows 0))
                      (when any-ssm-drafts?
                        (if (and (fx> total-ckpts 0)
                                 (fx= (c-kont-batch-ensure-spec-ssm-ring bctx model total-ckpts) 0))
                          (set! exec-ok? #f)
                          (c-kont-batch-set-spec-ssm-capture
                            bctx
                            (if (fx> total-ckpts 0)
                              (fxior (if skip-tail? 2 1)
                                     (if (fx>= sparse-stride 2)
                                       (fxarithmetic-shift-left sparse-stride 8)
                                       0))
                              0))))
                      (when exec-ok?
                        (set! gpu-started? #t)
                        (let* ((logits-mode (if any-dense-logits? 3 1))
                               ;; Stage XV (ADR-0066): uniform `'exec-batch` algebraic effect dispatch
                               ;; (zero embedded `if sliced else if async else sync` branches).
                               (ran (perform-wave-exec!
                                      model eng bctx deterministic-gemm logits-mode
                                      'spec-verify await-fn)))
                          (c-kont-batch-set-spec-ssm-capture bctx 0)
                          (unless (fx= ran total-rows)
                            (set! exec-ok? #f)))))
                    (if (not exec-ok?)
                      (if (and gpu-started? any-borrowed?) -2 -1)
                      (begin
                        ;; ── Pass 3: Parallel Persistent-Pool Verification & COW Commit ──
                        (let* ((sv-min (smp-exec-cutoff 'spec-verify))
                               (w3 (if (fx>= n-host-smp sv-min)
                                     (smp-adaptive-worker-count num-reqs sv-min max-workers)
                                     1))
                               (lanes (%ensure-spec-lanes! w3))
                               (ran-p3?
                                (smp-exec-parallel-range!
                                  'spec-verify num-reqs
                                  (lambda (tid _sbuf lo hi)
                                    (let ((ls (vector-ref lanes tid)))
                                      (let lp3 ((r lo))
                                        (when (fx< r hi)
                                          (unless (vector-ref req-unsat r)
                                            (%pass3-verify-desc!
                                              eng bctx ls r (vector-ref descs-vec r)
                                              (s32vector-ref eff-w r) (s32vector-ref row-off r)
                                              (vector-ref row-masks-vec r) eos collect-hash?
                                              out-stride out-toks out-cnts out-hashes
                                              out-chosen-lps out-top-cnts out-top-ids out-top-lps))
                                          (lp3 (fx+ r 1))))))
                                  sv-min w3)))
                          (when ran-p3?
                            (fx-counter-add! *smp-spec-verify-waves* 1)))
                        ;; Commit each request's accepted COW prefix + sparse/dense SSM snapshot.
                        (let ((commit-ok? #t)
                              (any-committed? #f)
                              (replay-items '())
                              (decoupled-ssm? dec?))
                          (let cm ((r 0))
                            (when (and commit-ok? (fx< r num-reqs))
                              (unless (vector-ref req-unsat r)
                                (let* ((desc       (vector-ref descs-vec r))
                                       (seq        (vector-ref desc 0))
                                       (cur-pos    (:- (vector-ref desc 1) :fixnum))
                                       (drafts     (:- (vector-ref desc 3) :s32vector))
                                       (drafts-off (:- (vector-ref desc 4) :fixnum))
                                       (acc        (u32vector-ref out-cnts r))
                                       (ew         (s32vector-ref eff-w r))
                                       (sc         (vector-ref scratches r))
                                       (sc-blks    (c-kont-seq-block-count sc))
                                       (keep-blks  (fxmin sc-blks (fxquotient (fx+ cur-pos acc tpb -1) tpb)))
                                       (partial-blks? (fx< keep-blks sc-blks))
                                       (need-ssm-rewind?
                                        (and any-ssm-drafts? (fx> ew 0) (fx>= acc 1)
                                             (or (fx< acc (fx+ 1 ew))
                                                 (and decoupled-ssm? partial-blks?))))
                                       (k          (fx- acc 1))
                                       (win-blk    (fxquotient (fx+ cur-pos k) tpb))
                                       (win-row    (fx+ (s32vector-ref row-off r) k))
                                       (pending-replay #f)
                                       (do-rewind!
                                        (lambda ()
                                          (if (fx>= sparse-stride 2)
                                            (let* ((q      (fxquotient k sparse-stride))
                                                   (anchor (fx* q sparse-stride))
                                                   (rslot  (fx+ (s32vector-ref ckpt-base r) q))
                                                   (ablk   (fxquotient (fx+ cur-pos anchor) tpb))
                                                   (arow   (fx+ (s32vector-ref row-off r) anchor))
                                                   (rc     (c-kont-hybrid-ssm-commit-ring-slot
                                                             model sc ablk bctx rslot 0 arow)))
                                              (when (and (fx> rc 0) (fx> k anchor))
                                                (set! pending-replay
                                                      (vector seq
                                                              (fx+ cur-pos anchor 1)
                                                              drafts
                                                              (fx+ drafts-off anchor)
                                                              (fx- k anchor))))
                                              (fx> rc 0))
                                            (fx> (c-kont-hybrid-ssm-commit-spec-row
                                                   model sc win-blk bctx win-row) 0)))))
                                  (if (and decoupled-ssm? partial-blks? need-ssm-rewind?)
                                    ;; Cross-block decoupled-SSM partial fork clears `ssm_slot_id` to -1.
                                    ;; Stage XVIII: rewind in-place onto sole-owner `sc` (when partial acc),
                                    ;; fork KV prefix `committed`, move `sc`'s slot straight into `committed`
                                    ;; in O(1) (0 extra slots even for borrowed or full-acc partial forks!).
                                    (let ((rewind-ok?
                                           (or (fx= acc (fx+ 1 ew)) (do-rewind!)))
                                          (committed (c-kont-seq-fork-prefix sc keep-blks)))
                                      (if (not (and rewind-ok? committed))
                                        (begin
                                          (when committed (c-kont-seq-release-all committed))
                                          (set! commit-ok? #f))
                                        (begin
                                          (c-kont-seq-restore-ssm-slot committed sc)
                                          (c-kont-seq-release-all sc)
                                          (vector-set! scratches r #f)
                                          (vector-set! borrowed-ssm r #f)
                                          (if (not (fx= (c-kont-seq-adopt seq committed) 0))
                                            (begin
                                              (set! any-committed? #t)
                                              (when pending-replay
                                                (set! replay-items (cons pending-replay replay-items))))
                                            (begin
                                              (c-kont-seq-release-all committed)
                                              (set! commit-ok? #f))))))
                                    (begin
                                      (when (and need-ssm-rewind? (not (do-rewind!)))
                                        (set! commit-ok? #f))
                                      (when commit-ok?
                                        (if (%adopt-committed-fork! seq sc keep-blks)
                                          (begin
                                            (set! any-committed? #t)
                                            (c-kont-seq-release-all sc)
                                            (vector-set! scratches r #f)
                                            (vector-set! borrowed-ssm r #f)
                                            (when pending-replay
                                              (set! replay-items (cons pending-replay replay-items))))
                                          (set! commit-ok? #f)))))))
                              (cm (fx+ r 1))))
                          ;; BUG B fix (ADR-0071 Step 1): advise dirty ring idle immediately post-commit.
                          (when any-ssm-drafts?
                            (c-kont-batch-advise-spec-ssm-ring-idle bctx model 0))
                          ;; Coalesced 0-ULP bounded replay (`r < S`) for off-stride mismatches.
                          (when (and commit-ok? (pair? replay-items))
                            (c-kont-batch-set-spec-ssm-capture bctx 0)
                            (let rbatch ((rem (reverse replay-items)))
                              (when (and commit-ok? (pair? rem))
                                (c-kont-batch-reset bctx)
                                (let fill ((xs rem) (pushed 0))
                                  (if (null? xs)
                                    (when (fx> pushed 0)
                                      (let ((ran (perform-wave-exec!
                                                   model eng bctx deterministic-gemm 0
                                                   'spec-verify await-fn)))
                                        (unless (fx= ran pushed) (set! commit-ok? #f))))
                                    (let* ((it   (car xs))
                                           (rseq (vector-ref it 0))
                                           (spos (:- (vector-ref it 1) :fixnum))
                                           (dvec (:- (vector-ref it 2) :s32vector))
                                           (doff (:- (vector-ref it 3) :fixnum))
                                           (cnt  (:- (vector-ref it 4) :fixnum)))
                                      (cond
                                       ((fx> cnt max-batch)
                                        (set! commit-ok? #f))
                                       ((and (fx> pushed 0) (fx> (fx+ pushed cnt) max-batch))
                                        (let ((ran (perform-wave-exec!
                                                     model eng bctx deterministic-gemm 0
                                                     'spec-verify await-fn)))
                                          (if (fx= ran pushed)
                                            (rbatch xs)
                                            (set! commit-ok? #f))))
                                       (else
                                        (let rp ((j 0))
                                          (when (and commit-ok? (fx< j cnt))
                                            (when (fx< (c-kont-batch-push-unmasked
                                                         bctx rseq (fx+ spos j)
                                                         (s32vector-ref dvec (fx+ doff j))) 0)
                                              (set! commit-ok? #f))
                                            (rp (fx+ j 1))))
                                        (when commit-ok?
                                          (fill (cdr xs) (fx+ pushed cnt)))))))))))
                          ;; BUG C fix (ADR-0071 Step 1): never return retryable -1 after partial commit!
                          (if commit-ok?
                            num-reqs
                            (if (or any-borrowed? any-committed?) -2 -1))))))))))))
          (lambda ()
            (c-kont-batch-set-spec-ssm-capture bctx 0)
            ;; BUG B fix: unconditional ring idle advise on error/unwind paths too.
            (when (and gpu-started? (fx= (c-kont-model-state-kind model) 2))
              (c-kont-batch-advise-spec-ssm-ring-idle bctx model 0))
            (let cl ((r 0))
              (when (fx< r num-reqs)
                (let ((sc (vector-ref scratches r)))
                  (when sc
                    (when (vector-ref borrowed-ssm r)
                      (let ((seq (vector-ref (vector-ref descs-vec r) 0)))
                        (when seq (c-kont-seq-restore-ssm-slot seq sc)))
                      (vector-set! borrowed-ssm r #f))
                    (c-kont-seq-release-all sc)
                    (vector-set! scratches r #f)))
                (for-each c-kont-bitset-destroy (vector-ref tmp-masks-vec r))
                (vector-set! tmp-masks-vec r '())
                (cl (fx+ r 1))))))))))

;; Live serving adapter over `server-state` & `gen-req` vectors.
(def (smp-exec-coalesced-spec-wave! (st : server-state)
                                    (reqs-vec : :vector)
                                    (eos : :fixnum)
                                    (deterministic-gemm : :fixnum)
                                    (collect-hash? : :boolean)
                                    (out-stride : :fixnum)
                                    (out-toks : :s32vector)
                                    (out-cnts : :u32vector)
                                    (out-eff-w : :u32vector)
                                    (out-hashes : :u64vector)
                                    (out-chosen-lps : :f64vector)
                                    (out-top-cnts : :s32vector)
                                    (out-top-ids : :s32vector)
                                    (out-top-lps : :f64vector)
                                    (max-workers : :fixnum := 4))
  => :fixnum
  (using (s st :- server-state)
    (let* ((n (vector-length reqs-vec))
           (descs (make-vector n #f)))
      (let lp ((i 0))
        (when (fx< i n)
          (let* ((it (vector-ref reqs-vec i))
                 (rq (:- (vector-ref it 0) gen-req)))
            (using (r rq :- gen-req)
              (vector-set! descs i
                (vector r.seq
                        (:- (vector-ref it 1) :fixnum)
                        r.last-tok
                        (:- (vector-ref it 3) :s32vector)
                        (:- (vector-ref it 4) :fixnum)
                        (:- (vector-ref it 2) :fixnum)
                        r.bitset
                        r.dfa
                        (if r.dfa r.dfa-state -1)
                        r.gen-ids
                        (req-needs-host-sampler? r)
                        r.sampling
                        r.decode-step))))
          (lp (fx+ i 1))))
      (smp-exec-spec-wave-core!
        s.engine s.model s.bctx s.tok
        (fxmax s.max-batch s.prefill-chunk) s.max-seq-len
        (lambda (tkt bc) (await-engine-ticket-coop! s tkt bc))
        descs eos deterministic-gemm collect-hash? out-stride
        out-toks out-cnts out-eff-w out-hashes
        out-chosen-lps out-top-cnts out-top-ids out-top-lps
        max-workers))))

;; Standalone persistent-pool True-SMP speculative Pass-3 verifier over
;; pre-computed `f32vector` logit rows (AOT M2 Pro benchmarks & PBT parity).
;; Each entry in `spec-jobs` is:
;; `#(row-logits-vec row-masks-vec drafts-s32 draft-len rev-hist need-hist?
;;    temp top-p min-p top-k rep-p pres-p freq-p seed base-step top-n eos)`.
(def (smp-verify-spec-logits-f32! (vocab-size : :fixnum)
                                  (spec-jobs : :vector)
                                  (out-stride : :fixnum)
                                  (out-toks : :s32vector)
                                  (out-cnts : :u32vector)
                                  (out-chosen-lps : :f64vector)
                                  (min-parallel : :fixnum)
                                  (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length spec-jobs))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (lanes (%ensure-spec-lanes! w))
         (verify-one!
          (lambda (ls r-idx)
            (let* ((job (:- (vector-ref spec-jobs r-idx) :vector))
                   (r-logits (:- (vector-ref job 0) :vector))
                   (r-masks  (:- (vector-ref job 1) :vector))
                   (drafts   (:- (vector-ref job 2) :s32vector))
                   (ew       (:- (vector-ref job 3) :fixnum))
                   (rev-hist (vector-ref job 4))
                   (need-h?  (vector-ref job 5))
                   (temp     (vector-ref job 6))
                   (top-p    (vector-ref job 7))
                   (min-p    (vector-ref job 8))
                   (top-k    (:- (vector-ref job 9) :fixnum))
                   (rep-p    (vector-ref job 10))
                   (pres-p   (vector-ref job 11))
                   (freq-p   (vector-ref job 12))
                   (seed     (vector-ref job 13))
                   (base-st  (:- (vector-ref job 14) :fixnum))
                   (top-n    (:- (vector-ref job 15) :fixnum))
                   (eos      (:- (vector-ref job 16) :fixnum))
                   (step-hist (:- (vector-ref ls 0) :s32vector))
                   (fp64-buf  (:- (vector-ref ls 1) :f64vector))
                   (meta-buf  (:- (vector-ref ls 2) :f64vector))
                   (tids-buf  (:- (vector-ref ls 3) :s32vector))
                   (tlps-buf  (:- (vector-ref ls 4) :f64vector))
                   (base (fx* r-idx out-stride)))
              (f64vector-set! fp64-buf 0 temp)
              (f64vector-set! fp64-buf 1 top-p)
              (f64vector-set! fp64-buf 2 min-p)
              (f64vector-set! fp64-buf 3 rep-p)
              (f64vector-set! fp64-buf 4 pres-p)
              (f64vector-set! fp64-buf 5 freq-p)
              (let ((acc
                     (let lp ((i 0))
                       (let* ((slot (fx+ base i))
                              (hlen (if need-h?
                                      (%fill-newest-first-hist!
                                        step-hist out-toks base i rev-hist)
                                      0))
                              (y-i (c-kont-sample-logits-ex-f32
                                     (vector-ref r-logits i) vocab-size
                                     (vector-ref r-masks i) step-hist hlen
                                     fp64-buf top-k seed (fx+ base-st i) top-n
                                     *smp-spec-empty-bids* *smp-spec-empty-bvals* 0
                                     meta-buf tids-buf tlps-buf)))
                         (s32vector-set! out-toks slot y-i)
                         (f64vector-set! out-chosen-lps slot (f64vector-ref meta-buf 0))
                         (let ((next-acc (fx+ i 1)))
                           (if (or (fx< y-i 0)
                                   (and (fx>= eos 0) (fx= y-i eos))
                                   (fx= i ew)
                                   (not (fx= y-i (s32vector-ref drafts i))))
                             next-acc
                             (lp (fx+ i 1))))))))
                (u32vector-set! out-cnts r-idx acc))))))
    (let ((ran-p?
           (smp-exec-parallel-range!
             'spec-verify n
             (lambda (tid _sbuf lo hi)
               (let ((ls (vector-ref lanes tid)))
                 (let lp ((r lo))
                   (when (fx< r hi)
                     (verify-one! ls r)
                     (lp (fx+ r 1))))))
             1 w)))
      (when ran-p?
        (fx-counter-add! *smp-spec-verify-waves* 1)))
    w))
