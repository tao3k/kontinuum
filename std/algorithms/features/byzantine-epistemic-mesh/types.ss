;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+byzantine-epistemic-mesh`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../byzantine-epistemic-mesh.ss")

(export ByzantineEpistemicMeshFeatureRecord
        ByzantineEpistemicMeshFeatureScopeType)

(define-type ByzantineEpistemicMeshFeatureRecord
  (.cc (Record feature: [(Exactly 'byzantine-epistemic-mesh)]
               implementation: [(Exactly 'super-byzantine-still-bitset-crdt-seqlock-mesh)]
               ByzantineEpistemicMeshEngine.: [ByzantineMeshEngineContract])
       identity: 'std/algorithms/byzantine-epistemic-mesh-feature-record
       sealed: #t))

(define-type ByzantineEpistemicMeshFeatureScopeType
  (.cc (Record byzantine-epistemic-mesh: [ByzantineEpistemicMeshFeatureRecord])
       identity: 'std/algorithms/byzantine-epistemic-mesh-feature-scope))
