;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export EpistemicGovernorFeatureScopeType)

(def EpistemicGovernorFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/epistemic-governor-feature-scope
    'epistemic-governor
    'epistemic-governor
    'epistemic-vcv-nsr-framebank-elevator-governor
    required-export-slot: 'EpistemicGovernor.))
