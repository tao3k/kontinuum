;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` `Record` Contracts for `Runtime.InferenceContext`
;;; Feature (`+temporal-scope-residency`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly Object))

(export
  +temporal-scope-residency-feature-id+
  IcsScopeProjectionContract
  IcsLayerRebalancePlanContract
  TemporalScopeResidencyFeatureRecord
  TemporalScopeResidencyFeatureScopeType)

(def +temporal-scope-residency-feature-id+ 'temporal-scope-residency)

(def (%list-val? x) (list? x))
(def (%vec-val? x) (vector? x))
(def (%nonneg-int? x) (and (integer? x) (>= x 0)))

(define-type (ListType @ Type.)   .element?: %list-val?)
(define-type (VectorType @ Type.) .element?: %vec-val?)
(define-type (NonNegInt @ Type.)  .element?: %nonneg-int?)

(def IcsScopeProjectionContract
  (.cc (Record descriptors:      [ListType]
               depends-on-edges: [ListType]
               conflict-edges:   [ListType]
               focal-scope-ids:  [ListType])
       identity: 'runtime/inference-context/temporal-scope-projection-contract))

(def IcsLayerRebalancePlanContract
  (.cc (Record layer-caps:   [VectorType]
               wired-bytes:  [NonNegInt]
               budget-bytes: [NonNegInt])
       identity: 'runtime/inference-context/temporal-scope-layer-rebalance-plan-contract))

(def TemporalScopeResidencyFeatureRecord
  (.cc (Record feature:         [(Exactly 'temporal-scope-residency)]
               implementation:  [(Exactly 'ics-temporal-scope-entropy-residency-mop)]
               projector:       [Object]
               entropy-projector: [Object]
               policy:          [Object]
               entropy-policy:  [Object]
               choice-engine:   [Object])
       identity: 'runtime/inference-context/temporal-scope-residency-feature-record))

(def TemporalScopeResidencyFeatureScopeType
  (.cc (Record temporal-scope-residency: [TemporalScopeResidencyFeatureRecord])
       identity: 'runtime/inference-context/temporal-scope-residency-feature-scope))
