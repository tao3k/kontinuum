;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Runtime.continuation` Feature (`+control-sync-governor`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly)
        "../../control-sync-governor.ss")

(export
  +control-sync-governor-feature-id+
  ControlSyncGovernorFeatureRecord
  ControlSyncGovernorFeatureScopeType)

(def +control-sync-governor-feature-id+ 'control-sync-governor)

(def ControlSyncGovernorFeatureRecord
  (.cc (Record feature: [(Exactly 'control-sync-governor)]
               implementation: [(Exactly 'native-actor-sync-governed-serving-control-plane)]
               engine: [ContinuationControlSyncContract])
       identity: 'runtime/continuation/control-sync-governor-feature-record))

(def ControlSyncGovernorFeatureScopeType
  (.cc (Record control-sync-governor: [ControlSyncGovernorFeatureRecord])
       identity: 'runtime/continuation/control-sync-governor-feature-scope))
