;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export EpistemicTlbSlabFeatureScopeType)

(def EpistemicTlbSlabFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/epistemic-tlb-slab-feature-scope
    'epistemic-tlb-slab
    'epistemic-tlb-slab
    'pure-gambit-still-slab-five-lane-fwht-seqlock-tlb
    required-export-slot: 'EpistemicTlbSlab.))
