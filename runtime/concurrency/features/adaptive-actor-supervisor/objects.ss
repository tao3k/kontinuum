;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +adaptive-actor-supervisor)`.

(import (only-in :clan/poo/object .o object?)
        "./actor-types.ss"
        "./supervisor.ss"
        "./serving-runtime.ss")

(export ConcurrencyAdaptiveActorSupervisorExports
        EnableConcurrencyAdaptiveActorSupervisor)

(def ConcurrencyAdaptiveActorSupervisorExports
  (.o (feature := 'concurrency-adaptive-actor-supervisor)
      (implementation := 'concurrency-zero-alloc-adaptive-actor-supervisor-and-serving-runtime)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/interface)
      (adaptive-actor-supervisor-iface := (make-adaptive-actor-supervisor-iface))
      (NativeServingSupervisorPolicy. := NativeServingSupervisorPolicy.)
      (start-adaptive-actor-supervisor! := start-adaptive-actor-supervisor!)
      (stop-adaptive-actor-supervisor! := stop-adaptive-actor-supervisor!)
      (adaptive-actor-supervisor-closed? := adaptive-actor-supervisor-closed?)
      (adaptive-actor-supervisor-stats := adaptive-actor-supervisor-stats)
      (adaptive-actor-dispatch-call! := adaptive-actor-dispatch-call!)
      (adaptive-actor-dispatch-call-async! := adaptive-actor-dispatch-call-async!)
      (adaptive-actor-dispatch-batch! := adaptive-actor-dispatch-batch!)
      (adaptive-actor-dispatch-task! := adaptive-actor-dispatch-task!)
      (adaptive-actor-dispatch-cast! := adaptive-actor-dispatch-cast!)
      (adaptive-actor-nursery-fanout! := adaptive-actor-nursery-fanout!)
      (compute-adaptive-coordinator-shards := compute-adaptive-coordinator-shards)
      (compute-adaptive-distiller-shards := compute-adaptive-distiller-shards)
      (resolve-adaptive-serving-mesh-shards := resolve-adaptive-serving-mesh-shards)
      (make-serving-supervisor-dispatch-pool := make-serving-supervisor-dispatch-pool)
      (spawn-native-event-burst-actor! := spawn-native-event-burst-actor!)
      (stop-native-event-burst-actor! := stop-native-event-burst-actor!)))

(def (EnableConcurrencyAdaptiveActorSupervisor (inherited :~ object?))
  (.o (:: self inherited)
      (adaptive-actor-supervisor := ConcurrencyAdaptiveActorSupervisorExports)))
