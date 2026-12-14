;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/inference-context/objects
;;;
;;; Yuanxu POO/CLOS-MOP Prototypes & Feature Refinement Object for
;;; `(residency +inference-context)` (RFC-0006 Inference Context System).

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "types.ss"
        "hit-lattice.ss"
        "pyramidal-index.ss"
        "residency-resonance.ss"
        "silicon-bridge.ss")

(export
  StructuralKvHitLattice.
  PyramidalSuperBlockIndex.
  MultiTierResidencyAllocator.
  ContextDecodeResonanceBus.
  SiliconPyramidalBridge.
  InferenceContextSystem.
  InferenceContextExports
  EnableInferenceContext)

(.def StructuralKvHitLattice.
  hit-modes: 5
  strict-default-zero-ulp?: #t
  star-causal-offset-invariant?: ics-star-causal-offset-invariant?
  admit-cold-slab-codec?: ics-admit-cold-slab-codec?
  classify-region-hit: ics-classify-region-hit
  plan-structural-hits: ics-plan-structural-hits
  plan-causal-diff-hits: ics-plan-causal-diff-hits
  gdn-monoid-identity: ics-gdn-monoid-identity
  gdn-monoid-apply: ics-gdn-monoid-apply
  gdn-monoid-compose: ics-gdn-monoid-compose)

(.def PyramidalSuperBlockIndex.
  level-zero-stride: +ics-default-leaf-stride+
  level-one-fanout: +ics-default-mid-fanout+
  level-two-fanout: +ics-default-top-fanout+
  exact-min-max-envelope?: #t
  hybrid-frequency-split?: #t
  classify-frequency-planes: ics-classify-frequency-planes
  build: ics-build-pyramidal-index
  query-surviving: ics-pyramidal-query-surviving
  verify-zero-false-skip: ics-pyramidal-verify-zero-false-skip
  estimate-three-million-evals: ics-pyramidal-estimate-three-million-evals)

(.def MultiTierResidencyAllocator.
  supports-single-host-half-million?: #t
  supports-distributed-multi-million?: #t
  region-aligned-sharding?: #t
  compute-tier-one-bytes: ics-compute-tier-one-bytes
  compute-naive-flat-kv-bytes: ics-compute-naive-flat-kv-bytes
  plan-residency-tiers: ics-plan-residency-tiers
  shard-tile-admissible?: ics-shard-tile-admissible?
  reduce-distributed-softmax-tiles: ics-reduce-distributed-softmax-tiles)

(.def ContextDecodeResonanceBus.
  strict-hysteresis?: #t
  maxwell-observer-bounded?: #t
  wait-free-cas-cow?: #t
  create: create-ics-resonance-bus
  snapshot: ics-resonance-bus-snapshot
  region-tier: ics-resonance-bus-region-tier
  step!: ics-resonance-bus-step!
  telemetry: ics-resonance-bus-telemetry)

(.def SiliconPyramidalBridge.
  model-blind?: #t
  discover-topology: ics-discover-gpu-topology
  extract-layer-keys: ics-extract-live-layer-keys-f32
  extract-layer-query: ics-extract-live-layer-query-f32
  build-live-pyramid: ics-build-live-layer-pyramid)

(.def InferenceContextSystem.
  ir: ContextC4AlgebraLibrary.
  hits: StructuralKvHitLattice.
  pyramid: PyramidalSuperBlockIndex.
  allocator: MultiTierResidencyAllocator.
  resonance: ContextDecodeResonanceBus.
  silicon: SiliconPyramidalBridge.)

(def InferenceContextExports
  (.o (feature := 'inference-context-system)
      (implementation := 'c4-algebraic-five-mode-structural-kv-hit-and-pyramidal-residency)
      (library := 'tao3k/kontinuum/runtime/residency/features/inference-context/interface)
      (system := InferenceContextSystem.)
      (ir := ContextC4AlgebraLibrary.)
      (hits := StructuralKvHitLattice.)
      (pyramid := PyramidalSuperBlockIndex.)
      (allocator := MultiTierResidencyAllocator.)
      (resonance := ContextDecodeResonanceBus.)))

(def (EnableInferenceContext (inherited :~ object?))
  (.o (:: self inherited)
      (inference-context := InferenceContextExports)))
