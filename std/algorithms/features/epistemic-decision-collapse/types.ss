;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+epistemic-decision-collapse`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../epistemic-decision-collapse.ss")

(export EpistemicDecisionCollapseFeatureRecord
        EpistemicDecisionCollapseFeatureScopeType)

(define-type EpistemicDecisionCollapseFeatureRecord
  (.cc (Record feature: [(Exactly 'epistemic-decision-collapse)]
               implementation: [(Exactly 'bitemporal-cone-tagged-decision-collapse-slab)]
               EpistemicDecisionCollapseEngine.: [EpistemicDecisionCollapseEngineContract])
       identity: 'std/algorithms/epistemic-decision-collapse-feature-record
       sealed: #t))

(define-type EpistemicDecisionCollapseFeatureScopeType
  (.cc (Record epistemic-decision-collapse: [EpistemicDecisionCollapseFeatureRecord])
       identity: 'std/algorithms/epistemic-decision-collapse-feature-scope))
