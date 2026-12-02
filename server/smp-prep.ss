;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True Gambit-SMP Concurrent Host Preparation Pipeline (ADR-0040 &
;;; `REQ-TRUE-SMP-CONCURRENT-COMPUTE`).
;;;
;;; Offloads multi-request CPU-bound host preparation across real Gambit-SMP
;;; OS threads (`:std/sync/nursery` under True-SMP, portable Gambit threads
;;; fallback under non-SMP):
;;;   1. Disjoint-slot static-chunk parallel map (`smp-parallel-map-vector`)
;;;      with zero mutex contention and 100% deterministic index ordering.
;;;   2. Multi-request speculative N-gram draft proposal + Scheme DAG lowering
;;;      (`smp-parallel-propose-drafts`, `smp-parallel-propose-and-plan`).
;;;   3. Multi-request 152k-vocab off-heap `kont_bitset_t` mask compilation
;;;      (`smp-parallel-compile-bitsets`).
;;;   4. Multi-request pure-Scheme reference oracle evaluation & checksum
;;;      (`smp-parallel-eval-oracles`).
;;;
;;; Zero `:clan/poo` dependency so this module compiles cleanly into BOTH
;;; Yuanxu test suites AND AOT True-SMP `gsc -O` binaries.

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/compiler/c4-graph-kv/core
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/server/smp-pool
        :tao3k/kontinuum/csrc/ffi)

(export smp-prep-runtime-kind
        smp-adaptive-worker-count
        smp-parallel-map-vector
        smp-parallel-propose-drafts
        smp-parallel-propose-drafts-c11
        smp-parallel-stage-spec-drafts!
        smp-parallel-stage-step-bitsets!
        smp-parallel-bitset-waves-count
        smp-parallel-sample-batch!
        smp-parallel-sample-logits-f32!
        smp-parallel-sample-waves-count
        smp-parallel-hash-prefix-batch!
        smp-parallel-prefix-hash-waves-count
        smp-parallel-tokenize-batch!
        smp-parallel-tokenize-u8-batch!
        smp-parallel-tokenize-waves-count
        smp-parallel-tokenize-and-hash-batch!
        smp-tokenize-waves-count
        smp-parallel-hash-tensor-spans!
        smp-parallel-span-hash-waves-count
        smp-parallel-compile-c4-dags!
        smp-c4-compile-waves-count
        smp-parallel-plas-schedule-shards!
        smp-parallel-plas-waves-count
        smp-parallel-propose-and-plan
        smp-parallel-compile-bitsets
        smp-parallel-eval-oracles
        smp-prep-result-checksum)

(def *smp-parallel-bitset-waves* (make-fx-counter 0))
(def *smp-parallel-sample-waves* (make-fx-counter 0))
(def *smp-parallel-prefix-hash-waves* (make-fx-counter 0))
(def *smp-parallel-tokenize-waves* (make-fx-counter 0))
(def *smp-parallel-span-hash-waves* (make-fx-counter 0))
(def *smp-parallel-c4-compile-waves* (make-fx-counter 0))
(def *smp-parallel-plas-waves* (make-fx-counter 0))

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

(def (smp-parallel-span-hash-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-span-hash-waves*))

(def (smp-c4-compile-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-c4-compile-waves*))

(def (smp-parallel-plas-waves-count) => :fixnum
  (fx-counter-ref *smp-parallel-plas-waves*))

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

;; Native C11 `c-kont-spec-propose-ngram-s32` concurrent proposal across `N`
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
            (n (c-kont-spec-propose-ngram-s32 hist-s32 hlen max-w min-ngram buf))
            (out (make-vector (if (fx> n 0) n 0) 0)))
       (let lp ((k 0))
         (when (fx< k n)
           (vector-set! out k (s32vector-ref buf k))
           (lp (fx+ k 1))))
       out))
   s32-histories-vec
   workers))

;; Live serving multi-request speculative draft staging (`server/spec-batch.ss`).
;; Each entry in `jobs` is `(vector hist-s32 hlen max-w lineage-key lineage-pool)`
;; or `#f` for requests that skip proposal (`out-lens[i] = 0`).
;; Writes each request's proposed tokens into its disjoint slice
;; `out-drafts[i*stride .. i*stride + nw - 1]` and records `nw` in `out-lens[i]`.
;; When `W > 1`, dispatches through the persistent zero-allocation 4-P-core
;; Gambit-SMP worker pool (`server/smp-pool.ss`) to eliminate per-wave nursery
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
                                 (c-kont-lineage-pool-propose-ngram-s32 lpool lkey hist hlen mw 2 local-buf)
                                 (c-kont-spec-propose-ngram-s32 hist hlen mw 2 local-buf)))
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
;; (`server/scheduler-core.ss`). Each entry in `jobs` is either `#f` (unconstrained
;; or contextual repair fallback) or `(vector dfa dfa-state base-bs step-bs)` where
;; `step-bs` is the request's disjoint pre-allocated `kont_bitset_t*`.
;; Writes the effective `kont_bitset_t*` (or `#f`) into `out-bs[idx]` and exact
;; allowed-token popcount (`-1` if unconstrained, `0` if fail-closed UNSAT) into
;; `out-pop[idx]`. Thread-safe via acquire-release `kont_dfa_get_state_mask` +
;; strictly disjoint `step-bs` buffers (`workers=1 == workers=4` bit-exact).
;; When `W > 1`, dispatches through the persistent zero-allocation Gambit-SMP
;; worker pool (`server/smp-pool.ss`) to avoid ephemeral nursery wakeup overhead.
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
                                 (c-kont-dfa-get-state-mask dfa tok vocab-size dfa-state)
                                 #f))
                       (eff-bs (cond
                                 ((and dfa-bs base-bs step-bs)
                                  (c-kont-bitset-intersect step-bs dfa-bs base-bs)
                                  step-bs)
                                 (dfa-bs dfa-bs)
                                 (else base-bs)))
                       (pop (if eff-bs (c-kont-bitset-popcount eff-bs) -1)))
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
                   (c-kont-engine-sample-row-ex-s32
                     eng (:- src-key :fixnum) mask hist-buf hlen
                     fp64-buf top-k seed step top-n
                     bias-ids bias-vals bias-len
                     meta-buf tids-buf tlps-buf)
                   (c-kont-sample-logits-ex-f32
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
;; zero-allocation Gambit-SMP worker pool (`server/smp-pool.ss`).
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
      (let ((pool (ensure-default-smp-pool! w)))
        (smp-pool-for-each-range!
         pool n
         (lambda (tid _sbuf lo hi)
           (let ((ls (vector-ref lanes tid)))
             (let lp ((idx lo))
               (when (fx< idx hi)
                 (%smp-sample-one! eng 0 ls idx (vector-ref jobs idx)
                                   out-toks out-chosen-lps out-top-cnts out-top-ids out-top-lps)
                 (lp (fx+ idx 1)))))))))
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
      (let ((pool (ensure-default-smp-pool! w)))
        (smp-pool-for-each-range!
         pool n
         (lambda (tid _sbuf lo hi)
           (let ((ls (vector-ref lanes tid)))
             (let lp ((idx lo))
               (when (fx< idx hi)
                 (%smp-sample-one! #f vocab-size ls idx (vector-ref jobs idx)
                                   out-toks out-chosen-lps out-top-cnts out-top-ids out-top-lps)
                 (lp (fx+ idx 1)))))))))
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
(def (smp-parallel-tokenize-and-hash-batch! tok
                                            (prompts : :vector)
                                            (salts : :u64vector)
                                            (tpb : :fixnum)
                                            (tok-stride : :fixnum)
                                            (blk-stride : :fixnum)
                                            (out-toks : :s32vector)
                                            (out-tok-lens : :s32vector)
                                            (out-hashes : :u64vector)
                                            (out-blk-cnts : :s32vector)
                                            (min-parallel : :fixnum)
                                            (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length prompts))
         (n-salts (u64vector-length salts))
         (w (smp-adaptive-worker-count n min-parallel max-workers))
         (run-one!
          (lambda (idx)
            (let ((text (vector-ref prompts idx)))
              (if (not (string? text))
                (begin
                  (s32vector-set! out-tok-lens idx 0)
                  (s32vector-set! out-blk-cnts idx 0))
                (let* ((tok-off (fx* idx tok-stride))
                       (nt-raw (c-kont-tok-encode-into-slice tok text out-toks tok-off tok-stride))
                       (nt (cond ((fx< nt-raw 0) 0)
                                 ((fx> nt-raw tok-stride) tok-stride)
                                 (else nt-raw))))
                  (s32vector-set! out-tok-lens idx nt)
                  (if (and (fx> tpb 0) (fx> blk-stride 0) (fx> nt 0))
                    (let* ((salt (if (fx< idx n-salts) (u64vector-ref salts idx) 0))
                           (max-hash-toks (fx* blk-stride tpb))
                           (eff-nt (if (fx> nt max-hash-toks) max-hash-toks nt))
                           (nb (c-kont-prefix-block-hashes-s32-slice
                                 out-toks tok-off eff-nt tpb salt out-hashes (fx* idx blk-stride))))
                      (s32vector-set! out-blk-cnts idx (if (fx< nb 0) 0 nb)))
                    (s32vector-set! out-blk-cnts idx 0))))))))
    (if (fx= w 1)
      (let lp ((idx 0))
        (when (fx< idx n)
          (run-one! idx)
          (lp (fx+ idx 1))))
      (let ((pool (ensure-default-smp-pool! w)))
        (smp-pool-for-each-range!
         pool n
         (lambda (_tid _sbuf lo hi)
           (let lp ((idx lo))
             (when (fx< idx hi)
               (run-one! idx)
               (lp (fx+ idx 1))))))))
    (when (fx> w 1)
      (fx-counter-add! *smp-parallel-tokenize-waves* 1))
    w))

;; Concurrent speculative draft proposal + pure-Scheme Compute DAG lowering
;; (`compile-scheme-dag` from `compiler/graph-ir/dag-lowerer.ss`).
;; Each item in `req-vec` is
;; `(vector history-vec attn-kind ffn-kind n-layers hidden-dim weight-dtype backend-name require-0ulp? hw-b-ridge regime epoch)`.
;; Returns vector of `(cons draft-vec lowered-dag)`.
(def (smp-parallel-propose-and-plan (req-vec : :vector)
                                    (max-w : :fixnum)
                                    (min-ngram : :fixnum)
                                    (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx req)
     (let* ((hist (vector-ref req 0))
            (attn-kind (vector-ref req 1))
            (ffn-kind (vector-ref req 2))
            (n-layers (vector-ref req 3))
            (_hidden-dim (vector-ref req 4))
            (_weight-dtype (vector-ref req 5))
            (backend-name (vector-ref req 6))
            (require-0ulp? (vector-ref req 7))
            (hw-b-ridge (vector-ref req 8))
            (regime-code (vector-ref req 9))
            (epoch (vector-ref req 10))
            (arch-kind (cond
                         ((fx= attn-kind 1) 'mla-moe)
                         ((fx= attn-kind 2) 'hybrid-ssm-moe)
                         ((fx= ffn-kind 1)  'gqa-moe)
                         (else              'gqa-dense)))
            (regime-sym (cond
                          ((fx= regime-code 0) 'decode)
                          ((fx= regime-code 2) 'prefill)
                          (else                'mixed)))
            (draft (oracle-spec-propose-ngram hist max-w min-ngram))
            (dag (compile-scheme-dag backend-name require-0ulp? hw-b-ridge
                                     epoch regime-sym arch-kind n-layers #f '())))
       (cons draft dag)))
   req-vec
   workers))

;; Concurrent 152k-vocab off-heap `kont_bitset_t` compilation + intersection
;; across `N` requests. Each entry in `masks-spec-vec` is `(cons allow-list ban-list)`.
;; Returns vector of exact allowed-token popcounts (after `allow ∩ ~ban`).
(def (smp-parallel-compile-bitsets (vocab-size : :fixnum)
                                   (masks-spec-vec : :vector)
                                   (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx spec)
     (let* ((allows (car spec))
            (bans (cdr spec))
            (bs-a (c-kont-bitset-create vocab-size))
            (bs-b (c-kont-bitset-create vocab-size))
            (bs-out (c-kont-bitset-create vocab-size)))
       (c-kont-bitset-clear-all bs-a)
       (for-each (lambda (tok)
                   (when (and (fx>= tok 0) (fx< tok vocab-size))
                     (c-kont-bitset-allow bs-a tok)))
                 allows)
       (c-kont-bitset-set-all bs-b)
       (for-each (lambda (tok)
                   (when (and (fx>= tok 0) (fx< tok vocab-size))
                     (c-kont-bitset-ban bs-b tok)))
                 bans)
       (c-kont-bitset-intersect bs-out bs-a bs-b)
       (let ((cnt (c-kont-bitset-popcount bs-out)))
         (c-kont-bitset-destroy bs-a)
         (c-kont-bitset-destroy bs-b)
         (c-kont-bitset-destroy bs-out)
         cnt)))
   masks-spec-vec
   workers))

;; Pure-Scheme concurrent numerical + MXFP4 reference oracle evaluation.
;; Each job in `jobs-vec` is `(vector x-vec w-vec gate-vec up-vec b17-vec pos)`.
;; Returns exact quantized integer signature per job (100% bit-exact across
;; worker counts `p1 == p4 == p8`).
(def (smp-parallel-eval-oracles (jobs-vec : :vector) (workers : :fixnum))
  => :vector
  (smp-parallel-map-vector
   (lambda (_idx job)
     (let* ((x (vector-ref job 0))
            (w (vector-ref job 1))
            (g (vector-ref job 2))
            (u (vector-ref job 3))
            (b17 (vector-ref job 4))
            (pos (vector-ref job 5))
            (rn (oracle-rmsnorm-f32 x w 1e-5))
            (rp (oracle-rope-neox-f32 rn (vector-length rn) pos 10000.0))
            (sw (oracle-swiglu-f32 g u))
            (sm (oracle-softmax-f32 rp))
            (mx (oracle-mxfp4-dequant-block b17))
            (sum-v (lambda (v)
                     (let ((n (vector-length v)))
                       (let lp ((i 0) (acc 0.0))
                         (if (fx= i n) acc
                           (lp (fx+ i 1) (+ acc (* (exact->inexact (fx+ i 1))
                                                   (vector-ref v i)))))))))
            (total (+ (sum-v rp) (sum-v sw) (sum-v sm) (sum-v mx))))
       (inexact->exact (round (* total 1000000.0)))))
   jobs-vec
   workers))

;; Adaptive persistent-pool Gambit-SMP batch prefix-block Merkle hashing (ADR-0046):
;; Each entry in `jobs` is `#(tok-s32vec n-toks scope-salt)` or `#f`.
;; Writes chained 64-bit FNV-1a block hashes directly into caller-supplied flat
;; `out-hashes-u64` (stride `blk-stride`) and per-request block counts into
;; `out-counts-s32`. Uses persistent `ensure-default-smp-pool!` when `R >= 2`
;; and total prompt tokens >= 2048; runs inline C11 leaf for tiny bursts.
(def (smp-parallel-hash-prefix-batch! (jobs : :vector)
                                      (tpb : :fixnum)
                                      (out-hashes-u64 : :u64vector)
                                      (out-counts-s32 : :s32vector)
                                      (blk-stride : :fixnum)
                                      (workers : :fixnum := 4)) => :fixnum
  (let* ((n (vector-length jobs))
         (total-toks
          (let lp ((i 0) (acc 0))
            (if (fx>= i n) acc
              (let ((j (vector-ref jobs i)))
                (lp (fx+ i 1) (if j (fx+ acc (vector-ref j 1)) acc)))))))
    (cond
     ((fx<= n 0) 0)
     ((and (fx>= n 2) (fx>= total-toks 2048) (fx> workers 1))
      (fx-counter-add! *smp-parallel-prefix-hash-waves* 1)
      (smp-pool-hash-prefix-blocks!
        (ensure-default-smp-pool! workers)
        jobs tpb out-hashes-u64 out-counts-s32 blk-stride))
     (else
      (let lp ((i 0))
        (when (fx< i n)
          (let ((job (vector-ref jobs i)))
            (if (not job)
              (s32vector-set! out-counts-s32 i 0)
              (let* ((toks (vector-ref job 0))
                     (ntoks (vector-ref job 1))
                     (salt (vector-ref job 2))
                     (max-toks (fx* blk-stride tpb))
                     (eff-toks (if (fx> ntoks max-toks) max-toks ntoks))
                     (nb (c-kont-prefix-block-hashes-s32
                           toks eff-toks tpb salt out-hashes-u64 (fx* i blk-stride))))
                (s32vector-set! out-counts-s32 i (if (fx< nb 0) 0 nb)))))
          (lp (fx+ i 1))))
      n))))

;; Adaptive persistent-pool Gambit-SMP lock-free batch BPE tokenization (ADR-0047):
;; Encodes `R` independent prompt strings in `texts-vec` directly into caller-owned
;; disjoint slices `[r * tok-stride, (r + 1) * tok-stride)` of `out-ids-s32`,
;; recording each request's token count into `out-lens-s32[r]`.
;; Uses persistent `ensure-default-smp-pool!` when `R >= 2` and total UTF-8 bytes
;; >= 1024; runs inline with zero wakeup overhead for tiny bursts.
(def (smp-parallel-tokenize-batch! tok
                                   (texts-vec : :vector)
                                   (out-ids-s32 : :s32vector)
                                   (out-lens-s32 : :s32vector)
                                   (tok-stride : :fixnum)
                                   (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length texts-vec)))
    (if (or (fx<= n 0) (fx<= tok-stride 0))
      0
      (let* ((total-bytes
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((s (vector-ref texts-vec i)))
                    (lp (fx+ i 1)
                        (if (string? s) (fx+ acc (string-length s)) acc))))))
             (encode-one!
              (lambda (idx)
                (let ((s (vector-ref texts-vec idx)))
                  (if (not (string? s))
                    (s32vector-set! out-lens-s32 idx 0)
                    (let ((cnt (c-kont-tok-encode-into-s32-off
                                 tok s out-ids-s32 (fx* idx tok-stride) tok-stride)))
                      (s32vector-set! out-lens-s32 idx (if (fx< cnt 0) 0 cnt))))))))
        (if (and (fx>= n 2) (fx>= total-bytes 1024) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-tokenize-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (encode-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (encode-one! idx)
              (lp (fx+ idx 1)))))
        n))))

;; Zero-copy `u8vector` persistent-pool Gambit-SMP batch BPE tokenization (ADR-0048):
;; Eliminates per-call Gambit `nonnull-char-string` UTF-8 marshaling copies on
;; SMP workers by slicing `(off . len)` views directly out of a shared UTF-8
;; `u8vector` into disjoint `[r * tok-stride, (r + 1) * tok-stride)` slices.
(def (smp-parallel-tokenize-u8-batch! tok
                                      (utf8-buf : :u8vector)
                                      (spans-vec : :vector)
                                      (out-ids-s32 : :s32vector)
                                      (out-lens-s32 : :s32vector)
                                      (tok-stride : :fixnum)
                                      (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length spans-vec)))
    (if (or (fx<= n 0) (fx<= tok-stride 0))
      0
      (let* ((total-bytes
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((sp (vector-ref spans-vec i)))
                    (lp (fx+ i 1) (if (pair? sp) (fx+ acc (cdr sp)) acc))))))
             (encode-one!
              (lambda (idx)
                (let ((sp (vector-ref spans-vec idx)))
                  (if (not (pair? sp))
                    (s32vector-set! out-lens-s32 idx 0)
                    (let ((cnt (c-kont-tok-encode-u8-into-s32-off
                                 tok utf8-buf (car sp) (cdr sp)
                                 out-ids-s32 (fx* idx tok-stride) tok-stride)))
                      (s32vector-set! out-lens-s32 idx (if (fx< cnt 0) 0 cnt))))))))
        (if (and (fx>= n 2) (fx>= total-bytes 1024) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-tokenize-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (encode-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (encode-one! idx)
              (lp (fx+ idx 1)))))
        n))))

;; Persistent-pool Gambit-SMP parallel bounds-checked FNV-64 tensor-span
;; integrity hashing (ADR-0048): hashes `N` `(off . len)` byte spans over a
;; shared `u8vector` weight slab into disjoint `out-hashes-u64[i]` slots.
(def (smp-parallel-hash-tensor-spans! (buf-u8 : :u8vector)
                                      (spans-vec : :vector)
                                      (out-hashes-u64 : :u64vector)
                                      (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length spans-vec)))
    (if (fx<= n 0)
      0
      (let* ((total-bytes
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((sp (vector-ref spans-vec i)))
                    (lp (fx+ i 1) (if (pair? sp) (+ acc (cdr sp)) acc))))))
             (hash-one!
              (lambda (idx)
                (let ((sp (vector-ref spans-vec idx)))
                  (if (not (pair? sp))
                    (u64vector-set! out-hashes-u64 idx 0)
                    (u64vector-set! out-hashes-u64 idx
                      (c-kont-format-fnv64-span-u8 buf-u8 (car sp) (cdr sp))))))))
        (if (and (fx>= n 2) (>= total-bytes 65536) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-span-hash-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (hash-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (hash-one! idx)
              (lp (fx+ idx 1)))))
        n))))

<<<<<<< HEAD
;; Persistent-pool True-SMP batch C4 Graph-KV linearization, lossless Epoch
;; Rebase, canonical FNV-64 content hashing, and wire projection.
;; Each entry in `dags-vec` is `#(root-id node-specs wire-format)` where each
;; node-spec is `#(id stratum birth-epoch suffix? parents deps payload supersedes)`.
;; Writes disjointly into `out-wire-vec[r]`, `out-hashes-u64[r]`, and
;; `out-node-cnts[r]` with zero cross-worker locking (`W=1 == W=4` bit-exact).
(def (%compile-one-c4-dag (spec : :vector))
  (let* ((root-id (vector-ref spec 0))
         (node-specs (vector-ref spec 1))
         (wire-fmt (vector-ref spec 2))
         (tbl (make-hash-table)))
    (for-each
      (lambda (ns)
        (let* ((id (vector-ref ns 0))
               (stratum (vector-ref ns 1))
               (birth (vector-ref ns 2))
               (suffix? (vector-ref ns 3))
               (parents (vector-ref ns 4))
               (deps (vector-ref ns 5))
               (payload (vector-ref ns 6))
               (sup (vector-ref ns 7))
               (chash (c4-fnv1a-64-string (c4-sexpr->canonical-string payload))))
          (hash-put! tbl id (vector id stratum birth suffix? parents deps payload chash sup))))
      node-specs)
    (let* ((get-id (lambda (nd) (vector-ref nd 0)))
           (get-str (lambda (nd) (vector-ref nd 1)))
           (get-bir (lambda (nd) (vector-ref nd 2)))
           (get-suf (lambda (nd) (vector-ref nd 3)))
           (get-par (lambda (nd) (vector-ref nd 4)))
           (get-dep (lambda (nd) (vector-ref nd 5)))
           (get-pay (lambda (nd) (vector-ref nd 6)))
           (get-hsh (lambda (nd) (vector-ref nd 7)))
           (get-sup (lambda (nd) (vector-ref nd 8)))
           (emit0 (reverse (c4-linearize-node-table tbl root-id get-id get-str get-bir get-hsh get-suf get-par))))
      (let-values (((tbl1 rebased?)
                    (c4-epoch-rebase-node-table
                      tbl emit0 get-par get-dep get-sup
                      (lambda (nd ps ds sup)
                        (vector (vector-ref nd 0) (vector-ref nd 1) (vector-ref nd 2)
                                (vector-ref nd 3) ps ds (vector-ref nd 6) (vector-ref nd 7) sup)))))
        (let* ((final-tbl (if rebased? tbl1 tbl))
               (emit (if rebased?
                       (reverse (c4-linearize-node-table final-tbl root-id get-id get-str get-bir get-hsh get-suf get-par))
                       emit0))
               (out (open-output-string)))
          (for-each
            (lambda (nid)
              (let ((nd (hash-get final-tbl nid)))
                (when nd
                  (display (c4-render-node-wire-fields
                             (get-id nd) (get-str nd) (get-hsh nd) (get-pay nd) wire-fmt)
                           out)
                  (write-char #\newline out))))
            emit)
          (let* ((wire (get-output-string out))
                 (digest (c4-fnv1a-64-string wire)))
            (values wire digest (length emit))))))))

(def (smp-parallel-compile-c4-dags! (dags-vec : :vector)
                                    (out-wire-vec : :vector)
                                    (out-hashes-u64 : :u64vector)
                                    (out-node-cnts : :s32vector)
                                    (min-parallel : :fixnum := 2)
                                    (workers : :fixnum := 4))
  => :fixnum
  (let ((n (vector-length dags-vec)))
    (if (fx<= n 0)
      0
      (let ((run-one!
             (lambda (idx)
               (let ((spec (vector-ref dags-vec idx)))
                 (if (not (vector? spec))
                   (begin
                     (vector-set! out-wire-vec idx "")
                     (u64vector-set! out-hashes-u64 idx 0)
                     (s32vector-set! out-node-cnts idx 0))
                   (let-values (((wire digest cnt) (%compile-one-c4-dag spec)))
                     (vector-set! out-wire-vec idx wire)
                     (u64vector-set! out-hashes-u64 idx digest)
                     (s32vector-set! out-node-cnts idx cnt)))))))
        (if (and (fx>= n min-parallel) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-c4-compile-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (run-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (run-one! idx)
              (lp (fx+ idx 1)))))
        n))))

;; Persistent-pool Gambit-SMP multi-shard Autellix PLAS/FIFO scheduling (ADR-0049):
;; Each shard entry in `shards-vec` is
;; `#(n-progs active-s32 prog-id-u32 attained-u32 remaining-u32 arrival-u64)`.
;; Schedules `S` independent tenant/model queues concurrently across persistent
;; OS worker threads with zero locks and zero per-step heap allocations, writing
;; each shard's picked `prog_id`s into disjoint `[s * pick-stride, (s + 1) * pick-stride)`.
(def (smp-parallel-plas-schedule-shards! (shards-vec : :vector)
                                         (token-budget : :fixnum)
                                         (use-plas : :fixnum)
                                         (out-picked-u32 : :u32vector)
                                         (out-counts-s32 : :s32vector)
                                         (pick-stride : :fixnum)
                                         (workers : :fixnum := 4)) => :fixnum
  (let ((n (vector-length shards-vec)))
    (if (or (fx<= n 0) (fx<= token-budget 0) (fx<= pick-stride 0))
      0
      (let* ((total-work
              (let lp ((i 0) (acc 0))
                (if (fx>= i n) acc
                  (let ((sh (vector-ref shards-vec i)))
                    (lp (fx+ i 1) (if sh (fx+ acc (vector-ref sh 0)) acc))))))
             (step-one!
              (lambda (idx)
                (let ((sh (vector-ref shards-vec idx)))
                  (if (not sh)
                    (s32vector-set! out-counts-s32 idx 0)
                    (let ((cnt (c-kont-plas-step-arrays
                                 (vector-ref sh 0)
                                 (vector-ref sh 1)
                                 (vector-ref sh 2)
                                 (vector-ref sh 3)
                                 (vector-ref sh 4)
                                 (vector-ref sh 5)
                                 token-budget
                                 use-plas
                                 out-picked-u32
                                 (fx* idx pick-stride)
                                 pick-stride)))
                      (s32vector-set! out-counts-s32 idx (if (fx< cnt 0) 0 cnt))))))))
        (if (and (fx>= n 2) (fx>= total-work 512) (fx> workers 1))
          (begin
            (fx-counter-add! *smp-parallel-plas-waves* 1)
            (smp-pool-for-each-range!
              (ensure-default-smp-pool! workers)
              n
              (lambda (_tid _sbuf lo hi)
                (let lp ((idx lo))
                  (when (fx< idx hi)
                    (step-one! idx)
                    (lp (fx+ idx 1)))))))
          (let lp ((idx 0))
            (when (fx< idx n)
              (step-one! idx)
              (lp (fx+ idx 1)))))
        n))))

;; Deterministic FNV-like mixing checksum over an integer result vector to
;; verify bit-exact parity across `p1`, `p4`, and `p8` runs.
(def (smp-prep-result-checksum (vals : :vector)) => :fixnum
  (let ((n (vector-length vals)))
    (let lp ((i 0) (h 216613626))
      (if (fx= i n)
        h
        (let* ((v (vector-ref vals i))
               (iv (cond
                    ((fixnum? v) v)
                    ((integer? v) (modulo v 1000000007))
                    ((vector? v) (vector-length v))
                    ((pair? v) (vector-length (car v)))
                    (else 0)))
               (h2 (fxand (fx* (fxxor h (fxand iv #x3fffffff)) 16777619) #x3fffffff)))
          (lp (fx+ i 1) h2))))))
