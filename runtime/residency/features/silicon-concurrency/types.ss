;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +silicon-concurrency)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SiliconConcurrencyIface)
  ResidencySiliconConcurrencyFeatureContract)

(interface SiliconConcurrencyIface
  (probe-topology)
  (choose-workers topo lane-sym want-tasks)
  (align-cacheline topo n))

(def ResidencySiliconConcurrencyFeatureContract
  (make-feature-scope-contract
    'residency/silicon-concurrency-feature
    'silicon-concurrency
    'residency-silicon-concurrency
    'residency-single-host-silicon-topology-and-lane-affinity))
