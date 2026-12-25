;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export EntropyTreeGovernorFeatureScopeType)

(def EntropyTreeGovernorFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/entropy-tree-governor-feature-scope
    'entropy-tree-governor
    'shannon-predictive-entropy-tree-governor
    'exact-linearity-bpat-maxwell-demon-governor
    required-export-slot: 'EntropyTreeGovernor.))
