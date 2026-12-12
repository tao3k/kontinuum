;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+epistemic-silicon-synthesis`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../epistemic-silicon-synthesis.ss")

(export EsjsFeatureRecord
        EsjsFeatureScopeType)

(define-type EsjsFeatureRecord
  (.cc (Record feature: [(Exactly 'epistemic-silicon-synthesis)]
               implementation: [(Exactly 'still-slab-proof-carrying-silicon-synthesis)]
               EpistemicSiliconSynthesisEngine.: [EsjsEngineContract])
       identity: 'std/algorithms/epistemic-silicon-synthesis-feature-record
       sealed: #t))

(define-type EsjsFeatureScopeType
  (.cc (Record epistemic-silicon-synthesis: [EsjsFeatureRecord])
       identity: 'std/algorithms/epistemic-silicon-synthesis-feature-scope))
