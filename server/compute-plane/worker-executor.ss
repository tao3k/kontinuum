;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/compute-plane/worker-executor
;;; Feature:   Unified Three-Lane Compute-Plane Executor Facade, Atomic Policy
;;;            Snapshot, Tracked CLOS-MOP Engine & Std.Pipelines Admission Stage
;;;
;;;   Consolidates three modular execution lanes behind one POO-governed facade:
;;;     - Lane A (CPU Data-Parallel & Chase-Lev Work-Stealing Pool): inline
;;;       dispatch over `worker-pool.ss` using atomic policy/envelope snapshots.
;;;     - Lane B (Drain-Safe Async IO & Memory-Tiering Pool): delegated to
;;;       `server/compute-plane/worker-io-lane.ss`.
;;;     - Lane C (SRFI-226 Delimited-Continuation Cooperative Actor & Effect
;;;       Plane): delegated to `server/compute-plane/worker-continuation-lane.ss`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `(thread-sleep!)`.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/residency/fabric-residency-governor
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/server/compute-plane/worker-pool
        :tao3k/kontinuum/server/compute-plane/worker-io-lane
        :tao3k/kontinuum/server/compute-plane/worker-continuation-lane
        :tao3k/kontinuum/server/continuation-plane/effect-handlers)

(export
  (struct-out exec-policy-snapshot)
  (struct-out suspended-fiber)
  (struct-out kont-fiber-scheduler)
  suspended-fiber-state
  suspended-fiber-mode
  suspended-fiber-dirty?
  suspended-fiber-epoch
  suspended-fiber-live-cont
  smp-exec-install-policy!
  smp-exec-reset!
  smp-exec-policy-snapshot
  smp-exec-policy
  smp-exec-memory-envelope
  smp-exec-policy-installed?
  smp-exec-pool-workers
  smp-exec-cutoff
  smp-exec-should-parallelize?
  smp-exec-kv-slice-slabs
  smp-exec-cont-vm-quanta
  smp-exec-preempt-on-hard?
  ;; Lane A: Persistent CPU Data-Parallel & Chase-Lev Work-Stealing Pool
  smp-exec-parallel-range!
  smp-exec-parallel-balanced!
  smp-exec-submit-overlap!
  smp-exec-await-overlap!
  ;; Lane B: Drain-Safe Async IO & Memory-Tiering Lane
  smp-exec-io-register-handler!
  smp-exec-start-io-lanes!
  smp-exec-io-channel
  smp-exec-io-submit!
  smp-exec-shutdown-io-lanes!
  smp-exec-io-rejected-count
  smp-exec-io-closing?
  ;; Lane C: SRFI-226 Delimited-Continuation Cooperative Actor & Effect Plane
  create-kont-fiber-scheduler
  smp-exec-continuation-scheduler-closed?
  smp-exec-continuation-scheduler-close!
  smp-exec-continuation-scheduler-max-parked
  smp-exec-run-fiber!
  smp-exec-fiber-yield!
  smp-exec-maybe-preempt-on-pressure!
  smp-exec-resume-fiber!
  smp-exec-abort-fiber!
  smp-exec-clone-fiber!
  smp-exec-invalidate-fiber!
  smp-exec-fiber-min-parked-epoch
  smp-exec-drain-mem-preempted!
  smp-exec-fiber-scheduler-suspended-count
  smp-exec-with-effect-handlers
  smp-exec-with-tail-effect-handlers
  smp-exec-perform-effect!
  smp-exec-resume-effect!
  smp-exec-record-lane-c-resume!
  smp-exec-tail-handler
  smp-exec-lane-c-dirty-drain-aborts
  smp-exec-lane-c-closed-rejects
  ;; Unified shutdown, telemetry & POO / Tracked CLOS-MOP / Pipeline objects
  smp-exec-pressure-throttles
  smp-exec-shutdown!
  smp-exec-metrics
  ComputePlaneExecutorEngine.
  ComputePlaneExecutorTelemetryCollector.
  ComputePlaneAdmissionStage.
  ComputePlaneAdmissionPipeline.)

;;; =========================================================================
;;; 1. Single-Box Atomic Policy & Memory-Envelope Snapshot (Zero Torn Reads)
;;; =========================================================================

(defrules with-policy-lock ()
  ((_ mu body ...)
   (with-owned-mutex-wait mu body ...)))

(defstruct exec-policy-snapshot
  ((conc       : concurrency-profile-desc)
   (mem        : memory-envelope-desc)
   (installed? : :boolean)
   (gen        : :fixnum))
  final: #t
  id: tao3k/kontinuum#exec-policy-snapshot)

(def %exec-policy-mu (make-mutex 'kont-smp-exec-policy))
(def %exec-policy-snap-box
  (make-atomic-box
    (make-exec-policy-snapshot
      +ref-concurrency-default+
      +ref-mem-envelope-unbounded+
      #f
      0)))

;; Compiled 128B cache-line-isolated `still-telemetry-sink` for Lane A counters.
(def %lane-a-tags '(lane-a-parallel-waves lane-a-ws-waves lane-a-inline-waves))
(def (%make-lane-a-sink) (make-still-telemetry-sink 4 %lane-a-tags))
(def %lane-a-sink-box (make-atomic-box (%make-lane-a-sink)))
(def (%lane-a-sink) (atomic-box-ref %lane-a-sink-box (memory-order acquire)))
(def %lane-a-slot-parallel 0)
(def %lane-a-slot-ws       1)
(def %lane-a-slot-inline   2)
(def *exec-pressure-throttles* (make-atomic-fxbox 0))

(def (smp-exec-pressure-throttles) => :fixnum
  (atomic-fxbox-ref *exec-pressure-throttles* (memory-order acquire)))

(def (%exec-governed-workers (req-w : :fixnum)) => :fixnum
  (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
    (let ((w (fabric-residency-effective-workers req-w adm? madm? plvl)))
      (when (and (fx> req-w 1) (fx< w req-w))
        (atomic-fxbox-fetch-add! *exec-pressure-throttles* 1 (memory-order relaxed))
        (fabric-residency-governor-record-worker-throttle!))
      w)))

(def (%lane-a-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot (%lane-a-sink) slot)))
    (fxmax 0 sum)))

;; Wait-free acquire snapshot of the coherent `(conc, mem, installed?, gen)` tuple.
(def (smp-exec-policy-snapshot) => exec-policy-snapshot
  (:- (atomic-box-ref %exec-policy-snap-box (memory-order acquire))
      exec-policy-snapshot))

;; Atomically publishes a coherent `(conc, mem, #t, gen + 1)` snapshot.
(def (smp-exec-install-policy! (conc : concurrency-profile-desc)
                               (mem : memory-envelope-desc := +ref-mem-envelope-unbounded+))
  => :void
  (with-policy-lock %exec-policy-mu
    (let* ((prev (smp-exec-policy-snapshot))
           (next (make-exec-policy-snapshot
                   conc mem #t (fx+ (exec-policy-snapshot-gen prev) 1))))
      (atomic-box-set! %exec-policy-snap-box next (memory-order release))))
  (void))

(def (smp-exec-policy) => concurrency-profile-desc
  (:- (exec-policy-snapshot-conc (smp-exec-policy-snapshot))
      concurrency-profile-desc))

(def (smp-exec-memory-envelope) => memory-envelope-desc
  (:- (exec-policy-snapshot-mem (smp-exec-policy-snapshot))
      memory-envelope-desc))

(def (smp-exec-policy-installed?) => :boolean
  (if (exec-policy-snapshot-installed? (smp-exec-policy-snapshot)) #t #f))

(def (smp-exec-pool-workers) => :fixnum
  (using (p (smp-exec-policy) :- concurrency-profile-desc)
    p.pool-workers))

(def (smp-exec-cutoff (kind : :symbol)) => :fixnum
  (concurrency-policy-cutoff (smp-exec-policy) kind))

(def (smp-exec-should-parallelize? (kind : :symbol) (count : :fixnum)) => :boolean
  (concurrency-policy-should-parallelize? (smp-exec-policy) kind count))

(def (smp-exec-kv-slice-slabs) => :fixnum
  (using (p (smp-exec-policy) :- concurrency-profile-desc)
    p.kv-slice-slabs))

(def (smp-exec-cont-vm-quanta) => :fixnum
  (using (p (smp-exec-policy) :- concurrency-profile-desc)
    p.cont-vm-quanta-per-tick))

(def (smp-exec-preempt-on-hard?) => :boolean
  (using (e (smp-exec-memory-envelope) :- memory-envelope-desc)
    e.preempt-on-hard?))

;;; =========================================================================
;;; 2. Lane A: Persistent Zero-Alloc CPU Data-Parallel & Work-Stealing Pool
;;; =========================================================================

(def (smp-exec-parallel-range! (kind : :symbol)
                               (n : :fixnum)
                               (worker-fn : :procedure)
                               (min-override : :fixnum := -1)
                               (workers-override : :fixnum := -1))
  => :boolean
  (if (fx<= n 0)
    #f
    (let* ((pol     (smp-exec-policy))
           (eff-min (if (fx> min-override 0)
                      min-override
                      (concurrency-policy-cutoff pol kind)))
           (raw-w   (if (fx> workers-override 0)
                      workers-override
                      (concurrency-profile-desc-pool-workers pol)))
           (eff-w   (%exec-governed-workers raw-w)))
      (if (and (fx>= n eff-min) (fx> eff-w 1))
        (begin
          (telemetry-sink-record-slot! (%lane-a-sink) %lane-a-slot-parallel 1)
          (default-actor-pool-for-each-range! eff-w n worker-fn)
          #t)
        (begin
          (telemetry-sink-record-slot! (%lane-a-sink) %lane-a-slot-inline 1)
          (worker-fn 0 #f 0 n)
          #f)))))

(def (smp-exec-parallel-balanced! (kind : :symbol)
                                  (n : :fixnum)
                                  (worker-fn : :procedure)
                                  (chunk-size : :fixnum := 0)
                                  (min-override : :fixnum := -1)
                                  (workers-override : :fixnum := -1))
  => :boolean
  (if (fx<= n 0)
    #f
    (let* ((pol     (smp-exec-policy))
           (eff-min (if (fx> min-override 0)
                      min-override
                      (concurrency-policy-cutoff pol kind)))
           (raw-w   (if (fx> workers-override 0)
                      workers-override
                      (concurrency-profile-desc-pool-workers pol)))
           (eff-w   (%exec-governed-workers raw-w)))
      (if (and (fx>= n eff-min) (fx> eff-w 1))
        (begin
          (telemetry-sink-record-slot! (%lane-a-sink) %lane-a-slot-ws 1)
          (default-ws-pool-for-each-range! eff-w n worker-fn chunk-size)
          #t)
        (begin
          (telemetry-sink-record-slot! (%lane-a-sink) %lane-a-slot-inline 1)
          (worker-fn 0 #f 0 n)
          #f)))))

(def (smp-exec-submit-overlap! (n : :fixnum)
                               (worker-fn : :procedure)
                               (chunk-size : :fixnum := 0)
                               (workers-override : :fixnum := -1))
  => ws-async-handle
  (let* ((raw-w (if (fx> workers-override 0) workers-override (smp-exec-pool-workers)))
         (eff-w (%exec-governed-workers raw-w)))
    (telemetry-sink-record-slot! (%lane-a-sink) %lane-a-slot-ws 1)
    (default-ws-pool-submit-async! (fxmax 1 eff-w) n worker-fn chunk-size)))

(def (smp-exec-await-overlap! (h : ws-async-handle)) => :fixnum
  (ws-pool-await-async! h))

;;; =========================================================================
;;; 3. Lane B & Lane C Policy-Bound Facade Wrappers
;;; =========================================================================

(def (smp-exec-io-register-handler! (tag : :symbol) (handler-fn : :procedure)) => :void
  (io-lane-register-handler! tag handler-fn))

(def (smp-exec-start-io-lanes! (lanes-override : :fixnum := -1)) => :fixnum
  (let* ((pol-lanes (using (p (smp-exec-policy) :- concurrency-profile-desc) p.io-prefetch-lanes))
         (target    (if (fx> lanes-override 0) lanes-override pol-lanes)))
    (io-lane-start! target)))

(def (smp-exec-io-channel)
  (io-lane-channel))

(def (smp-exec-io-submit! (tag : :symbol) (thunk : :procedure) (comp-opt #f))
  (let-values (((adm? madm? plvl) (fabric-residency-live-state)))
    (if (not (fabric-residency-io-submit-admissible? tag adm? madm? plvl))
      (begin
        (atomic-fxbox-fetch-add! *exec-pressure-throttles* 1 (memory-order relaxed))
        (fabric-residency-governor-record-worker-throttle!)
        #f)
      (let ((pol-lanes (using (p (smp-exec-policy) :- concurrency-profile-desc) p.io-prefetch-lanes)))
        (io-lane-submit! tag thunk comp-opt pol-lanes)))))

(def (smp-exec-shutdown-io-lanes!) => :void
  (io-lane-shutdown!))

(def (smp-exec-io-rejected-count) => :fixnum
  (io-lane-rejected-count))

(def (smp-exec-io-closing?) => :boolean
  (io-lane-closing?))

(def (smp-exec-maybe-preempt-on-pressure! (sched : kont-fiber-scheduler)
                                          (pressure-level : :fixnum)
                                          (priority : :fixnum))
  (if (and (smp-exec-preempt-on-hard?)
           (fx>= pressure-level 2)
           (fx<= priority 0))
    (if (effect-handler-installed? 'mem-pressure)
      (smp-exec-perform-effect! 'mem-pressure pressure-level)
      (smp-exec-fiber-yield! sched 'mem-pressure pressure-level))
    'continued))

;;; =========================================================================
;;; 4. Unified Shutdown, Reset & Telemetry
;;; =========================================================================

(def (smp-exec-shutdown!) => :void
  (io-lane-shutdown!)
  (shutdown-default-smp-pool!)
  (shutdown-default-ws-pool!)
  (void))

(def (smp-exec-reset!) => :void
  (io-lane-reset!)
  (with-policy-lock %exec-policy-mu
    (atomic-box-set!
      %exec-policy-snap-box
      (make-exec-policy-snapshot
        +ref-concurrency-default+
        +ref-mem-envelope-unbounded+
        #f
        0)
      (memory-order release)))
  (atomic-box-set! %lane-a-sink-box (%make-lane-a-sink) (memory-order release))
  (atomic-fxbox-set! *exec-pressure-throttles* 0 (memory-order release))
  (smp-exec-reset-continuation-counters!)
  (void))

(def (smp-exec-metrics)
  (let* ((snap (smp-exec-policy-snapshot))
         (pol  (exec-policy-snapshot-conc snap))
         (mem  (exec-policy-snapshot-mem snap))
         (cm   (smp-exec-continuation-metrics-alist)))
    (using ((p pol :- concurrency-profile-desc)
            (e mem :- memory-envelope-desc))
      (let ((h (hash ("policy_installed" (exec-policy-snapshot-installed? snap))
                     ("policy_id" (symbol->string p.id))
                     ("policy_generation" (exec-policy-snapshot-gen snap))
                     ("control_runtime" (symbol->string (control-runtime-kind)))
                     ("pool_workers" p.pool-workers)
                     ("pool_scratch_cap" p.pool-scratch-cap)
                     ("min_batch_tokenize" p.min-batch-tokenize)
                     ("min_batch_c4_compile" p.min-batch-c4-compile)
                     ("min_batch_cold_dfa" p.min-batch-cold-dfa)
                     ("min_batch_warm_dfa" p.min-batch-warm-dfa)
                     ("min_batch_sample" p.min-batch-sample)
                     ("min_batch_spec_verify" p.min-batch-spec-verify)
                     ("kv_slice_slabs" p.kv-slice-slabs)
                     ("io_prefetch_lanes_configured" p.io-prefetch-lanes)
                     ("io_prefetch_lanes_active" (io-lane-active-count))
                     ("io_closing" (io-lane-closing?))
                     ("io_submit_in_flight" (io-lane-submit-in-flight-count))
                     ("cont_vm_quanta_per_tick" p.cont-vm-quanta-per-tick)
                     ("preempt_on_hard" e.preempt-on-hard?)
                     ("rolling_cold_layers" e.rolling-cold-layers)
                     ("lane_a_parallel_waves" (%lane-a-sum %lane-a-slot-parallel))
                     ("lane_a_ws_waves" (%lane-a-sum %lane-a-slot-ws))
                     ("lane_a_inline_waves" (%lane-a-sum %lane-a-slot-inline))
                     ("lane_b_submitted" (io-lane-submitted-count))
                     ("lane_b_completed" (io-lane-completed-count))
                     ("lane_b_errors" (io-lane-error-count))
                     ("lane_b_rejected" (io-lane-rejected-count))
                     ("residency_pressure_throttles" (smp-exec-pressure-throttles))
                     ("effect_handlers" (effect-handler-metrics)))))
        (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) cm)
        h))))

;;; =========================================================================
;;; 5. POO, Tracked CLOS-MOP, Std.Telemetry & Std.Pipelines Integration
;;; =========================================================================

(.def (ComputePlaneExecutorEngine. self [AlgorithmEngineBase.])
  feature-name:         'compute-plane-three-lane-executor
  implementation-name:  'modular-three-lane-drain-safe-actor-executor
  zero-ulp-exact?:      #t
  install-policy!:      smp-exec-install-policy!
  policy-snapshot:      smp-exec-policy-snapshot
  io-submit!:           smp-exec-io-submit!
  io-shutdown!:         smp-exec-shutdown-io-lanes!
  create-scheduler:     create-kont-fiber-scheduler
  close-scheduler!:     smp-exec-continuation-scheduler-close!
  drain-mem-preempted!: smp-exec-drain-mem-preempted!
  metrics:              smp-exec-metrics
  shutdown!:            smp-exec-shutdown!)

(defmethod/tracked (engine-contract-admissible? (eng (prototype ComputePlaneExecutorEngine.)) ctx)
  (qualifier contract-and)
  (let* ((sc-pair (and (list? ctx) (assq 'scheduler ctx)))
         (sc      (and sc-pair (cdr sc-pair)))
         (io-pair (and (list? ctx) (assq 'require-io-open? ctx)))
         (req-io? (and io-pair (cdr io-pair))))
    (and (or (not sc)
             (not (kont-fiber-scheduler? sc))
             (not (smp-exec-continuation-scheduler-closed? sc)))
         (or (not req-io?) (not (io-lane-closing?))))))

(defmethod/tracked (engine-capabilities (eng (prototype ComputePlaneExecutorEngine.)))
  (qualifier policy-append)
  '(atomic-policy-envelope-snapshot
    drain-safe-async-io-lane
    qsbr-preserving-mem-pressure-drain
    dirty-actor-deterministic-abort
    race-free-clone-rollback
    exact-once-scheduler-shutdown))

(defmethod/tracked (engine-specialize (eng (prototype ComputePlaneExecutorEngine.))
                                      (regime (prototype PostBandwidthServingRegime.)))
  (list (cons 'mode 'three-lane-post-bandwidth-actor-executor)
        (cons 'atomic-policy-snapshot? #t)
        (cons 'io-drain-barrier? #t)
        (cons 'qsbr-safe-mem-drain? #t)))

(defmethod/tracked (engine-specialize (eng (prototype ComputePlaneExecutorEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'three-lane-cold-novelty-bounded-actor-executor)
        (cons 'atomic-policy-snapshot? #t)
        (cons 'io-drain-barrier? #t)
        (cons 'qsbr-safe-mem-drain? #t)))

(defmethod/tracked (engine-specialize (eng (prototype ComputePlaneExecutorEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'three-lane-recurrent-barrier-actor-executor)
        (cons 'atomic-policy-snapshot? #t)
        (cons 'io-drain-barrier? #t)
        (cons 'qsbr-safe-mem-drain? #t)))

(.def (ComputePlaneExecutorTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'compute-plane-executor-telemetry
  implementation-name: 'still-slab-three-lane-executor-telemetry-collector
  collector-name:      'compute-plane-executor
  metric-prefix:       "kontinuum_compute_plane_"
  collect:             (lambda () (smp-exec-metrics)))

(.defmethod (telemetry-collect (_c (prototype ComputePlaneExecutorTelemetryCollector.)))
  (qualifier policy-append)
  (append (telemetry-sink-snapshot (%lane-a-sink))
          (io-lane-telemetry-entries)
          (smp-exec-continuation-telemetry-entries)))

(define-pipeline-stage ComputePlaneAdmissionStage. (GuardStageMixin.)
  (feature: 'compute-plane-admission-stage)
  (implementation: 'guard-stage-three-lane-executor-admission)
  (stage-name: 'compute-plane-executor-admission)
  (guard: (ctx)
    (let* ((sc-pair (and (list? ctx) (assq 'scheduler ctx)))
           (sc      (and sc-pair (cdr sc-pair)))
           (io-pair (and (list? ctx) (assq 'require-io-open? ctx)))
           (req-io? (and io-pair (cdr io-pair))))
      (and (or (not sc)
               (not (kont-fiber-scheduler? sc))
               (not (smp-exec-continuation-scheduler-closed? sc)))
           (or (not req-io?) (not (io-lane-closing?))))))
  (step: (ctx _escape!)
    (let ((snap (smp-exec-policy-snapshot)))
      (cons (cons 'policy-generation (exec-policy-snapshot-gen snap))
            (if (list? ctx) ctx '())))))

(define-composed-pipeline ComputePlaneAdmissionPipeline.
  (feature: 'compute-plane-composed-admission-pipeline)
  (implementation: 'three-lane-compute-plane-admission-pipeline)
  (stages: ComputePlaneAdmissionStage.))
