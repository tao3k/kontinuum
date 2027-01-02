;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +batch-prep-lanes)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out BatchPrepLanesIface)
  ResidencyBatchPrepLanesFeatureContract)

(interface BatchPrepLanesIface
  (runtime-kind)
  (bitset-waves-count)
  (sample-waves-count)
  (span-hash-waves-count)
  (c4-compile-waves-count)
  (plas-waves-count))

(def ResidencyBatchPrepLanesFeatureContract
  (make-feature-scope-contract
    'residency/batch-prep-lanes-feature
    'batch-prep-lanes
    'residency-batch-prep-lanes
    'residency-parallel-batch-prep-core-and-plas-lanes))
