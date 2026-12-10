;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +adaptive-actor-plan)`
;;; (`runtime/concurrency/features/adaptive-actor-plan/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out AdaptiveActorPlanIface)
  ConcurrencyAdaptiveActorPlanFeatureContract)

(interface AdaptiveActorPlanIface
  (probe-hardware)
  (compute-plan pcores ecores avail-mib cache-kb pressure-level)
  (plan->alist plan)
  (telemetry-snapshot)
  (reset-telemetry!))

(def ConcurrencyAdaptiveActorPlanFeatureContract
  (make-feature-scope-contract
    'concurrency/adaptive-actor-plan-feature
    'adaptive-actor-plan
    'concurrency-adaptive-actor-plan
    'concurrency-hardware-adaptive-supervised-actor-sizing-and-telemetry
    required-export-slot: 'adaptive-actor-plan-iface))
