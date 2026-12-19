;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +fiber-continuation-lane)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out FiberContinuationLaneIface)
  ConcurrencyFiberContinuationLaneFeatureContract)

(interface FiberContinuationLaneIface
  (create-scheduler name max-parked)
  (run-fiber! sched priority thunk)
  (resume-fiber! sched fiber val)
  (abort-fiber! sched fiber)
  (clone-fiber! sched fiber)
  (suspended-count sched)
  (close-scheduler! sched)
  (metrics))

(def ConcurrencyFiberContinuationLaneFeatureContract
  (make-feature-scope-contract
    'concurrency/fiber-continuation-lane-feature
    'fiber-continuation-lane
    'concurrency-fiber-continuation-lane
    'concurrency-delimited-continuation-actor-lane
    required-export-slot: 'fiber-continuation-lane-iface))
