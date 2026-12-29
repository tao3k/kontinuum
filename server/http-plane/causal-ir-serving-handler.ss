;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   CausalIrServingBridge
;;;
;;; Public facade for the modular Bi-Temporal Causal IR
;;; Live Serving Bridge (`causal-ir-serving-{codec,state,executor,bridge}.ss`).
;;; Converges all concurrency directly onto native Gerbil `:std/sync/atomic`
;;; & `:std/sync/mutex-guard`, eagerly materializes POO slots for Actor-Fanout
;;; safety, and provides tracked CLOS-MOP `CausalIrServingBridgeEngine.`,
;;; `CausalIrServingTelemetryCollector.`, and `CausalIrServingPipeline.`.
;;; Pure-Scheme, ZERO C/FFI, ZERO `Any`, ZERO direct MOP import.

(import (only-in :clan/poo/object .cc .def .mix .ref force-object)
        (only-in :clan/poo/type define-type Record Function. Symbol Object Exactly element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-codec
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-state
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-executor)

(export
  ;; Re-export all modular codec, state, and device executor symbols
  (import: :tao3k/kontinuum/server/http-plane/causal-ir-serving-codec)
  (import: :tao3k/kontinuum/server/http-plane/causal-ir-serving-state)
  (import: :tao3k/kontinuum/server/http-plane/causal-ir-serving-executor)
  ;; Sealed POO contract & derivation
  CausalIRServingBridgeContract
  derive-causal-ir-serving-bridge
  CausalIRServingBridge.
  ;; Tracked CLOS-MOP engine, telemetry collector, and composed serving pipeline
  causal-ir-serving-bridge-spec-admissible?
  CausalIrServingBridgeEngine.
  CausalIrServingTelemetryCollector.
  CausalIrValidateStage.
  CausalIrPlanStage.
  CausalIrServingPipeline.)

(declare (block) (standard-bindings) (extended-bindings))

(def (%materialize-bridge-slots! obj)
  (.ref obj 'bridge-id)
  (.ref obj 'zero-ffi?)
  (.ref obj 'zero-external-smt?)
  (.ref obj 'world-for-runtime)
  (.ref obj 'reset-world!)
  obj)

;; Native `:clan/poo/type` sealed contract (ZERO `Any`, ZERO C/FFI).
(define-type CausalIRServingBridgeContract
  (.cc (Record bridge-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               zero-external-smt?: [(Exactly #t)]
               world-for-runtime: [(.cc Function. inputs: [Object] outputs: [CausalWorldType])]
               reset-world!: [(.cc Function. inputs: [Object] outputs: [CausalWorldType])])
       identity: 'server/http-plane/causal-ir-serving-handler-contract
       sealed: #t))

(.def CausalIRServingBridge.
  bridge-id: 'bitemporal-causal-ir-live-serving-bridge
  zero-ffi?: #t
  zero-external-smt?: #t
  world-for-runtime: causal-ir-world-for-runtime
  reset-world!: (lambda (rt) (causal-ir-reset-world-for-runtime! rt)))

(%materialize-bridge-slots! CausalIRServingBridge.)

(def (derive-causal-ir-serving-bridge (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides CausalIRServingBridge.)))
    (unless (element? CausalIRServingBridgeContract derived)
      (error "derive-causal-ir-serving-bridge: derived object violates sealed contract" derived))
    (%materialize-bridge-slots! derived)))

(def (%alist-ref alist key default)
  (let ((p (and (list? alist) (assq key alist))))
    (if p (cdr p) default)))

(def (causal-ir-serving-bridge-spec-admissible? ctx) => :boolean
  (and (list? ctx)
       (let ((cir   (%alist-ref ctx 'cir #f))
             (prose (%alist-ref ctx 'user-prose "")))
         (and (hash-table? cir)
              (string? prose)
              (let-values (((ok? _reason) (causal-ir-validate-request-bounds cir prose)))
                (and ok? #t))))))

(.def (CausalIrServingBridgeEngine. self [AlgorithmEngineBase.])
  feature-name:        'causal-ir-serving-bridge-sync-lifecycle
  implementation-name: 'native-sync-causal-ir-serving-bridge-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard)
  validate-bounds:     causal-ir-validate-request-bounds
  world-for-runtime:   causal-ir-world-for-runtime
  reset-world!:        causal-ir-reset-world-for-runtime!
  shutdown-runtime!:   causal-ir-shutdown-runtime!)

(defmethod/tracked (engine-contract-admissible? (eng (prototype CausalIrServingBridgeEngine.)) ctx)
  (qualifier contract-and)
  (causal-ir-serving-bridge-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype CausalIrServingBridgeEngine.)))
  (qualifier policy-append)
  '(native-sync-owned-mutex-guard
    exact-once-atomic-lifecycle-and-slot-release
    bounded-fifo-runtime-registry
    fail-closed-payload-bounds-and-interval-firewall
    wait-free-atomic-telemetry
    unwind-safe-sse-termination
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype CausalIrServingBridgeEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-causal-ir-serving-bridge)
        (cons 'raw-mutex-sites 0)
        (cons 'default-max-runtimes +cir-default-max-runtimes+)
        (cons 'max-facts +cir-max-facts+)
        (cons 'max-actions +cir-max-actions+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype CausalIrServingBridgeEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-causal-ir-serving-bridge)
        (cons 'raw-mutex-sites 0)
        (cons 'default-max-runtimes +cir-default-max-runtimes+)
        (cons 'max-facts +cir-max-facts+)
        (cons 'max-actions +cir-max-actions+)
        (cons 'native-sync-convergence? #t)))

(.def (CausalIrServingTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'causal-ir-serving-bridge-telemetry
  implementation-name: 'atomic-causal-ir-serving-bridge-telemetry-collector
  collect:             (lambda (_ctx) (causal-ir-bridge-telemetry-snapshot)))

(define-pipeline-stage CausalIrValidateStage. (GuardStageMixin.)
  (feature: 'causal-ir-validate-stage)
  (implementation: 'guard-stage-fail-closed-payload-bounds)
  (stage-name: 'causal-ir-validate)
  (guard: (ctx)
    (causal-ir-serving-bridge-spec-admissible? ctx))
  (step: (ctx _escape!)
    (let* ((cir   (%alist-ref ctx 'cir #f))
           (vt    (cir-int (json-get cir "vt") 1000))
           (ecap  (cir-finite-nonneg-real (json-get cir "egress_cap") 10.0)))
      (cons (cons 'validated? #t)
            (cons (cons 'vt vt)
                  (cons (cons 'egress-cap ecap) ctx))))))

(define-pipeline-stage CausalIrPlanStage. (GuardStageMixin.)
  (feature: 'causal-ir-plan-stage)
  (implementation: 'guard-stage-zero-gpu-action-dag-plan)
  (stage-name: 'causal-ir-plan)
  (guard: (ctx)
    (and (%alist-ref ctx 'validated? #f)
         (causal-world? (%alist-ref ctx 'world #f))))
  (step: (ctx _escape!)
    (let* ((w     (%alist-ref ctx 'world #f))
           (cir   (%alist-ref ctx 'cir #f))
           (vt    (%alist-ref ctx 'vt 1000))
           (ecap  (%alist-ref ctx 'egress-cap 10.0))
           (raw-a (json-get cir "actions"))
           (acts  (if (list? raw-a) (filter causal-action? (map cir-parse-action raw-a)) '())))
      (let-values (((_lrep _dist _steps spoofs) (cir-apply-world-mutations! w cir)))
        (let ((plan (causal-plan-action-dag w acts vt ecap)))
          `((plan-status             . ,(causal-dag-plan-status plan))
            (bound-world-epoch       . ,(causal-dag-plan-bound-world-epoch plan))
            (waves                   . ,(causal-dag-plan-waves plan))
            (pruned-unsat-count      . ,(length (causal-dag-plan-conflict-set plan)))
            (resource-spoofs-blocked . ,spoofs)))))))

(define-composed-pipeline CausalIrServingPipeline.
  (feature: 'causal-ir-serving-composed-pipeline)
  (implementation: 'validate-and-plan-guarded-causal-ir-pipeline)
  (stages: CausalIrValidateStage. CausalIrPlanStage.))

(for-each force-object
          (list CausalIRServingBridge.
                CausalIrServingBridgeEngine.
                CausalIrServingTelemetryCollector.))
