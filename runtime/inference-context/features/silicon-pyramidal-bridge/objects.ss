;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Metal 3 Bridge & Composed System Assembly for
;;; `(inference-context +silicon-pyramidal-bridge)` (ZERO duplicated prototypes!).

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "../../causal-mvcc-ascent.ss"
        "../dynamic-parser-plugins/objects.ss"
        "../structural-kv-hit-lattice/objects.ss"
        "../org-gql-jump-materializer/objects.ss"
        "../temporal-scope-residency/objects.ss"
        "./silicon-bridge.ss")

(export
  SiliconPyramidalBridge.
  InferenceContextSystem.
  InferenceContextExports
  EnableInferenceContext)

(.def SiliconPyramidalBridge.
  model-blind?: #t
  topology-discovery: ics-discover-gpu-topology
  layer-keys-extractor: ics-extract-layer-keys-f32
  layer-query-extractor: ics-extract-layer-query-f32
  layer-gqa-queries-extractor: ics-extract-layer-gqa-queries-f32
  live-pyramid-builder: ics-build-layer-pyramid
  layer-emmu-kv-slab-byte-size: ics-layer-emmu-kv-slab-byte-size
  topology-emmu-kv-slab-byte-size: ics-topology-emmu-kv-slab-byte-size
  emmu-kv-slab-mount-admissible?: ics-emmu-kv-slab-mount-admissible?
  capture-emmu-kv-slab!: ics-capture-emmu-kv-slab!
  mount-emmu-kv-slab!: ics-mount-emmu-kv-slab!
  free-emmu-kv-slab!: ics-free-emmu-kv-slab!)

(.def InferenceContextSystem.
  ir: ContextC4AlgebraLibrary.
  hits: StructuralKvHitLattice.
  pyramid: PyramidalSuperBlockIndex.
  allocator: MultiTierResidencyAllocator.
  resonance: ContextDecodeResonanceBus.
  silicon: SiliconPyramidalBridge.
  parser-bridge: DynamicParserPluginBridge.
  mvcc-ascent: CausalAscentMvccEngine.
  gql-jump: OrgGqlJumpMaterializer.
  temporal-scope-residency: EntropyWeightedTemporalScopeResidencyFeature.)

(def InferenceContextExports
  (.o (feature := 'silicon-pyramidal-bridge)
      (implementation := 'model-blind-metal-silicon-pyramidal-bridge)
      (library := 'tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/interface)
      (system := InferenceContextSystem.)
      (ir := ContextC4AlgebraLibrary.)
      (hits := StructuralKvHitLattice.)
      (pyramid := PyramidalSuperBlockIndex.)
      (allocator := MultiTierResidencyAllocator.)
      (resonance := ContextDecodeResonanceBus.)
      (parser-bridge := DynamicParserPluginBridge.)
      (mvcc-ascent := CausalAscentMvccEngine.)
      (gql-jump := OrgGqlJumpMaterializer.)
      (temporal-scope-residency := EntropyWeightedTemporalScopeResidencyFeature.)
      (silicon := SiliconPyramidalBridge.)))

(def (EnableInferenceContext (inherited :~ object?))
  (.o (:: self inherited)
      (silicon-pyramidal-bridge := InferenceContextExports)))
