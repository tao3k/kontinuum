;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Runtime.InferenceContext` Feature (`+structural-kv-hit-lattice`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly Object))

(export
  +structural-kv-hit-lattice-feature-id+
  StructuralKvHitLatticeFeatureRecord
  StructuralKvHitLatticeFeatureScopeType)

(def +structural-kv-hit-lattice-feature-id+ 'structural-kv-hit-lattice)

(def StructuralKvHitLatticeFeatureRecord
  (.cc (Record feature: [(Exactly 'structural-kv-hit-lattice)]
               implementation: [(Exactly 'five-mode-non-prefix-structural-kv-lattice)]
               lattice: [Object]
               pyramid: [Object])
       identity: 'runtime/inference-context/structural-kv-hit-lattice-feature-record))

(def StructuralKvHitLatticeFeatureScopeType
  (.cc (Record structural-kv-hit-lattice: [StructuralKvHitLatticeFeatureRecord])
       identity: 'runtime/inference-context/structural-kv-hit-lattice-feature-scope))
