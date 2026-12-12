;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+self-evolving-verifier`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../self-evolving-verifier.ss")

(export SevFeatureRecord
        SevFeatureScopeType)

(define-type SevFeatureRecord
  (.cc (Record feature: [(Exactly 'self-evolving-verifier)]
               implementation: [(Exactly 'still-bitset-self-evolving-verifier-godelian-boundary)]
               SelfEvolvingVerifierEngine.: [SevEngineContract])
       identity: 'std/algorithms/self-evolving-verifier-feature-record
       sealed: #t))

(define-type SevFeatureScopeType
  (.cc (Record self-evolving-verifier: [SevFeatureRecord])
       identity: 'std/algorithms/self-evolving-verifier-feature-scope))
