;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
;;; Feature:   `(concurrency +actor-executor)` unified three-lane actor executor
;;;            facade with atomic policy snapshot, tracked CLOS-MOP engine and
;;;            `Std.Pipelines` admission stage.
;;;
;;;   Consolidates three execution lanes behind one POO-governed facade:
;;;     - Data-parallel lane: inline dispatch over `(concurrency +actor-worker-pool)`
;;;       using atomic policy/envelope snapshots.
;;;     - Async IO lane: delegated to `(concurrency +worker-io-lane)`.
;;;     - Continuation lane: delegated to `(concurrency +actor-continuation-lane)`.
;;;
;;; Strictly ZERO server imports, ZERO C/FFI imports, ZERO `Any`, ZERO `(thread-sleep!)`.

(import :std/sync/atomic
        "./types.ss"
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane)

(export
  actor-exec-register-residency-policy!
  (struct-out exec-policy-snapshot)
  (struct-out suspended-actor)
  (struct-out kont-actor-scheduler)
  suspended-actor-state
  suspended-actor-mode
  suspended-actor-dirty?
  suspended-actor-epoch
  suspended-actor-live-cont
  actor-exec-install-policy!
  actor-exec-reset!
  actor-exec-policy-snapshot
  actor-exec-policy
  actor-exec-memory-envelope
  actor-exec-policy-installed?
  actor-exec-pool-workers
  actor-exec-cutoff
  actor-exec-should-parallelize?
  actor-exec-kv-slice-slabs
  actor-exec-cont-vm-quanta
  actor-exec-preempt-on-hard?
  ;; Lane A: Persistent CPU Data-Parallel & Chase-Lev Work-Stealing Pool
  actor-exec-parallel-range!
  actor-exec-parallel-balanced!
  actor-exec-submit-overlap!
  actor-exec-await-overlap!
  ;; Lane B: Drain-Safe Async IO & Memory-Tiering Lane
  actor-exec-io-register-handler!
  actor-exec-start-io-lanes!
  actor-exec-io-channel
  actor-exec-io-submit!
  actor-exec-shutdown-io-lanes!
  actor-exec-io-rejected-count
  actor-exec-io-closing?
  ;; Lane C: SRFI-226 Delimited-Continuation Cooperative Actor & Effect Plane
  create-kont-actor-scheduler
  current-wave-actor-scheduler
  current-wave-coop-yield-reasons
  actor-exec-coop-yield-enabled?
  actor-exec-continuation-scheduler-closed?
  actor-exec-continuation-scheduler-close!
  actor-exec-continuation-scheduler-max-parked
  actor-exec-run-actor!
  actor-exec-actor-yield!
  actor-exec-maybe-preempt-on-pressure!
  actor-exec-resume-actor!
  actor-exec-abort-actor!
  actor-exec-clone-actor!
  actor-exec-invalidate-actor!
  actor-exec-actor-min-parked-epoch
  actor-exec-drain-mem-preempted!
  actor-exec-scheduler-suspended-count
  actor-exec-with-effect-handlers
  actor-exec-with-tail-effect-handlers
  actor-exec-perform-effect!
  actor-exec-resume-effect!
  actor-exec-record-lane-c-resume!
  actor-exec-tail-handler
  actor-exec-lane-c-dirty-drain-aborts
  actor-exec-lane-c-closed-rejects
  ;; Unified shutdown, telemetry & POO / Tracked CLOS-MOP / Pipeline objects
  actor-exec-pressure-throttles
  actor-exec-shutdown!
  actor-exec-metrics
  ComputePlaneExecutorEngine.
  ComputePlaneExecutorTelemetryCollector.
  ComputePlaneAdmissionStage.
  ComputePlaneAdmissionPipeline.
  (interface-out ActorExecutorIface)
  make-actor-executor-iface)

;;; =========================================================================
;;; 1. Single-Box Atomic Policy & Memory-Envelope Snapshot (Zero Torn Reads)
;;; =========================================================================

(defstruct exec-policy-snapshot
  ((conc       : concurrency-profile-desc)
   (mem        : memory-envelope-desc)
   (installed? : :boolean)
   (gen        : :fixnum))
  final: #t
  id: tao3k/kontinuum#exec-policy-snapshot)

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

;; Wait-free dependency-inversion hook box populated at load time by
;; `runtime/residency/fabric-residency-governor.ss` so `runtime/concurrency`
;; stays strictly below `runtime/residency` (zero cycle).
(defstruct %exec-residency-hooks
  (live-state effective-workers io-submit-admissible? record-throttle)
  final: #t)

(def %exec-residency-hooks-box
  (make-atomic-box
    (make-%exec-residency-hooks
      (lambda () (values #t #t 0))
      (lambda (req-w _adm? _madm? _plvl) req-w)
      (lambda (_tag _adm? _madm? _plvl) #t)
      (lambda () (void)))))

(def (actor-exec-register-residency-policy! (live-state-fn : :procedure)
                                            (eff-workers-fn : :procedure)
                                            (io-admit-fn : :procedure)
                                            (record-throttle-fn : :procedure))
  => :void
  (atomic-box-set! %exec-residency-hooks-box
    (make-%exec-residency-hooks live-state-fn eff-workers-fn io-admit-fn record-throttle-fn)
    (memory-order release))
  (void))

(def (%residency-hooks) => %exec-residency-hooks
  (:- (atomic-box-ref %exec-residency-hooks-box (memory-order acquire))
      %exec-residency-hooks))

(def (actor-exec-pressure-throttles) => :fixnum
  (atomic-fxbox-ref *exec-pressure-throttles* (memory-order acquire)))

(def (%exec-governed-workers (req-w : :fixnum)) => :fixnum
  (let ((rh (%residency-hooks)))
    (let-values (((adm? madm? plvl) ((%exec-residency-hooks-live-state rh))))
      (let ((w ((%exec-residency-hooks-effective-workers rh) req-w adm? madm? plvl)))
        (when (and (fx> req-w 1) (fx< w req-w))
          (atomic-fxbox-fetch-add! *exec-pressure-throttles* 1 (memory-order relaxed))
          ((%exec-residency-hooks-record-throttle rh)))
        w))))

(def (%lane-a-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot (%lane-a-sink) slot)))
    (fxmax 0 sum)))

;; Wait-free acquire snapshot of the coherent `(conc, mem, installed?, gen)` tuple.
(def (actor-exec-policy-snapshot) => exec-policy-snapshot
  (:- (atomic-box-ref %exec-policy-snap-box (memory-order acquire))
      exec-policy-snapshot))

;; Atomically publishes a coherent `(conc, mem, #t, gen + 1)` snapshot.
(def (actor-exec-install-policy! (conc : concurrency-profile-desc)
                               (mem : memory-envelope-desc := +ref-mem-envelope-unbounded+))
  => :void
  (let cas ()
    (let* ((prev (actor-exec-policy-snapshot))
           (next (make-exec-policy-snapshot
                   conc mem #t (fx+ (exec-policy-snapshot-gen prev) 1))))
      (unless (eq? (atomic-box-compare-and-swap! %exec-policy-snap-box prev next (memory-order acquire-release)) prev)
        (cas))))
  (void))

(def (actor-exec-policy) => concurrency-profile-desc
  (:- (exec-policy-snapshot-conc (actor-exec-policy-snapshot))
      concurrency-profile-desc))

(def (actor-exec-memory-envelope) => memory-envelope-desc
  (:- (exec-policy-snapshot-mem (actor-exec-policy-snapshot))
      memory-envelope-desc))

(def (actor-exec-policy-installed?) => :boolean
  (if (exec-policy-snapshot-installed? (actor-exec-policy-snapshot)) #t #f))

(def (actor-exec-pool-workers) => :fixnum
  (using (p (actor-exec-policy) :- concurrency-profile-desc)
    p.pool-workers))

(def (actor-exec-cutoff (kind : :symbol)) => :fixnum
  (concurrency-policy-cutoff (actor-exec-policy) kind))

(def (actor-exec-should-parallelize? (kind : :symbol) (count : :fixnum)) => :boolean
  (concurrency-policy-should-parallelize? (actor-exec-policy) kind count))

(def (actor-exec-kv-slice-slabs) => :fixnum
  (using (p (actor-exec-policy) :- concurrency-profile-desc)
    p.kv-slice-slabs))

(def (actor-exec-cont-vm-quanta) => :fixnum
  (using (p (actor-exec-policy) :- concurrency-profile-desc)
    p.cont-vm-quanta-per-tick))

(def (actor-exec-preempt-on-hard?) => :boolean
  (using (e (actor-exec-memory-envelope) :- memory-envelope-desc)
    e.preempt-on-hard?))

;;; =========================================================================
;;; 2. Lane A: Persistent Zero-Alloc CPU Data-Parallel & Work-Stealing Pool
;;; =========================================================================

(def (actor-exec-parallel-range! (kind : :symbol)
                               (n : :fixnum)
                               (worker-fn : :procedure)
                               (min-override : :fixnum := -1)
                               (workers-override : :fixnum := -1))
  => :boolean
  (if (fx<= n 0)
    #f
    (let* ((pol     (actor-exec-policy))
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

(def (actor-exec-parallel-balanced! (kind : :symbol)
                                  (n : :fixnum)
                                  (worker-fn : :procedure)
                                  (chunk-size : :fixnum := 0)
                                  (min-override : :fixnum := -1)
                                  (workers-override : :fixnum := -1))
  => :boolean
  (if (fx<= n 0)
    #f
    (let* ((pol     (actor-exec-policy))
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

(def (actor-exec-submit-overlap! (n : :fixnum)
                               (worker-fn : :procedure)
                               (chunk-size : :fixnum := 0)
                               (workers-override : :fixnum := -1))
  => ws-async-handle
  (let* ((raw-w (if (fx> workers-override 0) workers-override (actor-exec-pool-workers)))
         (eff-w (%exec-governed-workers raw-w)))
    (telemetry-sink-record-slot! (%lane-a-sink) %lane-a-slot-ws 1)
    (default-ws-pool-submit-async! (fxmax 1 eff-w) n worker-fn chunk-size)))

(def (actor-exec-await-overlap! (h : ws-async-handle)) => :fixnum
  (ws-pool-await-async! h))

;;; =========================================================================
;;; 3. Lane B & Lane C Policy-Bound Facade Wrappers
;;; =========================================================================

(def (actor-exec-io-register-handler! (tag : :symbol) (handler-fn : :procedure)) => :void
  (io-lane-register-handler! tag handler-fn))

(def (actor-exec-start-io-lanes! (lanes-override : :fixnum := -1)) => :fixnum
  (let* ((pol-lanes (using (p (actor-exec-policy) :- concurrency-profile-desc) p.io-prefetch-lanes))
         (target    (if (fx> lanes-override 0) lanes-override pol-lanes)))
    (io-lane-start! target)))

(def (actor-exec-io-channel)
  (io-lane-channel))

(def (actor-exec-io-submit! (tag : :symbol) (thunk : :procedure) (comp-opt #f))
  (let ((rh (%residency-hooks)))
    (let-values (((adm? madm? plvl) ((%exec-residency-hooks-live-state rh))))
      (if (not ((%exec-residency-hooks-io-submit-admissible? rh) tag adm? madm? plvl))
        (begin
          (atomic-fxbox-fetch-add! *exec-pressure-throttles* 1 (memory-order relaxed))
          ((%exec-residency-hooks-record-throttle rh))
          #f)
        (let ((pol-lanes (using (p (actor-exec-policy) :- concurrency-profile-desc) p.io-prefetch-lanes)))
          (io-lane-submit! tag thunk comp-opt pol-lanes))))))

(def (actor-exec-shutdown-io-lanes!) => :void
  (io-lane-shutdown!))

(def (actor-exec-io-rejected-count) => :fixnum
  (io-lane-rejected-count))

(def (actor-exec-io-closing?) => :boolean
  (io-lane-closing?))

(def (actor-exec-maybe-preempt-on-pressure! (sched : kont-actor-scheduler)
                                          (pressure-level : :fixnum)
                                          (priority : :fixnum))
  (if (and (actor-exec-preempt-on-hard?)
           (fx>= pressure-level 2)
           (fx<= priority 0))
    (if (actor-continuation-lane-effect-handler-installed? 'mem-pressure)
      (actor-exec-perform-effect! 'mem-pressure pressure-level)
      (actor-exec-actor-yield! sched 'mem-pressure pressure-level))
    'continued))

;;; =========================================================================
;;; 4. Unified Shutdown, Reset & Telemetry
;;; =========================================================================

(def (actor-exec-shutdown!) => :void
  (io-lane-shutdown!)
  (shutdown-default-actor-pool!)
  (shutdown-default-ws-pool!)
  (void))

(def (actor-exec-reset!) => :void
  (io-lane-reset!)
  (atomic-box-set!
    %exec-policy-snap-box
    (make-exec-policy-snapshot
      +ref-concurrency-default+
      +ref-mem-envelope-unbounded+
      #f
      0)
    (memory-order release))
  (atomic-box-set! %lane-a-sink-box (%make-lane-a-sink) (memory-order release))
  (atomic-fxbox-set! *exec-pressure-throttles* 0 (memory-order release))
  (actor-exec-reset-continuation-counters!)
  (void))

(def (actor-exec-metrics)
  (let* ((snap (actor-exec-policy-snapshot))
         (pol  (exec-policy-snapshot-conc snap))
         (mem  (exec-policy-snapshot-mem snap))
         (cm   (actor-exec-continuation-metrics-alist)))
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
                     ("residency_pressure_throttles" (actor-exec-pressure-throttles))
                     ("effect_handlers" (actor-continuation-lane-effect-handler-metrics)))))
        (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) cm)
        h))))

;;; =========================================================================
;;; 5. POO, Tracked CLOS-MOP, Std.Telemetry & Std.Pipelines Integration
;;; =========================================================================

(.def (ComputePlaneExecutorEngine. self [AlgorithmEngineBase.])
  feature-name:         'compute-plane-three-lane-executor
  implementation-name:  'modular-three-lane-drain-safe-actor-executor
  zero-ulp-exact?:      #t
  install-policy!:      actor-exec-install-policy!
  policy-snapshot:      actor-exec-policy-snapshot
  io-submit!:           actor-exec-io-submit!
  io-shutdown!:         actor-exec-shutdown-io-lanes!
  create-scheduler:     create-kont-actor-scheduler
  close-scheduler!:     actor-exec-continuation-scheduler-close!
  drain-mem-preempted!: actor-exec-drain-mem-preempted!
  metrics:              actor-exec-metrics
  shutdown!:            actor-exec-shutdown!)

(defmethod/tracked (engine-contract-admissible? (eng (prototype ComputePlaneExecutorEngine.)) ctx)
  (qualifier contract-and)
  (let* ((sc-pair (and (list? ctx) (assq 'scheduler ctx)))
         (sc      (and sc-pair (cdr sc-pair)))
         (io-pair (and (list? ctx) (assq 'require-io-open? ctx)))
         (req-io? (and io-pair (cdr io-pair))))
    (and (or (not sc)
             (not (kont-actor-scheduler? sc))
             (not (actor-exec-continuation-scheduler-closed? sc)))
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
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'three-lane-epistemic-actor-executor)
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
  collect:             (lambda () (actor-exec-metrics)))

(for-each force-object
          (list ComputePlaneExecutorEngine. ComputePlaneExecutorTelemetryCollector.))

(.defmethod (telemetry-collect (_c (prototype ComputePlaneExecutorTelemetryCollector.)))
  (qualifier policy-append)
  (append (telemetry-sink-snapshot (%lane-a-sink))
          (io-lane-telemetry-entries)
          (actor-exec-continuation-telemetry-entries)))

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
               (not (kont-actor-scheduler? sc))
               (not (actor-exec-continuation-scheduler-closed? sc)))
           (or (not req-io?) (not (io-lane-closing?))))))
  (step: (ctx _escape!)
    (let ((snap (actor-exec-policy-snapshot)))
      (cons (cons 'policy-generation (exec-policy-snapshot-gen snap))
            (if (list? ctx) ctx '())))))

(define-composed-pipeline ComputePlaneAdmissionPipeline.
  (feature: 'compute-plane-composed-admission-pipeline)
  (implementation: 'three-lane-compute-plane-admission-pipeline)
  (stages: ComputePlaneAdmissionStage.))

(defstruct %actor-executor-adapter () final: #t)

(defmethod {install-policy! %actor-executor-adapter}
  (lambda (_self conc mem) (actor-exec-install-policy! conc mem)))
(defmethod {policy-snapshot %actor-executor-adapter}
  (lambda (_self) (actor-exec-policy-snapshot)))
(defmethod {parallel-range! %actor-executor-adapter}
  (lambda (_self kind n worker-fn) (actor-exec-parallel-range! kind n worker-fn)))
(defmethod {io-submit! %actor-executor-adapter}
  (lambda (_self tag thunk comp-opt) (actor-exec-io-submit! tag thunk comp-opt)))
(defmethod {metrics %actor-executor-adapter}
  (lambda (_self) (actor-exec-metrics)))
(defmethod {reset! %actor-executor-adapter}
  (lambda (_self) (actor-exec-reset!)))
(defmethod {shutdown! %actor-executor-adapter}
  (lambda (_self) (actor-exec-shutdown!)))

(def (make-actor-executor-iface)
  (ActorExecutorIface (make-%actor-executor-adapter)))
