;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   MeshGateway
;;;
;;; Backwards-compatible public facade for the modular dual-model OpenAI HTTP/SSE
;;; mesh serving gateway (`mesh-gateway-{codec,state,exec,routes}.ss` + facade).
;;; Converges all concurrency directly onto native Gerbil `:std/sync/atomic` and
;;; `:std/sync/mutex-guard`, eliminates unprotected EMMU mutex abandonment deadlocks,
;;; streams SSE chunks strictly outside `gpu-mutex`, enforces a bounded four-state
;;; CAS HTTP lifecycle, publishes tear-free immutable telemetry snapshots, validates
;;; inputs and feedback verdicts fail-closed, and exposes tracked CLOS-MOP
;;; `MeshGatewayEngine.`, `MeshGatewayTelemetryCollector.`, and `MeshGatewayPipeline.`.
;;; Pure-Scheme, ZERO raw mutex locking, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export
  ;; Re-export modular codec, state controller, executor, and HTTP route dispatcher
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-exec)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes)
  ;; Tracked CLOS-MOP engine, telemetry collector, and composed gateway pipeline
  mesh-gateway-spec-admissible?
  MeshGatewayEngine.
  MeshGatewayTelemetryCollector.
  MeshGatewayFirewallStage.
  MeshGatewayDispatchStage.
  MeshGatewayPipeline.)

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-exec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes)

(declare (block) (standard-bindings) (extended-bindings))

(def (mesh-gateway-spec-admissible? ctx) => :boolean
  (if (and (list? ctx)
           (let* ((ctrl    (mesh-gateway-alist-ref ctx 'ctrl #f))
                  (def-m   (and (mesh-gateway-ctrl? ctrl) (mesh-gateway-default-model-id ctrl)))
                  (model   (mesh-gateway-alist-ref ctx 'model (or def-m "configured-model")))
                  (sess    (mesh-gateway-alist-ref ctx 'session-id "default-session"))
                  (prompt  (mesh-gateway-alist-ref ctx 'prompt "hello"))
                  (verdict (mesh-gateway-alist-ref ctx 'verdict #f))
                  (max-tok (mesh-gateway-alist-ref ctx 'max-tokens 6))
                  (k-cap   (mesh-gateway-alist-ref ctx 'k-cap 2)))
             (and (mesh-gateway-model-name-safe? model)
                  (mesh-gateway-id-safe? sess)
                  (mesh-gateway-prompt-within-limit? prompt)
                  (integer? max-tok) (exact? max-tok) (>= max-tok 1) (<= max-tok +mesh-gateway-max-tokens-limit+)
                  (integer? k-cap) (exact? k-cap) (>= k-cap 1) (<= k-cap +mesh-gateway-max-k-cap+)
                  (or (not verdict) (mesh-gateway-verdict-valid? verdict))
                  (or (not ctrl) (and (mesh-gateway-ctrl? ctrl) (not (mesh-gateway-closed? ctrl)))))))
    #t
    #f))

(.def (MeshGatewayEngine. self [AlgorithmEngineBase.])
  feature-name:        'mesh-gateway-sync-lifecycle-safety
  implementation-name: 'native-sync-dual-model-mesh-gateway-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard std/sync/completion)
  id-safe?:            mesh-gateway-id-safe?
  verdict-valid?:      mesh-gateway-verdict-valid?
  validate-chat:       mesh-gateway-validate-chat-request
  with-gpu-lock:       mesh-gateway-with-gpu-lock
  telemetry-snapshot:  mesh-gateway-sync-telemetry-alist)

(defmethod/tracked (engine-contract-admissible? (eng (prototype MeshGatewayEngine.)) ctx)
  (qualifier contract-and)
  (mesh-gateway-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype MeshGatewayEngine.)))
  (qualifier policy-append)
  '(native-sync-owned-mutex-guard
    exception-safe-emmu-locking
    off-lock-sse-chunk-streaming
    four-state-cas-http-lifecycle
    bounded-wait-free-connection-admission
    saturating-floor-at-zero-conn-leave
    tear-free-atomic-telemetry-snapshots
    reverse-order-partial-init-unwind
    fail-closed-input-and-verdict-firewall
    profile-driven-dynamic-model-catalog
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype MeshGatewayEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-mesh-gateway)
        (cons 'raw-mutex-sites 0)
        (cons 'off-lock-sse? #t)
        (cons 'default-max-conns +mesh-gateway-default-max-conns+)
        (cons 'max-prompt-len +mesh-gateway-max-prompt-len+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype MeshGatewayEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-mesh-gateway)
        (cons 'raw-mutex-sites 0)
        (cons 'off-lock-sse? #t)
        (cons 'default-max-conns +mesh-gateway-default-max-conns+)
        (cons 'max-prompt-len +mesh-gateway-max-prompt-len+)
        (cons 'native-sync-convergence? #t)))

(.def (MeshGatewayTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'mesh-gateway-telemetry
  implementation-name: 'atomic-mesh-gateway-telemetry-collector
  collect:             (lambda (ctx)
                         (let ((ctrl (mesh-gateway-alist-ref ctx 'ctrl #f)))
                           (if (mesh-gateway-ctrl? ctrl)
                             (mesh-gateway-sync-telemetry-alist ctrl)
                             '((http-phase . 0) (active-conns . 0) (total-requests . 0))))))

(define-pipeline-stage MeshGatewayFirewallStage. (GuardStageMixin.)
  (feature: 'mesh-gateway-firewall-stage)
  (implementation: 'guard-stage-input-verdict-and-lifecycle-firewall)
  (stage-name: 'mesh-gateway-firewall)
  (guard: (ctx)
    (mesh-gateway-spec-admissible? ctx))
  (step: (ctx _escape!)
    (cons (cons 'firewall-passed? #t) ctx)))

(define-pipeline-stage MeshGatewayDispatchStage. (GuardStageMixin.)
  (feature: 'mesh-gateway-dispatch-stage)
  (implementation: 'guard-stage-bounded-gateway-dispatch)
  (stage-name: 'mesh-gateway-dispatch)
  (guard: (ctx)
    (and (mesh-gateway-alist-ref ctx 'firewall-passed? #f)
         (let ((ctrl (mesh-gateway-alist-ref ctx 'ctrl #f)))
           (or (not ctrl)
               (and (mesh-gateway-ctrl? ctrl)
                    (not (mesh-gateway-closed? ctrl)))))))
  (step: (ctx _escape!)
    (let* ((ctrl (mesh-gateway-alist-ref ctx 'ctrl #f))
           (snap (if (mesh-gateway-ctrl? ctrl)
                   (mesh-gateway-sync-telemetry-alist ctrl)
                   '((http-phase . 0) (active-conns . 0) (total-requests . 0)))))
      `((admitted       . #t)
        (model          . ,(mesh-gateway-alist-ref ctx 'model (or (and (mesh-gateway-ctrl? ctrl) (mesh-gateway-default-model-id ctrl)) "configured-model")))
        (session-id     . ,(mesh-gateway-alist-ref ctx 'session-id "default-session"))
        (http-phase     . ,(mesh-gateway-alist-ref snap 'http-phase 0))
        (active-conns   . ,(mesh-gateway-alist-ref snap 'active-conns 0))
        (total-requests . ,(mesh-gateway-alist-ref snap 'total-requests 0))))))

(define-composed-pipeline MeshGatewayPipeline.
  (feature: 'mesh-gateway-composed-pipeline)
  (implementation: 'firewall-and-dispatch-mesh-gateway-pipeline)
  (stages: MeshGatewayFirewallStage. MeshGatewayDispatchStage.))
