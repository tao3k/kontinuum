;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export UtfBpeNormalizerFeatureScopeType)

(def UtfBpeNormalizerFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/utf-bpe-normalizer-feature-scope
    'utf-bpe-normalizer
    'utf-bpe-normalizer
    'byte-phase-automaton-and-flat-bpe-atlas
    required-export-slot: 'UtfBpeNormalizer.))
