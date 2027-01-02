;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StateHandoffProtocol
;;;
;;; Backwards-compatible public facade for the modular Cross-Node EMMU State
;;; Handoff Protocol (`state-handoff-{codec,state,routes,protocol}.ss`).
;;; Converges all concurrency directly onto native Gerbil `:std/sync/atomic`
;;; and `:std/sync/mutex-guard`, enforces injective length-prefixed canonical
;;; SHA-256 seals, cross-tenant overwrite prevention, bounded FIFO resident
;;; storage and inventory snapshots, admin path-traversal firewall, and exposes
;;; tracked `StateHandoffEngine.`, `StateHandoffTelemetryCollector.`, and
;;; `StateHandoffPipeline.`.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO C/FFI, ZERO `Any`.

(export
  ;; Re-export modular codec, state controller, and HTTP route dispatcher
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-codec)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-state)
  (import: :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-routes)
  ;; Tracked CLOS-MOP engine, telemetry collector, and composed handoff pipeline
  state-handoff-spec-admissible?
  StateHandoffEngine.
  StateHandoffTelemetryCollector.
  StateHandoffFirewallStage.
  StateHandoffDispatchStage.
  StateHandoffPipeline.)

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-routes)

(declare (block) (standard-bindings) (extended-bindings))

(def (state-handoff-spec-admissible? ctx) => :boolean
  (if (and (list? ctx)
           (let ((env  (state-handoff-alist-ref ctx 'envelope #f))
                 (seal (state-handoff-alist-ref ctx 'seal ""))
                 (rid  (state-handoff-alist-ref ctx 'response-id ""))
                 (dom  (state-handoff-alist-ref ctx 'tenant-domain 0))
                 (src  (state-handoff-alist-ref ctx 'source-node-id ""))
                 (path (state-handoff-alist-ref ctx 'admin-path #f)))
             (and (state-handoff-response-id-safe? rid)
                  (integer? dom)
                  (> dom 0)
                  (state-handoff-header-value-safe? src)
                  (or (not path) (state-handoff-admin-path-safe? path))
                  (or (not env) (state-handoff-seal-valid? env seal)))))
    #t
    #f))

(.def (StateHandoffEngine. self [AlgorithmEngineBase.])
  feature-name:        'state-handoff-sync-and-seal-safety
  implementation-name: 'native-sync-state-handoff-engine
  sync-primitives:     '(std/sync/atomic std/sync/mutex-guard)
  canonical-frame:     state-handoff-envelope-canonical
  envelope-seal:       state-handoff-envelope-sha256
  verify-seal:         state-handoff-seal-valid?
  admin-path-safe?:    state-handoff-admin-path-safe?
  telemetry-snapshot:  state-handoff-telemetry-snapshot)

(defmethod/tracked (engine-contract-admissible? (eng (prototype StateHandoffEngine.)) ctx)
  (qualifier contract-and)
  (state-handoff-spec-admissible? ctx))

(defmethod/tracked (engine-capabilities (eng (prototype StateHandoffEngine.)))
  (qualifier policy-append)
  '(native-sync-owned-mutex-guard
    atomic-box-handoff-protocol-publication
    injective-length-prefixed-canonical-seal
    constant-time-digest-verification
    cross-tenant-import-overwrite-firewall
    bounded-fifo-resident-store-eviction
    bounded-inventory-snapshot
    synchronized-sleep-export-gating
    admin-reload-path-traversal-firewall
    wait-free-atomic-telemetry
    eager-poo-slot-materialization))

(defmethod/tracked (engine-specialize (eng (prototype StateHandoffEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  (list (cons 'mode 'native-sync-state-handoff)
        (cons 'raw-mutex-sites 0)
        (cons 'default-max-entries +state-handoff-default-max-entries+)
        (cons 'default-max-inventory +state-handoff-default-max-inventory+)
        (cons 'max-control-bytes +state-handoff-default-max-control-bytes+)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype StateHandoffEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-state-handoff)
        (cons 'raw-mutex-sites 0)
        (cons 'default-max-entries +state-handoff-default-max-entries+)
        (cons 'default-max-inventory +state-handoff-default-max-inventory+)
        (cons 'max-control-bytes +state-handoff-default-max-control-bytes+)
        (cons 'native-sync-convergence? #t)))

(.def (StateHandoffTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'state-handoff-telemetry
  implementation-name: 'atomic-state-handoff-telemetry-collector
  collect:             (lambda (ctx)
                         (let ((gw (state-handoff-alist-ref ctx 'gw #f)))
                           (if gw
                             (state-handoff-telemetry-snapshot gw)
                             '((exports . 0) (imports . 0) (proto-epoch . 1))))))

(define-pipeline-stage StateHandoffFirewallStage. (GuardStageMixin.)
  (feature: 'state-handoff-firewall-stage)
  (implementation: 'guard-stage-injective-seal-and-path-firewall)
  (stage-name: 'state-handoff-firewall)
  (guard: (ctx)
    (state-handoff-spec-admissible? ctx))
  (step: (ctx _escape!)
    (let* ((env  (state-handoff-alist-ref ctx 'envelope #f))
           (seal (if (hash-table? env)
                   (state-handoff-envelope-sha256 env)
                   (state-handoff-alist-ref ctx 'seal ""))))
      (cons (cons 'firewall-passed? #t)
            (cons (cons 'computed-seal seal) ctx)))))

(define-pipeline-stage StateHandoffDispatchStage. (GuardStageMixin.)
  (feature: 'state-handoff-dispatch-stage)
  (implementation: 'guard-stage-bounded-tenant-safe-handoff-dispatch)
  (stage-name: 'state-handoff-dispatch)
  (guard: (ctx)
    (and (state-handoff-alist-ref ctx 'firewall-passed? #f)
         (let ((gw (state-handoff-alist-ref ctx 'gw #f)))
           (or (not gw)
               (let ((snap (state-handoff-telemetry-snapshot gw)))
                 (> (state-handoff-alist-ref snap 'proto-epoch 0) 0))))))
  (step: (ctx _escape!)
    (let* ((gw   (state-handoff-alist-ref ctx 'gw #f))
           (snap (if gw
                   (state-handoff-telemetry-snapshot gw)
                   '((proto-epoch . 1) (stored-count . 0)))))
      `((admitted      . #t)
        (response-id   . ,(state-handoff-alist-ref ctx 'response-id ""))
        (tenant-domain . ,(state-handoff-alist-ref ctx 'tenant-domain 0))
        (computed-seal . ,(state-handoff-alist-ref ctx 'computed-seal ""))
        (proto-epoch   . ,(state-handoff-alist-ref snap 'proto-epoch 1))
        (stored-count  . ,(state-handoff-alist-ref snap 'stored-count 0))))))

(define-composed-pipeline StateHandoffPipeline.
  (feature: 'state-handoff-composed-pipeline)
  (implementation: 'firewall-and-dispatch-state-handoff-pipeline)
  (stages: StateHandoffFirewallStage. StateHandoffDispatchStage.))
