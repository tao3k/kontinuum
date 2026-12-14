;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/objects
;;;
;;; Yuanxu POO/CLOS-MOP Prototypes & Feature Refinement Object for
;;; `(inference-context +silicon-pyramidal-bridge)` (RFC-0006 Inference Context System).

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "types.ss"
        "hit-lattice.ss"
        "pyramidal-index.ss"
        "residency-resonance.ss"
        "silicon-bridge.ss"
        "parser-plugin-bridge.ss"
        "causal-mvcc-ascent.ss"
        "org-gql-jump.ss")

(export
  StructuralKvHitLattice.
  PyramidalSuperBlockIndex.
  MultiTierResidencyAllocator.
  ContextDecodeResonanceBus.
  SiliconPyramidalBridge.
  DynamicParserPluginBridge.
  CausalAscentMvccEngine.
  OrgGqlJumpMaterializer.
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

(.def DynamicParserPluginBridge.
  zero-hardcoded-format-whitelist?: #t
  lossless-byte-span-bijection?: #t
  bpe-seam-merge-free-certified?: #t
  create-registry: create-ics-plugin-registry
  register-plugin!: ics-register-parser-plugin!
  lookup-plugin: ics-lookup-parser-plugin
  list-plugins: ics-list-parser-plugins
  verify-contiguous-spans: ics-verify-contiguous-byte-spans
  certify-bpe-seam: ics-certify-bpe-seam
  discourse-coref-preserved?: ics-discourse-coref-preserved?
  make-org-subtree-plugin: ics-make-org-subtree-plugin
  make-discourse-prose-plugin: ics-make-discourse-prose-plugin
  make-antlr4-grammar-plugin: ics-make-antlr4-grammar-plugin
  make-iso-bnf-grammar-plugin: ics-make-iso-bnf-grammar-plugin
  run-plugin-to-c4-atoms: ics-run-plugin-to-c4-atoms)

(.def CausalAscentMvccEngine.
  global-scc-zero?: #t
  epoch-fenced-ascent-closure?: #t
  qsbr-zero-dangling-slabs?: #t
  routing-drop-admissible?: ics-routing-drop-admissible?
  two-stage-thermodynamic-route: ics-two-stage-thermodynamic-route
  verify-c4-precedence-order: ics-verify-c4-precedence-order
  nodes-c4-orthogonal?: ics-nodes-c4-orthogonal?
  create-mvcc-qsbr-store: create-ics-mvcc-qsbr-store
  mvcc-current-snapshot: ics-mvcc-current-snapshot
  mvcc-fork-agent-view: ics-mvcc-fork-agent-view
  mvcc-commit-stratum-one!: ics-mvcc-commit-stratum-one!
  mvcc-pin-reader!: ics-mvcc-pin-reader!
  mvcc-unpin-reader!: ics-mvcc-unpin-reader!
  qsbr-retire-slab!: ics-qsbr-retire-slab!
  qsbr-can-reclaim?: ics-qsbr-can-reclaim?
  qsbr-reclaim-safe-slabs!: ics-qsbr-reclaim-safe-slabs!
  admit-ascent-relation: ics-admit-ascent-relation
  ascent-derive-reachable-and-cycles: ics-ascent-derive-reachable-and-cycles)

(.def OrgGqlJumpMaterializer.
  reuses-native-iso-gql-parser?: #t
  dual-channel-zero-miss-jump?: #t
  six-guard-numerical-kv-binding?: #t
  zero-auxiliary-llm-indexing?: #t
  create-store: create-ics-org-gql-store
  upsert-node!: ics-org-gql-upsert-node!
  add-edge!: ics-org-gql-add-edge!
  node-count: ics-org-gql-node-count
  edge-count: ics-org-gql-edge-count
  durable-bytes: ics-org-gql-durable-bytes
  edges: ics-org-gql-edges
  kv-numerical-witness-admissible?: ics-kv-numerical-witness-admissible?
  symbolic-jump: ics-org-gql-symbolic-jump
  dual-channel-jump!: ics-org-gql-dual-channel-jump!
  zero-llm-incremental-index-step: ics-zero-llm-incremental-index-step
  endorse-hot-trigger-proposal!: ics-endorse-hot-trigger-proposal!)

(.def InferenceContextSystem.
  ir: ContextC4AlgebraLibrary.
  hits: StructuralKvHitLattice.
  pyramid: PyramidalSuperBlockIndex.
  allocator: MultiTierResidencyAllocator.
  resonance: ContextDecodeResonanceBus.
  silicon: SiliconPyramidalBridge.
  parser-bridge: DynamicParserPluginBridge.
  mvcc-ascent: CausalAscentMvccEngine.
  gql-jump: OrgGqlJumpMaterializer.)

(def InferenceContextExports
  (.o (feature := 'silicon-pyramidal-bridge)
      (implementation := 'c4-algebraic-five-mode-structural-kv-hit-and-pyramidal-residency)
      (library := 'tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/interface)
      (system := InferenceContextSystem.)
      (ir := ContextC4AlgebraLibrary.)
      (hits := StructuralKvHitLattice.)
      (pyramid := PyramidalSuperBlockIndex.)
      (allocator := MultiTierResidencyAllocator.)
      (resonance := ContextDecodeResonanceBus.)
      (parser-bridge := DynamicParserPluginBridge.)
      (mvcc-ascent := CausalAscentMvccEngine.)
      (gql-jump := OrgGqlJumpMaterializer.)))

(def (EnableInferenceContext (inherited :~ object?))
  (.o (:: self inherited)
      (silicon-pyramidal-bridge := InferenceContextExports)))
