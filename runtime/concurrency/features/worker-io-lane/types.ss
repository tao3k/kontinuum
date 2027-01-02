;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(concurrency +worker-io-lane)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out WorkerIoLaneIface)
  ConcurrencyWorkerIoLaneFeatureContract)

(interface WorkerIoLaneIface
  (active-count)
  (submitted-count)
  (completed-count)
  (error-count)
  (rejected-count)
  (closing?)
  (submit-in-flight-count)
  (telemetry-entries)
  (register-handler! tag handler-fn)
  (start! n-lanes)
  (submit! tag thunk comp-opt default-lanes)
  (shutdown!)
  (reset!))

(def ConcurrencyWorkerIoLaneFeatureContract
  (make-feature-scope-contract
    'concurrency/worker-io-lane-feature
    'worker-io-lane
    'concurrency-worker-io-lane
    'concurrency-actor-worker-io-lane
    required-export-slot: 'worker-io-lane-iface))
