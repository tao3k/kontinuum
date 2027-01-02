;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+semantic-residual-transport`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../semantic-residual-transport.ss")

(export SrtFeatureRecord
        SrtFeatureScopeType)

(define-type SrtFeatureRecord
  (.cc (Record feature: [(Exactly 'semantic-residual-transport)]
               implementation: [(Exactly 'still-slab-bijective-semantic-residual-transport)]
               SemanticResidualTransportEngine.: [SrtEngineContract])
       identity: 'std/algorithms/semantic-residual-transport-feature-record
       sealed: #t))

(define-type SrtFeatureScopeType
  (.cc (Record semantic-residual-transport: [SrtFeatureRecord])
       identity: 'std/algorithms/semantic-residual-transport-feature-scope))
