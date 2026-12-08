;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export EpistemicTlbSlabFeature)

(.def EpistemicTlbSlabFeature
  identity: 'epistemic-tlb-slab
  scope-contract: EpistemicTlbSlabFeatureScopeType
  exports: (.o epistemic-tlb-slab: epistemic-tlb-slab-feature))
