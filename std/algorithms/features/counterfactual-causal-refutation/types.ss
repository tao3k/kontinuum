;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+counterfactual-causal-refutation`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../counterfactual-causal-refutation.ss")

(export CccrFeatureRecord
        CccrFeatureScopeType)

(define-type CccrFeatureRecord
  (.cc (Record feature: [(Exactly 'counterfactual-causal-refutation)]
               implementation: [(Exactly 'still-bitset-counterfactual-causal-refutation-lyapunov)]
               CounterfactualCausalRefutationEngine.: [CccrEngineContract])
       identity: 'std/algorithms/counterfactual-causal-refutation-feature-record
       sealed: #t))

(define-type CccrFeatureScopeType
  (.cc (Record counterfactual-causal-refutation: [CccrFeatureRecord])
       identity: 'std/algorithms/counterfactual-causal-refutation-feature-scope))
