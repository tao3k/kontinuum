;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StandardServingProtocol
;;;
;;; Backwards-compatible public facade for the modular Standard Serving Protocol
;;; (`standard-serving-{codec,state,routes,protocol}.ss`). Converges all
;;; concurrency directly onto native Gerbil `:std/sync/atomic` and
;;; `:std/sync/mutex-guard`, eagerly materializes POO slots for Actor-Fanout safety,
;;; and exposes tracked `StandardServingProtocolEngine.`,
;;; `StandardServingTelemetryCollector.`, and `StandardServingPipeline.`.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO C/FFI, ZERO `Any`.

(export
  ;; Re-export modular codec, state controller, and HTTP route dispatcher
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-codec)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-state)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-routes)
  ;; Original public POO & contract exports
  MeshStandardServingProtocol.
  standard-serving-protocol-contract-admitted?
  ;; Tracked CLOS-MOP engine, telemetry collector, and composed serving pipeline
  standard-serving-protocol-spec-admissible?
  StandardServingProtocolEngine.
  StandardServingTelemetryCollector.
  StandardServingValidateStage.
  StandardServingAdmissionStage.
  StandardServingPipeline.)

(import (only-in :clan/poo/object .def .@ .ref)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-routes)

(declare (block) (standard-bindings) (extended-bindings))

(def (%materialize-protocol-slots! obj)
  (.ref obj 'cache-engine)
  (.ref obj 'role)
  (.ref obj 'zero-ffi?)
  (.ref obj 'native-sync-convergence?)
  obj)

(.def (MeshStandardServingProtocol. self)
  cache-engine:            'emmu-cache
  role:                    'standard-serving-protocol-convergence
  zero-ffi?:               #t
  native-sync-convergence?: #t)

(%materialize-protocol-slots! MeshStandardServingProtocol.)

(def (standard-serving-protocol-contract-admitted?
      native-only planes-disjoint resp-crud-ok same-hit xm-transfer fork-cnt xtenant-404
      crashes deadlocks sleep-wake-200 sleep-503 sglang-ctrl-200 ctrl-nonadm-403
      gie-metrics conc-503 admin-ten-200 rfc8594-hdr rec-sys disk-gguf
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint resp-crud-ok same-hit xm-transfer fork-cnt xtenant-404
                      crashes deadlocks sleep-wake-200 sleep-503 sglang-ctrl-200 ctrl-nonadm-403
                      gie-metrics conc-503 admin-ten-200 rfc8594-hdr rec-sys disk-gguf
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    ((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) standard-serving-protocol-admitted?) v)))

(def (standard-serving-protocol-spec-admissible? ctx) => :boolean
  (and (list? ctx)
       (let ((obj       (standard-alist-ref ctx 'obj #f))
             (prompt    (standard-alist-ref ctx 'prompt ""))
             (prev-id   (standard-alist-ref ctx 'prev-id ""))
             (cache-key (standard-alist-ref ctx 'cache-key "")))
         (let-values (((ok? _reason)
                       (standard-protocol-validate-response-request
                         obj prompt prev-id cache-key)))
           (and ok? #t)))))

(.def (StandardServingProtocolEngine. self [AlgorithmEngineBase.])
  feature-name:        'standard-serving-protocol-sync-lifecycle
  implementation-name: 'native-sync-standard-serving-protocol-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard)
  validate-request:    standard-protocol-validate-response-request
  validate-id:         standard-protocol-valid-response-id?
  sleep-snapshot:      standard-sleep-state-snapshot
  telemetry-snapshot:  standard-protocol-telemetry-snapshot)

(defmethod/tracked (engine-contract-admissible? (eng (prototype StandardServingProtocolEngine.)) ctx)
  (qualifier contract-and)
  (standard-serving-protocol-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype StandardServingProtocolEngine.)))
  (qualifier policy-append)
  '(native-sync-owned-mutex-guard
    tear-free-packed-atomic-sleep-state
    exact-once-tenant-concurrency-permit-cas
    bounded-fifo-response-store-eviction
    defense-in-depth-control-plane-admin-guard
    fail-closed-payload-and-response-id-firewall
    wait-free-atomic-telemetry
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype StandardServingProtocolEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-standard-serving-protocol)
        (cons 'raw-mutex-sites 0)
        (cons 'default-max-responses +standard-default-max-responses+)
        (cons 'max-output-tokens +standard-max-output-tokens+)
        (cons 'max-prompt-bytes +standard-max-prompt-bytes+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype StandardServingProtocolEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-standard-serving-protocol)
        (cons 'raw-mutex-sites 0)
        (cons 'default-max-responses +standard-default-max-responses+)
        (cons 'max-output-tokens +standard-max-output-tokens+)
        (cons 'max-prompt-bytes +standard-max-prompt-bytes+)
        (cons 'native-sync-convergence? #t)))

(.def (StandardServingTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'standard-serving-protocol-telemetry
  implementation-name: 'atomic-standard-serving-protocol-telemetry-collector
  collect:             (lambda (ctx)
                         (let ((gw (standard-alist-ref ctx 'gw #f)))
                           (if gw
                             (standard-protocol-telemetry-snapshot gw)
                             '((sleeping . #f) (sleep-level . 0) (sleep-epoch . 0))))))

(define-pipeline-stage StandardServingValidateStage. (GuardStageMixin.)
  (feature: 'standard-serving-validate-stage)
  (implementation: 'guard-stage-fail-closed-request-and-id-firewall)
  (stage-name: 'standard-serving-validate)
  (guard: (ctx)
    (standard-serving-protocol-spec-admissible? ctx))
  (step: (ctx _escape!)
    (let* ((obj       (standard-alist-ref ctx 'obj #f))
           (raw-model (or (and (hash-table? obj) (hash-get obj "model"))
                          (standard-default-model-id)))
           (model     (standard-canonical-model raw-model)))
      (cons (cons 'validated? #t)
            (cons (cons 'canonical-model model) ctx)))))

(define-pipeline-stage StandardServingAdmissionStage. (GuardStageMixin.)
  (feature: 'standard-serving-admission-stage)
  (implementation: 'guard-stage-tear-free-sleep-and-admin-admission)
  (stage-name: 'standard-serving-admit)
  (guard: (ctx)
    (let ((gw (standard-alist-ref ctx 'gw #f)))
      (and (standard-alist-ref ctx 'validated? #f)
           (or (not gw)
               (not (standard-alist-ref (standard-sleep-state-snapshot gw) 'sleeping #f))))))
  (step: (ctx _escape!)
    (let* ((gw   (standard-alist-ref ctx 'gw #f))
           (snap (if gw
                   (standard-sleep-state-snapshot gw)
                   '((sleeping . #f) (level . 0) (epoch . 0)))))
      `((admitted        . #t)
        (canonical-model . ,(standard-alist-ref ctx 'canonical-model (standard-default-model-id)))
        (sleep-epoch     . ,(standard-alist-ref snap 'epoch 0))))))

(define-composed-pipeline StandardServingPipeline.
  (feature: 'standard-serving-composed-pipeline)
  (implementation: 'validate-and-admit-standard-serving-pipeline)
  (stages: StandardServingValidateStage. StandardServingAdmissionStage.))
