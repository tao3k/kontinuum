;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export EpistemicSlabPackStoreFeatureScopeType)

(def EpistemicSlabPackStoreFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/epistemic-slab-packstore-feature-scope
    'epistemic-slab-packstore
    'epistemic-slab-packstore
    'alternating-dual-superblock-provenance-slab-packstore
    required-export-slot: 'EpistemicSlabPackStore.))
