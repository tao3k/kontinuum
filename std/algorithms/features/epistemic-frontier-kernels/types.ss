;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export EpistemicFrontierKernelsFeatureScopeType)

(def EpistemicFrontierKernelsFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/epistemic-frontier-kernels-feature-scope
    'epistemic-frontier-kernels
    'epistemic-frontier-kernels
    'pure-gambit-zero-ffi-ceilings-7-to-15-kernels
    required-export-slot: 'EpistemicFrontierKernels.))
