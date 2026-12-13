;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export DiamondSuffixSalvageFeatureScopeType)

(def DiamondSuffixSalvageFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/diamond-suffix-salvage-feature-scope
    'diamond-suffix-salvage
    'diamond-suffix-salvage
    'native-c4-diamond-hot-suffix-salvage-composer
    required-export-slot: 'DiamondWaveComposer.))
