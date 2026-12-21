;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority POO/MOP Objects & Feature Refinement for
;;; `Runtime.InferenceContext` Feature (`+temporal-scope-residency`).

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/lease/entropy-weighted-layer-quota
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-choice-engine
        "./residency-projector.ss")

(export
  TemporalScopeResidencyFeature.
  EntropyWeightedTemporalScopeResidencyFeature.
  LexicographicLcbTemporalScopeResidencyFeature.
  TemporalScopeResidencyExports
  EnableTemporalScopeResidency)

(.def TemporalScopeResidencyFeature.
  feature-id:            'temporal-scope-residency
  implementation-name:   'ics-temporal-scope-entropy-residency-mop
  uniform-projector:     TemporalScopeResidencyProjector.
  projector:             TemporalScopeResidencyProjector.
  entropy-projector:     EntropyWeightedResidencyProjector.
  policy:                PercentageQuotaEnvelopePolicy.
  entropy-policy:        EntropyWeightedLayerQuotaPolicy.
  tiering-policy:   LexicographicLcbTieringPolicy.
  choice-engine:         TemporalScopeChoiceEngine.
  classify-phase:        ascent-classify-lexicographic-phase-order
  extract-causal-edges:  ics-residency-extract-causal-edges
  derive-focal-scopes:   ics-residency-derive-focal-scope-ids
  project-scopes:        ics-residency-project-temporal-scopes
  project-bundle:        ics-residency-project-bundle
  plan-entropy-caps:     ics-residency-plan-entropy-layer-caps
  reconcile!:            ics-residency-reconcile!
  begin-turn!:           ics-residency-begin-turn!
  commit-turn!:          ics-residency-commit-turn!)

(.def (EntropyWeightedTemporalScopeResidencyFeature. @ TemporalScopeResidencyFeature.)
  projector:             EntropyWeightedResidencyProjector.
  policy:                EntropyWeightedLayerQuotaPolicy.)

(.def (LexicographicLcbTemporalScopeResidencyFeature. @ EntropyWeightedTemporalScopeResidencyFeature.)
  policy:                LexicographicLcbTieringPolicy.
  tiering-policy:   LexicographicLcbTieringPolicy.)

(def TemporalScopeResidencyExports
  (.o (feature := 'temporal-scope-residency)
      (implementation := 'ics-temporal-scope-entropy-residency-mop)
      (projector := TemporalScopeResidencyProjector.)
      (entropy-projector := EntropyWeightedResidencyProjector.)
      (policy := PercentageQuotaEnvelopePolicy.)
      (entropy-policy := EntropyWeightedLayerQuotaPolicy.)
      (tiering-policy := LexicographicLcbTieringPolicy.)
      (choice-engine := TemporalScopeChoiceEngine.)
      (classify-phase := ascent-classify-lexicographic-phase-order)))

(def (EnableTemporalScopeResidency (inherited :~ object?))
  (.o (:: self inherited)
      (temporal-scope-residency := TemporalScopeResidencyExports)))
