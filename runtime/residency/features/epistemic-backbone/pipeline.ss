;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
;;; Feature:   Twelve-Engine Epistemic Execution Backbone 128B `still` Telemetry
;;;            Collector, Tracked CLOS-MOP Engine Registration, and Composable
;;;            SRFI-226 Lattice-to-Depth/Energy/Silicon Pipeline Stages.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO C/FFI
;;; imports, ZERO `Any`, ZERO spin-wait loops.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        "types.ss"
        "backbone.ss")

(export
  (import: "types.ss")
  (import: "backbone.ss")
  default-epistemic-backbone-telemetry-sink
  EpistemicBackboneTelemetryCollector.
  EpistemicExecutionBackboneEngine.
  EpistemicLatticeProjectionStage.
  DepthEnergySiliconGovernanceStage.
  EpistemicBackbonePipeline.
  run-epistemic-backbone-pipeline!)

;; 128B Isolated `Std.Telemetry` Sink & Collector
(def default-epistemic-backbone-telemetry-sink
  (make-still-telemetry-sink
    8
    '(backbone-pipeline-runs
      backbone-lattice-zero-gpu-hits
      backbone-depth-exit-admits
      backbone-lowmem-stream-admits
      backbone-guard-rejects)))

(.def (EpistemicBackboneTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'epistemic-execution-backbone-telemetry
  implementation-name: 'still-slab-twelve-engine-backbone-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-epistemic-backbone-telemetry-sink)

;; Tracked CLOS-MOP Twelve-Engine Backbone Prototype (`AlgorithmEngineBase.`)
(.def (EpistemicExecutionBackboneEngine. self [AlgorithmEngineBase.])
  feature-name:        'epistemic-execution-backbone
  implementation-name: 'twelve-engine-still-slab-lattice-algebra-fabric-and-silicon-backbone
  zero-ffi?:           #t
  zero-ulp-exact?:     #t
  backed-engines:      +EEB-BACKED-ENGINES+)

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicExecutionBackboneEngine.)) ctx)
  (qualifier contract-and)
  (let* ((p  (and (list? ctx) (assq 'backbone ctx)))
         (bb (and p (cdr p))))
    (if (epistemic-execution-backbone? bb)
      (epistemic-backbone-all-engines-safe? bb)
      #t)))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicExecutionBackboneEngine.)))
  (qualifier policy-append)
  '(lock-free-plane-a-seqlock-arena
    epistemic-lattice-supersession-fence
    margin-certified-depth-adaptive-exit
    constant-memory-keyless-folding
    asymmetric-silicon-energy-lowering
    zero-swap-ping-pong-streaming
    quadruple-epoch-silicon-and-residual-fence
    epistemic-state-algebra-superposition-and-right-affine
    keyed-hmac-tenant-spine-isolation
    epistemic-fabric-governor-conserved-burn-and-replay-firewall
    twelve-engine-still-slab-closure))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicExecutionBackboneEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  (list (cons 'mode 'twelve-engine-epistemic-lattice-algebra-fabric-and-silicon)
        (cons 'backed-engines +EEB-BACKED-ENGINES+)
        (cons 'quadruple-epoch-fence? #t)
        (cons 'hmac-domain-isolated? #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicExecutionBackboneEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-depth-exit-and-lowmem-stream)
        (cons 'backed-engines +EEB-BACKED-ENGINES+)
        (cons 'quadruple-epoch-fence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicExecutionBackboneEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'recurrent-barrier-guarded-depth-and-folding)
        (cons 'backed-engines +EEB-BACKED-ENGINES+)
        (cons 'quadruple-epoch-fence? #t)))

;; Composable SRFI-226 `Std.Pipelines` Backbone Stages
(def (%backbone-emit-slot! ctx idx val)
  (let ((cap (and (list? ctx) (let ((p (assq 'telemetry-cap ctx))) (and p (cdr p))))))
    (if cap
      (record-telemetry-slot! cap idx val)
      (telemetry-sink-record-slot! default-epistemic-backbone-telemetry-sink idx val))))

(define-pipeline-stage EpistemicLatticeProjectionStage. (ShortCircuitStageMixin.)
  (feature: 'epistemic-lattice-projection-stage)
  (implementation: 'zero-gpu-symbolic-escape-short-circuit-stage)
  (stage-name: 'epistemic-lattice-projection)
  (guard: (ctx)
    (let ((ok? (engine-contract-admissible? EpistemicExecutionBackboneEngine. ctx)))
      (unless ok? (%backbone-emit-slot! ctx 4 1))
      ok?))
  (step: (ctx escape!)
    (let* ((bb   (and (list? ctx) (let ((p (assq 'backbone ctx))) (and p (cdr p)))))
           (proj (and (list? ctx) (let ((p (assq 'lattice-projection ctx))) (and p (cdr p))))))
      (if (and (epistemic-execution-backbone? bb) (delc-turn-projection? proj))
        (let ((verdict (epistemic-backbone-observe-lattice-turn! bb proj)))
          (if (eq? verdict 'zero-gpu-symbolic-closure)
            (begin
              (%backbone-emit-slot! ctx 1 1)
              (escape! (list (cons 'mode 'zero-gpu-symbolic-closure)
                             (cons 'answer (delc-turn-projection-zero-gpu-cnl proj))
                             (cons 'gpu-invoked? #f))))
            (cons (cons 'lattice-verdict verdict) ctx)))
        ctx))))

(define-pipeline-stage DepthEnergySiliconGovernanceStage. (GuardStageMixin.)
  (feature: 'depth-energy-silicon-governance-stage)
  (implementation: 'mcde-and-lowmem-energy-stream-stage)
  (stage-name: 'depth-energy-silicon-governance)
  (guard: (ctx)
    (engine-contract-admissible? EpistemicExecutionBackboneEngine. ctx))
  (step: (ctx _escape!)
    (let* ((bb (and (list? ctx) (let ((p (assq 'backbone ctx))) (and p (cdr p)))))
           (q  (and (list? ctx) (let ((p (assq 'depth-query ctx))) (and p (cdr p))))))
      (if (and (epistemic-execution-backbone? bb) (list? q) (fx>= (length q) 8))
        (let-values (((ok? verdict v1 v2)
                      (epistemic-backbone-certify-depth-and-stream!
                        bb
                        (list-ref q 0) (list-ref q 1) (list-ref q 2)
                        (list-ref q 3) (list-ref q 4) (list-ref q 5)
                        (list-ref q 6) (list-ref q 7))))
          (when ok?
            (%backbone-emit-slot! ctx (if (eq? verdict 'mcde-halted-zero-swap-stream) 2 3) 1))
          (cons (cons 'depth-stream-result (list ok? verdict v1 v2)) ctx))
        ctx))))

(define-composed-pipeline EpistemicBackbonePipeline.
  (feature: 'epistemic-execution-backbone-pipeline)
  (implementation: 'srfi226-lattice-to-depth-energy-silicon-pipeline)
  (stages: EpistemicLatticeProjectionStage.
           DepthEnergySiliconGovernanceStage.))

(def (run-epistemic-backbone-pipeline! (ctx : :list)
                                       (regime : :t := ServingRegimeBase.)
                                       (sink : still-telemetry-sink := default-epistemic-backbone-telemetry-sink))
  (telemetry-sink-record-slot! sink 0 1)
  (run-pipeline-stages
    (list EpistemicLatticeProjectionStage. DepthEnergySiliconGovernanceStage.)
    ctx
    regime: regime
    telemetry-sink: sink))
