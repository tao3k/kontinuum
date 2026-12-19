;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Compiler.stratum-graph-kv` Feature (`+compiler-sync-governor`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly)
        "../../compiler-sync-governor.ss")

(export
  +compiler-sync-governor-feature-id+
  CompilerSyncGovernorFeatureRecord
  CompilerSyncGovernorFeatureScopeType)

(def +compiler-sync-governor-feature-id+ 'compiler-sync-governor)

(def CompilerSyncGovernorFeatureRecord
  (.cc (Record feature: [(Exactly 'compiler-sync-governor)]
               implementation: [(Exactly 'native-actor-sync-governed-compiler-epistemic-plane)]
               engine: [CompilerEpistemicSyncContract])
       identity: 'compiler/stratum-graph-kv/compiler-sync-governor-feature-record))

(def CompilerSyncGovernorFeatureScopeType
  (.cc (Record compiler-sync-governor: [CompilerSyncGovernorFeatureRecord])
       identity: 'compiler/stratum-graph-kv/compiler-sync-governor-feature-scope))
