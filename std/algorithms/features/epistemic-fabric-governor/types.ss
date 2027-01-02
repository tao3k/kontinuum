;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Std.Algorithms` Feature (`+epistemic-fabric-governor`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly)
        "../../epistemic-fabric-governor.ss")

(export
  +epistemic-fabric-governor-feature-id+
  EpistemicFabricGovernorFeatureRecord
  EpistemicFabricGovernorFeatureScopeType)

(def +epistemic-fabric-governor-feature-id+ 'epistemic-fabric-governor)

(def EpistemicFabricGovernorFeatureRecord
  (.cc (Record feature: [(Exactly 'epistemic-fabric-governor)]
               implementation: [(Exactly 'still-slab-conserved-burn-lease-and-replay-fabric)]
               engine: [EpistemicFabricGovernorContract])
       identity: 'std/algorithms/epistemic-fabric-governor-feature-record))

(def EpistemicFabricGovernorFeatureScopeType
  (.cc (Record epistemic-fabric-governor: [EpistemicFabricGovernorFeatureRecord])
       identity: 'std/algorithms/epistemic-fabric-governor-feature-scope))
