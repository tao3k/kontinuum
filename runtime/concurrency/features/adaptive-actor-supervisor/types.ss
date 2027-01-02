;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +adaptive-actor-supervisor)`
;;; (`runtime/concurrency/features/adaptive-actor-supervisor/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out AdaptiveActorSupervisorIface)
  ConcurrencyAdaptiveActorSupervisorFeatureContract)

(interface AdaptiveActorSupervisorIface
  (start-supervisor!)
  (stop-supervisor! sup)
  (supervisor-closed? sup)
  (supervisor-stats sup)
  (dispatch-call! sup payload)
  (dispatch-batch! sup payloads)
  (compute-coordinator-shards cores avail-mib pressure-pct max-cap)
  (compute-distiller-shards cores avail-mib pressure-pct max-cap)
  (spawn-event-burst-actor! name handler)
  (stop-event-burst-actor! actor))

(def ConcurrencyAdaptiveActorSupervisorFeatureContract
  (make-feature-scope-contract
    'concurrency/adaptive-actor-supervisor-feature
    'adaptive-actor-supervisor
    'concurrency-adaptive-actor-supervisor
    'concurrency-zero-alloc-adaptive-actor-supervisor-and-serving-runtime
    required-export-slot: 'adaptive-actor-supervisor-iface))
