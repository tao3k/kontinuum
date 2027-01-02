;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single Unified Public Facade & Composed System Assembly for
;;; `Runtime.InferenceContext` (`runtime/inference-context/system.ss`).
;;;
;;; Converges all 8 orthogonal zero-bridge features + Core `org-context-snapshot`
;;; / `org-packstore` + `+kv-hit-lattice` + `+org-gql-context` +
;;; `+reasoning-causality` + `+structural-context-feed` behind ONE clean import:
;;;   `(import :tao3k/kontinuum/runtime/inference-context/system)`

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "./types.ss"
        "./objects.ss"
        "./lifecycle.ss"
        "./causal-mvcc-ascent.ss"
        "./features/parser-plugins/objects.ss"
        "./features/kv-hit-lattice/objects.ss"
        "./features/org-gql-context/org-contract.ss"
        "./features/org-gql-context/org-layer-envelope.ss"
        "./features/org-gql-context/org-gql-jump.ss"
        "./features/org-gql-context/objects.ss"
        "./features/graphar-sediment/objects.ss"
        "./features/temporal-residency/objects.ss"
        "./features/pyramidal-index/objects.ss"
        "./features/reasoning-causality/objects.ss"
        "./features/structural-context-feed/objects.ss"
        "./features/memory-bench/objects.ss")

(export
  ;; Top-level unified POO system facade
  InferenceContextSystem.
  ;; Converged re-exports (zero deep submodule hunting for callers)
  (import: "./types.ss")
  (import: "./objects.ss")
  (import: "./lifecycle.ss")
  (import: "./features/kv-hit-lattice/objects.ss")
  (import: "./features/org-gql-context/org-contract.ss")
  (import: "./features/org-gql-context/org-layer-envelope.ss")
  (import: "./features/org-gql-context/org-gql-jump.ss")
  (import: "./features/reasoning-causality/objects.ss")
  (import: "./features/structural-context-feed/objects.ss")
  (import: "./features/memory-bench/objects.ss"))

(.def InferenceContextSystem.
  ir:                       ContextC4AlgebraLibrary.
  hits:                     StructuralKvHitLattice.
  trigger-policy:           StructuralKvTriggerPolicy.
  pyramid:                  PyramidalSuperBlockIndex.
  allocator:                MultiTierResidencyAllocator.
  resonance:                ContextDecodeResonanceBus.
  silicon:                  SiliconPyramidalBridge.
  pyramidal-index:          SiliconPyramidalIndex.
  parser-bridge:            DynamicParserPluginBridge.
  mvcc-ascent:              CausalAscentMvccEngine.
  gql-jump:                 OrgGqlJumpMaterializer.
  graphar-sediment:         GraphArSedimentFeature.
  temporal-scope-residency: EntropyWeightedTemporalScopeResidencyFeature.
  reasoning-causality:      ReasoningCausalityEngine.
  context-feed:             StructuralContextFeedEngine.
  memory-bench:             MemoryBenchFeature.)
