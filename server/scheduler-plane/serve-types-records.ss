;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ServeTypesRecords
;;;
;;; Backwards-compatible public facade for the modular scheduler-plane
;;; serving records (`serve-record-defs.ss`, `serve-egress-mailbox.ss`,
;;; `serve-ingress-lifecycle.ss`, `serve-req-lifecycle.ss`). Converges all
;;; synchronization directly onto native Gerbil `:std/sync/atomic` and
;;; `:std/sync/mutex-guard`, eagerly materializes POO slots for True-SMP
;;; safety, and exposes tracked `ServeRecordsEngine.`,
;;; `ServeRecordsTelemetryCollector.`, and `ServeRecordsPipeline.`.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom SMP wrappers, ZERO `Any`/`:t`.

(export
  ;; Re-export all original & modular record, mailbox, ingress, and lifecycle APIs
  (import: :tao3k/kontinuum/server/scheduler-plane/serve-record-defs)
  (import: :tao3k/kontinuum/server/scheduler-plane/serve-egress-mailbox)
  (import: :tao3k/kontinuum/server/scheduler-plane/serve-ingress-lifecycle)
  (import: :tao3k/kontinuum/server/scheduler-plane/serve-req-lifecycle)
  ;; Unified telemetry, POO protocol, tracked CLOS-MOP engine & composed pipeline
  serve-records-telemetry-snapshot
  serve-records-spec-admissible?
  SchedulerServeRecordsProtocol.
  ServeRecordsEngine.
  ServeRecordsTelemetryCollector.
  ServeRecordsIngressStage.
  ServeRecordsEgressStage.
  ServeRecordsPipeline.)

(import (only-in :clan/poo/object .def .ref)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/scheduler-plane/serve-record-defs
        :tao3k/kontinuum/server/scheduler-plane/serve-egress-mailbox
        :tao3k/kontinuum/server/scheduler-plane/serve-ingress-lifecycle
        :tao3k/kontinuum/server/scheduler-plane/serve-req-lifecycle)

(def (%ctx-ref (ctx : :list) (k : :symbol) default)
  (let ((p (assq k ctx)))
    (if p (cdr p) default)))

(def (serve-records-telemetry-snapshot) => :list
  `((egress . ,(req-egress-telemetry-snapshot))
    (ingress . ,(server-ingress-telemetry-snapshot))
    (lifecycle . ,(req-lifecycle-telemetry-snapshot))))

(def (serve-records-spec-admissible? ctx) => :boolean
  (and (list? ctx)
       (let ((lane (%ctx-ref ctx 'lane 'peer))
             (max-items (%ctx-ref ctx 'max-items 0))
             (fact-limit (%ctx-ref ctx 'fact-ban-limit +serve-fact-inv-default-max-bans+))
             (reg-limit (%ctx-ref ctx 'ingress-registry-limit +serve-ingress-default-max-entries+)))
         (and (symbol? lane)
              (fixnum? max-items) (fx>= max-items 0)
              (fixnum? fact-limit) (fx> fact-limit 0)
              (fixnum? reg-limit) (fx> reg-limit 0)
              (not (server-shutting-down?))))))

(def (%materialize-serve-records-protocol! obj)
  (.ref obj 'role)
  (.ref obj 'zero-ffi?)
  (.ref obj 'native-sync-convergence?)
  (.ref obj 'raw-mutex-sites)
  obj)

(.def (SchedulerServeRecordsProtocol. self)
  role:                     'scheduler-serve-records-sync-lifecycle
  zero-ffi?:                #t
  native-sync-convergence?: #t
  raw-mutex-sites:          0)

(%materialize-serve-records-protocol! SchedulerServeRecordsProtocol.)

(.def (ServeRecordsEngine. self [AlgorithmEngineBase.])
  feature-name:        'serve-types-records-sync-lifecycle
  implementation-name: 'native-sync-serve-types-records-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard)
  egress-stats:        req-egress-telemetry-snapshot
  ingress-stats:       server-ingress-telemetry-snapshot
  lifecycle-stats:     req-lifecycle-telemetry-snapshot
  telemetry-snapshot:  serve-records-telemetry-snapshot)

(defmethod/tracked (engine-contract-admissible? (eng (prototype ServeRecordsEngine.)) ctx)
  (qualifier contract-and)
  (serve-records-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype ServeRecordsEngine.)))
  (qualifier policy-append)
  '(native-sync-owned-mutex-guard
    multi-waiter-atomic-egress-wakeup
    exact-once-three-state-close-cas
    post-close-egress-rejection
    exact-once-resource-reclaim-cas
    coalescing-bounded-fact-invalidation
    bounded-fifo-ingress-registry
    fail-closed-shutdown-admission-gate
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype ServeRecordsEngine.))
                                      (regime (prototype PostBandwidthServingRegime.)))
  (list (cons 'mode 'native-sync-serve-records)
        (cons 'raw-mutex-sites 0)
        (cons 'default-ingress-registry-limit +serve-ingress-default-max-entries+)
        (cons 'default-fact-ban-limit +serve-fact-inv-default-max-bans+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype ServeRecordsEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-serve-records)
        (cons 'raw-mutex-sites 0)
        (cons 'default-ingress-registry-limit +serve-ingress-default-max-entries+)
        (cons 'default-fact-ban-limit +serve-fact-inv-default-max-bans+)
        (cons 'native-sync-convergence? #t)))

(.def (ServeRecordsTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'serve-types-records-telemetry
  implementation-name: 'atomic-serve-records-telemetry-collector
  collect:             (lambda (_ctx) (serve-records-telemetry-snapshot)))

(define-pipeline-stage ServeRecordsIngressStage. (GuardStageMixin.)
  (feature: 'serve-records-ingress-stage)
  (implementation: 'guard-stage-shutdown-and-bounds-ingress-admission)
  (stage-name: 'serve-records-ingress)
  (guard: (ctx)
    (serve-records-spec-admissible? ctx))
  (step: (ctx _escape!)
    (let ((lane (%ctx-ref ctx 'lane 'peer)))
      (cons (cons 'ingress-admitted? #t)
            (cons (cons 'admitted-lane lane) ctx)))))

(define-pipeline-stage ServeRecordsEgressStage. (GuardStageMixin.)
  (feature: 'serve-records-egress-stage)
  (implementation: 'guard-stage-open-egress-and-telemetry-snapshot)
  (stage-name: 'serve-records-egress)
  (guard: (ctx)
    (let ((req (%ctx-ref ctx 'req #f)))
      (and (%ctx-ref ctx 'ingress-admitted? #f)
           (or (not (gen-req? req))
               (not (req-egress-closed? (:- req gen-req)))))))
  (step: (ctx _escape!)
    `((admitted . #t)
      (lane . ,(%ctx-ref ctx 'admitted-lane 'peer))
      (shutting-down . ,(server-shutting-down?))
      (registry-size . ,(server-ingress-registry-size)))))

(define-composed-pipeline ServeRecordsPipeline.
  (feature: 'serve-records-composed-pipeline)
  (implementation: 'ingress-and-egress-serve-records-pipeline)
  (stages: ServeRecordsIngressStage. ServeRecordsEgressStage.))
