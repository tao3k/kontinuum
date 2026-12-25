;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Std.Algorithms` Feature (`+epistemic-decision-packstore`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../epistemic-decision-packstore.ss")

(export EpistemicDecisionPackStoreFeatureScopeType)

(define-type EpistemicDecisionPackStoreFeatureRecord
  (.cc (Record feature: [(Exactly 'epistemic-decision-packstore)]
               implementation: [(Exactly 'alternating-dual-superblock-decision-collapse-packstore)]
               EpistemicDecisionPackStore.: [EpistemicDecisionPackStoreContract])
       identity: 'std/algorithms/epistemic-decision-packstore-feature-record
       sealed: #t))

(define-type EpistemicDecisionPackStoreFeatureScopeType
  (.cc (Record epistemic-decision-packstore: [EpistemicDecisionPackStoreFeatureRecord])
       identity: 'std/algorithms/epistemic-decision-packstore-feature-scope))
