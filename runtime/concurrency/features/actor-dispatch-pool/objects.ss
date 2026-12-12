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
      (implementation := 'concurrency-persistent-native-actor-dispatch-pool-and-direct-forward-reply)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/interface)
      (actor-dispatch-pool-iface := (make-actor-dispatch-pool-iface))
      (NativeActorDispatchPolicy. := NativeActorDispatchPolicy.)
      (compute-adaptive-dispatch-workers := compute-adaptive-dispatch-workers)
      (resolve-adaptive-dispatch-workers := resolve-adaptive-dispatch-workers)
      (start-native-actor-dispatch-pool! := start-native-actor-dispatch-pool!)
      (native-actor-dispatch-pool-closed? := native-actor-dispatch-pool-closed?)
      (native-actor-dispatch-pool-inflight := native-actor-dispatch-pool-inflight)
      (native-actor-dispatch-pool-worker-count := native-actor-dispatch-pool-worker-count)
      (native-actor-dispatch-pool-stats := native-actor-dispatch-pool-stats)
      (native-actor-dispatch-pool-submit-reply! := native-actor-dispatch-pool-submit-reply!)
      (native-actor-dispatch-pool-close! := native-actor-dispatch-pool-close!)
      (make-direct-forward-target-record := make-direct-forward-target-record)
      (direct-forward-invoke-callback! := direct-forward-invoke-callback!)
      (direct-forward-target-stats := direct-forward-target-stats)
      (native-actor-direct-forward-reply! := native-actor-direct-forward-reply!)
      (native-actor-direct-call := native-actor-direct-call)
      (native-actor-direct-call-async := native-actor-direct-call-async)))

(def (EnableConcurrencyActorDispatchPool (inherited :~ object?))
  (.o (:: self inherited)
      (actor-dispatch-pool := ConcurrencyActorDispatchPoolExports)))
