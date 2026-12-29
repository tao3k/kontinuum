;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   ClusterTrafficGovernance
;;;
;;; Backwards-compatible public facade for modular Cluster Traffic Governance
;;; (`cluster-traffic-governance-{codec,state,routes}.ss` + facade).
;;; Converges all concurrency directly onto native Gerbil `:std/sync/atomic`
;;; and `:std/sync/mutex-guard`, implements lossless bounded FIFO exact-integer
;;; milli-token fairness with shared overflow fallback, zero token burn on
;;; priority load-shedding, epoch-fenced Bresenham canary scheduling, fail-closed
;;; admin reload/header/body firewalls, and exposes tracked CLOS-MOP
;;; `ClusterTrafficGovernanceEngine.`, `ClusterTrafficGovernanceTelemetryCollector.`,
;;; and `ClusterTrafficGovernancePipeline.`.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom fan-out wrappers, ZERO C/FFI, strictly typed.

(export
  ;; Re-export modular codec, state controller, and HTTP route dispatcher
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-codec)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-state)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-routes)
  ;; Tracked CLOS-MOP engine, telemetry collector, and composed governance pipeline
  cluster-traffic-governance-spec-admissible?
  ClusterTrafficGovernanceEngine.
  ClusterTrafficGovernanceTelemetryCollector.
  ClusterTrafficFirewallStage.
  ClusterTrafficDispatchStage.
  ClusterTrafficGovernancePipeline.)

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-routes)

(declare (block) (standard-bindings) (extended-bindings))

(def (cluster-traffic-governance-spec-admissible? ctx) => :boolean
  (if (and (list? ctx)
           (let ((hdr  (traffic-governance-alist-ref ctx 'header-name "X-Router-Traffic-Lane"))
                 (ep   (traffic-governance-alist-ref ctx 'endpoint "/admin/cluster/traffic/canary"))
                 (tgt  (traffic-governance-alist-ref ctx 'canary-target ""))
                 (w    (traffic-governance-alist-ref ctx 'canary-weight 0))
                 (path (traffic-governance-alist-ref ctx 'admin-path #f))
                 (body (traffic-governance-alist-ref ctx 'body "{}")))
             (and (traffic-governance-header-safe? hdr)
                  (traffic-governance-endpoint-safe? ep)
                  (traffic-governance-body-within-limit? body)
                  (integer? w) (exact? w) (>= w 0) (<= w +traffic-governance-canary-weight-max+)
                  (or (= w 0) (and (string? tgt) (> (string-length tgt) 0) ((.@ (.@ IdwrMeshGatewayFeatures. ascent-governance) safe-target-string?) tgt)))
                  (or (not (string? tgt)) (= (string-length tgt) 0) ((.@ (.@ IdwrMeshGatewayFeatures. ascent-governance) safe-target-string?) tgt))
                  (or (not path) (traffic-governance-admin-path-safe? path)))))
    #t
    #f))

(.def (ClusterTrafficGovernanceEngine. self [AlgorithmEngineBase.])
  feature-name:        'cluster-traffic-governance-sync-safety
  implementation-name: 'native-sync-cluster-traffic-governance-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard)
  header-safe?:        traffic-governance-header-safe?
  endpoint-safe?:      traffic-governance-endpoint-safe?
  admin-path-safe?:    traffic-governance-admin-path-safe?
  admit-token!:        traffic-governance-admit-token!
  step-canary!:        traffic-governance-step-canary-bresenham!
  telemetry-snapshot:  traffic-governance-telemetry-snapshot)

(defmethod/tracked (engine-contract-admissible? (eng (prototype ClusterTrafficGovernanceEngine.)) ctx)
  (qualifier contract-and)
  (cluster-traffic-governance-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype ClusterTrafficGovernanceEngine.)))
  (qualifier policy-append)
  '(native-sync-owned-mutex-guard
    wait-free-saturating-inflight-cas
    lossless-bounded-fifo-milli-token-buckets
    shared-overflow-bucket-fallback
    zero-token-burn-on-priority-load-shed
    epoch-fenced-bresenham-canary-scheduling
    atomic-immutable-proto-and-canary-snapshots
    fail-closed-admin-path-header-body-firewall
    wait-free-atomic-telemetry
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype ClusterTrafficGovernanceEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-cluster-traffic-governance)
        (cons 'raw-mutex-sites 0)
        (cons 'token-unit-milli +traffic-governance-token-unit-milli+)
        (cons 'default-max-buckets +traffic-governance-default-max-buckets+)
        (cons 'max-control-bytes +traffic-governance-max-control-bytes+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype ClusterTrafficGovernanceEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-cluster-traffic-governance)
        (cons 'raw-mutex-sites 0)
        (cons 'token-unit-milli +traffic-governance-token-unit-milli+)
        (cons 'default-max-buckets +traffic-governance-default-max-buckets+)
        (cons 'max-control-bytes +traffic-governance-max-control-bytes+)
        (cons 'native-sync-convergence? #t)))

(.def (ClusterTrafficGovernanceTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'cluster-traffic-governance-telemetry
  implementation-name: 'atomic-cluster-traffic-governance-telemetry-collector
  collect:             (lambda (ctx)
                         (let ((r (traffic-governance-alist-ref ctx 'router #f)))
                           (if r
                             (traffic-governance-telemetry-snapshot r)
                             '((proto-epoch . 1) (canary-epoch . 1) (active-inflight . 0))))))

(define-pipeline-stage ClusterTrafficFirewallStage. (GuardStageMixin.)
  (feature: 'cluster-traffic-firewall-stage)
  (implementation: 'guard-stage-header-path-body-and-canary-firewall)
  (stage-name: 'cluster-traffic-firewall)
  (guard: (ctx)
    (cluster-traffic-governance-spec-admissible? ctx))
  (step: (ctx _escape!)
    (cons (cons 'firewall-passed? #t) ctx)))

(define-pipeline-stage ClusterTrafficDispatchStage. (GuardStageMixin.)
  (feature: 'cluster-traffic-dispatch-stage)
  (implementation: 'guard-stage-epoch-fenced-fairness-and-canary-dispatch)
  (stage-name: 'cluster-traffic-dispatch)
  (guard: (ctx)
    (and (traffic-governance-alist-ref ctx 'firewall-passed? #f)
         (let ((r (traffic-governance-alist-ref ctx 'router #f)))
           (or (not r)
               (let ((snap (traffic-governance-telemetry-snapshot r)))
                 (and (> (traffic-governance-alist-ref snap 'proto-epoch 0) 0)
                      (> (traffic-governance-alist-ref snap 'canary-epoch 0) 0)))))))
  (step: (ctx _escape!)
    (let* ((r    (traffic-governance-alist-ref ctx 'router #f))
           (snap (if r
                   (traffic-governance-telemetry-snapshot r)
                   '((proto-epoch . 1) (canary-epoch . 1) (active-inflight . 0)))))
      `((admitted       . #t)
        (canary-target  . ,(traffic-governance-alist-ref ctx 'canary-target ""))
        (canary-weight  . ,(traffic-governance-alist-ref ctx 'canary-weight 0))
        (proto-epoch    . ,(traffic-governance-alist-ref snap 'proto-epoch 1))
        (canary-epoch   . ,(traffic-governance-alist-ref snap 'canary-epoch 1))
        (active-inflight . ,(traffic-governance-alist-ref snap 'active-inflight 0))))))

(define-composed-pipeline ClusterTrafficGovernancePipeline.
  (feature: 'cluster-traffic-governance-composed-pipeline)
  (implementation: 'firewall-and-dispatch-cluster-traffic-governance-pipeline)
  (stages: ClusterTrafficFirewallStage. ClusterTrafficDispatchStage.))
