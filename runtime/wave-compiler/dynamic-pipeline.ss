;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Actor Dynamic Concurrency & Strategy Composition Framework
;;; (`runtime/wave-compiler/dynamic-pipeline.ss`, ADR-0089).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`).
;;;
;;; Maximizes Gerbil-Actor Scheme's native superpowers without growing C policy:
;;;   1. Per-worker zero-allocation thread-isolated scratch slabs (`cascade-worker-slab`
;;;      & `worker-slab-pool`) — eliminates single-threaded global scratch bottlenecks
;;;      and GC churn across concurrent Gambit-Multicore OS threads (`gc = 0`).
;;;   2. Higher-order dynamic strategy stage composition (`dynamic-stage`,
;;;      `compose-dynamic-stages`, `run-dynamic-stage-chain`) — dynamically
;;;      composes, filters, reorders, and specializes decode/speculation pipelines
;;;      purely in Scheme at runtime.
;;;   3. Actor-Fanout Chase-Lev work-stealing wave execution (`dynamic-wave-execute-fanout!`,
;;;      `dynamic-wave-execute-async!`, `dynamic-wave-await!`) reusing
;;;      `runtime/concurrency/micro-stream.ss`'s native `ws-steal-pool` — zero
;;;      reinventing the wheel, automatic load-balancing over skewed waves, and
;;;      strict `1-worker == W-worker` bit-exact deterministic parity.
;;; Strictly ZERO `Any`/`:t` types, ZERO `(thread-sleep!)`, ZERO `getenv()`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .cc object? force-object)
        (only-in :clan/poo/type Record Exactly element?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-apply-tdp-qos-self!)
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/concurrency/ws-steal-pool)

(export +dynamic-slab-vhist-cap+
        +dynamic-slab-draft-cap+
        cascade-worker-slab
        cascade-worker-slab?
        cascade-worker-slab-worker-id
        cascade-worker-slab-tail4
        cascade-worker-slab-memo-u32
        cascade-worker-slab-forced-u32
        cascade-worker-slab-out-u32
        cascade-worker-slab-meta4
        cascade-worker-slab-trace-u32
        cascade-worker-slab-vhist-s32
        cascade-worker-slab-ngram-s32
        cascade-worker-slab-work-s32
        create-cascade-worker-slab
        worker-slab-pool
        worker-slab-pool?
        create-worker-slab-pool
        worker-slab-pool-capacity
        worker-slab-pool-ref
        dynamic-stage
        dynamic-stage?
        dynamic-stage-name
        dynamic-stage-priority
        dynamic-stage-enabled?
        dynamic-stage-fn
        make-dynamic-pipeline-stage
        compose-dynamic-stages
        run-dynamic-stage-chain
        dynamic-select-host-workers
        dynamic-wave-execute-fanout!
        dynamic-wave-execute-tdp-paced-fanout!
        dynamic-wave-execute-async!
        dynamic-wave-await!
        dynamic-framework-waves-executed
        dynamic-framework-items-processed
        dynamic-framework-reset-metrics!
        dynamic-pipeline-plan-admissible?
        DynamicPipelineContract
        DynamicPipelineContract.
        dynamic-pipeline-sealed?)

(def +dynamic-slab-vhist-cap+ 512)
(def +dynamic-slab-draft-cap+ 64)

(def *df-waves-executed*  (make-atomic-fxbox 0))
(def *df-items-processed* (make-atomic-fxbox 0))

(def (dynamic-framework-waves-executed) => :fixnum
  (atomic-fxbox-ref *df-waves-executed* (memory-order acquire)))

(def (dynamic-framework-items-processed) => :fixnum
  (atomic-fxbox-ref *df-items-processed* (memory-order acquire)))

(def (dynamic-framework-reset-metrics!) => :void
  (atomic-fxbox-set! *df-waves-executed* 0 (memory-order release))
  (atomic-fxbox-set! *df-items-processed* 0 (memory-order release))
  (void))

;; ============================================================================
;; 1. Per-Worker Zero-Allocation Thread-Isolated Scratch Slab Pool
;; ============================================================================

(defstruct cascade-worker-slab
  ((worker-id  : :fixnum)
   (tail4      : :u32vector)
   (memo-u32   : :u32vector)
   (forced-u32 : :u32vector)
   (out-u32    : :u32vector)
   (meta4      : :u64vector)
   (trace-u32  : :u32vector)
   (vhist-s32  : :s32vector)
   (ngram-s32  : :s32vector)
   (work-s32   : :s32vector))
  final: #t)

(def (%alloc-cascade-worker-slab (wid : :fixnum)) => cascade-worker-slab
  (make-cascade-worker-slab
    wid
    (make-u32vector 4 0)
    (make-u32vector +dynamic-slab-draft-cap+ 0)
    (make-u32vector +dynamic-slab-draft-cap+ 0)
    (make-u32vector +dynamic-slab-draft-cap+ 0)
    (make-u64vector 4 0)
    (make-u32vector 24 0)
    (make-s32vector +dynamic-slab-vhist-cap+ 0)
    (make-s32vector +dynamic-slab-draft-cap+ 0)
    (make-s32vector +dynamic-slab-draft-cap+ 0)))

(def (create-cascade-worker-slab (wid : :fixnum := -1)) => cascade-worker-slab
  (%alloc-cascade-worker-slab wid))

(defstruct worker-slab-pool
  ((cap   : :fixnum)
   (slabs : :vector))
  final: #t)

(def (create-worker-slab-pool (max-workers : :fixnum := 0)) => worker-slab-pool
  (let* ((hw-w (if (fx> max-workers 0)
                 max-workers
                 (fxmax 1 (substrate-caps-pool-threads (active-substrate-caps)))))
         ;; Reserve slot `hw-w` for direct inline/fallback callers when needed.
         (cap  (fx+ hw-w 1))
         (vec  (make-vector cap #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (vector-set! vec i (%alloc-cascade-worker-slab i))
        (lp (fx+ i 1))))
    (make-worker-slab-pool cap vec)))

(def (worker-slab-pool-capacity (p : worker-slab-pool)) => :fixnum
  (worker-slab-pool-cap p))

(def (worker-slab-pool-ref (p : worker-slab-pool) (wid : :fixnum)) => cascade-worker-slab
  (let ((cap (worker-slab-pool-cap p)))
    (when (or (fx< wid 0) (fx>= wid cap))
      (error "worker-slab-pool-ref: worker-id out of bounds" wid cap))
    (:- (vector-ref (worker-slab-pool-slabs p) wid) cascade-worker-slab)))

;; ============================================================================
;; 2. Higher-Order Dynamic Strategy Stage Composition (Pure Scheme Policy Plane)
;; ============================================================================

(defstruct dynamic-stage
  ((name     : :symbol)
   (priority : :fixnum)
   (enabled? : :boolean)
   (fn       : :procedure))
  final: #t)

(def (make-dynamic-pipeline-stage (name : :symbol) (priority : :fixnum)
                                  (fn : :procedure) (enabled? : :boolean := #t)) => dynamic-stage
  (make-dynamic-stage name priority enabled? fn))

;; Single-pass exact-sized vector allocation + in-place stable insertion sort
;; by ascending priority, filtering disabled stages once at regime boundary
;; -> zero intermediate cons/append/reverse churn on hot path.
(def (compose-dynamic-stages (stages : :list)) => :vector
  (let ((enabled-count
          (let cnt ((xs stages :- :list) (n 0 :- :fixnum)) => :fixnum
            (if (null? xs)
              n
              (let ((st (:- (car xs) dynamic-stage)))
                (cnt (cdr xs) (if (dynamic-stage-enabled? st) (fx+ n 1) n)))))))
    (let ((vec (make-vector enabled-count #f)))
      (let fill ((xs stages :- :list) (filled 0 :- :fixnum))
        (if (null? xs)
          vec
          (let ((st (:- (car xs) dynamic-stage)))
            (if (not (dynamic-stage-enabled? st))
              (fill (cdr xs) filled)
              (let ((prio (dynamic-stage-priority st)))
                (let shift ((j filled :- :fixnum))
                  (if (and (fx> j 0)
                           (fx< prio (dynamic-stage-priority
                                       (:- (vector-ref vec (fx- j 1)) dynamic-stage))))
                    (begin
                      (vector-set! vec j (vector-ref vec (fx- j 1)))
                      (shift (fx- j 1)))
                    (vector-set! vec j st)))
                (fill (cdr xs) (fx+ filled 1))))))))))

;; Execute compiled stage vector sequentially for one item until first stage
;; returns a positive token/draft count `> 0`, else `0`.
(def (run-dynamic-stage-chain (stage-vec : :vector) (slab : cascade-worker-slab)
                              (ctx : :vector)) => :fixnum
  (let ((n (vector-length stage-vec)))
    (let lp ((i 0 :- :fixnum)) => :fixnum
      (if (fx>= i n)
        0
        (let* ((st (:- (vector-ref stage-vec i) dynamic-stage))
               (fn (dynamic-stage-fn st))
               (res (:- (fn slab ctx) :fixnum)))
          (if (fx> res 0)
            res
            (lp (fx+ i 1))))))))

;; ============================================================================
;; 3. Adaptive Hardware-Aware Chase-Lev Actor-Fanout Wave Executor
;; ============================================================================

(def (dynamic-select-host-workers (n-reqs : :fixnum) (desired : :fixnum := 0)
                                 (max-workers : :fixnum := 0)) => :fixnum
  (if (fx<= n-reqs 0)
    0
    (let* ((hw-cap (fxmax 1 (substrate-caps-pool-threads (active-substrate-caps))))
           (cap    (if (fx> max-workers 0) (fxmin max-workers hw-cap) hw-cap))
           (want   (if (fx> desired 0) desired cap)))
      (fxmin (fxmin (fxmax 1 want) n-reqs) cap))))

(def (%tdp-qos-tier->code (tier : :symbol)) => :fixnum
  (cond
   ((eq? tier 'efficiency-background) 0)
   ((eq? tier 'utility-paced)         1)
   ((eq? tier 'interactive-performance) 2)
   (else -1)))

(def (dynamic-pipeline-plan-admissible? n-reqs pool-cap workers chunk-size tdp-qos-tier) => :boolean
  (if (and (fixnum? n-reqs) (fx>= n-reqs 0)
           (fixnum? pool-cap) (fx>= pool-cap 2)
           (fixnum? workers)
           (fixnum? chunk-size) (fx>= chunk-size 1)
           (symbol? tdp-qos-tier) (fx>= (%tdp-qos-tier->code tdp-qos-tier) 0)
           (if (fx= n-reqs 0)
             (fx= workers 0)
             (and (fx>= workers 1)
                  (fx<= workers n-reqs)
                  (fx<= workers (fx- pool-cap 1)))))
    #t #f))

(def (%pool-slab-index (wid : :fixnum) (cap : :fixnum)) => :fixnum
  (if (and (fx>= wid 0) (fx< wid cap))
    wid
    (fxmodulo (fxmax 0 wid) cap)))

(def (dynamic-wave-execute-fanout! (n-reqs : :fixnum)
                                (slab-pool : worker-slab-pool)
                                (item-fn : :procedure)
                                (desired-workers : :fixnum := 0)
                                (chunk-size : :fixnum := 1)) => :fixnum
  (if (fx<= n-reqs 0)
    0
    (let* ((cap       (worker-slab-pool-cap slab-pool))
           (max-slabs (fxmax 1 (fx- cap 1)))
           (workers   (dynamic-select-host-workers n-reqs desired-workers max-slabs))
           (csize     (fxmax 1 chunk-size)))
      (atomic-fxbox-fetch-add! *df-waves-executed* 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! *df-items-processed* n-reqs (memory-order relaxed))
      (if (fx<= workers 1)
        (let ((slab0 (worker-slab-pool-ref slab-pool 0)))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i n-reqs)
              (item-fn 0 slab0 i)
              (lp (fx+ i 1))))
          n-reqs)
        (begin
          (default-ws-pool-for-each-range!
            workers n-reqs
            (lambda (wid _sbuf lo hi)
              (let ((slab (worker-slab-pool-ref slab-pool (%pool-slab-index wid cap))))
                (let lp ((i lo :- :fixnum))
                  (when (fx< i hi)
                    (item-fn wid slab i)
                    (lp (fx+ i 1))))))
            csize)
          n-reqs)))))

;; Hoists TDP QoS promotion/restoration to once per worker range instead of per item,
;; eliminating 2*N FFI syscalls and N unwind-protect frames on batch fanout.
(def (dynamic-wave-execute-tdp-paced-fanout! (n-reqs : :fixnum)
                                          (slab-pool : worker-slab-pool)
                                          (item-fn : :procedure)
                                          (tdp-qos-tier : :symbol := 'efficiency-background)
                                          (e-core-cap : :fixnum := 4)
                                          (chunk-size : :fixnum := 1)) => :fixnum
  (let ((qos-code (%tdp-qos-tier->code tdp-qos-tier)))
    (when (fx< qos-code 0)
      (error "dynamic-wave-execute-tdp-paced-fanout!: invalid TDP QoS tier" tdp-qos-tier))
    (if (fx<= n-reqs 0)
      0
      (let* ((cap       (worker-slab-pool-cap slab-pool))
             (max-slabs (fxmax 1 (fx- cap 1)))
             (desired   (if (fx< qos-code 2) (fxmax 1 e-core-cap) 0))
             (workers   (dynamic-select-host-workers n-reqs desired max-slabs))
             (csize     (fxmax 1 chunk-size)))
        (atomic-fxbox-fetch-add! *df-waves-executed* 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! *df-items-processed* n-reqs (memory-order relaxed))
        (if (fx<= workers 1)
          (let ((slab0 (worker-slab-pool-ref slab-pool 0)))
            (host-apply-tdp-qos-self! qos-code)
            (unwind-protect
              (let lp ((i 0 :- :fixnum))
                (when (fx< i n-reqs)
                  (item-fn 0 slab0 i)
                  (lp (fx+ i 1))))
              (when (fx= qos-code 0)
                (host-apply-tdp-qos-self! 1)))
            n-reqs)
          (begin
            (default-ws-pool-for-each-range!
              workers n-reqs
              (lambda (wid _sbuf lo hi)
                (let ((slab (worker-slab-pool-ref slab-pool (%pool-slab-index wid cap))))
                  (host-apply-tdp-qos-self! qos-code)
                  (unwind-protect
                    (let lp ((i lo :- :fixnum))
                      (when (fx< i hi)
                        (item-fn wid slab i)
                        (lp (fx+ i 1))))
                    (when (fx= qos-code 0)
                      (host-apply-tdp-qos-self! 1)))))
              csize)
            n-reqs))))))

(def (dynamic-wave-execute-async! (n-reqs : :fixnum)
                                  (slab-pool : worker-slab-pool)
                                  (item-fn : :procedure)
                                  (desired-workers : :fixnum := 0)
                                  (chunk-size : :fixnum := 1)) => ws-async-handle
  (when (fx< n-reqs 0)
    (error "dynamic-wave-execute-async!: negative n-reqs" n-reqs))
  (let* ((cap       (worker-slab-pool-cap slab-pool))
         (max-slabs (fxmax 1 (fx- cap 1)))
         (workers   (if (fx= n-reqs 0)
                      1
                      (dynamic-select-host-workers n-reqs desired-workers max-slabs)))
         (csize     (fxmax 1 chunk-size)))
    (atomic-fxbox-fetch-add! *df-waves-executed* 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! *df-items-processed* n-reqs (memory-order relaxed))
    (default-ws-pool-submit-async!
      workers n-reqs
      (lambda (wid _sbuf lo hi)
        (let ((slab (worker-slab-pool-ref slab-pool (%pool-slab-index wid cap))))
          (let lp ((i lo :- :fixnum))
            (when (fx< i hi)
              (item-fn wid slab i)
              (lp (fx+ i 1))))))
      csize)))

(def (dynamic-wave-await! (h : ws-async-handle)) => :fixnum
  (ws-pool-await-async! h))

;; ============================================================================
;; 4. Sealed POO Governance Contract
;; ============================================================================

(def DynamicPipelineContract
  (.cc (Record authority-module: [(Exactly 'runtime/wave-compiler/dynamic-pipeline)]
               slab-vhist-cap: [(Exactly 512)]
               slab-draft-cap: [(Exactly 64)]
               in-place-stage-sort?: [(Exactly #t)]
               range-hoisted-tdp-qos?: [(Exactly #t)]
               zero-raw-mutex?: [(Exactly #t)])
       identity: 'runtime/wave-compiler/dynamic-pipeline-contract
       sealed: #t))

(.def DynamicPipelineContract.
  authority-module: 'runtime/wave-compiler/dynamic-pipeline
  slab-vhist-cap: 512
  slab-draft-cap: 64
  in-place-stage-sort?: #t
  range-hoisted-tdp-qos?: #t
  zero-raw-mutex?: #t)

(def *dynamic-pipeline-sealed*
  (begin
    (force-object DynamicPipelineContract)
    (force-object DynamicPipelineContract.)
    (if (and (object? DynamicPipelineContract.)
             (element? DynamicPipelineContract DynamicPipelineContract.))
      #t #f)))

(def (dynamic-pipeline-sealed?) => :boolean
  *dynamic-pipeline-sealed*)
