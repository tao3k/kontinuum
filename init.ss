;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Multi-window Yuanxu root declaration for Kontinuum.
;;; Sub-domains mount cleanly by architectural plane with orthogonal dotted
;;; tags and 3-axis Profiles (exec.*, tiering.*, assurance.*).
(import :tao3k/yuanxu/module-system/selection/init-syntax)

(yuanxu!
  ;; ── Foundational Yuanxu Standard Library (POO Prototypes, Contracts & Algorithms) ──
  :load-modules "./std"
    mode: explicit
    mount: Std
    export: StdSource
    :test-dir "./t"
    (types)
    (contracts)
    (protocols)
    (codec)
    (cjk)
    (decoding
      +bpat-governor
      +dflash
      +eagle3
      +eagle4
      +jacobi)
    (ops)
    (telemetry)
    (cache)
    (lease)
    (pipelines)
    (testing)
    (algorithms
      +pareto-overlap-model
      +csr-graph
      +spherical-cone-gumbel
      +sherman-morrison-rls
      +stratified-quant
      +interval-pruner
      +content-packstore
      +residency-vm
      +quant-codecs
      +suffix-automaton
      +ngram-engram
      +latent-micro-propagator
      +entropy-tree-governor
      +plas-tree-reshaper
      +utf-bpe-normalizer
      +lossless-gemv-cegar-planner
      +epistemic-tlb-slab
      +epistemic-governor
      +epistemic-frontier-kernels
      +lineage-pool
      +single-node-lowmem-energy-engine
      +long-horizon-lineage-ascent-evolution
      +long-horizon-resumable-branch-governor
      +epistemic-slab-packstore
      +diamond-suffix-salvage
      +still-ring-slab
      +tool-effect-and-causal-handoff
      +turn-quiescent-config-governor
      +coherent-serving-lease-governor
      +decision-head-uma-lease-governor
      +epistemic-decision-collapse
      +proof-carrying-skill-cartridge
      +epistemic-decision-packstore
      +reversible-epistemic-continuation
      +byzantine-epistemic-mesh
      +graph-diff-morphism
      +counterfactual-causal-refutation
      +self-evolving-verifier
      +semantic-residual-transport
      +epistemic-silicon-synthesis
      +margin-certified-depth-exit
      +epistemic-state-algebra
      +epistemic-fabric-governor
      +epistemic-sync-governor)

  ;; ── 3-Axis Orthogonal Profile Registry (exec.*, tiering.*, assurance.*) ──
  :load-modules "./profiles"
    mode: auto
    mount: Profiles
    export: ProfilesSource
    :test-dir "./t"

  ;; ── Continuation-Native Actor-Fanout Execution Plane (Explicit DI Modules + Features) ──
  :load-modules "./runtime"
    mode: explicit
    mount: Runtime
    export: RuntimeSource
    :profiles (exec.baseline-sim tiering.eta-predictive assurance.contract-verified)
    :test-dir "./t"
    (jepa)
    (continuation
      +control-sync-governor
      +think-trap
      +demand-ascent
      +effect-handlers
      +dual-slot-pipeline
      +dag-effects)
    (concurrency
      +actor-coordination
      +adaptive-actor-plan
      +actor-dispatch-pool
      +adaptive-actor-supervisor
      +actor-worker-pool
      +worker-io-lane
      +actor-continuation-lane
      +actor-executor)
    (batch-coalescer)
    (wavefront
      +epistemic-wave-governor
      +unified-wave-compiler
      +geometric-wave-horizon
      +compute-dag-installer
      +dense-router
      +expert-planner
      +gguf-tokenizer
      +wavefront-runtime
      +spine-lda-wavefront
      +core-schedulers
      +elastic-wavefront-moe
      +spine-migration)
    (epistemic-collapse
      +speculative-draft
      +dflash-runtime
      +eagle-runtime
      +structural-grammar
      +jacobi-lookahead
      +epistemic-orchestrator
      +mcone-stratum
      +serving-regime-mop
      +structural-cone-spec
      +mcone-hole-mop
      +bitplane-fastweight
      +sampler-config
      +plan-repair-verifier
      +kbp-bilinear-decoder
      +epistemic-slot-slab
      +epistemic-frame-scheduler
      +spec-verify-lanes)
    (emmu-kv
      +kv-planner
      +strata-residency
      +fabric-session
      +mesh-serving-sync-governor
      +short-circuit-serving
      +gguf-tensor-index
      +bitplane-pager
      +predictive-pager
      +spectral-basis
      +tensor-abi
      +pingpong-lfu
      +mesh-emmu-cache
      +mesh-emmu-feedback
      +packstore-integrity-guard
      +emmu-scope-runtime
      +epistemic-mmu
      +branch-lease-lane
      +slab-buffer-pool
      +epoch-ledger
      +super-warp
      +strat-gdn
      +pipeline
      +half-precision-kv
      +int-matmul-kv
      +mixed-kv-tier
      +async-overlap
      +merkle-hybrid
      +spec-tree-verify
      +device-async-ffn
      +batched-tree-emmu
      +vpt-megawave
      +tiered-pyramid-ring
      +convergence-zerospill-wave
      +unified-end-to-end-wave
      +adaptive-serving-wave
      +graded-sparse-serving
      +ctx-governed-wave
      +escape-residency-wave
      +resumable-silicon-bank
      +streaming-silicon-fabric
      +durable-streaming-checkpoint
      +graceful-drain-checkpoint
      +observability-quota-drain
      +audit-chain-policy-reload
      +distributed-protocol
      +distributed-handoff-mesh
      +cluster-quorum-failover
      +federated-quorum-reconciler
      +federated-bloom-inventory
      +epistemic-tlb
      +upward-compiler
      +residual-state
      +fault-elevator
      +serving-lifecycle-governor
      +silicon-bank-governor
      +dag-sealing
      +ascent-governance
      +wire-frame-codec
      +plas-epistemic-wavefront
      +endogenous-self-gate
      +pd-slab-stage
      +packstore-ab-rotation
      +protocol-registry
      +kv-scope
      +graph-kv-session
      +prompt-prefix-cache
      +dual-view-isolation
      +kv-tiering-projection)
    (edvm
      +model-orchestration)
    (recurrent-state)
    (inference-engine
      +execution-policy)
    (inference-context
      +parser-plugins
      +kv-hit-lattice
      +org-gql-context
      +graphar-sediment
      +temporal-residency
      +pyramidal-index
      +reasoning-causality
      +structural-context-feed)
    (config
      +governed-reload
      +policy-envelope)
    (evolution
      +probationary-distiller)
    (epistemic-attention)
    (oopp-prefill)
    (oopp
      +prefill
      +block-isolated-attention)
    (residency
      +execution-residency
      +wave-arbiter
      +frontier-governance
      +residency-guard
      +pareto-kdt-governor
      +pressure-policy
      +oopp-effect-handlers
      +moe-strata-cache
      +spec-tree-actors
      +think-continuation-trap
      +oopp-wave-sync
      +hole-dag-actors
      +span-serving-actors
      +bitplane-fastweight-actors
      +memory-governor-policy
      +checkpoint-protocol
      +serving-session-records
      +scheduler-credit
      +memory-governor
      +residency-wave-guard
      +epistemic-serving
      +online-cut-policy
      +device-wave-drivers
      +layer-stream-coherency
      +spec-egress-broker
      +quant-dispatch
      +kernel-staging
      +batch-prep-lanes
      +ensemble-peer-tx
      +ensemble-peer-rx
      +semantic-repair-actor
      +crucible-cadence
      +ascent-policy-cone
      +subspace-wavefront
      +policy-proof-audit
      +policy-timeline
      +incremental-witness
      +cartridge-plane
      +trap-syscall
      +lookahead-prefetch
      +delta-strata-control
      +ensemble-host
      +shm-slab-lane
      +offheap-data-lane
      +silicon-concurrency
      +triple-overlap-scheduler
      +request-cascade
      +idwr-context-folding
      +idwr-tape-prewarm
      +idwr-natural-fork
      +idwr-nodecode-collapse
      +idwr-span-stream
      +idwr-mesh
      +offheap-session
      +expert-mesh
      +epistemic-coupling
      +subspace-head-bank
      +manifest-converged-topology
      +scheme-pure-boundary
      +lineage-session
      +kv-slice-worker
      +kv-tiering
      +kv-disk-store
      +certified-orchestrator
      +federated-fabric)
    (substrate-actuators)
    (wave-compiler
      +int-matmul
      +heterogeneous-glu
      +mixed-quant
      +vocab-head
      +gdn-chunk
      +dynamic-pipeline)

  ;; ── Typed Structural Parser, POO Contracts & Ascent Incremental Planner ──
  :load-modules "./compiler"
    mode: explicit
    mount: Compiler
    export: CompilerSource
    :profiles (exec.baseline-sim assurance.contract-verified)
    :test-dir "./t"
    (abi)
    (ascent-scheduler)
    (contract-decoder)
    (extension-registry)
    (graph-ir)
    (program-ir)
    (evolution)
    (stratum-graph-kv
      +compiler-sync-governor)

  ;; ── Epistemic Reasoning Plane (Temporal Causality, Evidence, Lineage Abstraction & Evolution) ──
  :load-modules "./reasoning"
    mode: explicit
    mount: Reasoning
    export: ReasoningSource
    :profiles (exec.baseline-sim assurance.contract-verified)
    :test-dir "./t"
    (decision-head)
    (evidence)
    (lineage)
    (temporal-causality)
    (evolution
      +reasoning-sync-governor
      +causal-anti-collapse
      +optimizer)
    (causal-stability
      +budget-envelope
      +phase-governor
      +speculative-loop-veto
      +novelty-conservation
      +scoped-endorser
      +wavefront-stability
      +cjk-stability)

  ;; ── Two-Tier Execution & Kernel Moat Co-Design Plane ──
  :load-modules "./kernel"
    mode: explicit
    mount: Kernel
    export: KernelSource
    :profiles (exec.persistent-megakernel assurance.batch-invariant)
    :test-dir "./t"
    (ring-buffer)
    (substrate)
    (s-tile-lang)
    (tile-pipeline
      +msl-staging
      +tile-op-lattice
      +unary-quant-ast
      +decode-ssm-ast
      +attention-moe-ast
      +vpt-shaders
      +dflash-ast
      +eagle-ast
      +graph-ast
      +shader-bundles)
    (tile-schedule
      +pareto-tile-engine
      +csr-dag-analyzer)
    (tile-crucible)
    (bitplane-dma
      +super32-scatter-gather
      +cxl-ub-chained-dma
      +vocab-centroid-epilogue
      +wavefront-epilogue-lowering
      +spec-tree-wave-lowering
      +superblock-tape-binding
      +multi-layer-superblock-stitcher)

  ;; ── Substrate-Native Epistemic & WEAVE Cluster Router Plane (Beyond vllm-router) ──
  :load-modules "./router"
    mode: explicit
    mount: Router
    export: RouterSource
    :profiles (exec.baseline-sim assurance.contract-verified)
    :test-dir "./t"
    (endogenous-substrate)
    (reasoning-lifecycle)
    (weave-fabric)
    (kernel-superwave)
    (weave-handoff)
    (quiescent-superwave)
    (progressive-cut-failover)
    (spacetime-cartridge-governor)
    (causal-clause-bitplane-governor)
    (federated-counter-gossip)
    (disaggregated-failover)
    (epistemic-fabric-scheduler)
    (wavefront-fabric-orchestrator)
    (spec-forest-risk-governor)
    (compound-shannon-autotuner)
    (declarative-policy-pipeline)

  ;; ── Pluggable POO C4 Model-Family Registry (ADR-0006 Step B) ──
  :load-modules "./models"
    mode: explicit
    mount: Models
    export: ModelsSource
    :profiles (exec.baseline-sim assurance.contract-verified)
    :test-dir "./t"
    (spec)
    (profile)
    (llama)
    (qwen)
    (gemma)
    (mla-moe)
    (hybrid-ssm)
    (looped-depth)
    (oracles)
    (mtl-graph
      +mcone)

  ;; ── Executable RFC Phase-0 Verification Scenarios ──
  :load-modules "./scenarios"
    mode: auto
    mount: Scenarios
    export: ScenariosSource
    :test-dir "./t"

  ;; ── Declarative Functional Formal Proof FunFlow Contract ──
  :load-modules "./dev/proofs/funflow"
    mode: auto
    mount: Proofs.Funflow
    export: ProofsFunflowSource
    :profiles (assurance.formal-bounded)
    :test-dir "./t"

  ;; Research ideas and their evidence are owned by Dev.paper.
  :load-modules "./dev"
    mode: explicit
    mount: Dev
    export: DevSource
    :test-dir "./t"
    (paper)

  ;; ── Actor-Fanout Continuous-Batching HTTP/SSE & Delimited-Continuation Server Plane ──
  ;; Domain-modularized under `./server` following the Yuanxu +feature architecture
  ;; (`poo-flow/modules/sandbox` pattern) so every server capability is explicit,
  ;; composable, and independently maintainable:
  :load-modules "./server"
    mode: explicit
    mount: Server
    export: ServerSource
    :test-dir "./t"
    (wire
      +token-codec
      +route-dispatch
      +http-framework)
    (actor-protocol
      +epistemic-control
      +bucket-zero-gossip
      +staging-transport)
    (scheduler-plane
      +delta-strata
      +oopp-hybrid-wave
      +sse-zero-rollback
      +speculative-cascade
      +continuation-session
      +dusa-open-race)
    (http-plane
      +decision-stream
      +escalation-stream
      +causal-operator
      +mcone-serving
      +microkernel-gateway
      +cluster-gateway
      +delimited-gateway)

  ;; ── Co-located Formal Verification Models (Quint / Lean) ──
  :load-modules "./dev/proofs/quint"
    mode: auto
    mount: Proofs.Quint
    export: ProofsQuintSource
    :profiles (assurance.formal-bounded)
    :test-dir "./t"

  ;; ── External Agentic-AI-Lab Libraries (TemporalCausality + Context System + GraphEngine) ──
  :load-modules (from: :tao3k/agentic-ai-lab/init ModulesSource)
    mode: explicit
    mount: AgenticLabModules
    (temporal-causality)
    (ai-agentic-context)
    (graph-engine)

  ;; ── Yuanxu-Managed LLM-Task, Metal Hardware & E2E Benchmarks ──
  ;; Strictly excluded from top-level production builds via `.make-spec-without`
  ;; in `build.ss` and compiled on demand via `build.ss --benchmarks`
  ;; (`.make-spec-for mounts: '(Benchmarks)`). Pure component micro-benchmarks
  ;; live in hygienic `Std.Testing` suites under `t/yanxu/`.
  :load-modules "./benchmarks"
    mode: explicit
    mount: Benchmarks
    export: BenchmarksSource
    :test-dir "./t"
    (decision-collapse)
    (decision-head)
    (temporal-causality))
