;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +actor-dispatch-pool)`.

(import (only-in :clan/poo/object .o object?)
        "./pool.ss")

(export ConcurrencyActorDispatchPoolExports
        EnableConcurrencyActorDispatchPool)

(def ConcurrencyActorDispatchPoolExports
  (.o (feature := 'concurrency-actor-dispatch-pool)
      (implementation := 'concurrency-persistent-actor-dispatch-pool-and-direct-forward-reply)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/interface)
      (actor-dispatch-pool-iface := (make-actor-dispatch-pool-iface))
      (ActorDispatchPolicy. := ActorDispatchPolicy.)
      (compute-adaptive-dispatch-workers := compute-adaptive-dispatch-workers)
      (resolve-adaptive-dispatch-workers := resolve-adaptive-dispatch-workers)
      (start-actor-dispatch-pool! := start-actor-dispatch-pool!)
      (actor-dispatch-pool-closed? := actor-dispatch-pool-closed?)
      (actor-dispatch-pool-inflight := actor-dispatch-pool-inflight)
      (actor-dispatch-pool-worker-count := actor-dispatch-pool-worker-count)
      (actor-dispatch-pool-stats := actor-dispatch-pool-stats)
      (actor-dispatch-pool-submit-reply! := actor-dispatch-pool-submit-reply!)
      (actor-dispatch-pool-close! := actor-dispatch-pool-close!)
      (make-direct-forward-target-record := make-direct-forward-target-record)
      (direct-forward-invoke-callback! := direct-forward-invoke-callback!)
      (direct-forward-target-stats := direct-forward-target-stats)
      (actor-direct-forward-reply! := actor-direct-forward-reply!)
      (actor-direct-call := actor-direct-call)
      (actor-direct-call-async := actor-direct-call-async)))

(def (EnableConcurrencyActorDispatchPool (inherited :~ object?))
  (.o (:: self inherited)
      (actor-dispatch-pool := ConcurrencyActorDispatchPoolExports)))
