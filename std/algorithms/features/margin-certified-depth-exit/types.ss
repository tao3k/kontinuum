;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+margin-certified-depth-exit`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../margin-certified-depth-exit.ss")

(export McdeFeatureRecord
        McdeFeatureScopeType)

(define-type McdeFeatureRecord
  (.cc (Record feature: [(Exactly 'margin-certified-depth-exit)]
               implementation: [(Exactly 'still-slab-lipschitz-margin-certified-early-exit)]
               MarginCertifiedDepthExitEngine.: [McdeEngineContract])
       identity: 'std/algorithms/margin-certified-depth-exit-feature-record
       sealed: #t))

(define-type McdeFeatureScopeType
  (.cc (Record margin-certified-depth-exit: [McdeFeatureRecord])
       identity: 'std/algorithms/margin-certified-depth-exit-feature-scope))
