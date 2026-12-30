;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature (`+org-gql-jump-materializer`).
;;; Sole authoritative definitions of `OrgGqlJumpMaterializer.`,
;;; `MultiTierResidencyAllocator.`, and `ContextDecodeResonanceBus.`.

(import (only-in :clan/poo/object .def .o .mix)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/elements
                 context-org-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-projection
                 agentic-ai-lab-ai-agentic-context-org-element-graph)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-gql
                 agentic-ai-lab-ai-agentic-context-org-elements-select
                 agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable
                 agentic-ai-lab-ai-agentic-context-org-graph-scc-zero?
                 agentic-ai-lab-ai-agentic-context-org-graph-add-certified-edge)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-repair
                 agentic-ai-lab-ai-agentic-context-ast-auto-repair
                 agentic-ai-lab-ai-agentic-context-endorse-org-trigger-proposal)
        "./materializer.ss"
        "./org-gql-jump.ss"
        "./org-contract.ss"
        "./org-layer-envelope.ss"
        "./star-causal-org-kv-projector.ss"
        "./memory-architecture-contract.ss"
        "./org-babel-gql-eval.ss"
        "./org-gql-delta-ast-parser.ss"
        "./epistemic-dred-ledger.ss"
        "./epistemic-dred-unfold.ss"
        "./org-babel-three-plane-folder.ss"
        "./symbolic-dred-proof-projector.ss"
        "./counterfactual-gotcha-consolidator.ss"
        "./conjunctive-transition-recall.ss"
        "./structural-ast-scope-projector.ss"
        "./ascent-closed-ast-auditor.ss"
        "./unified-org-fold-memory.ss"
        "./abductive-multiwave-gql-controller.ss"
        "./zero-fold-hierarchical-gql-planner.ss"
        "./recursive-pyramidal-org-fold.ss"
        "./org-babel-gql-compressor.ss"
        "./residency-resonance.ss"
        "./holographic-corouting.ss"
        "./org-metadata-ssot.ss"
        "./org-temporal-memory-dsl.ss"
        "./org-elements-sexpr-search.ss"
        "./uncompressed-kv-precision-search.ss"
        "./org-symbiotic-enrich-persistence.ss"
        "./org-homoiconic-dsl-ssot.ss"
        "../graphar-sediment/org-mrr-graphar-sediment.ss"
        "../graphar-sediment/org-mrr-graphar-disk-store.ss"
        "../graphar-sediment/emmu-kv-disk-accelerator-port.ss"
        "../graphar-sediment/kontgar-streaming-sediment.ss"
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-admission-gate)

(export
  OrgGqlJumpMaterializer.
  OrgBabelGqlCompressor.
  OrgMetadataSsot.
  OrgElementsSexprSearcher.
  EpistemicMvccOrgInterlock.
  OrgGraphSearchIndex.
  IsoGqlOrgTranslator.
  SymbioticMachineCalibrator.
  UncompressedEmmuKvDirectory.
  OrgSymbioticEnrichPersister.
  OrgStandardWorkflowPolicy.
  EpistemicDslConvergenceInterface.
  OrgHomoiconicDslSsot.
  MicroGraphArCompiler.
  MicroGraphArCodec.
  ColumnarWorklistDredEngine.
  EpistemicSedimentLifecycle.
  OrgMrrGraphArSedimentAdapter.
  MrrDataDuckDbViewDescriptor.
  PersistentMrrGraphArStore.
  PersistentEmmuKvSlabStore.
  KontgarStreamingSediment.
  EpistemicDredUnfold.
  OrgBabelThreePlaneFolder.
  SymbolicDredProofProjector.
  CounterfactualGotchaConsolidator.
  ConjunctiveTransitionRecall.
  StructuralAstScopeProjector.
  AscentClosedAstAuditor.
  UnifiedOrgFoldMemory.
  AbductiveMultiWaveGqlController.
  SymbioticDslCalibrator.
  EpistemicHomoiconicRuleEngine.
  EpistemicMemoryBeliefReviser.
  EpistemicCausalCutResolver.
  CausalExperienceAdmissionGate.
  MultiTierResidencyAllocator.
  ContextDecodeResonanceBus.
  HolographicCoRouting.
  org-gql-jump-materializer-feature
  EnableOrgGqlJumpMaterializer
  (import: "./org-layer-envelope.ss")
  (import: "./star-causal-org-kv-projector.ss")
  (import: "./memory-architecture-contract.ss")
  (import: "./org-babel-gql-eval.ss")
  (import: "./org-gql-delta-ast-parser.ss")
  (import: "./epistemic-dred-ledger.ss")
  (import: "./epistemic-dred-unfold.ss")
  (import: "../graphar-sediment/kontgar-streaming-sediment.ss"))

(.def OrgGqlJumpMaterializer.
  reuses-native-iso-gql-parser?: #t
  dual-channel-zero-miss-jump?: #t
  six-guard-numerical-kv-binding?: #t
  zero-auxiliary-llm-indexing?: #t
  ;; Upstream `tao3k/agentic-ai-lab` native Org / ISO GQL / AST Repair libraries (Rule 4d)
  parse-org-document: context-org-document
  build-org-element-graph: agentic-ai-lab-ai-agentic-context-org-element-graph
  select-org-gql: agentic-ai-lab-ai-agentic-context-org-elements-select
  org-graph-hop-reachable: agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable
  org-graph-scc-zero?: agentic-ai-lab-ai-agentic-context-org-graph-scc-zero?
  org-graph-add-certified-edge: agentic-ai-lab-ai-agentic-context-org-graph-add-certified-edge
  org-graph-dual-channel-jump: ics-org-graph-dual-channel-jump
  ast-auto-repair: agentic-ai-lab-ai-agentic-context-ast-auto-repair
  endorse-org-trigger: agentic-ai-lab-ai-agentic-context-endorse-org-trigger-proposal
  ;; Native POO OrgContractSchema + Org Elements + OrgContextLayer DAG + Progressive bridge
  emmu-kv-contract-schema: InferenceContextEmmuKvContractSchema.
  emmu-kv-child-contract-schema: InferenceContextEmmuKvChildContractSchema.
  emmu-kv-contract-catalog: InferenceContextOrgContractCatalog
  extract-org-element-sections: ics-extract-org-element-sections
  project-progressive-org-sections: ics-project-progressive-org-sections
  resolve-org-contract-layer-dag: ics-resolve-org-contract-layer-dag
  compute-org-dred-blast-radius: ics-compute-org-dred-blast-radius
  ;; Native `:clan/poo` C4 Org Object Layers & Structural Turn Envelope
  build-org-c4-layer: ics-build-org-c4-layer
  org-layer-precedence-chain: org-layer-precedence-chain
  select-org-layer-checkpoints: org-layer-select-checkpoints
  estimate-org-layer-hits: org-layer-estimate-hit-layers
  build-structural-turn-envelope: ics-build-structural-turn-envelope
  ;; Native POO Org-Babel × ISO GQL Four-Tier Lossless Compressor & Parser-Verified Upsert
  babel-compressor: OrgBabelGqlCompressor.
  extract-babel-graph: ics-extract-org-babel-graph
  compress-babel-gql: ics-compress-org-babel-gql
  babel-dred-blast-radius: ics-babel-compute-dred-blast-radius
  upsert-babel-results: ics-org-babel-upsert-results-certified
  ;; Native POO Org-Native Unified Metadata SSOT (`Rule 8` × `Law 1` × `Law 8`)
  metadata-ssot: OrgMetadataSsot.
  extract-section-metadata: ics-org-extract-section-metadata-from-scanned
  extract-root-layer-directives: ics-org-extract-root-layer-directives
  upsert-section-metadata: ics-org-upsert-section-metadata-certified
  strip-all-emmu-meta: ics-org-strip-all-emmu-meta-certified
  hydrate-certified-metadata: ics-org-hydrate-certified-metadata
  query-sections-by-meta: ics-org-query-sections-by-meta
  org-layer-from-pure-org: ics-org-layer-from-pure-org
  resolve-pure-org-layer-dag: ics-resolve-pure-org-layer-dag
  ;; Native POO Law 9 Adaptive Org-Elements S-Expr Searcher × Tri-Modal MVCC × ISO GQL Interlock
  sexpr-searcher: OrgElementsSexprSearcher.
  mvcc-interlock: EpistemicMvccOrgInterlock.
  graph-search-index: OrgGraphSearchIndex.
  gql-org-translator: IsoGqlOrgTranslator.
  symbiotic-calibrator: SymbioticMachineCalibrator.
  uncompressed-kv-directory: UncompressedEmmuKvDirectory.
  build-graph-index: epistemic-build-org-graph-index
  calibrate-query: symbiotic-machine-calibrate-query
  calibrate-enrichments: symbiotic-machine-calibrate-enrichments
  plan-uncompressed-kv-search: ics-plan-uncompressed-kv-precision-search
  plan-hardware-exclude-search: ics-plan-uncompressed-kv-hardware-exclude-search
  enrich-persister: OrgSymbioticEnrichPersister.
  persist-calibrated-enrichments: ics-persist-calibrated-enrichments-to-org
  org-workflow-base: OrgStandardWorkflowPolicy.
  unified-org-fold-memory: UnifiedOrgFoldMemory.
  conjunctive-transition-recall: ConjunctiveTransitionRecall.
  structural-ast-scope-projector: StructuralAstScopeProjector.
  ascent-closed-ast-auditor: AscentClosedAstAuditor.
  dsl-convergence-interface: EpistemicDslConvergenceInterface.
  homoiconic-dsl-ssot: OrgHomoiconicDslSsot.
  micro-graphar-compiler: MicroGraphArCompiler.
  sediment-lifecycle: EpistemicSedimentLifecycle.
  mrr-graphar-sediment: OrgMrrGraphArSedimentAdapter.
  duckdb-view-descriptor: MrrDataDuckDbViewDescriptor.
  dsl-calibrator: SymbioticDslCalibrator.
  homoiconic-rule-engine: EpistemicHomoiconicRuleEngine.
  memory-belief-reviser: EpistemicMemoryBeliefReviser.
  compute-memory-dred-revision: epistemic-memory-compute-dred-revision
  causal-cut-resolver: EpistemicCausalCutResolver.
  resolve-causal-cut: epistemic-resolve-causal-cut
  causal-admission-gate: CausalExperienceAdmissionGate.
  admit-turn-output-verbatim: epistemic-admit-turn-output-verbatim
  extract-epistemic-graph: ics-extract-org-epistemic-graph
  project-sexpr-mvcc-interlock: ics-project-org-sexpr-mvcc-interlock
  unified-dred-blast-radius: ics-org-sexpr-unified-dred-blast-radius
  make-org-layer: make-org-context-layer
  extend-org-layer: extend-org-context-layer
  org-layer-from-json: org-context-layer-from-json-string
  make-memory-org-resolver: make-memory-org-source-resolver
  ;; Persistent functional OrgContext × GQL jump & hardware budgets
  symbolic-hop-reachable: org-gql-symbolic-hop-reachable
  execute-dual-channel-jump: org-gql-execute-dual-channel-jump
  endorse-hot-trigger-proposal: org-gql-endorse-hot-trigger-proposal
  routing-drop-admissible?: thermodynamic-routing-drop-admissible?
  select-top-m: thermodynamic-select-top-m
  indexing-satisfies-maxwell?: org-indexing-satisfies-maxwell?
  resonance-step: org-ics-resonance-step
  low-spec-budget: LowSpecWorkstationBudget.
  high-spec-budget: HighSpecClusterBudget.
  ;; Wait-free CAS-COW OrgGql store & F12 endorser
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

(.def MultiTierResidencyAllocator.
  scale-free-unbounded-durable-org?: #t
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

(.def org-gql-jump-materializer-feature
  feature: 'org-gql-jump-materializer
  implementation: 'scale-free-dual-channel-org-gql-jump-materializer
  materializer: OrgGqlJumpMaterializer.
  allocator: MultiTierResidencyAllocator.
  resonance: ContextDecodeResonanceBus.
  holographic: HolographicCoRouting.)

(def (EnableOrgGqlJumpMaterializer scope)
  (.mix (.o org-gql-jump-materializer: org-gql-jump-materializer-feature)
        scope))
