;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+graph-diff-morphism`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../graph-diff-morphism.ss")

(export GraphDiffMorphismFeatureRecord
        GraphDiffMorphismFeatureScopeType)

(define-type GraphDiffMorphismFeatureRecord
  (.cc (Record feature: [(Exactly 'graph-diff-morphism)]
               implementation: [(Exactly 'confluent-still-slab-staged-graph-diff-morphism)]
               GraphDiffMorphismEngine.: [GraphDiffMorphismEngineContract])
       identity: 'std/algorithms/graph-diff-morphism-feature-record
       sealed: #t))

(define-type GraphDiffMorphismFeatureScopeType
  (.cc (Record graph-diff-morphism: [GraphDiffMorphismFeatureRecord])
       identity: 'std/algorithms/graph-diff-morphism-feature-scope))
