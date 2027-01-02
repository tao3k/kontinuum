;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +adaptive-actor-plan)`.

(import (only-in :clan/poo/object .o object?)
        "./plan.ss")

(export ConcurrencyAdaptiveActorPlanExports
        EnableConcurrencyAdaptiveActorPlan)

(def ConcurrencyAdaptiveActorPlanExports
  (.o (feature := 'concurrency-adaptive-actor-plan)
      (implementation := 'concurrency-hardware-adaptive-supervised-actor-sizing-and-telemetry)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/interface)
      (adaptive-actor-plan-iface := (make-adaptive-actor-plan-iface))
      (AdaptiveActorPolicy. := AdaptiveActorPolicy.)
      (AdaptiveActorTelemetryCollector. := AdaptiveActorTelemetryCollector.)
      (probe-hardware := probe-adaptive-actor-hardware)
      (compute-plan := compute-adaptive-actor-plan)
      (plan->alist := adaptive-actor-plan->alist)
      (telemetry-snapshot := adaptive-actor-telemetry-snapshot)
      (reset-telemetry! := reset-adaptive-actor-telemetry!)))

(def (EnableConcurrencyAdaptiveActorPlan (inherited :~ object?))
  (.o (:: self inherited)
      (adaptive-actor-plan := ConcurrencyAdaptiveActorPlanExports)))
