;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Per-Lane Zero-Allocation Scratch Pool, DFA/Bitset Pruning, and
;;; Keyed Host Verification Helpers
;;; (`runtime/epistemic-collapse/features/spec-verify-lanes/lanes.ss`).

(import :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        (only-in :tao3k/kontinuum/models/oracles/spec-batch-oracles
                 oracle-spec-mask-resolve)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        "./types.ss")

(export (import: "./types.ss")
        spec-verify-resolve-mask-outcome
        *spec-verify-waves*
        *spec-empty-bids*
        *spec-empty-bvals*
        parallel-spec-verify-waves-count
        spec-verify-reset-metrics!
        %ensure-spec-lanes!
        %adopt-committed-fork!
        %fill-newest-first-hist!
        %pass1-prune-desc!
        %pass3-verify-desc!
        make-spec-verify-lanes-iface)

;; Unified 4-state speculative mask resolution rule sharing the canonical
;; decision function `oracle-spec-mask-resolve` with `csrc/core/spec_batch.c`:
;;   - `'unconstrained`: no DFA and no base mask
;;   - `'mask-failed`:   active DFA enabled yet lookup/state/tok/OOM failed (fail-closed)
;;   - `'unsat`:         effective mask allows 0 tokens (`popcount == 0`)
;;   - `'ready`:         effective mask allows >= 1 token
(def spec-verify-resolve-mask-outcome oracle-spec-mask-resolve)

(def *spec-verify-waves* (make-fx-counter 0))
(def *spec-empty-bids* (make-s32vector 0 0))
(def *spec-empty-bvals* (make-f64vector 0 0.0))

(def (parallel-spec-verify-waves-count) => :fixnum
  (fx-counter-ref *spec-verify-waves*))

(def (spec-verify-reset-metrics!) => :void
  (fx-counter-set! *spec-verify-waves* 0))

;; Per-lane zero-allocation scratch:
;; `#(step-hist-s32-512 fp64-6 meta-f64-2 top-ids-20 top-lps-20)`.
(def (%make-spec-lane) => :vector
  (vector (make-s32vector 512 0)
          (make-f64vector 6 0.0)
          (make-f64vector 2 0.0)
          (make-s32vector 20 0)
          (make-f64vector 20 0.0)))

(def %spec-lane-registry (create-lane-scratch-registry %make-spec-lane))

(def (%ensure-spec-lanes! (n : :fixnum)) => :vector
  (lane-scratch-registry-ensure! %spec-lane-registry n))

(def (%adopt-committed-fork! dst-seq scratch (keep-blks : :fixnum)) => :boolean
  (let* ((sc-blks (emmu-seq-block-count scratch))
         (kb (fxmin keep-blks sc-blks))
         (committed (emmu-seq-fork-prefix scratch kb)))
    (if (not committed)
      #f
      (if (fx= (emmu-seq-adopt! dst-seq committed) 0)
        (begin
          (emmu-seq-release-all! committed)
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
    ;; Unified 4-state root mask resolution: active DFA must never fall back to `base-m`.
    (let* ((dfa-bs   (if (and dfa tok (fx>= cur-s 0))
                       (emmu-dfa-get-state-mask dfa tok V cur-s)
                       #f))
           (inter-nonempty? #f)
           (inter    (if (and dfa dfa-bs base-m)
                       (let ((bs (emmu-bitset-create V)))
                         (when bs
                           (set! inter-nonempty?
                                 (fx> (emmu-bitset-intersect-nonempty! bs dfa-bs base-m) 0))
                           (set! tmps (cons bs tmps)))
                         bs)
                       #f))
           (m0       (cond
                      ((and dfa base-m) inter)
                      (dfa dfa-bs)
                      (else base-m)))
           (pop0     (cond
                      ((and dfa base-m inter) (if inter-nonempty? 1 0))
                      (m0 (emmu-bitset-has-any? m0))
                      (else 0)))
           (outcome0 (spec-verify-resolve-mask-outcome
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
                      ((and mj (fx= (emmu-bitset-allows? mj dj) 0)) j)
                      (dfa
                       (let ((ns (if (and tok (fx>= st 0))
                                   (emmu-dfa-step-token dfa tok st dj)
                                   -1)))
                         (if (fx< ns 0)
                           j
                           (let* ((dbs   (emmu-dfa-get-state-mask dfa tok V ns))
                                  (inter1-nonempty? #f)
                                  (inter1 (if (and dbs base-m)
                                            (let ((bs (emmu-bitset-create V)))
                                              (when bs
                                                (set! inter1-nonempty?
                                                      (fx> (emmu-bitset-intersect-nonempty! bs dbs base-m) 0))
                                                (set! tmps (cons bs tmps)))
                                              bs)
                                            #f))
                                  (mj1    (if base-m inter1 dbs))
                                  (pop1   (cond
                                           ((and dbs base-m inter1) (if inter1-nonempty? 1 0))
                                           (mj1 (emmu-bitset-has-any? mj1))
                                           (else 0)))
                                  (out1   (spec-verify-resolve-mask-outcome
                                            #t (not (not dbs))
                                            (not (not base-m)) (not (not inter1))
                                            pop1)))
                             (cond
                              ((and dbs base-m (not inter1))
                               (fx-counter-set! pass1-failed 1)
                               j)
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
         (top-n      (if want-lp? (sampling-params-top-logprobs sp) -1))
         (top-k      (if (and use-samp? sp) (sampling-params-top-k sp) 0))
         (seed       (if (and use-samp? sp) (sampling-params-seed sp) 0))
         (blen       (if (and use-samp? sp) (sampling-params-bias-len sp) 0))
         (bids       (if (and use-samp? sp (fx> blen 0)) (sampling-params-bias-ids sp) *spec-empty-bids*))
         (bvals      (if (and use-samp? sp (fx> blen 0)) (sampling-params-bias-vals sp) *spec-empty-bvals*))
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
                              (nt (engine-sample-row-ex-s32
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

(defstruct spec-verify-lanes-adapter () final: #t)

(defmethod {resolve-mask-outcome spec-verify-lanes-adapter}
  (lambda (_self has-dfa? has-dfa-bs? has-base-m? has-inter? popcount)
    (spec-verify-resolve-mask-outcome has-dfa? has-dfa-bs? has-base-m? has-inter? popcount)))

(defmethod {waves-count spec-verify-lanes-adapter}
  (lambda (_self)
    (parallel-spec-verify-waves-count)))

(defmethod {reset-metrics! spec-verify-lanes-adapter}
  (lambda (_self)
    (spec-verify-reset-metrics!)))

(defmethod {ensure-lanes! spec-verify-lanes-adapter}
  (lambda (_self n)
    (%ensure-spec-lanes! n)))

(defmethod {fill-newest-first-hist! spec-verify-lanes-adapter}
  (lambda (_self step-hist out-toks base step-i rev-hist)
    (%fill-newest-first-hist! step-hist out-toks base step-i rev-hist)))

(def (make-spec-verify-lanes-iface)
  (SpecVerifyLanesIface (make-spec-verify-lanes-adapter)))
