;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/continuation-plane/layer-stream-coherency
;;; Feature:   Generation-fenced two-slot ping-pong layer stream coherency,
;;;            disjoint lookahead prefetch and pinned-core eviction firewall,
;;;            synchronized backend eligibility registry, deterministic replaced
;;;            continuation-scheduler close, telemetry collector, composable
;;;            SRFI-226 pipeline stage, and tracked CLOS-MOP engine surface.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO unlocked mutable hashes.

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def .o .@)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/lowmem-keyless-folding
        :tao3k/kontinuum/std/algorithms/lowmem-asymmetric-silicon
        :tao3k/kontinuum/std/algorithms/lowmem-pingpong-stream
        :tao3k/kontinuum/std/algorithms/lowmem-energy-store
        :tao3k/kontinuum/server/compute-plane/worker-executor
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor-policy)

(export
  +LSC-DEFAULT-LAYER-KIB+
  +LSC-DEFAULT-PREFETCH-US+
  +LSC-DEFAULT-COMPUTE-US+
  (struct-out layer-stream-coherency-coord)
  layer-spans-disjoint?
  layer-slice-prefetch-disjoint?
  layer-slice-evict-core-safe?
  layer-stream-coord-create
  layer-stream-closed?
  layer-stream-close!
  layer-stream-all-safe?
  layer-stream-admit-slice-transition!
  layer-stream-coord-telemetry
  layer-stream-default-coord
  layer-stream-reset-default-coord!
  layer-stream-register-backend!
  layer-stream-backend-supported?
  layer-stream-active-scheduler
  layer-stream-swap-scheduler!
  layer-stream-scheduler-swaps
  layer-stream-replaced-schedulers-closed
  default-layer-stream-telemetry-sink
  LayerStreamTelemetryCollector.
  LayerStreamCoherencyEngine.
  LayerStreamCoherencyStage.
  LayerStreamCoherencyPipeline.
  run-layer-stream-coherency-pipeline!)

(def +LSC-DEFAULT-LAYER-KIB+    65536)
(def +LSC-DEFAULT-PREFETCH-US+    120)
(def +LSC-DEFAULT-COMPUTE-US+     220)

;; Pure half-open span disjointness predicate: `[a-start, a-end) ∩ [b-start, b-end) = ∅`.
(def (layer-spans-disjoint? (a-start : :fixnum) (a-end : :fixnum)
                            (b-start : :fixnum) (b-end : :fixnum)) => :boolean
  (or (fx<= a-end a-start)
      (fx<= b-end b-start)
      (fx<= a-end b-start)
      (fx<= b-end a-start)))

(def (layer-slice-prefetch-disjoint? (active-start : :fixnum) (active-end : :fixnum)
                                     (prefetch-start : :fixnum) (prefetch-end : :fixnum)) => :boolean
  (and (fx< active-start active-end)
       (fx< prefetch-start prefetch-end)
       (layer-spans-disjoint? active-start active-end prefetch-start prefetch-end)))

(def (layer-slice-evict-core-safe? (evict-start : :fixnum) (evict-end : :fixnum)
                                   (core-start : :fixnum) (core-end : :fixnum)) => :boolean
  (if (or (fx<= evict-end evict-start) (fx<= core-end core-start))
    #t
    (layer-spans-disjoint? evict-start evict-end core-start core-end)))

(defstruct layer-stream-coherency-coord
  ((store                   : lowmem-energy-store)
   (closed-b                : :t)
   (slices-admitted-b       : :t)
   (prefetch-overlap-blk-b  : :t)
   (core-clobber-blk-b      : :t)
   (pingpong-fence-blk-b    : :t)
   (closed-rejects-b        : :t))
  final: #t transparent: #t)

(def (layer-stream-coord-create (store-opt #f)) => layer-stream-coherency-coord
  (let ((st (if (lowmem-energy-store? store-opt)
              store-opt
              (lowmem-store-create
                +KEYLESS-RAM-CAP-KIB+
                (memory-governor-pressure->thermal-cap-mw (gov-policy-pressure-code))))))
    (make-layer-stream-coherency-coord
      st
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (layer-stream-closed? (coord : layer-stream-coherency-coord)) => :boolean
  (or (fx= (atomic-fxbox-ref (layer-stream-coherency-coord-closed-b coord) (memory-order acquire)) 1)
      (lowmem-closed? (layer-stream-coherency-coord-store coord))))

(def (layer-stream-close! (coord : layer-stream-coherency-coord)) => :boolean
  (let ((first? (fx= (atomic-fxbox-swap!
                       (layer-stream-coherency-coord-closed-b coord) 1 (memory-order acquire-release))
                     0)))
    (lowmem-close! (layer-stream-coherency-coord-store coord))
    first?))

(def (layer-stream-all-safe? (coord : layer-stream-coherency-coord)) => :boolean
  (and (not (layer-stream-closed? coord))
       (lowmem-safe? (layer-stream-coherency-coord-store coord))))

;; Admit a live cold-layer transition through disjoint-span, pinned-core,
;; generation-fenced ping-pong, working-set, I/O-hiding, and thermal gates.
;; Returns `(values admitted? reason status-or-island)`.
(def (layer-stream-admit-slice-transition!
       (coord : layer-stream-coherency-coord)
       (active-start : :fixnum)
       (active-end : :fixnum)
       (prefetch-start : :fixnum)
       (prefetch-end : :fixnum)
       (evict-start : :fixnum := 0)
       (evict-end : :fixnum := 0)
       (core-start : :fixnum := 0)
       (core-end : :fixnum := 0)
       (target-slot : :fixnum := -1)
       (target-gen : :fixnum := -1)
       (layer-kib : :fixnum := +LSC-DEFAULT-LAYER-KIB+)
       (prefetch-us : :fixnum := +LSC-DEFAULT-PREFETCH-US+)
       (compute-us : :fixnum := +LSC-DEFAULT-COMPUTE-US+)
       (k-ops : :fixnum := 64))
  (cond
    ((layer-stream-closed? coord)
     (atomic-fxbox-fetch-add! (layer-stream-coherency-coord-closed-rejects-b coord) 1 (memory-order relaxed))
     (values #f 'coord-closed +LOWMEM-STATUS-CLOSED+))
    ((and (fx< prefetch-start prefetch-end)
          (not (layer-slice-prefetch-disjoint? active-start active-end prefetch-start prefetch-end)))
     (atomic-fxbox-fetch-add! (layer-stream-coherency-coord-prefetch-overlap-blk-b coord) 1 (memory-order relaxed))
     (values #f 'prefetch-overlaps-active-slice +LOWMEM-STATUS-REJECT-SLOT-CLOBBER+))
    ((not (layer-slice-evict-core-safe? evict-start evict-end core-start core-end))
     (atomic-fxbox-fetch-add! (layer-stream-coherency-coord-core-clobber-blk-b coord) 1 (memory-order relaxed))
     (values #f 'evict-overlaps-pinned-core +LOWMEM-STATUS-REJECT-SLOT-CLOBBER+))
    (else
     (let ((st    (layer-stream-coherency-coord-store coord))
           (auto? (and (fx< target-slot 0) (fx< target-gen 0))))
       (let lp ((attempt 0))
         (let* ((tslot (if (fx>= target-slot 0) target-slot (lowmem-stream-write-slot-fast st)))
                (tgen  (if (fx>= target-gen 0) target-gen (lowmem-stream-write-gen-fast st)))
                (res   (lowmem-admit-step-fast!
                         st
                         1 #f #f (fx+ (fx* active-start 31) active-end)
                         40 4 2
                         k-ops 0 1 128
                         tslot tgen layer-kib prefetch-us compute-us)))
           (cond
             ((fx>= res 0)
              (atomic-fxbox-fetch-add! (layer-stream-coherency-coord-slices-admitted-b coord) 1 (memory-order relaxed))
              (values #t 'slice-admitted res))
             ((and auto?
                   (fx= res +LOWMEM-STATUS-REJECT-SLOT-CLOBBER+)
                   (fx< attempt 8)
                   (not (layer-stream-closed? coord)))
              (thread-yield!)
              (lp (fx+ attempt 1)))
             (else
              (atomic-fxbox-fetch-add! (layer-stream-coherency-coord-pingpong-fence-blk-b coord) 1 (memory-order relaxed))
              (values #f 'pingpong-or-envelope-blocked res)))))))))

(def (layer-stream-coord-telemetry (coord : layer-stream-coherency-coord))
  (let ((st (layer-stream-coherency-coord-store coord)))
    (list (cons 'slices-admitted          (atomic-fxbox-ref (layer-stream-coherency-coord-slices-admitted-b coord) (memory-order acquire)))
          (cons 'prefetch-overlap-blocks  (atomic-fxbox-ref (layer-stream-coherency-coord-prefetch-overlap-blk-b coord) (memory-order acquire)))
          (cons 'core-clobber-blocks      (atomic-fxbox-ref (layer-stream-coherency-coord-core-clobber-blk-b coord) (memory-order acquire)))
          (cons 'pingpong-fence-blocks    (atomic-fxbox-ref (layer-stream-coherency-coord-pingpong-fence-blk-b coord) (memory-order acquire)))
          (cons 'closed-rejects           (atomic-fxbox-ref (layer-stream-coherency-coord-closed-rejects-b coord) (memory-order acquire)))
          (cons 'stream-layer-idx         (lowmem-stream-layer-fast st))
          (cons 'stream-read-slot         (lowmem-stream-read-slot-fast st))
          (cons 'stream-write-slot        (lowmem-stream-write-slot-fast st))
          (cons 'stream-read-gen          (lowmem-stream-read-gen-fast st))
          (cons 'stream-write-gen         (lowmem-stream-write-gen-fast st))
          (cons 'thermal-cap-mw           (lowmem-thermal-cap-fast st))
          (cons 'seqlock-version          (lowmem-seqlock-version st))
          (cons 'closed?                  (layer-stream-closed? coord))
          (cons 'safe?                    (lowmem-safe? st)))))

;; Process-default coherency coordinator (paired with memory-governor thermal coupling).
(def %lsc-default-mu (make-mutex 'layer-stream-default-coord))
(def %lsc-default-coord-box
  (let ((c (layer-stream-coord-create #f)))
    (memory-governor-bind-lowmem-store! (layer-stream-coherency-coord-store c))
    (make-atomic-box c)))

(def (layer-stream-default-coord) => layer-stream-coherency-coord
  (:- (atomic-box-ref %lsc-default-coord-box (memory-order acquire))
      layer-stream-coherency-coord))

(def (layer-stream-reset-default-coord!) => layer-stream-coherency-coord
  (:- (with-owned-mutex-wait %lsc-default-mu
        (let ((old  (layer-stream-default-coord))
              (next (layer-stream-coord-create #f)))
          (atomic-box-set! %lsc-default-coord-box next (memory-order release))
          (memory-governor-bind-lowmem-store! (layer-stream-coherency-coord-store next))
          (layer-stream-close! old)
          next))
      layer-stream-coherency-coord))

;; Thread-safe immutable-list backend eligibility registry (wait-free acquire read).
(def %lsc-backends-mu  (make-mutex 'layer-stream-backends))
(def %lsc-backends-box (make-atomic-box '("metal" "cpu" "cuda")))

(def (layer-stream-register-backend! (backend-name : :string)) => :void
  (when (and (string? backend-name) (fx> (string-length backend-name) 0))
    (with-owned-mutex-wait %lsc-backends-mu
      (let ((cur (:- (atomic-box-ref %lsc-backends-box (memory-order acquire)) :list)))
        (unless (member backend-name cur)
          (atomic-box-set! %lsc-backends-box (cons backend-name cur) (memory-order release))))))
  (void))

(def (layer-stream-backend-supported? (backend-name : :string)) => :boolean
  (if (and (string? backend-name)
           (member backend-name (:- (atomic-box-ref %lsc-backends-box (memory-order acquire)) :list)))
    #t
    #f))

;; Atomic continuation-scheduler handoff closing replaced schedulers deterministically.
(def %lsc-sched-mu          (make-mutex 'layer-stream-live-sched))
(def %lsc-sched-box         (make-atomic-box (create-kont-fiber-scheduler 'kont-live-layer-slice-prompt)))
(def %lsc-sched-swaps-b     (make-atomic-fxbox 0))
(def %lsc-sched-closed-b    (make-atomic-fxbox 0))

(def (layer-stream-active-scheduler) => kont-fiber-scheduler
  (:- (atomic-box-ref %lsc-sched-box (memory-order acquire))
      kont-fiber-scheduler))

(def (layer-stream-swap-scheduler! (prompt-sym : :symbol := 'kont-live-layer-slice-prompt)) => kont-fiber-scheduler
  (let ((old
         (with-owned-mutex-wait %lsc-sched-mu
           (let ((prev (layer-stream-active-scheduler))
                 (next (create-kont-fiber-scheduler prompt-sym)))
             (atomic-box-set! %lsc-sched-box next (memory-order release))
             (atomic-fxbox-fetch-add! %lsc-sched-swaps-b 1 (memory-order relaxed))
             prev))))
    (when (kont-fiber-scheduler? old)
      (smp-exec-continuation-scheduler-close! old)
      (atomic-fxbox-fetch-add! %lsc-sched-closed-b 1 (memory-order relaxed)))
    (layer-stream-active-scheduler)))

(def (layer-stream-scheduler-swaps) => :fixnum
  (atomic-fxbox-ref %lsc-sched-swaps-b (memory-order acquire)))

(def (layer-stream-replaced-schedulers-closed) => :fixnum
  (atomic-fxbox-ref %lsc-sched-closed-b (memory-order acquire)))

;; 128B Isolated `Std.Telemetry` Sink & Collector
(def default-layer-stream-telemetry-sink
  (make-still-telemetry-sink
    12
    '(lsc-slices-admitted
      lsc-prefetch-overlap-blocks
      lsc-core-clobber-blocks
      lsc-pingpong-fence-blocks
      lsc-scheduler-swaps
      lsc-replaced-schedulers-closed)))

(.def (LayerStreamTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'layer-stream-coherency-telemetry
  implementation-name: 'pingpong-disjoint-layer-stream-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-layer-stream-telemetry-sink
  coord:               #f)

(defmethod/tracked (telemetry-collect (self (prototype LayerStreamTelemetryCollector.)))
  (qualifier policy-append)
  (let* ((c    (let ((v (.@ self coord)))
                 (if (layer-stream-coherency-coord? v) v (layer-stream-default-coord))))
         (adm  (atomic-fxbox-ref (layer-stream-coherency-coord-slices-admitted-b c) (memory-order acquire)))
         (pov  (atomic-fxbox-ref (layer-stream-coherency-coord-prefetch-overlap-blk-b c) (memory-order acquire)))
         (cbl  (atomic-fxbox-ref (layer-stream-coherency-coord-core-clobber-blk-b c) (memory-order acquire)))
         (pbl  (atomic-fxbox-ref (layer-stream-coherency-coord-pingpong-fence-blk-b c) (memory-order acquire)))
         (swp  (layer-stream-scheduler-swaps))
         (cls  (layer-stream-replaced-schedulers-closed))
         (sink (.@ self telemetry-sink)))
    (when (still-telemetry-sink? sink)
      (telemetry-sink-record-slot! sink 0 adm)
      (telemetry-sink-record-slot! sink 1 pov)
      (telemetry-sink-record-slot! sink 2 cbl)
      (telemetry-sink-record-slot! sink 3 pbl)
      (telemetry-sink-record-slot! sink 4 swp)
      (telemetry-sink-record-slot! sink 5 cls))
    (list (make-metric-entry 'layer-stream-slices-admitted 1 adm 0 adm)
          (make-metric-entry 'layer-stream-prefetch-overlap-blocks 1 pov 0 pov)
          (make-metric-entry 'layer-stream-core-clobber-blocks 1 cbl 0 cbl)
          (make-metric-entry 'layer-stream-pingpong-fence-blocks 1 pbl 0 pbl))))

;; Tracked CLOS-MOP Layer Stream Coherency Engine Prototype
(.def (LayerStreamCoherencyEngine. self [AlgorithmEngineBase.])
  feature-name:        'layer-stream-coherency
  implementation-name: 'generation-fenced-pingpong-disjoint-layer-stream
  zero-ffi?:           #t
  zero-ulp-exact?:     #t)

(defmethod/tracked (engine-contract-admissible? (eng (prototype LayerStreamCoherencyEngine.)) ctx)
  (qualifier contract-and)
  (let* ((p (and (list? ctx) (assq 'coord ctx)))
         (c (if (and p (layer-stream-coherency-coord? (cdr p)))
              (cdr p)
              (layer-stream-default-coord))))
    (layer-stream-all-safe? c)))

(defmethod/tracked (engine-capabilities (eng (prototype LayerStreamCoherencyEngine.)))
  (qualifier policy-append)
  '(generation-fenced-pingpong-streaming
    disjoint-lookahead-prefetch-guard
    pinned-core-eviction-immunity
    synchronized-backend-registry
    deterministic-scheduler-handoff-close))

(defmethod/tracked (engine-specialize (eng (prototype LayerStreamCoherencyEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  (list (cons 'mode 'zero-swap-pingpong-layer-stream)
        (cons 'pressure-code (gov-policy-pressure-code))
        (cons 'thermal-cap-mw (memory-governor-pressure->thermal-cap-mw (gov-policy-pressure-code)))))

(defmethod/tracked (engine-specialize (eng (prototype LayerStreamCoherencyEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-zero-swap-stream)
        (cons 'thermal-cap-mw (memory-governor-pressure->thermal-cap-mw (gov-policy-pressure-code)))))

(defmethod/tracked (engine-specialize (eng (prototype LayerStreamCoherencyEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'recurrent-core-protected-layer-stream)
        (cons 'thermal-cap-mw (memory-governor-pressure->thermal-cap-mw (gov-policy-pressure-code)))))

;; Composable SRFI-226 `Std.Pipelines` Layer Stream Coherency Stage
(define-pipeline-stage LayerStreamCoherencyStage. (GuardStageMixin.)
  (feature: 'layer-stream-coherency-stage)
  (implementation: 'disjoint-span-and-pingpong-admission-stage)
  (stage-name: 'layer-stream-coherency)
  (guard: (ctx)
    (engine-contract-admissible? LayerStreamCoherencyEngine. ctx))
  (step: (ctx _escape!)
    (let* ((p  (and (list? ctx) (assq 'coord ctx)))
           (c  (if (and p (layer-stream-coherency-coord? (cdr p)))
                 (cdr p)
                 (layer-stream-default-coord)))
           (qp (and (list? ctx) (assq 'slice-request ctx)))
           (q  (and qp (cdr qp))))
      (if (and (list? q) (fx>= (length q) 8))
        (let-values (((ok? reason res)
                      (layer-stream-admit-slice-transition!
                        c
                        (list-ref q 0) (list-ref q 1)
                        (list-ref q 2) (list-ref q 3)
                        (list-ref q 4) (list-ref q 5)
                        (list-ref q 6) (list-ref q 7))))
          (telemetry-sink-record-slot! default-layer-stream-telemetry-sink (if ok? 0 3) 1)
          (cons (cons 'layer-stream-result (list ok? reason res)) ctx))
        ctx))))

(define-composed-pipeline LayerStreamCoherencyPipeline.
  (feature: 'layer-stream-coherency-pipeline)
  (implementation: 'srfi226-layer-stream-coherency-pipeline)
  (stages: LayerStreamCoherencyStage.))

(def (run-layer-stream-coherency-pipeline!
       (ctx : :list)
       (regime : :t := ServingRegimeBase.)
       (sink : still-telemetry-sink := default-layer-stream-telemetry-sink))
  (run-pipeline-stages
    (list LayerStreamCoherencyStage.)
    ctx
    regime: regime
    telemetry-sink: sink))
