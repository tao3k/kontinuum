;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +actor-continuation-lane)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ActorContinuationLaneIface)
  ConcurrencyActorContinuationLaneFeatureContract)

(interface ActorContinuationLaneIface
  (create-scheduler name max-parked)
  (run-actor! sched priority thunk)
  (resume-actor! sched actor val)
  (abort-actor! sched actor)
  (clone-actor! sched actor)
  (suspended-count sched)
  (close-scheduler! sched)
  (metrics))

(def ConcurrencyActorContinuationLaneFeatureContract
  (make-feature-scope-contract
    'concurrency/actor-continuation-lane-feature
    'actor-continuation-lane
    'concurrency-actor-continuation-lane
    'concurrency-delimited-continuation-actor-lane
    required-export-slot: 'actor-continuation-lane-iface))
