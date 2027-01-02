;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Std.Algorithms` Feature (`+epistemic-sync-governor`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly)
        "../../epistemic-sync-governor.ss")

(export
  +epistemic-sync-governor-feature-id+
  EpistemicSyncGovernorFeatureRecord
  EpistemicSyncGovernorFeatureScopeType)

(def +epistemic-sync-governor-feature-id+ 'epistemic-sync-governor)

(def EpistemicSyncGovernorFeatureRecord
  (.cc (Record feature: [(Exactly 'epistemic-sync-governor)]
               implementation: [(Exactly 'native-actor-sync-governed-std-epistemic-plane)]
               engine: [StdEpistemicSyncContract])
       identity: 'std/algorithms/epistemic-sync-governor-feature-record))

(def EpistemicSyncGovernorFeatureScopeType
  (.cc (Record epistemic-sync-governor: [EpistemicSyncGovernorFeatureRecord])
       identity: 'std/algorithms/epistemic-sync-governor-feature-scope))
