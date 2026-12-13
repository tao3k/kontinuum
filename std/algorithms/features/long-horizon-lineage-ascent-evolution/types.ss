;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export LongHorizonLineageAscentEvolutionFeatureScopeType)

(def LongHorizonLineageAscentEvolutionFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/long-horizon-lineage-ascent-evolution-feature-scope
    'long-horizon-lineage-ascent-evolution
    'long-horizon-lineage-ascent-evolution
    'pure-gambit-zero-ffi-ceilings-19-to-21-long-horizon-triad
    required-export-slot: 'LongHorizonLineageAscentEvolution.))
