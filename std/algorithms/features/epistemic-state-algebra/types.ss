;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+epistemic-state-algebra`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../epistemic-state-algebra.ss")

(export EsaFeatureRecord
        EsaFeatureScopeType)

(define-type EsaFeatureRecord
  (.cc (Record feature: [(Exactly 'epistemic-state-algebra)]
               implementation: [(Exactly 'still-slab-superposition-jtms-and-right-affine-algebra)]
               EpistemicStateAlgebraEngine.: [EpistemicStateAlgebraContract])
       identity: 'std/algorithms/epistemic-state-algebra-feature-record
       sealed: #t))

(define-type EsaFeatureScopeType
  (.cc (Record epistemic-state-algebra: [EsaFeatureRecord])
       identity: 'std/algorithms/epistemic-state-algebra-feature-scope))
