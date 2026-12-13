;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export LosslessGemvCegarPlannerFeatureScopeType)

(def LosslessGemvCegarPlannerFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/lossless-gemv-cegar-planner-feature-scope
    'lossless-gemv-cegar-planner
    'lossless-gemv-cegar-planner
    'zero-ulp-soa-coalescing-cone-cegar
    required-export-slot: 'LosslessGemvCegarPlanner.))
