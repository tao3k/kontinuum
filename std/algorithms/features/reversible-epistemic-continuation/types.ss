;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+reversible-epistemic-continuation`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../reversible-epistemic-continuation.ss")

(export ReversibleEpistemicContinuationFeatureRecord
        ReversibleEpistemicContinuationFeatureScopeType)

(define-type ReversibleEpistemicContinuationFeatureRecord
  (.cc (Record feature: [(Exactly 'reversible-epistemic-continuation)]
               implementation: [(Exactly 'still-audit-slab-unboxed-delta-ring-and-srfi226-fork)]
               ReversibleContinuationEngine.: [ReversibleContinuationEngineContract])
       identity: 'std/algorithms/reversible-epistemic-continuation-feature-record
       sealed: #t))

(define-type ReversibleEpistemicContinuationFeatureScopeType
  (.cc (Record reversible-epistemic-continuation: [ReversibleEpistemicContinuationFeatureRecord])
       identity: 'std/algorithms/reversible-epistemic-continuation-feature-scope))
