;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export PlasTreeReshaperFeatureScopeType)

(def PlasTreeReshaperFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/plas-tree-reshaper-feature-scope
    'plas-tree-reshaper
    'plas-tree-reshaper
    'unboxed-expert-bitset-greedy-canonical-tree-reshaper
    required-export-slot: 'PlasTreeReshaper.))
