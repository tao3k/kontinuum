;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(continuation +dual-slot-pipeline)`
;;; (`runtime/continuation/features/dual-slot-pipeline/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out DualSlotPipelineIface)
  ContinuationDualSlotPipelineFeatureContract)

(interface DualSlotPipelineIface
  (pack-word st slot epoch)
  (word-state w)
  (word-slot w)
  (word-epoch w)
  (create-pipeline)
  (slot-state p slot)
  (epoch p)
  (gpu-owner p)
  (closed? p)
  (close! p)
  (telemetry))

(def ContinuationDualSlotPipelineFeatureContract
  (make-feature-scope-contract
    'continuation/dual-slot-pipeline-feature
    'dual-slot-pipeline
    'continuation-dual-slot-pipeline
    'continuation-lockfree-packed-cas-dual-slot-async-pipeline
    required-export-slot: 'dual-slot-pipeline-iface))
