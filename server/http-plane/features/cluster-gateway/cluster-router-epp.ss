;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp
;;; Feature:   Backwards-compatible Multi-Node EMMU Cluster Router EPP facade
;;;            re-exporting pure scoring & constant-time admin auth
;;;            (`cluster-router-epp-scoring.ss`), native `:std/sync` state &
;;;            exact-once CAS lifecycle (`cluster-router-epp-state.ss`), and
;;;            HTTP/SSE transport (`cluster-router-epp-http.ss`), plus tracked
;;;            `ClusterRouterEppEngine.`, `ClusterRouterEppTelemetryCollector.`,
;;;            and `ClusterRouterEppPipeline.`.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO direct
;;; `:clan/poo/mop` imports.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-http)

(export ClusterRouterPolicyContract
        ClusterRouterPolicyBase.
        ClusterRouterEpp.
        cluster-router-policy-default
        cluster-router-policy-load-file
        cluster-router-policy-load-datum
        cluster-router-policy->json
        (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-scoring)
        (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-state)
        (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp-http)
        cluster-router-epp-contract-admitted?
        ClusterRouterEppEngine.
        ClusterRouterEppTelemetryCollector.
        ClusterRouterEppScoreStage.
        ClusterRouterEppSelectStage.
        ClusterRouterEppPipeline.)

(.def (ClusterRouterEpp. self)
  cache-engine: 'emmu-cache
  role:         'multi-node-epp-cluster-router)

(def (cluster-router-epp-contract-admitted?
      native-only planes-disjoint policy-loaded policy-inherit reload-200 bad-400 nonadm-403
      healthy-init crashes deadlocks sticky-hits spectral-routes sse-routes sse-deltas sse-done
      failover-200 failover-hdr wake-hits xtenant-404 metrics-ok rec-sys
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint policy-loaded policy-inherit reload-200 bad-400 nonadm-403
                      healthy-init crashes deadlocks sticky-hits spectral-routes sse-routes sse-deltas sse-done
                      failover-200 failover-hdr wake-hits xtenant-404 metrics-ok rec-sys
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-cluster-router-epp-admitted v) 1)))

;;; ============================================================================
;;; Tracked POO Engine, Telemetry Collector & Std.Pipelines Composition
;;; ============================================================================

(def (cluster-router-epp-spec-admissible? req)
  (and (list? req)
       (let ((pol    (router-aref req 'policy #f))
             (probes (router-aref req 'probes '()))
             (n-back (router-aref req 'n-backends 0)))
         (and pol
              (list? probes)
              (fixnum? n-back)
              (fx>= n-back 1)))))

(.def (ClusterRouterEppEngine. self [AlgorithmEngineBase.])
  feature-name:        'cluster-router-epp-sync-lifecycle
  implementation-name: 'native-sync-cluster-router-epp-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard)
  score-probe:         cluster-router-score-probe
  sort-candidates:     cluster-router-sort-candidates
  classify-decision:   cluster-router-classify-decision
  constant-time-eq?:   cluster-router-constant-time-eq?)

(defmethod/tracked (engine-contract-admissible? (eng (prototype ClusterRouterEppEngine.)) ctx)
  (qualifier contract-and)
  (cluster-router-epp-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype ClusterRouterEppEngine.)))
  (qualifier policy-append)
  '(wait-free-atomic-telemetry-and-rr-cursor
    exact-once-cas-four-state-lifecycle
    torn-free-immutable-policy-snapshot
    bounded-fifo-owner-map-under-mutex-guard
    constant-time-fail-closed-admin-auth
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype ClusterRouterEppEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-cluster-router-epp)
        (cons 'raw-mutex-sites 0)
        (cons 'default-owner-capacity +default-owner-map-capacity+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype ClusterRouterEppEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-cluster-router-epp)
        (cons 'raw-mutex-sites 0)
        (cons 'default-owner-capacity +default-owner-map-capacity+)
        (cons 'native-sync-convergence? #t)))

(.def (ClusterRouterEppTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'cluster-router-epp-telemetry
  implementation-name: 'atomic-cluster-router-epp-telemetry-collector
  collect:             (lambda (router) (cluster-router-stats-alist router)))

(define-pipeline-stage ClusterRouterEppScoreStage. (GuardStageMixin.)
  (feature: 'cluster-router-epp-score-stage)
  (implementation: 'guard-stage-deterministic-probe-ranking)
  (stage-name: 'cluster-router-epp-score)
  (guard: (ctx)
    (cluster-router-epp-spec-admissible? ctx))
  (step: (ctx _escape!)
    (let* ((pol     (router-aref ctx 'policy #f))
           (probes  (router-aref ctx 'probes '()))
           (rr-cur  (router-aref ctx 'rr-cursor 0))
           (n-back  (router-aref ctx 'n-backends 1))
           (healthy (let lp ((xs probes) (out '()))
                      (if (null? xs) (reverse out)
                        (lp (cdr xs)
                            (if (router-aref (car xs) 'healthy #f)
                              (cons (car xs) out)
                              out)))))
           (ranked  (cluster-router-sort-candidates healthy pol rr-cur n-back)))
      (cons (cons 'ranked ranked)
            (cons (cons 'healthy-count (length healthy)) ctx)))))

(define-pipeline-stage ClusterRouterEppSelectStage. (GuardStageMixin.)
  (feature: 'cluster-router-epp-select-stage)
  (implementation: 'guard-stage-healthy-backend-selection)
  (stage-name: 'cluster-router-epp-select)
  (guard: (ctx)
    (pair? (router-aref ctx 'ranked '())))
  (step: (ctx _escape!)
    (let* ((ranked   (router-aref ctx 'ranked '()))
           (top      (car ranked))
           (loc      (router-aref top 'locality "cold_miss"))
           (decision (cluster-router-classify-decision
                       (router-aref ctx 'attempt 0)
                       (router-aref ctx 'migrated? #f)
                       (router-aref ctx 'pref-down? #f)
                       loc)))
      `((selected-backend . ,top)
        (decision         . ,decision)
        (ranked-count     . ,(length ranked))
        (healthy-count    . ,(router-aref ctx 'healthy-count 0))))))

(define-composed-pipeline ClusterRouterEppPipeline.
  (feature: 'cluster-router-epp-composed-routing-pipeline)
  (implementation: 'score-and-select-guarded-cluster-router-epp-pipeline)
  (stages: ClusterRouterEppScoreStage. ClusterRouterEppSelectStage.))
