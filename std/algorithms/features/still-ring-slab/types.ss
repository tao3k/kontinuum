;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import "../../../contracts/types.ss")
(export StillRingSlabFeatureScopeType)

(def StillRingSlabFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/still-ring-slab-feature-scope
    'still-ring-slab
    'still-ring-slab
    'srfi-atomic-immortal-still-u8-ring-slab
    required-export-slot: 'StillByteRingSlab.))
