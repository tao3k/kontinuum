;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(concurrency +actor-coordination)`.
;;; Exposes the single authoritative Runtime Concurrency actor-coordination
;;; plane built natively on Gerbil `:std/sync` with zero raw unguarded mutexes.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/concurrency/actor-coordination
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/runtime/concurrency/continuation-watch-index
        :tao3k/kontinuum/runtime/concurrency/continuation-registry)

(export ConcurrencyActorCoordinationExports
        EnableConcurrencyActorCoordination)

(def ConcurrencyActorCoordinationExports
  (.o (feature := 'concurrency-single-authority-actor-coordination)
      (implementation := 'concurrency-native-sync-actor-coordination)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/actor-coordination/interface)
      (actor-coordinator := ActorConcurrencyCoordinator.)
      (chunk-size := actor-coordination-chunk-size)
      (dispatch-wave! := actor-coordination-dispatch-wave!)
      (submit-overlap! := actor-coordination-submit-overlap!)
      (await-overlap! := actor-coordination-await-overlap!)
      (snapshot := actor-coordination-snapshot)
      (new-micro-stream-broker := new-micro-stream-broker)
      (create-ws-steal-pool := create-ws-steal-pool)
      (ws-steal-pool-close! := ws-steal-pool-close!)
      (ws-pool-for-each-range! := ws-pool-for-each-range!)
      (ws-pool-submit-async! := ws-pool-submit-async!)
      (ws-pool-await-async! := ws-pool-await-async!)
      (with-default-ws-pool := with-default-ws-pool)
      (default-ws-pool-for-each-range! := default-ws-pool-for-each-range!)
      (default-ws-pool-submit-async! := default-ws-pool-submit-async!)
      (default-ws-pool-active-workers := default-ws-pool-active-workers)
      (default-ws-pool-inflight := default-ws-pool-inflight)
      (shutdown-default-ws-pool! := shutdown-default-ws-pool!)
      (new-race-cancel-fence := new-race-cancel-fence)
      (new-stream-race-arbiter := new-stream-race-arbiter)
      (stream-race-propose! := stream-race-propose!)
      (stream-race-await-winner! := stream-race-await-winner!)
      (new-calm-quorum-collector := new-calm-quorum-collector)
      (calm-quorum-run! := calm-quorum-run!)
      (new-credit-ledger := new-credit-ledger)
      (credit-lease-acquire! := credit-lease-acquire!)
      (credit-lease-release! := credit-lease-release!)
      (credit-lease-rehydrate! := credit-lease-rehydrate!)
      (new-takeover-tracker := new-takeover-tracker)
      (flight-register! := flight-register!)
      (new-topic-directory := new-topic-directory)
      (topic-directory-subscribe! := topic-directory-subscribe!)
      (topic-directory-unsubscribe! := topic-directory-unsubscribe!)
      (topic-directory-remove-node! := topic-directory-remove-node!)
      (topic-directory-targets := topic-directory-targets)
      (new-affinity-directory := new-affinity-directory)
      (affinity-put! := affinity-put!)
      (affinity-delete! := affinity-delete!)
      (affinity-advance-epoch! := affinity-advance-epoch!)
      (new-fact-watch-index := new-fact-watch-index)
      (make-parked-continuation-registry := make-parked-continuation-registry)))

(def (EnableConcurrencyActorCoordination (inherited :~ object?))
  (.o (:: self inherited)
      (actor-coordination := ConcurrencyActorCoordinationExports)))
