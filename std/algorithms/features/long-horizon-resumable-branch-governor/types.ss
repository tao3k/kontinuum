;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export LongHorizonResumableBranchGovernorFeatureScopeType)

(def LongHorizonResumableBranchGovernorFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/long-horizon-resumable-branch-governor-feature-scope
    'long-horizon-resumable-branch-governor
    'long-horizon-resumable-branch-governor
    'pure-gambit-zero-ffi-ceilings-22-to-24-infinite-horizon
    required-export-slot: 'LongHorizonResumableBranchGovernor.))
