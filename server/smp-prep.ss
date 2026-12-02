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

(import :tao3k/kontinuum/runtime/concurrency/nursery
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
        smp-parallel-propose-and-plan
        smp-parallel-compile-bitsets
        smp-parallel-eval-oracles
        smp-prep-result-checksum)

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
