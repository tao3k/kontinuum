;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(thread-scheduler +actor-worker-pool)`.
;;; Exposes the single authoritative ThreadScheduler persistent actor worker
;;; pool, borrow-fenced default-pool lease slot, unwind-safe epoch barrier,
;;; and monotonic atomic per-lane scratch registry built on native `:std/sync`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging)

(export ThreadSchedulerActorPoolExports
        EnableThreadSchedulerActorPool)

(def ThreadSchedulerActorPoolExports
  (.o (feature := 'thread-scheduler-single-authority-actor-worker-pool)
      (implementation := 'thread-scheduler-borrow-fenced-actor-worker-pool)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/interface)
      (worker-pool-coordinator := ActorWorkerPoolCoordinator.)
      (register-start-hook! := actor-worker-pool-register-start-hook!)
      (create-pool := create-actor-worker-pool)
      (close-pool! := actor-worker-pool-close!)
      (pool-epoch := actor-worker-pool-epoch)
      (pool-closed? := actor-worker-pool-closed?)
      (for-each-range! := actor-pool-for-each-range!)
      (map-vector! := actor-pool-map-vector!)
      (create-lease-slot := create-actor-pool-lease-slot)
      (lease-slot-closed? := actor-pool-lease-slot-closed?)
      (lease-slot-active-workers := actor-pool-lease-slot-active-workers)
      (lease-slot-inflight := actor-pool-lease-slot-inflight)
      (lease-slot-metrics := actor-pool-lease-slot-metrics)
      (lease-ensure-borrow! := actor-pool-lease-ensure-borrow!)
      (lease-ensure-handle! := actor-pool-lease-ensure-handle!)
      (lease-shutdown! := actor-pool-lease-shutdown!)
      (lease-close! := actor-pool-lease-close!)
      (ensure-default-pool! := ensure-default-actor-pool!)
      (shutdown-default-pool! := shutdown-default-actor-pool!)
      (with-default-pool := with-default-actor-pool)
      (default-for-each-range! := default-actor-pool-for-each-range!)
      (default-map-vector! := default-actor-pool-map-vector!)
      (create-lane-registry := create-lane-scratch-registry)
      (ensure-lanes! := lane-scratch-registry-ensure!)
      (lane-registry-capacity := lane-scratch-registry-capacity)
      (lane-registry-grow-count := lane-scratch-registry-grow-count)
      (pin-performance-lane! := actor-pool-pin-performance-lane!)
      (stage-spec-drafts! := actor-pool-stage-spec-drafts!)
      (default-stage-spec-drafts! := default-actor-pool-stage-spec-drafts!)))

(def (EnableThreadSchedulerActorPool (inherited :~ object?))
  (.o (:: self inherited)
      (actor-worker-pool := ThreadSchedulerActorPoolExports)))
