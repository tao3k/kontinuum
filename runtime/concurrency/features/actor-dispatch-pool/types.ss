;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +actor-dispatch-pool)`
;;; (`runtime/concurrency/features/actor-dispatch-pool/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ActorDispatchPoolIface)
  ConcurrencyActorDispatchPoolFeatureContract)

(interface ActorDispatchPoolIface
  (compute-workers pcores ecores pressure max-cap heterogeneous?)
  (resolve-workers)
  (start-pool! name workers-opt)
  (pool-closed? pool)
  (pool-inflight pool)
  (pool-worker-count pool)
  (pool-stats pool)
  (pool-close! pool)
  (make-direct-forward-target orig-envelope expected-seqno)
  (direct-forward-invoke! tgt seqno msg)
  (direct-forward-stats tgt))

(def ConcurrencyActorDispatchPoolFeatureContract
  (make-feature-scope-contract
    'concurrency/actor-dispatch-pool-feature
    'actor-dispatch-pool
    'concurrency-actor-dispatch-pool
    'concurrency-persistent-native-actor-dispatch-pool-and-direct-forward-reply
    required-export-slot: 'actor-dispatch-pool-iface))
