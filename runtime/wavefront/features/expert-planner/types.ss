;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +expert-planner)`
;;; (`runtime/wavefront/features/expert-planner/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ExpertPlannerIface)
  DecodeExpertPlannerFeatureContract)

(interface ExpertPlannerIface
  (plan-wavefront-all! total-layers wave-tokens spine-eids-per-layer eids-in wts-in)
  (make-spine-ring n-layers initial-eids-per-layer)
  (spine-ring-layer-eids sr layer)
  (spine-ring-record-wave! sr layer eids count)
  (spine-ring-propose-migration! sr layer candidate-eid emergency?)
  (spine-ring-stats sr))

(def DecodeExpertPlannerFeatureContract
  (make-feature-scope-contract
    'decode/expert-planner-feature
    'expert-planner
    'decode-expert-planner
    'decode-moe-expert-planner-l2-lda-and-spine-hysteresis-ring
    required-export-slot: 'expert-planner-iface))
