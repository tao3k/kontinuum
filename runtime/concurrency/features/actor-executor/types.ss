;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +actor-executor)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ActorExecutorIface)
  ConcurrencyActorExecutorFeatureContract)

(interface ActorExecutorIface
  (install-policy! conc mem)
  (policy-snapshot)
  (parallel-range! kind n worker-fn)
  (io-submit! tag thunk comp-opt)
  (metrics)
  (reset!)
  (shutdown!))

(def ConcurrencyActorExecutorFeatureContract
  (make-feature-scope-contract
    'concurrency/actor-executor-feature
    'actor-executor
    'concurrency-actor-executor
    'concurrency-three-lane-actor-executor
    required-export-slot: 'actor-executor-iface))
