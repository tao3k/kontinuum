;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Std.Algorithms` Feature (`+decision-head-uma-lease-governor`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly Object)
        "../../decision-head-uma-lease-governor.ss")

(export
  +decision-head-uma-lease-feature-id+
  DecisionHeadUmaLeaseFeatureScopeType)

(def +decision-head-uma-lease-feature-id+ 'decision-head-uma-lease-governor)

(define-type DecisionHeadUmaLeaseFeatureRecord
  (.cc (Record feature: [(Exactly 'decision-head-uma-lease-governor)]
               implementation: [(Exactly 'exclusive-metal-uma-lease-and-prefix-anchor-governor)]
               DecisionHeadUmaLeaseEngine.: [Object])
       identity: 'std/algorithms/decision-head-uma-lease-feature-record
       sealed: #t))

(define-type DecisionHeadUmaLeaseFeatureScopeType
  (.cc (Record decision-head-uma-lease-governor: [DecisionHeadUmaLeaseFeatureRecord])
       identity: 'std/algorithms/decision-head-uma-lease-feature-scope))
