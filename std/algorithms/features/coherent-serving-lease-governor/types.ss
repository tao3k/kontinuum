;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly Object)
        "../../coherent-serving-lease-governor.ss")

(export CoherentServingLeaseFeatureScopeType)

(define-type CoherentServingLeaseFeatureRecord
  (.cc (Record feature: [(Exactly 'coherent-serving-lease-governor)]
               implementation: [(Exactly 'single-still-slab-coherent-serving-lease-governor)]
               CoherentServingLeaseEngine.: [Object])
       identity: 'std/algorithms/coherent-serving-lease-feature-record
       sealed: #t))

(define-type CoherentServingLeaseFeatureScopeType
  (.cc (Record coherent-serving-lease-governor: [CoherentServingLeaseFeatureRecord])
       identity: 'std/algorithms/coherent-serving-lease-feature-scope))
