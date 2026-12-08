;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True Gambit-SMP Core Parallel Map, Draft/Bitset Staging & Host Batch Sampling
;;; (`server/compute-plane/batch-prep-core.ss`, split from `server/compute-plane/batch-prep.ss`).

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/compute-plane/worker-pool
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime)

(export *smp-parallel-bitset-waves*
        *smp-parallel-sample-waves*
        *smp-parallel-prefix-hash-waves*
        *smp-parallel-tokenize-waves*
        smp-parallel-bitset-waves-count
        smp-parallel-sample-waves-count
        smp-parallel-prefix-hash-waves-count
        smp-parallel-tokenize-waves-count
        smp-tokenize-waves-count
        smp-prep-runtime-kind
        smp-adaptive-worker-count
        smp-parallel-map-vector
        smp-parallel-propose-drafts
        smp-parallel-propose-drafts-c11
        smp-parallel-stage-spec-drafts!
        smp-parallel-stage-step-bitsets!
        smp-parallel-sample-batch!
        smp-parallel-sample-logits-f32!)

(def *smp-parallel-bitset-waves* (make-fx-counter 0))
(def *smp-parallel-sample-waves* (make-fx-counter 0))
(def *smp-parallel-prefix-hash-waves* (make-fx-counter 0))
(def *smp-parallel-tokenize-waves* (make-fx-counter 0))

(def (smp-parallel-bitset-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-bitset-waves*))

(def (smp-parallel-sample-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-sample-waves*))

(def (smp-parallel-prefix-hash-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-prefix-hash-waves*))

(def (smp-parallel-tokenize-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-tokenize-waves*))

(def (smp-tokenize-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-tokenize-waves*))

;; Pre-allocated per-lane zero-allocation sampler scratch slots
;; (`tid -> #(hist-s32-512 fp64-6 meta-f64-2 top-ids-20 top-lps-20)`).
(def *smp-sampler-lane-mu* (make-mutex 'kont-smp-sampler-lanes))
(def *smp-sampler-lanes* '#())

(def (%ensure-sampler-lanes! (n-lanes : :fixnum)) => :vector
  (let ((cur *smp-sampler-lanes*))
    (if (fx>= (vector-length cur) n-lanes)
      cur
      (begin
        (mutex-lock! *smp-sampler-lane-mu*)
        (let ((v *smp-sampler-lanes*))
          (when (fx< (vector-length v) n-lanes)
            (let ((nv (make-vector n-lanes #f)))
              (let lp ((i 0))
                (when (fx< i (vector-length v))
                  (vector-set! nv i (vector-ref v i))
                  (lp (fx+ i 1))))
              (let lp ((i (vector-length v)))
                (when (fx< i n-lanes)
                  (vector-set! nv i
                    (vector (make-s32vector 512 0)
                            (make-f64vector 6 0.0)
                            (make-f64vector 2 0.0)
                            (make-s32vector 20 0)
                            (make-f64vector 20 0.0)))
                  (lp (fx+ i 1))))
              (set! *smp-sampler-lanes* nv)))
          (let ((res *smp-sampler-lanes*))
            (mutex-unlock! *smp-sampler-lane-mu*)
            res))))))

(def (smp-prep-runtime-kind) => :symbol
  (thread-runtime-kind))

;; Adaptive SMP worker selector: avoids nursery/thread wakeup overhead for
;; small batches (`n-items < min-parallel-items`) while capping concurrency at
;; `max-workers` (typically 4 P-cores on Apple Silicon) for L2 locality.
(def (smp-adaptive-worker-count (n-items : :fixnum)
                                (min-parallel-items : :fixnum)
                                (max-workers : :fixnum))
  => :fixnum
  (cond
   ((fx<= n-items 1) 1)
   ((fx<= max-workers 1) 1)
   ((fx< n-items min-parallel-items) 1)
   ((fx> max-workers n-items) n-items)
   (else max-workers)))

;; Deterministic, contention-free parallel map over a vector using static
;; disjoint index slices `[lo, hi)`. Guarantees exact index-order equivalence
;; between `workers = 1` and arbitrary `workers = W >= 1` (`p1 == p4 == p8`).
(def (smp-parallel-map-vector (fn : :procedure)
                              (items : :vector)
                              (workers : :fixnum))
  => :vector
  (let* ((n (vector-length items))
         (out (make-vector n #f))
         (w (cond
             ((fx<= n 1) 1)
             ((fx<= workers 1) 1)
             ((fx> workers n) n)
             (else workers))))
    (if (fx= w 1)
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! out i (fn i (vector-ref items i)))
          (lp (fx+ i 1))))
      (let ((chunk (fxquotient (fx+ n (fx- w 1)) w)))
        (with-thread-nursery
          (lambda (nursery)
            (let w-lp ((tid 0))
              (when (fx< tid w)
                (let* ((lo (fx* tid chunk))
                       (hi-raw (fx+ lo chunk))
                       (hi (if (fx< hi-raw n) hi-raw n)))
                  (when (fx< lo hi)
                    (spawn-in-nursery
                     nursery
                     (lambda ()
                       (let lp ((i lo))
                         (when (fx< i hi)
                           (vector-set! out i (fn i (vector-ref items i)))
                           (lp (fx+ i 1))))))))
                (w-lp (fx+ tid 1))))))))
    out))

;; Pure-Scheme concurrent speculative N-gram proposal across `N` request
;; histories (`histories-vec` of token-ID vectors).
(def (smp-parallel-propose-drafts (histories-vec : :vector)
                                  (max-w : :fixnum)
                                  (min-ngram : :fixnum)
                                  (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx hist)
     (oracle-spec-propose-ngram hist max-w min-ngram))
   histories-vec
   workers))

;; Pure zero-FFI `Std.Algorithms` `spec-propose-ngram!` concurrent proposal across `N`
;; request histories (each item in `s32-histories-vec` is an `s32vector`).
(def (smp-parallel-propose-drafts-c11 (s32-histories-vec : :vector)
                                      (max-w : :fixnum)
                                      (min-ngram : :fixnum)
                                      (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx hist-s32)
     (let* ((hlen (s32vector-length hist-s32))
            (buf (make-s32vector (if (fx> max-w 0) max-w 1) 0))
            (n (spec-propose-ngram! hist-s32 hlen max-w min-ngram buf))
            (out (make-vector (if (fx> n 0) n 0) 0)))
       (let lp ((k 0))
         (when (fx< k n)
           (vector-set! out k (s32vector-ref buf k))
           (lp (fx+ k 1))))
       out))
   s32-histories-vec
   workers))

;; Live serving multi-request speculative draft staging (`server/speculative-plane/spec-batch.ss`).
;; Each entry in `jobs` is `(vector hist-s32 hlen max-w lineage-key lineage-pool)`
;; or `#f` for requests that skip proposal (`out-lens[i] = 0`).
;; Writes each request's proposed tokens into its disjoint slice
;; `out-drafts[i*stride .. i*stride + nw - 1]` and records `nw` in `out-lens[i]`.
;; When `W > 1`, dispatches through the persistent zero-allocation 4-P-core
;; Gambit-SMP worker pool (`server/compute-plane/worker-pool.ss`) to eliminate per-wave nursery
;; creation and per-request scratch allocation.
;; Returns the adaptive worker count `W` actually used (`1` when below threshold).
(def (smp-parallel-stage-spec-drafts! (jobs : :vector)
                                      (out-drafts : :s32vector)
                                      (out-lens : :s32vector)
                                      (stride : :fixnum)
                                      (min-parallel : :fixnum)
                                      (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length jobs))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (cap (if (fx> stride 0) stride 16)))
    (if (fx= w 1)
      (let ((local-buf (make-s32vector cap 0)))
        (let lp ((idx 0))
          (when (fx< idx n)
            (let ((job (vector-ref jobs idx)))
              (if (not job)
                (s32vector-set! out-lens idx 0)
                (let* ((hist (vector-ref job 0))
                       (hlen (vector-ref job 1))
                       (max-w (vector-ref job 2))
                       (lkey (vector-ref job 3))
                       (lpool (vector-ref job 4))
                       (mw (if (fx< max-w cap) max-w cap)))
                  (if (fx<= mw 0)
                    (s32vector-set! out-lens idx 0)
                    (let* ((nw (if (and lpool (> lkey 0))
                                 (lineage-pool-propose-ngram! lpool lkey hist hlen mw 2 local-buf)
                                 (spec-propose-ngram! hist hlen mw 2 local-buf)))
                           (clamped (cond ((fx< nw 0) 0) ((fx> nw cap) cap) (else nw)))
                           (base (fx* idx cap)))
                      (let cp ((k 0))
                        (when (fx< k clamped)
                          (s32vector-set! out-drafts (fx+ base k) (s32vector-ref local-buf k))
                          (cp (fx+ k 1))))
                      (s32vector-set! out-lens idx clamped))))))
            (lp (fx+ idx 1)))))
      (let ((pool (ensure-default-smp-pool! w)))
        (smp-pool-stage-spec-drafts! pool jobs out-drafts out-lens cap)))
    w))

;; Live serving multi-request 152k-vocab DFA + ban-bitset step-mask staging
;; (`server/scheduler-plane/scheduler-core.ss`). Each entry in `jobs` is either `#f` (unconstrained
;; or contextual repair fallback) or `(vector dfa dfa-state base-bs step-bs)` where
;; `step-bs` is the request's disjoint pre-allocated `kont_bitset_t*`.
;; Writes the effective `kont_bitset_t*` (or `#f`) into `out-bs[idx]` and exact
;; allowed-token popcount (`-1` if unconstrained, `0` if fail-closed UNSAT) into
;; `out-pop[idx]`. Thread-safe via acquire-release `kont_dfa_get_state_mask` +
;; strictly disjoint `step-bs` buffers (`workers=1 == workers=4` bit-exact).
;; When `W > 1`, dispatches through the persistent zero-allocation Gambit-SMP
;; worker pool (`server/compute-plane/worker-pool.ss`) to avoid ephemeral nursery wakeup overhead.
(def (smp-parallel-stage-step-bitsets! (jobs : :vector)
                                       (out-bs : :vector)
                                       (out-pop : :s32vector)
                                       (vocab-size : :fixnum)
                                       tok
                                       (min-parallel : :fixnum)
                                       (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length jobs))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (stage-one!
          (lambda (idx)
            (let ((job (vector-ref jobs idx)))
              (if (not job)
                (begin
                  (vector-set! out-bs idx #f)
                  (s32vector-set! out-pop idx -1))
                (let* ((dfa (vector-ref job 0))
                       (dfa-state (:- (vector-ref job 1) :fixnum))
                       (base-bs (vector-ref job 2))
                       (step-bs (vector-ref job 3))
                       (dfa-bs (if (and dfa (fx>= dfa-state 0))
                                 (emmu-dfa-get-state-mask dfa tok vocab-size dfa-state)
                                 #f))
                       (eff-bs (cond
                                 ((and dfa-bs base-bs step-bs)
                                  (emmu-bitset-intersect! step-bs dfa-bs base-bs)
                                  step-bs)
                                 (dfa-bs dfa-bs)
                                 (else base-bs)))
                       (pop (if eff-bs (emmu-bitset-popcount eff-bs) -1)))
                  (vector-set! out-bs idx eff-bs)
                  (s32vector-set! out-pop idx pop)))))))
    (if (fx= w 1)
      (let lp ((idx 0))
        (when (fx< idx n)
          (stage-one! idx)
          (lp (fx+ idx 1))))
      (let ((pool (ensure-default-smp-pool! w)))
        (smp-pool-for-each-range!
         pool n
         (lambda (_tid _sbuf lo hi)
           (let lp ((idx lo))
             (when (fx< idx hi)
               (stage-one! idx)
               (lp (fx+ idx 1))))))))
    (when (fx> w 1)
      (fx-counter-add! *smp-parallel-bitset-waves* 1))
    w))

;; Helper: fill per-lane scratch buffers and invoke either engine-row or direct f32vector
;; C11 deterministic sampler, copying results into disjoint per-request output arrays.
(def (%smp-sample-one! eng
                       (vocab-size : :fixnum)
                       (lane-scratch : :vector)
                       (idx : :fixnum)
                       job
                       (out-toks : :s32vector)
                       (out-chosen-lps : :f64vector)
                       (out-top-cnts : :s32vector)
                       (out-top-ids : :s32vector)
                       (out-top-lps : :f64vector))
  (if (not job)
    (begin
      (s32vector-set! out-toks idx -1)
      (f64vector-set! out-chosen-lps idx 0.0)
      (s32vector-set! out-top-cnts idx 0))
    (let* ((hist-buf (vector-ref lane-scratch 0))
           (fp64-buf (vector-ref lane-scratch 1))
           (meta-buf (vector-ref lane-scratch 2))
           (tids-buf (vector-ref lane-scratch 3))
           (tlps-buf (vector-ref lane-scratch 4))
           (src-key   (vector-ref job 0))
           (mask      (vector-ref job 1))
           (rev-hist  (vector-ref job 2))
           (need-h?   (vector-ref job 3))
           (temp      (vector-ref job 4))
           (top-p     (vector-ref job 5))
           (min-p     (vector-ref job 6))
           (top-k     (:- (vector-ref job 7) :fixnum))
           (rep-p     (vector-ref job 8))
           (pres-p    (vector-ref job 9))
           (freq-p    (vector-ref job 10))
           (seed      (vector-ref job 11))
           (step      (:- (vector-ref job 12) :fixnum))
           (top-n     (:- (vector-ref job 13) :fixnum))
           (bias-ids  (vector-ref job 14))
           (bias-vals (vector-ref job 15))
           (bias-len  (:- (vector-ref job 16) :fixnum))
           (hlen (if need-h?
                   (let lp ((xs rev-hist) (i 0))
                     (if (or (null? xs) (fx>= i 512))
                       i
                       (begin
                         (s32vector-set! hist-buf i (:- (car xs) :fixnum))
                         (lp (cdr xs) (fx+ i 1)))))
                   0)))
      (f64vector-set! fp64-buf 0 temp)
      (f64vector-set! fp64-buf 1 top-p)
      (f64vector-set! fp64-buf 2 min-p)
      (f64vector-set! fp64-buf 3 rep-p)
      (f64vector-set! fp64-buf 4 pres-p)
      (f64vector-set! fp64-buf 5 freq-p)
      (let* ((nt (if eng
                   (engine-sample-row-ex-s32
                     eng (:- src-key :fixnum) mask hist-buf hlen
                     fp64-buf top-k seed step top-n
                     bias-ids bias-vals bias-len
                     meta-buf tids-buf tlps-buf)
                   (sample-logits-ex-f32
                     src-key vocab-size mask hist-buf hlen
                     fp64-buf top-k seed step top-n
                     bias-ids bias-vals bias-len
                     meta-buf tids-buf tlps-buf)))
             (clp (f64vector-ref meta-buf 0))
             (tcnt (if (and (fx>= nt 0) (fx> top-n 0))
                     (fxmin 20 (inexact->exact (floor (f64vector-ref meta-buf 1))))
                     0))
             (base (fx* idx 20)))
        (s32vector-set! out-toks idx nt)
        (f64vector-set! out-chosen-lps idx clp)
        (s32vector-set! out-top-cnts idx tcnt)
        (let cp ((k 0))
          (when (fx< k tcnt)
            (s32vector-set! out-top-ids (fx+ base k) (s32vector-ref tids-buf k))
            (f64vector-set! out-top-lps (fx+ base k) (f64vector-ref tlps-buf k))
            (cp (fx+ k 1))))))))

;; Live serving multi-request 152k-248k vocab batch sampling via persistent
;; zero-allocation Gambit-SMP worker pool (`server/compute-plane/worker-pool.ss`).
;; Guarantees 100% bit-exact parity (`workers=1 == workers=4 == workers=8`)
;; because every row reads a disjoint engine logits slice and uses only its
;; own `(seed, step)` SplitMix64 stream plus its lane-private scratch slot.
(def (smp-parallel-sample-batch! eng
                                 (jobs : :vector)
                                 (out-toks : :s32vector)
                                 (out-chosen-lps : :f64vector)
                                 (out-top-cnts : :s32vector)
                                 (out-top-ids : :s32vector)
                                 (out-top-lps : :f64vector)
                                 (min-parallel : :fixnum)
                                 (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length jobs))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (lanes (%ensure-sampler-lanes! w)))
    (if (fx= w 1)
      (let ((ls (vector-ref lanes 0)))
        (let lp ((idx 0))
          (when (fx< idx n)
            (%smp-sample-one! eng 0 ls idx (vector-ref jobs idx)
                              out-toks out-chosen-lps out-top-cnts out-top-ids out-top-lps)
            (lp (fx+ idx 1)))))
      (let* ((pool (ensure-default-smp-pool! w))
             (lanes (%ensure-sampler-lanes! (fxmax w (smp-worker-pool-workers pool)))))
        (smp-pool-for-each-range!
         pool n
         (lambda (tid _sbuf lo hi)
           (let ((ls (vector-ref lanes tid)))
             (let lp ((idx lo))
               (when (fx< idx hi)
                 (%smp-sample-one! eng 0 ls idx (vector-ref jobs idx)
                                   out-toks out-chosen-lps out-top-cnts out-top-ids out-top-lps)
                 (lp (fx+ idx 1))))))
         active-w: w)))
    (when (fx> w 1)
      (fx-counter-add! *smp-parallel-sample-waves* 1))
    w))

;; Direct `f32vector` batch sampler over the same persistent zero-alloc SMP pool
;; (enables standalone AOT 152k/248k silicon benchmarks & PBT parity tests).
(def (smp-parallel-sample-logits-f32! (vocab-size : :fixnum)
                                      (jobs : :vector)
                                      (out-toks : :s32vector)
                                      (out-chosen-lps : :f64vector)
                                      (out-top-cnts : :s32vector)
                                      (out-top-ids : :s32vector)
                                      (out-top-lps : :f64vector)
                                      (min-parallel : :fixnum)
                                      (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length jobs))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (lanes (%ensure-sampler-lanes! w)))
    (if (fx= w 1)
      (let ((ls (vector-ref lanes 0)))
        (let lp ((idx 0))
          (when (fx< idx n)
            (%smp-sample-one! #f vocab-size ls idx (vector-ref jobs idx)
                              out-toks out-chosen-lps out-top-cnts out-top-ids out-top-lps)
            (lp (fx+ idx 1)))))
      (let* ((pool (ensure-default-smp-pool! w))
             (lanes (%ensure-sampler-lanes! (fxmax w (smp-worker-pool-workers pool)))))
        (smp-pool-for-each-range!
         pool n
         (lambda (tid _sbuf lo hi)
           (let ((ls (vector-ref lanes tid)))
             (let lp ((idx lo))
               (when (fx< idx hi)
                 (%smp-sample-one! #f vocab-size ls idx (vector-ref jobs idx)
                                   out-toks out-chosen-lps out-top-cnts out-top-ids out-top-lps)
                 (lp (fx+ idx 1))))))
         active-w: w)))
    (when (fx> w 1)
      (fx-counter-add! *smp-parallel-sample-waves* 1))
    w))

;; Persistent zero-allocation multi-request lock-free BPE tokenization +
;; chained FNV-64 prefix-block Merkle hashing across real Gambit-SMP OS threads.
;; Each request `idx` writes strictly to its disjoint flat slices:
;;   - `out-toks[idx*tok-stride .. idx*tok-stride + nt - 1]`
;;   - `out-tok-lens[idx] = nt`
;;   - `out-hashes[idx*blk-stride .. idx*blk-stride + nb - 1]`
;;   - `out-blk-cnts[idx] = nb`
;; Guarantees 100% bit-exact parity (`workers=1 == workers=4 == workers=8`)
;; with zero per-request scratch allocation and zero shared-state mutation.
