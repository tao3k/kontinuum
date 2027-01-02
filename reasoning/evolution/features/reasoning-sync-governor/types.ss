;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Reasoning.evolution` Feature (`+reasoning-sync-governor`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly)
        "../../reasoning-sync-governor.ss")

(export
  +reasoning-sync-governor-feature-id+
  ReasoningSyncGovernorFeatureRecord
  ReasoningSyncGovernorFeatureScopeType)

(def +reasoning-sync-governor-feature-id+ 'reasoning-sync-governor)

(def ReasoningSyncGovernorFeatureRecord
  (.cc (Record feature: [(Exactly 'reasoning-sync-governor)]
               implementation: [(Exactly 'native-actor-sync-governed-reasoning-epistemic-plane)]
               engine: [ReasoningEpistemicSyncContract])
       identity: 'reasoning/evolution/reasoning-sync-governor-feature-record))

(def ReasoningSyncGovernorFeatureScopeType
  (.cc (Record reasoning-sync-governor: [ReasoningSyncGovernorFeatureRecord])
       identity: 'reasoning/evolution/reasoning-sync-governor-feature-scope))
