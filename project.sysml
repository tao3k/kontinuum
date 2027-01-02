// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 System Architecture Model for Kontinuum.
// Declares the decoupled full-engine foundation (ADR-0002..0015), orthogonal
// Format/Dtype/ModelSpec/Backend extension axes, Agent-Core C4 Graph-Native KV
// compilation, Yuanxu mount boundaries, strict Weaver (Agent Gateway) <->
// Kontinuum (Inference Engine) separation, dependency edges, and formal invariants.
package 'Kontinuum' {
    doc /* Rule-driven, incrementally-compiled, continuation-native full LLM inference engine on actor-fanout Gambit/Gerbil unified native threads (zero Rust/Python sidecar per ADR-0002 & ADR-0006; strict separation from Weaver Agent Gateway per ADR-0015). */

    part def 'ArchitecturalPlane';
    part def 'YuanxuModule';
    part def 'FormalArtifact';
    part def 'SubstrateAbi';
    part def 'ExternalSystem';

    part <'EXT-GW'> 'externalAgentGateway' : 'ExternalSystem' {
        doc /* External Policy-Governed AI Agent Gateway (Weaver, github.com/tao3k/weaver). Strictly owns routing, virtual models, Cedar policy evaluation/publication, Zero-Trust admission/FinalUse, authority ledgers, shared budgets, durable workflow recovery, protocol-person promotion, and multi-actor/tool orchestration. Invokes Kontinuum exclusively over the sealed 5-route OpenAI HTTP/SSE seam with opaque `kv_scope` isolation keys (ADR-0015). */
    }

    part <'KONT-SYS'> 'kontinuumEngine' {
        part 'profilesPlane' : 'ArchitecturalPlane' {
            doc /* 3-axis orthogonal profile namespace (exec.*, tiering.*, assurance.*) and Band-5 monotonic governance floor. */
            part 'inferenceProfiles' : 'YuanxuModule';
        }

        part 'modelsPlane' : 'ArchitecturalPlane' {
            doc /* Declarative POO C4 ModelSpec & Orthogonal Frontier Capability plane (ADR-0006 Step B, ADR-0018, strictly zero Any types, zero hardcoded model-version presets): base ModelSpec./TransformerSpec., Qwen2Spec., Qwen3Spec. (per-head QK-RMSNorm), LlamaSpec., and version-agnostic orthogonal Attention (GQA+QK-Norm | MLA | DSA Sparse-MLA) x FFN (Dense SwiGLU | Sparse MoE Softmax & Sigmoid+Aux-Free Bias) mixins (`models/mla-moe/`). */
            part 'spec' : 'YuanxuModule';
            part 'qwen2' : 'YuanxuModule';
            part 'qwen3' : 'YuanxuModule';
            part 'llama' : 'YuanxuModule';
            part 'mlaMoe' : 'YuanxuModule';
        }

        part 'runtimePlane' : 'ArchitecturalPlane' {
            doc /* Unified Actor-Fanout Execution, Modular Residency, Temporal-Causality & Open Multi-Cadence Self-Evolution Plane (backend- and format-agnostic, RUNTIME_IMPORTS_SERVER=0): SRFI-226 delimited continuations, unified N:M thread nurseries, emergent-floor unified-memory headroom governor, open N-stage CadenceOrchestratorProto., Temporal Causality x Gerbil-Ascent causal expert trigger engine, open N-lane pluggable-mutator/guard self-evolution & fail-closed federated strategy shadow-evaluation, Continuous Batching Coalescer, and off-heap linear COW KV/MLA/SSM arenas. */
            part 'continuation' : 'YuanxuModule';
            part 'fiberScheduler' : 'YuanxuModule';
            part 'batchCoalescer' : 'YuanxuModule';
            part 'recurrentState' : 'YuanxuModule';
            part 'memoryGovernor' : 'YuanxuModule';
            part 'residency' : 'YuanxuModule';
            part 'temporalCausality' : 'YuanxuModule';
            part 'evolution' : 'YuanxuModule';
            part 'inferenceEngine' : 'YuanxuModule';
        }

        part 'compilerPlane' : 'ArchitecturalPlane' {
            doc /* Compiler-First Graph IR, C4 Graph-Native KV Linearization (ADR-0007 2.0), Fusion Lowering & Contract Admission Plane: native Gerbil c4-linearize* stratified context compilation + embedded Gerbil-Ascent Datalog relational graph engine (transitive invalidation, cycle/PIC admission, dead overrides, multi-branch impact, cross-session global Spine sharing), Epoch Rebase, POO local incremental repair, CompilerExtensionManifest + Ascent checked admissibility, and LR/POO semantic decoding. */
            part 'graphIr' : 'YuanxuModule';
            part 'c4GraphKv' : 'YuanxuModule';
            part 'extensionRegistry' : 'YuanxuModule';
            part 'contractDecoder' : 'YuanxuModule';
            part 'ascentScheduler' : 'YuanxuModule';
        }

        part 'kernelPlane' : 'ArchitecturalPlane' {
            doc /* Pluggable Native Substrate & Multi-Backend Execution Plane (ADR-0002, ADR-0003, ADR-0006 Step B, ADR-0008): Unified Scheme Tile Pipeline + stable C11 Engine ABI (`kont_abi.h`, `kont_tensor.h`, `kont_backend.h`) hosting orthogonal Format Loaders (safetensors, zero-copy mmap GGUF v2/v3 with direct typed-weight export), Stateless Lock-Free Tokenizers (HF BPE & embedded GGUF BPE), Dtype/Quant Traits & 0-ULP Kernels (F32/F16/BF16/FP8_E4M3/Q8_0/Q4_0/Q4_K_M/Q6_K, Qwen3 per-head QK-RMSNorm, P3b register-tiled vec4/vec4_b4 LM-Head & 1sg_8x8 fused QKV/SwiGLU, Multi-Branch COW Speculative Tree with 152k GPU bitset & raw FP32 logits FNV-64 hashing, hardware Metal GPU timeline telemetry), and Backend Vtables (CPU AMX/NEON, Metal 4 GPU, CUDA VMM). */
            part 'tileSchedule' : 'YuanxuModule';
            part 'tilePipeline' : 'YuanxuModule';
            part 'ringBuffer' : 'YuanxuModule';
            part 'substrate' : 'YuanxuModule';
            part 'engineRegistryAbi' : 'SubstrateAbi';
            part 'formatLoaderAbi' : 'SubstrateAbi';
            part 'tokenizerAbi' : 'SubstrateAbi';
            part 'cpuBackendAbi' : 'SubstrateAbi';
            part 'metalBackendAbi' : 'SubstrateAbi';
            part 'cudaBackendAbi' : 'SubstrateAbi';
        }

        part 'verificationPlane' : 'ArchitecturalPlane' {
            doc /* Formal & Empirical Evidence Plane: executable RFC scenarios plus 33 Quint protocol models (with 202 adversarial fault-injection mutants) and 119 unbounded Lean 4.36.0 machine-checked theorems (ADR-0008, ADR-0010..0025). */
            part 'mvpPhase0' : 'YuanxuModule';
            part 'quintKvLifecycle' : 'FormalArtifact';
            part 'quintTileTaskEffectSafety' : 'FormalArtifact';
            part 'quintTransactionalRollback' : 'FormalArtifact';
            part 'quintAsyncMetalPipeline' : 'FormalArtifact';
            part 'quintEnginePluginDispatch' : 'FormalArtifact';
            part 'quintC4GraphKvCache' : 'FormalArtifact';
            part 'quintFanoutSpeculativeCowPipeline' : 'FormalArtifact';
            part 'quintCowSpeculativeTreeVerifier' : 'FormalArtifact';
            part 'quintLineageBatchedAttention' : 'FormalArtifact';
            part 'quintConcurrentSpecBatch' : 'FormalArtifact';
            part 'quintExecutionModeSelector' : 'FormalArtifact';
            part 'quintLineageTrajectorySpeculator' : 'FormalArtifact';
            part 'quintMatchGuidedSpecScheduler' : 'FormalArtifact';
            part 'quintSingleFlightCoalescedPrefill' : 'FormalArtifact';
            part 'quintStreamingLineageDualSlot' : 'FormalArtifact';
            part 'quintAdaptivePrefillChunking' : 'FormalArtifact';
            part 'quintKvTieringClosedLoopItl' : 'FormalArtifact';
            part 'quintAsyncPrefetchEnvelopeItl' : 'FormalArtifact';
            part 'quintCostGatedPrefetchLongCtx' : 'FormalArtifact';
            part 'quintDramSlabPoolLifecycle' : 'FormalArtifact';
            part 'quintCowDramDedupTiering' : 'FormalArtifact';
            part 'quintSpecCoexecDfaSampling' : 'FormalArtifact';
            part 'quintSlicedPipelinedKvTiering' : 'FormalArtifact';
            part 'quintKvQuantCompression' : 'FormalArtifact';
            part 'quintTier3DiskKvStore' : 'FormalArtifact';
            part 'quintMultiChoiceCowFanout' : 'FormalArtifact';
            part 'quintMlaLatentSparseMoe' : 'FormalArtifact';
            part 'quintQuantizedMlaMoeDsa' : 'FormalArtifact';
            part 'quintParametricQuantTileDispatch' : 'FormalArtifact';
            part 'quintGroupedAmxMlaMoe' : 'FormalArtifact';
            part 'quintFrontierGgufCudaMlaMoe' : 'FormalArtifact';
            part 'quintSafetensorsMlaCudaExec' : 'FormalArtifact';
            part 'quintHybridSsmCowCheckpoint' : 'FormalArtifact';
            part 'quintSpeculativeHybridSsmRing' : 'FormalArtifact';
            part 'quintFp8BlockscaleCudaAsyncMoe' : 'FormalArtifact';
            part 'quintCudaTiledWakeFdFp8E2e' : 'FormalArtifact';
            part 'quintHybridSsmFp8CudaTimeline' : 'FormalArtifact';
            part 'leanRefcountConservation' : 'FormalArtifact';
            part 'leanStreamingDualSlot' : 'FormalArtifact';
            part 'leanAdaptivePrefillChunking' : 'FormalArtifact';
            part 'leanKvTieringClosedLoopItl' : 'FormalArtifact';
            part 'leanAsyncPrefetchEnvelopeItl' : 'FormalArtifact';
            part 'leanCostGatedPrefetchLongCtx' : 'FormalArtifact';
            part 'leanDramSlabPoolLifecycle' : 'FormalArtifact';
            part 'leanCowDramDedupTiering' : 'FormalArtifact';
            part 'leanSpecCoexecDfaSampling' : 'FormalArtifact';
            part 'leanSlicedPipelinedKvTiering' : 'FormalArtifact';
            part 'leanKvQuantCompression' : 'FormalArtifact';
            part 'leanTier3DiskKvPersistence' : 'FormalArtifact';
            part 'leanMultiChoiceCowFanout' : 'FormalArtifact';
            part 'leanMlaLatentSparseMoe' : 'FormalArtifact';
            part 'leanQuantizedMlaMoeDsa' : 'FormalArtifact';
            part 'leanParametricQuantTileInvariance' : 'FormalArtifact';
            part 'leanGroupedAmxMlaMoeInvariance' : 'FormalArtifact';
            part 'leanFrontierGgufAndCudaMlaMoe' : 'FormalArtifact';
            part 'leanSafetensorsMlaMoeAndCudaExec' : 'FormalArtifact';
            part 'leanHybridSsmCowCheckpoint' : 'FormalArtifact';
            part 'leanSpeculativeHybridSsmConvergence' : 'FormalArtifact';
            part 'leanBlockScaledFp8AndCudaAsyncGroupedMoe' : 'FormalArtifact';
            part 'leanCudaTiledGemmAndWakeFdFp8E2e' : 'FormalArtifact';
            part 'leanHybridSsmFp8AndCudaTimelineUnion' : 'FormalArtifact';

            part 'gambitActorHandoffProof' : 'FormalArtifact';
            part 'treeCancelRadixProof' : 'FormalArtifact';
            part graphHandoffModel : 'FormalArtifact';
            part graphCancelCustodyProof : 'FormalArtifact';
            part paper : 'YuanxuModule';
            part clauseSuffixRejoinProof : 'FormalArtifact';
            part capabilitySharingProof : 'FormalArtifact';
            part ascentWaveCutsProof : 'FormalArtifact';
            part policyPanelProof : 'FormalArtifact';
            part conditionalLabelProof : 'FormalArtifact';
            part choicePrefixProof : 'FormalArtifact';
            part pageMaxSimProof : 'FormalArtifact';
            part visionEditionsProof : 'FormalArtifact';
            part rankHistoryProof : 'FormalArtifact';
            part entropyBranchGovernorProof : 'FormalArtifact';
            part structuralContextReadsProof : 'FormalArtifact';
            part sharedOrgEpochAmortizationProof : 'FormalArtifact';
            part structuralSemanticRouterProof : 'FormalArtifact';
            part graphKvLeveragePhaseDiagramProof : 'FormalArtifact';
            part quintC4LazyExpertOverclock : 'FormalArtifact';
            part leanC4LazyExpertOverclock : 'FormalArtifact';
            part leanFederatedEvolutionShadowSafety : 'FormalArtifact';
            part cbmcC4LazyExpertOverclock : 'FormalArtifact';
        }
    }

    // Core architectural dependency edges
    dependency 'runtime-uses-profiles'
        from 'kontinuumEngine'::'runtimePlane'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'compiler-lowers-models'
        from 'kontinuumEngine'::'compilerPlane'::'graphIr'
        to 'kontinuumEngine'::'modelsPlane'::'spec';
    dependency 'extension-registry-uses-graph-ir'
        from 'kontinuumEngine'::'compilerPlane'::'extensionRegistry'
        to 'kontinuumEngine'::'compilerPlane'::'graphIr';
    dependency 'extension-registry-dispatches-substrate'
        from 'kontinuumEngine'::'compilerPlane'::'extensionRegistry'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'compiler-uses-runtime-cont'
        from 'kontinuumEngine'::'compilerPlane'::'contractDecoder'
        to 'kontinuumEngine'::'runtimePlane'::'continuation';
    dependency 'compiler-uses-runtime-state'
        from 'kontinuumEngine'::'compilerPlane'::'contractDecoder'
        to 'kontinuumEngine'::'runtimePlane'::'recurrentState';
    dependency 'engine-uses-ascent-scheduler'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'compilerPlane'::'ascentScheduler';
    dependency 'engine-dispatches-unified-abi'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'kernelPlane'::'engineRegistryAbi';
    dependency 'fiber-scheduler-drives-substrate'
        from 'kontinuumEngine'::'runtimePlane'::'fiberScheduler'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'batch-coalescer-drives-substrate'
        from 'kontinuumEngine'::'runtimePlane'::'batchCoalescer'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'kernel-uses-profiles'
        from 'kontinuumEngine'::'kernelPlane'::'tileSchedule'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'registry-binds-backends'
        from 'kontinuumEngine'::'kernelPlane'::'engineRegistryAbi'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'registry-binds-cuda'
        from 'kontinuumEngine'::'kernelPlane'::'engineRegistryAbi'
        to 'kontinuumEngine'::'kernelPlane'::'cudaBackendAbi';
    dependency 'registry-binds-cpu'
        from 'kontinuumEngine'::'kernelPlane'::'engineRegistryAbi'
        to 'kontinuumEngine'::'kernelPlane'::'cpuBackendAbi';
    dependency 'phase0-verifies-all-planes'
        from 'kontinuumEngine'::'verificationPlane'::'mvpPhase0'
        to 'kontinuumEngine'::'runtimePlane'::'inferenceEngine';
    dependency 'proofs-verify-kv-lifecycle'
        from 'kontinuumEngine'::'verificationPlane'::'quintKvLifecycle'
        to 'kontinuumEngine'::'runtimePlane'::'recurrentState';
    dependency 'proofs-verify-nursery-cancel'
        from 'kontinuumEngine'::'verificationPlane'::'quintKvLifecycle'
        to 'kontinuumEngine'::'runtimePlane'::'fiberScheduler';
    dependency 'proofs-verify-tile-effect-linearity'
        from 'kontinuumEngine'::'verificationPlane'::'quintTileTaskEffectSafety'
        to 'kontinuumEngine'::'kernelPlane'::'tilePipeline';
    dependency 'proofs-verify-plugin-dispatch'
        from 'kontinuumEngine'::'verificationPlane'::'quintEnginePluginDispatch'
        to 'kontinuumEngine'::'kernelPlane'::'engineRegistryAbi';
    dependency 'c4-graph-kv-uses-ascent'
        from 'kontinuumEngine'::'compilerPlane'::'c4GraphKv'
        to 'kontinuumEngine'::'compilerPlane'::'ascentScheduler';
    dependency 'proofs-verify-c4-graph-kv'
        from 'kontinuumEngine'::'verificationPlane'::'quintC4GraphKvCache'
        to 'kontinuumEngine'::'compilerPlane'::'c4GraphKv';
    dependency 'proofs-verify-fanout-speculative-cow'
        from 'kontinuumEngine'::'verificationPlane'::'quintFanoutSpeculativeCowPipeline'
        to 'kontinuumEngine'::'runtimePlane'::'inferenceEngine';
    dependency 'proofs-verify-cow-speculative-tree'
        from 'kontinuumEngine'::'verificationPlane'::'quintCowSpeculativeTreeVerifier'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'proofs-verify-lineage-batched-attention'
        from 'kontinuumEngine'::'verificationPlane'::'quintLineageBatchedAttention'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-lineage-trajectory-speculator'
        from 'kontinuumEngine'::'verificationPlane'::'quintLineageTrajectorySpeculator'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'proofs-verify-match-guided-spec-scheduler'
        from 'kontinuumEngine'::'verificationPlane'::'quintMatchGuidedSpecScheduler'
        to 'kontinuumEngine'::'runtimePlane'::'inferenceEngine';
    dependency 'proofs-verify-single-flight-coalesced-prefill'
        from 'kontinuumEngine'::'verificationPlane'::'quintSingleFlightCoalescedPrefill'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-streaming-lineage-dual-slot'
        from 'kontinuumEngine'::'verificationPlane'::'quintStreamingLineageDualSlot'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-adaptive-prefill-chunking'
        from 'kontinuumEngine'::'verificationPlane'::'quintAdaptivePrefillChunking'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-kv-tiering-closed-loop-itl'
        from 'kontinuumEngine'::'verificationPlane'::'quintKvTieringClosedLoopItl'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-async-prefetch-envelope-itl'
        from 'kontinuumEngine'::'verificationPlane'::'quintAsyncPrefetchEnvelopeItl'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-cost-gated-prefetch-longctx'
        from 'kontinuumEngine'::'verificationPlane'::'quintCostGatedPrefetchLongCtx'
        to 'kontinuumEngine'::'kernelPlane'::'metalBackendAbi';
    dependency 'proofs-verify-dram-slab-pool-lifecycle'
        from 'kontinuumEngine'::'verificationPlane'::'quintDramSlabPoolLifecycle'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'proofs-verify-cow-dram-dedup-tiering'
        from 'kontinuumEngine'::'verificationPlane'::'quintCowDramDedupTiering'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';

    dependency 'scheme-compiler-lowers-compute-dag'
        from 'kontinuumEngine'::'compilerPlane'::'graphIr'
        to 'kontinuumEngine'::'kernelPlane'::'engineRegistryAbi';
    dependency 'gateway-invokes-engine-sealed-seam'
        from 'externalAgentGateway'
        to 'kontinuumEngine'::'runtimePlane'::'inferenceEngine';
    dependency 'proofs-verify-residency-and-evolution'
        from 'kontinuumEngine'::'verificationPlane'::'leanC4LazyExpertOverclock'
        to 'kontinuumEngine'::'runtimePlane'::'residency';
    dependency 'proofs-verify-federated-shadow-evolution'
        from 'kontinuumEngine'::'verificationPlane'::'leanFederatedEvolutionShadowSafety'
        to 'kontinuumEngine'::'runtimePlane'::'evolution';

    // Architectural Requirements & Invariants
    requirement def 'KontinuumInvariant';
    requirement <'REQ-GATEWAY-ENGINE-SEPARATION'> 'strictGatewayInferenceSeparation' : 'KontinuumInvariant' {
        doc /* Kontinuum is strictly an LLM inference engine and MUST maintain hard separation of concerns from the external Agent Gateway (Weaver, ADR-0015). Routing, virtual models, Cedar policy evaluation/minting, Trust Lattice endorsement/escalation, Zero-Trust authority ledgers, shared budgets, durable workflow recovery, protocol-person promotion, memory promotion banks, epistemic consolidation, and multi-actor/tool/sandbox orchestration belong exclusively in Weaver or the upstream Agent Runtime and are FORBIDDEN inside Kontinuum `server/`, `bin/`, and `runtime/`. Kontinuum exposes only the sealed 5-route OpenAI HTTP/SSE surface plus thin physical enforcement primitives co-located with KV slabs and weights (opaque 4-tuple `kv_scope` physical KV non-aliasing, C4 Graph-KV, bi-temporal `fact_updates` KV invalidation, Tier-0 `causal_context` cache, `ProducerDigest` weight/PSO epoch fencing, and Byte-DFA logit masking). */
    }
    requirement <'REQ-CONT-COW'> 'zeroCopyContinuationFork' : 'KontinuumInvariant' {
        doc /* Multi-shot continuation fork, speculative COW tree verification, and structured thread-nursery cancellation MUST share/reclaim ancestor KV/MLA/SSM blocks in O(1) with exact C11 atomic refcount conservation. */
    }
    requirement <'REQ-COMPILER-CONTRACT'> 'semanticGraphAndExtensionAdmission' : 'KontinuumInvariant' {
        doc /* Every compiler/kernel/format extension MUST declare machine-checkable Requirements, Effects, Invalidation scope, and Evidence receipts; Gerbil-Ascent MUST enforce admissibility at compile/regime-shift boundaries, and hot-swapping compiled execution plans MUST preserve in-flight ticket pins with zero UAF. */
    }
    requirement <'REQ-POO-PARSER'> 'structuralAndSemanticRollback' : 'KontinuumInvariant' {
        doc /* Gerbil-Parser LR checkpoints MUST mask syntactically illegal tokens via arbitrary-size vocab bitsets pre-sample, and Gerbil-POO ObjectContract violations MUST trigger mid-stream continuation rollback with transactional SSE buffering and instant KV reclamation. */
    }
    requirement <'REQ-DUAL-SPEED-SCHED'> 'fastPathPlasAndAsyncAscent' : 'KontinuumInvariant' {
        doc /* Per-token batch formation MUST execute in a sub-50us Fast-Path using Token-Budget coalescing and Autellix PLAS program-level fairness, while a retained Gerbil-Ascent Slow-Path incrementally derives Radix-TTL tiering, ETA prefetch, and cross-node spillover plans. */
    }
    requirement <'REQ-NO-HOTPATH-MIDDLEWARE'> 'directGambitToNativeAbi' : 'KontinuumInvariant' {
        doc /* Per-token control flow, unified-thread Nursery/Actor scheduling, zero-copy weight loading, and off-heap slab/ring submission MUST run directly in native Gambit-Multicore -> audited C11 Engine ABI with ZERO Rust/Tokio sidecar or Python/IPC middleware (ADR-0002 & ADR-0006 sealed). */
    }
    requirement <'REQ-BATCH-INVARIANCE'> 'deterministicEvidenceGate' : 'KontinuumInvariant' {
        doc /* Under assurance.batch-invariant, the 6-tuple kernel registry MUST admit only 0-ULP certified kernels across all backends and dtypes, gated by reproducible bit-exact evidence. */
    }
    requirement <'REQ-ORTHOGONAL-PLUGINS'> 'orthogonalFormatDtypeModelBackend' : 'KontinuumInvariant' {
        doc /* Adding a weight format (GGUF/safetensors), dtype/quantization (FP16/BF16/FP8/Q8_0/Q4_0/Q4_K_M/AWQ/MXFP4), orthogonal attention/FFN capability (GQA+QK-Norm/MLA/DSA Sparse-MLA/Sparse MoE/SSM), or accelerator backend (CPU/Metal/CUDA/ROCm/Vulkan/Ascend) MUST occur via registered vtables/descriptors with ZERO edits to serving or scheduler loops (ADR-0006, ADR-0018). */
    }
    requirement <'REQ-ORTHOGONAL-CAPABILITY-AXES'> 'zeroHardcodedModelVersionPresets' : 'KontinuumInvariant' {
        doc /* Engine primitives MUST expose model-version-agnostic orthogonal capability axes (Attention: GQA+QK-Norm | MLA | DSA Sparse-MLA x FFN: Dense SwiGLU | Sparse MoE Softmax & Sigmoid+Aux-Free Bias) with ZERO hardcoded model-version presets and ZERO fixed-size expert/rank/block stack limits; all geometry parameters flow dynamically from model metadata or caller-supplied descriptors (ADR-0018). */
    }
    requirement <'REQ-ZERO-MUTEX-FANOUT-PIPELINE'> 'lockFreeMultiCoreControlPlane' : 'KontinuumInvariant' {
        doc /* Tokenization MUST be stateless and thread-local (zero global tokenizer mutex), and post-step validation, 152k bitset compilation, and SSE dispatch MUST overlap with async GPU slots across fan-out cores via :std/sync/nursery and lock-free Vyukov :std/sync/channel. */
    }
    requirement <'REQ-GRAPH-NATIVE-C4-KV'> 'c4StratifiedGraphNativeKvCache' : 'KontinuumInvariant' {
        doc /* Agent-Core DAG views MUST compile via native Gerbil c4-linearize* with a single-chain suffix spine (pinning Stratum-0 Attention-Sink Anchor at index 0) and (stratum, birth_epoch, content_hash)-ordered mixins, decoupling internal Canonical S-expr AST from model-in-distribution wire rendering, enforcing zero Stale State Poisoning under Tier-1 0-ULP selective rollback, gating Tier-2 PIC strictly on DAG causal independence, and bounding Context Rot via lossless Epoch Rebase with exact COW slab conservation (ADR-0007). */
    }

    requirement <'REQ-DECLARATIVE-FUSION-MLIR-BOUNDARY'> 'schemeGraphFusionAndOfflineMlirCAbiGate' : 'KontinuumInvariant' {
        doc /* High-level graph fusion and incremental regime repair MUST remain in Kontinuum's lightweight Scheme Graph/Tile IR (`Compiler.graph-ir` + `Kernel.tile-pipeline`) with ZERO mandatory LLVM/MLIR C++ monolith in `csrc/`. Offline MLIR / SonicBoom / CuTe-DSL artifacts MAY enter exclusively at Layer 4 through the pure C ABI (`kont_linear_ops_t`) under a fail-closed admission gate enforcing backend match, zero `fast-math`, valid 0-ULP receipt under `Audit0ULP`, zero continuation-boundary crossing, and zero COW-refcount mutation (ADR-0036). */
    }
    requirement <'REQ-SCHEME-DAG-SOVEREIGNTY'> 'schemeComputeDagControlPlaneAndZeroLegacyCAbi' : 'KontinuumInvariant' {
        doc /* Compute DAG construction, operator fusion, O(1) incremental regime repair, closed-loop hysteresis-guarded live hot-swapping (`sync-server-dag-regime!`), hardware-calibrated thresholds (including CUDA Split-8 Flash-Decoding GQA `KONT_DAG_CUDA_SPLITK_GQA`, CUDA algebraic-collapse `PTQ1_0` `KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE`, CUDA selective final-token logits compaction `KONT_DAG_CUDA_SELECTIVE_LOGITS`, CUDA Looped Recurrent Depth / Signed FWHT `KONT_DAG_CUDA_LOOPED_DEPTH`, CUDA Split-SoA 2-Bit Ternary `Q2T` `KONT_DAG_CUDA_PTQ1_Q2T`, fail-closed FastCommodity-only CUDA FP16 Gated DeltaNet state `KONT_DAG_CUDA_GDN_STATE_F16`, Audit0ULP-safe CUDA Lineage-Batched Shared-Prefix Flash-GQA `KONT_DAG_CUDA_LINEAGE_GQA`, Audit0ULP-safe CUDA 2-Pass Split-8 Bounded-SMEM Flash-MLA `KONT_DAG_CUDA_SPLITK_MLA`, fail-closed FastCommodity-only CUDA Split-SoA Q8_0 Gated DeltaNet state `KONT_DAG_CUDA_GDN_STATE_Q8`, and Audit0ULP-safe CUDA Bounded-SMEM Lineage-Batched Shared-Prefix Flash-MLA `KONT_DAG_CUDA_LINEAGE_MLA`), Audit0ULP custody gating, and atomic hot-swapping MUST remain compiled-Gerbil-Scheme-owned (`compiler/graph-ir/dag-lowerer.ss` + `server/dag-compiler.ss`) lowered into the 64-byte FNV-64-verified `kont_dag_desc_t` descriptor inside refcounted `kont_exec_plan_t` via direct Gambit `c-lambda` (`kont_engine_install_scheme_dag`). C/Obj-C/CUDA hot loops and verifiers MUST perform ZERO `getenv()`/`setenv()`/`unsetenv()` calls and ZERO shadow policy heuristics, restricting `csrc/` strictly to silicon kernels, off-heap zero-GC arenas, fail-closed zero-copy format/OS views (`kont_container_bounds.h`, `kont_sha256.h`), and thin stateless DAG executors (`Kontinuum.Compiler.SchemeDagLowering`, `Kontinuum.Runtime.ClosedLoopDagAndSplitK`, `Kontinuum.Runtime.FanoutBatchSamplerAndCudaPtq1`, `Kontinuum.Runtime.FanoutSpecCoexecAndCudaLoopedSelective`, `Kontinuum.Runtime.FanoutTokenizerAndCudaQ2tGdn`, `Kontinuum.Runtime.ContainerSafetyCudaLineageAndFanoutC4`, `Kontinuum.Runtime.FrontierLoadersTier3FanoutAndCudaSplitMlaQ8`, `Kontinuum.Runtime.DfaLockFreeCasLineageMlaAndFormatBounds`). */
    }
    requirement <'REQ-ACTOR-FANOUT-CONCURRENT-COMPUTE'> 'gambitFanoutConcurrentComputeAndSchemeOracles' : 'KontinuumInvariant' {
        doc /* True Gambit-Multicore (`-:pN`) multi-core concurrent compute (`:std/sync/nursery`, persistent zero-alloc `server/fanout-pool.ss` with multi-caller `dispatch-mu` serialization, fault-safe barrier drain, parallel batch FNV-64 prefix hashing & `SIGTERM` shutdown in `bin/kontinuum-serve.ss`, lock-free Vyukov `:std/sync/channel`, silicon-calibrated parallel 152k/248k batch sampling (`fanout-sample-batch!`), zero-alloc persistent-pool lock-free BPE batch tokenization + prefix-block Merkle hashing (`fanout-tokenize-and-hash-batch!` over `UTF-8-string` FFI), persistent-pool parallel batch C4 Graph-KV linearization + lossless Epoch Rebase + wire compilation (`fanout-compile-c4-dags!`), persistent-pool parallel Tier-3 FIPS 180-4 SHA-256 disk persist & speculative zero-leak hydrate (`fanout-disk-persist-prefix!`, `fanout-disk-hydrate-prefix!` in `server/kv-disk-store.ss`), lock-free CAS shared-DFA multi-state pre-compilation (`fanout-precompile-dfa-states!`, `fanout-precompile-dfa-all-states!` in `server/dfa-tools.ss` over Release-Acquire CAS `csrc/core/dfa.c`), Scheme-owned 3-pass coalesced speculative co-execution (`server/fanout-spec-verify.ss`: parallel Byte-DFA pruning, cooperative async dispatch, persistent-pool per-lane verification & O(1) COW adopt), cold 152k Byte-DFA & speculative draft staging in `server/fanout-prep.ss`, ~2.6 us `gsc -O` `c-lambda` hot-swap transitions, and zero-`:clan/poo` Scheme reference oracles (`models/oracles/core-oracles.ss`, `models/oracles/spec-and-looped-oracles.ss`, `models/oracles/tokenizer-and-q2t-oracles.ss`, `models/oracles/container-and-lineage-oracles.ss`, `models/oracles/frontier-tier3-and-cuda-oracles.ss`, `models/oracles/dfa-and-lineage-mla-oracles.ss`) covering lock-free CAS Byte-DFA bounds/specials bijection, CUDA Lineage-Batched Flash-MLA, frontier MLA/SSM/MXFP4/2D-FP8 bounds, FIPS 180-4 SHA-256, Tier-3 speculative prefix assembly, CUDA Split-8 Flash-MLA & Split-SoA Q8_0 GDN, zero-copy container bounds, cross-backend COW lineage clustering, Byte-Level BPE bijection, strict RFC 3629 UTF-8 fallback, 256-bit special-token masks, `0x6400` Q2T magic unpack, 64B-aligned Hybrid GDN slab layout, MXFP4, FP8 E4M3FN, 2D-FP8 GCD refinement, Split-SoA Q8_0 KV, PTQ1_0, Signed FWHT, LoopCD-Hidden, selective logits compaction, deterministic multi-mode sampler, fail-closed masked argmax, Split-K online-softmax, Byte-DFA bitset popcount, prefix hashing, core numerical ops & speculative logic shared across Yuanxu and `kontinuum-serve`) MUST be preserved as a core architectural invariant; refactors MUST NOT regress Scheme into single-threaded glue or duplicate policy/oracle logic into C. */
    }
    requirement <'REQ-COMPOSABLE-CONTINUATION-PROGRAM'> 'composableBranchStateAndBoundedProgramIr' : 'KontinuumInvariant' {
        doc /* Every executing inference branch MUST treat `(Continuation_k, COW_KV_MLA_SSM, ByteDFA_State, Sampler_RNG, CausalGraph_C4, ProducerDigest)` as ONE atomic composable algebraic state tuple (`Kontinuum.Architecture.ComposableContinuationProgramAndPlanIr`): fork, algebraic-effect suspension (`gen-until`), rollback (`rewind-with-constraint`), and sibling cancellation (`race-verified`) MUST update or reclaim all coupled sub-states atomically with zero Hybrid-SSM/DFA desync, zero cross-request leakage, zero linear external-effect replay, and strict compliance with hard `(max_tokens, max_branches, max_rewinds, max_wall_ms)` Program IR budgets (never executing arbitrary untrusted `eval`, preserving `REQ-GATEWAY-ENGINE-SEPARATION`). */
    }
    requirement <'REQ-SCHEME-PLAN-BYTECODE-AND-STAGING'> 'schemePlanBytecodeStagingAndProviderBoundary' : 'KontinuumInvariant' {
        doc /* Compute graph lowering MUST transition beyond the fixed 32-bit `kont_dag_desc_t` flag mask into unbounded Scheme-compiled `Plan Bytecode` (`kont_plan_op_t[]`) derived from live `models/*.ss` + `compiler/graph-ir/` with static scratch-slot non-aliasing coloring and per-op fail-closed `Audit0ULP` custody verification (`Kontinuum.Architecture.ComposableContinuationProgramAndPlanIr`). Apple Silicon kernel specialization MUST converge onto Scheme Staging MSL generation verified through isolated 0-ULP qualification (`runtime/evolution/engine.ss`), while NVIDIA CUDA MUST freeze unprofiled naive handwritten kernel expansion and consume vendor libraries (FlashInfer/cuBLASLt/CUTLASS) via the Layer-4 Pure-C Provider ABI (`REQ-DECLARATIVE-FUSION-MLIR-BOUNDARY`). */
    }
    requirement <'REQ-PROFILE-DRIVEN-MODULAR-FRAMEWORK'> 'profileDrivenModelKernelRuntimeFramework' : 'KontinuumInvariant' {
        doc /* Onboarding a new model family or retuning an existing model for a hardware/memory tier MUST occur exclusively by authoring or composing declarative Scheme Profiles extending Kontinuum's existing Gerbil-POO C4 object hierarchies (`ModelSpec.`, `DequantProto./AccumProto./EpilogueProto./SiliconTargetProto.`, `BaseTileTarget.`, and `KontinuumProfileRegistry`) lowered at compile/startup time into one FNV-64-signed, ticket-pinned `kont_profile_bundle_t` (weight-binding table, Plan Bytecode, flat kernel dispatch policy table, and bounded runtime policy) executed by a model-blind C11/Metal/CUDA substrate with ZERO `strcmp(arch, ...)` compute switches, ZERO weakening of the Band-5 monotonic governance floor, fail-closed `Audit0ULP` / SRAM / SSM-ring-budget bounds, and strict preservation of `REQ-GATEWAY-ENGINE-SEPARATION` (`Kontinuum.Architecture.ProfileDrivenModelKernelFramework`). */
    }
    requirement <'REQ-27B-4G-5G-UNIFIED-ENVELOPE'> 'twentySevenBUnifiedMemoryEnvelope' : 'KontinuumInvariant' {
        doc /* 27B deployment on Apple Silicon macOS Metal MUST sustain long-horizon serving strictly inside a 4.0--5.0 GB (4096--5120 MiB) total unified RAM envelope (`phys_footprint + POSIX mincore() resident mmap pages`) via zero-copy `mmap` Raw `PTQ1_0` (`1.75 bpw`), zero-copy page-aligned Looped overlays, budget-capped decoupled `Q8_0` SSM + `Q8_0` KV pools, closed-loop 3-tier `soft(80%)/hard(92%)/critical(98%)` reclamation (`madvise(MADV_DONTNEED)` with 0-ULP invariance + fail-closed HTTP `503`), and optional overlapped `F_RDADVISE` rolling cold-layer windows (ADR-0059). */
    }
    requirement <'REQ-27B-2X-SGLANG-VLLM-METAL'> 'twentySevenBTwoXCompetitiveRoofline' : 'KontinuumInvariant' {
        doc /* 27B serving on macOS Metal MUST sustain >= 2.0x effective throughput over bandwidth-normalized SGLang/vLLM macOS baselines (`vllm-metal`, `mlx-serve`) by compounding zero-extra-RAM 0-ULP speculation (`tau >= 2.6` via O(1) decoupled-SSM rewind, C4 Lineage draft pool, and Looped Self-Spec) with `BM=4/8` fused `PTQ1_0`/`Q2T` verification, Chunkwise-16 WY AMX DeltaNet, 2-SG `d=256` Flash-GQA, and pure-AST Metal PSO specialization (ADR-0059). */
    }
    requirement <'REQ-DELIMITED-CONTINUATION-CONTROL-FLOW'> 'delimitedContinuationControlSovereignty' : 'KontinuumInvariant' {
        doc /* All non-trivial inference control flow (`if/else` retry/branch, speculative verify/rewind, semantic contract rollback, memory-pressure preemption/suspend/resume, async `F_RDADVISE` cold-layer yield/resume, and multi-branch agent fork/join) MUST be owned exclusively by Scheme SRFI-226 Delimited Continuations (`shift`/`reset` prompts) governed by open Gerbil-POO C4 Profiles, keeping `csrc/` a thin, stateless, table-driven numeric substrate with ZERO hardcoded business control-flow heuristics (ADR-0059). */
    }
    requirement <'REQ-UNIFIED-SCHEME-FANOUT-CONCURRENCY'> 'unifiedSchemeFanoutConcurrencyPlane' : 'KontinuumInvariant' {
        doc /* All Scheme Actor-Fanout concurrent workloads (persistent worker pool, BPE tokenization, C4 DAG compilation, 152k/248k Byte-DFA masking, parallel host sampling, coalesced speculative verification, HBM<->DRAM sliced migration, async `F_RDADVISE` cold-weight prefetch, and Continuation VM wave quanta) MUST be unified under one POO-governed `ConcurrencyProfile.` and Delimited-Continuation cooperative fiber/fan-out executor with live hot-swappable policy tuning and zero scattered hardcoded thresholds (ADR-0059). */
    }
    requirement <'REQ-EMMU-KV-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` is the sole authoritative KV storage, physical tiering, Sink-Tail paging (`delc-zero-trust-ensemble.ss`), AST Def-Use selective refresh (`delc-right-affine-algebra.ss`), Tier-2 Host-DRAM bank (`tier-dram-bank.ss`), Tier-3 disk persistence (`tier-disk-store.ss`), sparse MoE strata residency and lookahead pinning (`moe-strata-engine.ss`, `lazy-overclock.ss`, Yuanxu Feature `(emmu-kv +strata-residency)`), and DELC-GraphKV epistemic memory engine (`epistemic-arena.ss`, `delc-graph-session.ss`). Existing EMMU-KV contracts (`EmmuKvTierDramBankEngine.`, `DelcZeroTrustEnsembleEngine.`, `DelcRightAffineEngine.`, `EmmuKvStrataResidencyEngine.`, `EmmuKvPlannerFeatureContract`, `EmmuKvStrataResidencyFeatureContract`) act as binding design constraints: `runtime/emmu-kv/features/kv-tiering-projection/` MUST remain a thin scheduling, actor-bridging, ingress-wake, and HTTP projection leaf caller delegating 100% of KV and expert-strata planning, caller-owned pin receipts, Tri-Domain QSBR fences, and transfer invariants directly to `runtime/emmu-kv/`, with ZERO parallel KV or strata engines and ZERO raw unguarded mutexes outside `runtime/emmu-kv/`. */
    }
    requirement <'REQ-LINEAGE-POOL-SINGLE-AUTHORITY'> 'singleAuthorityLineagePoolContract' : 'KontinuumInvariant' {
        doc /* `std/algorithms/lineage-pool*.ss` mounted via Yuanxu Feature `(algorithms +lineage-pool)` (`LineagePoolDrafter.`, `StdLineagePoolFeatureContract`) is the sole authoritative lineage-shared speculative trajectory drafter, Ascent lineage-graph acyclicity/quarantine engine, and per-request trajectory session ledger (`lineage-pool-core.ss`, `lineage-pool-session.ss`, `lineage-pool.ss`). Request-lineage callers bind through `(emmu-kv +lineage-session)` (`runtime/residency/features/lineage-session/`), which bridges request records and scope keys onto `std/algorithms/lineage-pool` with ZERO parallel session hash tables, ZERO parallel drafting engines, and ZERO raw unguarded mutexes. */
    }
    requirement <'REQ-DECODE-SPECULATIVE-SINGLE-AUTHORITY'> 'singleAuthorityDecodeSpeculativeContract' : 'KontinuumInvariant' {
        doc /* `runtime/decode/` (`DecodeEngine`, `runtime/epistemic-collapse/speculative-draft-engine.ss`) mounted via Yuanxu Feature `(decode +speculative-draft)` (`SpeculativeDraftCoordinator.`, `DecodeSpeculativeDraftFeatureContract`) is the sole authoritative speculative draft coordinator, adaptive window/branch/compatibility/VSync policy engine, closed-set L2 ranker owner, lock-free lineage scratch pool, and inflight-borrow-fenced native resource lease slot (`spec-lease-slot`) with strict `RUNTIME_IMPORTS_SERVER=0`. Existing decode contracts bind serving callers: `server/scheduler-plane/features/speculative-cascade/` MUST remain thin serving, actor, and native-backend leaf callers delegating policy, provider registry generation fencing, L2 closed-set ranking, scratch slots, and borrow-drained resource teardown directly to `runtime/decode/`, with ZERO parallel draft-policy engines and ZERO raw unguarded mutexes anywhere across `runtime/decode/` or `server/scheduler-plane/features/speculative-cascade/`. */
    }
    requirement <'REQ-THREAD-SCHEDULER-SINGLE-AUTHORITY'> 'singleAuthorityThreadSchedulerContract' : 'KontinuumInvariant' {
        doc /* `runtime/thread-scheduler/` (`ThreadScheduler`, `runtime/thread-scheduler/actor-worker-pool.ss`) mounted via Yuanxu Feature `(thread-scheduler +actor-worker-pool)` (`ActorWorkerPoolCoordinator.`, `ThreadSchedulerActorPoolFeatureContract`) is the sole authoritative persistent Gerbil actor worker pool, inflight-borrow-fenced default-pool lease coordinator (`actor-pool-lease-slot`), unwind-safe epoch-fenced dispatch barrier, and monotonic atomic per-lane scratch registry (`lane-scratch-registry`) built directly on native `:std/sync` (`mutex-guard`, `completion`, `atomic`, `channel`, `threads`) with strict `RUNTIME_IMPORTS_SERVER=0`. Existing thread-scheduler contracts bind serving compute-plane callers: `server/compute-plane/` MUST remain thin leaf execution, batch-preparation, IO-lane, and continuation-lane callers delegating persistent actor worker-pool lifecycle, default-pool borrow draining, and monotonic lane scratch registries directly to `runtime/thread-scheduler/`, with ZERO parallel server worker pools, completion-drained concurrent IO shutdown, fail-closed post-close continuation resume gating, and ZERO raw unguarded mutexes anywhere across `runtime/thread-scheduler/` or `server/compute-plane/`. */
    }
    requirement <'REQ-CONCURRENCY-SINGLE-AUTHORITY'> 'singleAuthorityConcurrencyContract' : 'KontinuumInvariant' {
        doc /* `runtime/concurrency/` (`Concurrency`, `runtime/concurrency/actor-coordination.ss`) mounted via Yuanxu Feature `(concurrency +actor-coordination)` (`ActorConcurrencyCoordinator.`, `ConcurrencyActorCoordinationFeatureContract`) is the sole authoritative Gerbil actor coordination plane owning lock-free micro-streaming, borrow-fenced work-stealing actor pools (`micro-stream.ss`), conserved four-dimensional credit ledgers and single-owner disconnect takeover (`credit-stock.ss`), two-phase linearizable stream-race arbiters and CALM quorum collectors (`race-coordinator.ss`), lock-ordered wait-free topic and affinity directories (`topic-directory.ss`), and inverted fact-watch and parked continuation registries (`continuation-watch-index.ss`, `continuation-registry.ss`) built directly on native `:std/sync` (`atomic`, `channel`, `completion`, `concurrent`, `mutex-guard`, `nursery`, `barrier`, `threads`) with strict `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across the entire `runtime/concurrency/` module tree. Serving and wave-pipeline callers MUST consume borrow-fenced default work-stealing pool entrypoints and existing `runtime/concurrency/` authorities with ZERO parallel concurrency engines. */
    }
    requirement <'REQ-INFERENCE-ENGINE-SINGLE-AUTHORITY'> 'singleAuthorityInferenceEngineContract' : 'KontinuumInvariant' {
        doc /* `runtime/inference-engine/` (`InferenceEngine`, `runtime/inference-engine/execution-policy.ss`) mounted via Yuanxu Feature `(inference-engine +execution-policy)` (`InferenceExecutionCoordinator.`, `InferenceExecutionPolicyFeatureContract`) is the sole authoritative execution engine lifecycle, refcounted plan hot-swap, owner-verified CAS-once async ticket settlement (`execution-engine.ss`), wait-free atomic WBT/KDT/DAG/Plan-Bytecode policy registry (`plan-policy.ss`), rollback-epoch-fenced Metal PSO certification and capability boundary (`metal-evaluator.ss`), and exact-once atomic-swap refcounted BPE tokenizer cache (`bpe-tokenizer.ss`) built directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across the entire `runtime/inference-engine/` module tree. */
    }
    requirement <'REQ-CONFIG-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeConfigContract' : 'KontinuumInvariant' {
        doc /* `runtime/config/` (`ConfigRuntime`, `runtime/config/governed-reload.ss`, `runtime/config/config-guard.ss`) mounted via Yuanxu Feature `(config +governed-reload)` (`ConfigGovernanceCoordinator.`, `ConfigGovernedReloadFeatureContract`) is the sole authoritative live configuration hot-reload, declarative domain migration, cold-slot and retired-slot governance, domain-sealed shadow promotion, monotonic non-resurrecting rollback ring (`dynamic-config.ss`), tear-free single-atomic-box serving snapshot bridge (`cli-bridge.ss`), and Pareto-monotonic evolution driver (`config-evolution.ss`) built directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER=0`, path-confined atomic persistence, fail-closed HTTP admin handling, and ZERO raw unguarded mutexes across the entire `runtime/config/` module tree. */
    }
    requirement <'REQ-EMMU-KV-FABRIC-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvFabricSessionContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` (`EmmuKv`, `runtime/emmu-kv/fabric-session.ss`) mounted via Yuanxu Feature `(emmu-kv +fabric-session)` (`EmmuKvFabricSessionCoordinator.`, `EmmuKvFabricSessionFeatureContract`) completes zero-raw-mutex convergence across the ENTIRE `runtime/emmu-kv/` tree directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER=0`: locked tear-free DELC session telemetry (`delc-graph-session.ss`), ownership-verified exact-once arena close with zero-leak buffer release (`still-arena-ops.ss`), strictly monotonic high-water profile-bundle generations with non-resurrecting single-step rollback and ticket safety (`profile-bundle.ss`), serialized monotonic epoch-ledger persistence with no-follow symlink checks (`container-lineage-ops.ss`), wait-free exact-once close with zero-retention clearing and bounds-checked forced-token compaction (`spec-memo-index.ss`, `epoch-continuation-ring.ss`), and owned-mutex condition-variable striped AEAD transport (`offheap-tcp-lane.ss`). */
    }
    requirement <'REQ-EMMU-FEDERATED-FABRIC-SINGLE-AUTHORITY'> 'singleAuthorityEmmuFederatedFabricContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` (`Emmu`, `runtime/emmu-kv/federated-fabric.ss`) mounted via Yuanxu Feature `(emmu +federated-fabric)` (`EmmuFederatedFabricCoordinator.`, `EmmuFederatedFabricFeatureContract`) together with `runtime/substrate-bridge/substrate-bridge.ss` and `runtime/recurrent-state/objects.ss` completes total zero-raw-mutex convergence across the ENTIRE `runtime/` module tree (`RAW_MUTEX_RUNTIME = 0`) directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER=0`: wait-free acquire/release capability caching (`substrate-bridge.ss`), exact-once atomic COW reclaim latches with valid-tier accounting (`recurrent-state/objects.ss`), no-follow bounded durable checkpoint I/O with monotonic live-session caching (`durable-checkpoint-codec.ss`, `durable-streaming-checkpoint.ss`), fail-closed peer deduplication and monotonic tenant-bound stream registration with flat single-lock audit emission (`federated-quorum-reconciler.ss`, `topology-governor.ss`), tenant-isolated Bloom digests with future-skew TTL rejection and monotonic tenant-bound bridge session registration (`federated-bloom-inventory.ss`, `distributed-protocol-bridge.ss`), and exact-once atomic lease release with bank-acquire failure rollback and locked capacity enforcement (`resumable-silicon-bank.ss`, `streaming-silicon-fabric.ss`). */
    }
    requirement <'REQ-STD-EPISTEMIC-SYNC-SINGLE-AUTHORITY'> 'singleAuthorityStdEpistemicSyncContract' : 'KontinuumInvariant' {
        doc /* `std/algorithms/` (`Algorithms`, `std/algorithms/epistemic-sync-governor.ss`) mounted via Yuanxu Feature `(algorithms +epistemic-sync-governor)` (`EpistemicSyncGovernorCoordinator.`, `StdEpistemicSyncFeatureContract`) together with `std/contracts/protocols.ss` completes total zero-raw-mutex convergence across the ENTIRE `std/` module tree (`RAW_MUTEX_STD = 0`, `RAW_MUTEX_RUNTIME = 0`) directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`, `threads`): exception-isolated once-closed persistent overlap actor (`latent-micro-propagator.ss`), lock-free CAS seqlock writer exclusion with acquire read fences (`epistemic-tlb-slab.ss`), wait-free atomic temp allocation with fixed-stripe directory locks and `lstat` no-follow bounded packstore I/O (`content-packstore.ss`, `epistemic-slab-packstore.ss`, `epistemic-decision-packstore.ss`), fail-closed offset/budget validation with off-lock stats callbacks and clean close accounting (`residency-vm.ss`), acquire/release seqlock fences with drained exact-once teardown (`epistemic-fabric-governor.ss`, `epistemic-state-algebra.ss`), and escape-safe idempotent contract bundle activation (`std/contracts/protocols.ss`). */
    }
    requirement <'REQ-REASONING-EPISTEMIC-SYNC-SINGLE-AUTHORITY'> 'singleAuthorityReasoningEpistemicSyncContract' : 'KontinuumInvariant' {
        doc /* `reasoning/evolution/` (`SelfEvolution`, `reasoning/evolution/reasoning-sync-governor.ss`) mounted via Yuanxu Feature `(evolution +reasoning-sync-governor)` (`ReasoningSyncGovernorCoordinator.`, `ReasoningEpistemicSyncContract`) together with `reasoning/lineage/` and `reasoning/temporal-causality/` completes total zero-raw-mutex convergence across the ENTIRE `reasoning/` module tree (`RAW_MUTEX_REASONING = 0`, alongside `RAW_MUTEX_STD = 0`, `RAW_MUTEX_RUNTIME = 0`, `RAW_MUTEX_PROFILES = 0`) directly on native Gerbil Actor and `:std/sync` (`atomic`, `channel`, `completion`, `mutex-guard`, `threads`): unconditional atomic counters (`atomic.ss`) and escape-safe evolution publish/reset (`engine.ss`), channel-drained once-stopped self-evolution daemon with off-lock `apply-fn!` execution and no-follow bounded lineage/snapshot persistence (`self-evolution-loop.ss`, `declarative-engine.ss`), prompt-abort-safe federation locks (`prefix-directory.ss`, `speculative-mesh.ss`, `federation-meta-governance.ss`), escape-safe telemetry samplers and wave-window harvest (`workload-feedback-mutator.ss`, `wave-window-meter.ss`), wait-free acquire/release atomic lazy-once Ascent oracle publication and wait-free think-effect dispatch (`ascent-evolution-federation-oracle.ss`, `ascent-lineage-oracle.ss`, `think-deduction.ss`, `expert-trigger.ss`), and escape-safe exclusive device-lease and causal-world cloning (`decision-head-backend.ss`, `causal-abduction-loop.ss`). */
    }
    requirement <'REQ-COMPILER-EPISTEMIC-SYNC-SINGLE-AUTHORITY'> 'singleAuthorityCompilerEpistemicSyncContract' : 'KontinuumInvariant' {
        doc /* `compiler/stratum-graph-kv/` (`StratumGraphKv`, `compiler/stratum-graph-kv/compiler-sync-governor.ss`) mounted via Yuanxu Feature `(stratum-graph-kv +compiler-sync-governor)` (`CompilerSyncGovernorCoordinator.`, `CompilerEpistemicSyncContract`) together with `compiler/evolution/`, `compiler/ascent-scheduler/`, and `compiler/extension-registry/` completes total zero-raw-mutex convergence across the ENTIRE non-server repository (`RAW_MUTEX_COMPILER = 0`, alongside `RAW_MUTEX_REASONING = 0`, `RAW_MUTEX_STD = 0`, `RAW_MUTEX_RUNTIME = 0`, `RAW_MUTEX_PROFILES = 0`, `RAW_MUTEX_MODELS = 0`, `RAW_MUTEX_KERNEL = 0`) directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`): release-ordered `EpochHandle` atomic publication before epoch advancement with escape-safe admission and worker recreation (`evolution/objects.ss`), acquire/release cached Ascent Datalog compilation with wait-free snapshot memo hits, monotonic reset-epoch fencing, bounded single-entry FIFO eviction, and injective length-prefixed canonical EDB keys (`stratum-graph-kv/ascent-live.ss`), transitive cycle/dead-override analysis with fail-closed graph bounds (`stratum-graph-kv/{relations,objects}.ss`), owned-mutex incremental scheduler updates with wait-free acquire/release snapshots (`ascent-scheduler/objects.ss`), and unwind-safe reverse-order cleanup of native plan resources with cached Ascent admissibility (`extension-registry/objects.ss`). */
    }
    requirement <'REQ-SERVING-CONTROL-SYNC-SINGLE-AUTHORITY'> 'singleAuthorityServingControlSyncContract' : 'KontinuumInvariant' {
        doc /* `runtime/continuation/` (`Continuation`, `runtime/continuation/control-sync-governor.ss`) mounted via Yuanxu Feature `(continuation +control-sync-governor)` (`ControlSyncGovernorCoordinator.`, `ContinuationControlSyncContract`) is the sole authoritative synchronization governor for the serving continuation, epistemic, delimited-control, and scheduler planes (`server/scheduler-plane/features/continuation-session/`, `server/actor-protocol/features/epistemic-control/`, `server/http-plane/features/delimited-gateway/`, `server/scheduler-plane/`) directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER = 0` and ZERO raw unguarded mutexes across all four serving control planes: acquire/release lazy-once Ascent oracle caching with serialized session open, acquire/release rule-vector publication with CAS monotonic epoch-max and lossless cone-bitmask union, wait-free copy-on-write bounded DFA caches with exact ownership cleanup, non-negative exact checkpoint sealing with `lstat` no-follow bounded S-expression loading and tear-free locked profile snapshots, synchronized request mode-state tables with finite timing accumulation, and escape-safe queue/backbone/admission/bridge locks paired with acquire/release singleton and wait-free observer publication. */
    }
    requirement <'REQ-HTTP-PLANE-SERVING-SYNC-SINGLE-AUTHORITY'> 'singleAuthorityHttpPlaneServingSyncContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` (`Emmu`, `runtime/emmu-kv/serving-lifecycle-governor.ss`) mounted via Yuanxu Feature `(emmu +serving-lifecycle-governor)` (`ServingLifecycleGovernorCoordinator.`, `EmmuServingLifecycleContract`) is the sole authoritative serving-lifecycle synchronization governor for `server/http-plane/` directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER = 0` and ZERO raw unguarded mutexes across all twelve HTTP serving modules (`server/http-plane/ 27 -> 0`, bringing ten of eleven serving planes and all non-server trees to zero raw mutexes): wait-free acquire/release resettable service cells with release-before-epoch monotonicity, escape-safe cold-start double-check, off-lock disposal of replaced instances, and acyclic DAG initialization ranks; atomic tear-free paired state publication (`(bridge . registry)`, `(bank . reg)`, `(dir . store)`); fail-closed `lstat` no-follow regular-file unlink and path-traversal rejection; atomic causal-lineage step-and-summary snapshots with bounded overflow-proof signed decimal parsing; and fast-path closed-guard owned-mutex observer dispatch. */
    }
    requirement <'REQ-IDWR-MESH-SERVING-SYNC-SINGLE-AUTHORITY'> 'singleAuthorityIdwrMeshServingSyncContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` (`EmmuKv`, `runtime/emmu-kv/mesh-serving-sync-governor.ss`) mounted via Yuanxu Feature `(emmu-kv +mesh-serving-sync-governor)` (`MeshServingSyncGovernorCoordinator.`, `MeshServingSyncContract`) is the sole authoritative mesh-serving synchronization governor for `server/http-plane/features/cluster-gateway/` directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER = 0`, completing total repository-wide zero-raw-mutex closure across all twenty-one modules in `server/http-plane/features/cluster-gateway/` (all eleven serving planes and all seven non-server trees at zero raw mutexes): escape-safe one-shot owned locks closing GPU/state double-unlock defects and continuation-reentry locks; refcounted tokenizer caches with off-lock loading/reclamation and atomic one-shot close gates blocking concurrent double-close refcount underflow; wait-free acquire/release Ascent program singletons and monotonic atomic temporary-path sequences; wait-free copy-on-write immutable protocol-registry snapshots; in-lock strictly monotonic security policy commits closing concurrent version-rollback TOCTOU; and atomic swap-before-unlock descriptor release with serialized single-thread checkpoint scheduler lifecycle and escape-safe graceful request drain. */
    }
    requirement <'REQ-DECODE-EPISTEMIC-WAVE-GOVERNOR-SINGLE-AUTHORITY'> 'singleAuthorityDecodeEpistemicWaveGovernorContract' : 'KontinuumInvariant' {
        doc /* `runtime/decode/` (`DecodeEngine`, `runtime/wavefront/epistemic-wave-governor.ss`) mounted via Yuanxu Feature `(decode +epistemic-wave-governor)` (`EpistemicWaveGovernorCoordinator.`, `DecodeEpistemicWaveGovernorContract`) is the sole authoritative speculative wave-batch roofline governor, canonical Pareto batch quantizer (`{1, 2, 4, 8, 16, 32}` strictly downward with zero dummy padding), revision-fenced tile shape-plan memoizer (`runtime/wavefront/graph-dispatch-spec.ss`), fused single-command-buffer cached recurrent restore-and-replay coordinator (`runtime/wavefront/device-program.ss`), linear-chain vs. physical-recurrence separator (`runtime/emmu-kv/{objects,tree}.ss`), and generation-versioned Ascent lineage verification cache coordinator (`reasoning/lineage/causal-lineage-bridge.ss`) built directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER = 0` and repository-wide zero raw mutexes. */
    }
    requirement <'REQ-DECODE-UNIFIED-WAVE-COMPILER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeUnifiedWaveCompilerContract' : 'KontinuumInvariant' {
        doc /* `runtime/decode/` (`DecodeEngine`, `runtime/wavefront/unified-wave-compiler.ss`) mounted via Yuanxu Feature `(decode +unified-wave-compiler)` (`UnifiedWaveCompilerCoordinator.`, `DecodeUnifiedWaveCompilerContract`) is the sole authoritative parametric GPU command-tape template compiler, seven-class dyadic batch-equivalence quantizer (`{1, 2, 4, 8, 16, 32, 64}`), wait-free shared `gpu-program` tape-encoder owner (`models/mtl-graph/dsl.ss`, `runtime/wavefront/device-wave-actuator.ss`, `server/scheduler-plane/features/continuation-session/device-graph-span-bridge.ss`), full hardware-capacity prefill chunk planner, immutable hardware-profile tile-solver snapshot authority (`kernel/tile-schedule/tile-dispatch-solver.ss`), and fused single-command-buffer inline recurrent snapshot wave coordinator (`runtime/wavefront/graph-dispatch-encoder.ss`, `runtime/emmu-kv/tree.ss`) built directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER = 0` and repository-wide zero raw mutexes. */
    }
    requirement <'REQ-DECODE-GEOMETRIC-WAVE-HORIZON-SINGLE-AUTHORITY'> 'singleAuthorityDecodeGeometricWaveHorizonContract' : 'KontinuumInvariant' {
        doc /* `runtime/decode/` (`DecodeEngine`, `runtime/wavefront/geometric-wave-horizon.ss`) mounted via Yuanxu Feature `(decode +geometric-wave-horizon)` (`GeometricWaveHorizonCoordinator.`, `DecodeGeometricWaveHorizonContract`) is the sole authoritative fixed-point geometric-chain survival wave-horizon optimizer, censoring-aware survival estimator, epistemic structural draft-confidence fuser (`runtime/wavefront/epistemic-wave-governor.ss`, `server/actor-protocol/features/epistemic-control/tree-spec-drafter.ss`, `runtime/residency/features/device-wave-drivers/mcone-wave-driver.ss`), compile-only idempotent dyadic PSO and parametric tape prewarm coordinator (`runtime/wavefront/device-program.ss`, `server/scheduler-plane/features/continuation-session/device-graph-span-bridge.ss`), dual-weight compact-SRAM GLU occupancy calibrator (`kernel/tile-schedule/tile-dispatch-solver.ss`), and cost-optimal integer prefill wave partition DP authority (`models/mtl-graph/dsl.ss`) built directly on native Gerbil Actor and `:std/sync` (`atomic`, `mutex-guard`) with strict `RUNTIME_IMPORTS_SERVER = 0` and repository-wide zero raw mutexes. */
    }
    requirement <'REQ-HTTP-PLANE-PORTABLE-DEVICE-BOUNDARY'> 'portableHttpPlaneDeviceBoundaryContract' : 'KontinuumInvariant' {
        doc /* `server/http-plane/` MUST remain strictly platform-agnostic with zero vendor-locked filenames (`metal`, `cuda`, `rocm`, `vulkan`, `ascend`) enforced mechanically at build time (`dev/check-actuator-boundary.ss`). All device span sessions, tree wave drivers, coalesced M-Cone drivers, and stratum DAG actuators live in `server/compute-plane/` (`device-span-wave-actuator.ss`, `device-mcone-wave-driver.ss`, `device-graph-span-bridge.ss`, `device-stratum-actuator.ss`) and cross into `server/http-plane/` strictly through native `:std/interface` contracts (`DeviceSpanSessionIface`, `WaveActuatorIface`, `TreeWaveActuatorIface`, `BatchedWaveActuatorIface`, `StratumWaveActuatorIface`). Cohesive decode capabilities (`+structural-grammar`, `+jacobi-lookahead`, `+epistemic-orchestrator`, `+geometric-wave-horizon`, `+unified-wave-compiler`) live as Yuanxu Features under `runtime/decode/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`. */
    }
    requirement <'REQ-RUNTIME-EPISTEMIC-FEATURE-CONVERGENCE'> 'runtimeEpistemicFeatureConvergenceContract' : 'KontinuumInvariant' {
        doc /* All production Scheme planes (`std/`, `runtime/`, `server/`, `compiler/`, `kernel/`, `models/`, `reasoning/`, `profiles/`) MUST carry zero legacy serving filenames and zero legacy serving regime code symbols (enforced mechanically at build time in `dev/check-actuator-boundary.ss`). Canonical open multi-dispatch serving regimes live in `std/contracts/protocols.ss` (`ServingRegimeBase.`, `EpistemicServingRegime.`, `ColdNoveltyServingRegime.`, `RecurrentBarrierServingRegime.`), forced-first epistemic decode orchestration is mounted as Yuanxu Feature `(decode +epistemic-orchestrator)` (`runtime/epistemic-collapse/features/epistemic-orchestrator/`), wave residency arbitration is mounted as Yuanxu Feature `(residency +wave-arbiter)` (`runtime/residency/features/wave-arbiter/`), the serving epistemic adapter lives in `server/actor-protocol/features/epistemic-control/epistemic-decode-bridge.ss`, and the unified scheduler serving spine lives cleanly in `server/scheduler-plane/epistemic-{slot-slab,bridge-state,bridge-telemetry,live-bridge,live-pipeline}.ss` with strict `RUNTIME_IMPORTS_SERVER = 0`. */
    }
    requirement <'REQ-CONTINUATION-THINK-TRAP-SINGLE-AUTHORITY'> 'singleAuthorityContinuationThinkTrapContract' : 'KontinuumInvariant' {
        doc /* `runtime/continuation/features/think-trap/` (`types.ss`, `governor.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(continuation +think-trap)` (`ThinkTrapRuntimeGovernor.`, `ThinkTrapGovernorIface`, `ThinkTrapFeatureScopeType`) is the sole authoritative runtime owner for `<think>` continuation-trap policy validation, default `'exact-lossless` zero-edit firewall, opt-in `'certified-shortcircuit` triple-barrier convergence gating, six-guard Marlin causal-bypass fact receipt verification, per-turn session tracking, and 128B `still` telemetry (`ThinkTrapTelemetryCollector.`) with strict `RUNTIME_IMPORTS_SERVER = 0`. Certified algebraic-effect trap orchestration (`with-think-continuation-trap-effects`, `run-governed-think-loop!`) lives in `(residency +think-continuation-trap)`, and `server/http-plane/` consumes the runtime interfaces directly with zero server forwarding shims. */
    }

    requirement <'REQ-DECODE-MCONE-STRATUM-SINGLE-AUTHORITY'> 'singleAuthorityDecodeMconeStratumContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/mcone-stratum/` (`types.ss`, `scheduler.ss`, `driver.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +mcone-stratum)` (`StructuralDagMconeScheduler.`, `StratumWaveActuatorIface`, `MconeStratumSchedulerIface`, `DecodeMconeStratumFeatureContract`) is the sole authoritative runtime owner for Structural-DAG topological hole-stratum certification, explicit policy firewalling, hardware hole-width partitioning, canonical inter-stratum recurrent/KV reconcile barrier enforcement, platform-agnostic multi-stratum wave execution, shared `typed-hole-spec`/`mcone-hole-dag` records, and 128B `still` telemetry (`MconeStratumTelemetryCollector.`) with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/mcone-stratum-{scheduler,driver}.ss` remain thin leaf adapters, `runtime/residency/features/device-wave-drivers/stratum-actuator.ss` implements `StratumWaveActuatorIface` directly against the runtime feature, and `server/http-plane/metrics-routes.ss` exposes live `mcone_stratum` health, metrics, and Prometheus lines. */
    }

    requirement <'REQ-RESIDENCY-FRONTIER-GOVERNANCE-SINGLE-AUTHORITY'> 'singleAuthorityResidencyFrontierGovernanceContract' : 'KontinuumInvariant' {
        doc /* `runtime/residency/features/frontier-governance/` (`types.ss`, `core.ss`, `depth-exit.ss`, `coordinator.ss`, `vsync-guard.ss`, `stratum-exit.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(residency +frontier-governance)` (`FrontierGovernanceEngine.`, `VsyncPreWaveAdmissionGuard.`, `MarginCertifiedStratumExitBridge.`, `FrontierGovernanceIface`, `VsyncWaveGuardIface`, `FrontierGovernanceFeatureContract`) is the sole authoritative runtime owner for the nine-engine Still-Slab epistemic frontier coordinator, triple-epoch silicon synthesis fencing, dual-epoch bijective semantic residual packing, 120Hz yield-outside-mutex VSync micro-quantum admission guard, and margin-certified stratum depth-adaptive early-exit bridge with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/{frontier-governance-core,frontier-governance-depth-exit,frontier-governance,vsync-wave-guard,stratum-depth-exit-bridge}.ss` remain pure thin leaf adapters. */
    }

    requirement <'REQ-RESIDENCY-EPISTEMIC-BACKBONE-SINGLE-AUTHORITY'> 'singleAuthorityResidencyEpistemicBackboneContract' : 'KontinuumInvariant' {
        doc /* `runtime/residency/features/epistemic-backbone/` (`types.ss`, `backbone.ss`, `pipeline.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(residency +epistemic-backbone)` (`EpistemicExecutionBackboneEngine.`, `EpistemicBackbonePipeline.`, `EpistemicBackboneTelemetryCollector.`, `EpistemicBackboneIface`, `EpistemicBackboneFeatureContract`) is the sole authoritative runtime owner for the twelve-engine Still-Slab epistemic execution backbone uniting frontier governance, constant-memory asymmetric-silicon streaming, epistemic state algebra, epistemic fabric governance, DELC-GraphKV supersession coupling, quadruple-epoch silicon/residual fencing, and SRFI-226 pipeline stages with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/epistemic-execution-backbone.ss` remains a thin leaf adapter, and `server/http-plane/metrics-routes.ss` exports `EpistemicBackboneTelemetryCollector.` into live Prometheus metrics. */
    }

    requirement <'REQ-DECODE-EPISTEMIC-BRIDGE-SINGLE-AUTHORITY'> 'singleAuthorityDecodeEpistemicBridgeContract' : 'KontinuumInvariant' {
        doc /* `runtime/residency/features/epistemic-bridge/` (`types.ss`, `bridge.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +epistemic-bridge)` (`ByteDfaEpistemicHookAdapter.`, `DisjointDecisionPanelFolder.`, `EpistemicServingPipeline.`, `EpistemicServingTelemetryCollector.`, `EpistemicDecodeBridgeIface`, `DecodeEpistemicBridgeFeatureContract`) is the sole authoritative runtime owner for Byte-DFA forced-first hook adaptation, closed-set L2 ranking, disjoint decision panel folding, and the composed SRFI-226 serving pipeline with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/epistemic-decode-bridge.ss` remains a pure thin leaf adapter. */
    }

    requirement <'REQ-EVOLUTION-PROBATIONARY-DISTILLER-SINGLE-AUTHORITY'> 'singleAuthorityEvolutionProbationaryDistillerContract' : 'KontinuumInvariant' {
        doc /* `runtime/evolution/features/probationary-distiller/` (`types.ss`, `distiller.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(evolution +probationary-distiller)` (`ProbationaryDistillerEngine.`, `ProbationaryDistillerIface`, `ProbationaryDistillerFeatureContract`) is the sole authoritative runtime owner for bounded consensus upward distillation, exact-once quiescent shutdown fencing, single coherent invalidation cone purging, and semantic and live bridge config parameter projection (`serving-config-proto->bridge-params`, keyed by the `host-share-pct` serving slot) with strict `RUNTIME_IMPORTS_SERVER = 0` and zero server adapters. */
    }

    requirement <'REQ-DECODE-SERVING-REGIME-MOP-SINGLE-AUTHORITY'> 'singleAuthorityDecodeServingRegimeMopContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/serving-regime-mop/` (`types.ss`, `engine.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +serving-regime-mop)` (`DefaultSpanServingEngine.`, `SpanServingAdmissionPolicyBase.`, `SpanOracleIface`, `SpanDrafterIface`, `WaveActuatorIface`, `SpanEmitterIface`, `ServingRegimeEngineIface`, `DecodeServingRegimeMopFeatureContract`) is the sole authoritative runtime owner for open CLOS-MOP serving regimes, lock-free atomic CLOS epoch fast-path classification and wave admission, unboxed `:std/interface` span hot-path vtables, and 128B `still` telemetry (`ServingRegimeTelemetryCollector.`) with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/serving-regime-mop.ss` remains a pure thin leaf adapter. */
    }

    requirement <'REQ-DECODE-STRUCTURAL-CONE-SPEC-SINGLE-AUTHORITY'> 'singleAuthorityDecodeStructuralConeSpecContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/structural-cone-spec/` (`types.ss`, `drafter.ss`, `oracle.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +structural-cone-spec)` (`TreeSpanDrafterIface`, `TreeWaveActuatorIface`, `StructuralConeOracleIface`, `DecodeStructuralConeSpecFeatureContract`) is the sole authoritative runtime owner for multi-branch deduplicated speculative tree drafting, Jacobi disjoint lookahead coupling, sub-turn causal cone reuse banking, and auto-compiled structural / turn-pinned LR(1) span oracles with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/{tree-spec-drafter,structural-cone-oracle}.ss` remain pure thin leaf adapters. */
    }

    requirement <'REQ-DECODE-MCONE-HOLE-MOP-SINGLE-AUTHORITY'> 'singleAuthorityDecodeMconeHoleMopContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/mcone-hole-mop/` (`types.ss`, `engine.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +mcone-hole-mop)` (`MConeHoleEngine.`, `MConeBatchAdmissionPolicy.`, `HoleDecomposerIface`, `BatchedWaveActuatorIface`, `BitPlaneIntervalOracleIface`, `MconeHoleRegimeIface`, `DecodeMconeHoleMopFeatureContract`) is the sole authoritative runtime owner for space-like Curry-Howard hole decomposition, 0-ULP non-interference certification, progressive bit-plane interval argmax certification, lock-free atomic CLOS contract verification, and executable refinement trace verification with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/mcone-hole-mop.ss` remains a pure thin leaf adapter. */
    }

    requirement <'REQ-DECODE-BITPLANE-FASTWEIGHT-SINGLE-AUTHORITY'> 'singleAuthorityDecodeBitplaneFastweightContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/bitplane-fastweight/` (`types.ss`, `mop.ss`, `store.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +bitplane-fastweight)` (`BitPlaneFastWeightEngine.`, `ProgressiveBitPlaneIface`, `MoEIntervalPrunerIface`, `SymbolicFastWeightStoreIface`, `BitplaneFastweightRegimeIface`, `DecodeBitplaneFastweightFeatureContract`) is the sole authoritative runtime owner for progressive MSB-to-lazy-LSB zero-ULP decoding, MoE top-k expert interval pruning, local interval depth early-exit, homoiconic symbolic fast-weight compilation/unification/two-sample anti-unification, and SEV+MCDE certified lock-free fast-weight storage with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/{bitplane-fastweight-mop,symbolic-fastweight-store}.ss` remain pure thin leaf adapters. */
    }

    requirement <'REQ-EMMU-KV-SHORT-CIRCUIT-SERVING-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvShortCircuitServingContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/short-circuit-serving/` (`types.ss`, `boot-barrier.ss`, `engine.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +short-circuit-serving)` (`EpistemicBootBarrierIface`, `ShortCircuitServingPlaneIface`, `EmmuKvShortCircuitServingFeatureContract`) is the sole authoritative runtime owner for the zero-FFI cold-start slab boot barrier, immortal `still` ring ingest/flush, zero-copy `___PERM` grammar DFA pre-gate, lock-free L0 morphism TLB short-circuit path, per-item completion-enveloped 3-trigger fault elevator, 120Hz `FrameQuantumBank` admission, tool-effect ledger, causal handoff firewall, turn-quiescent config fence, and alternating A/B milestone commit with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/http-plane/features/delimited-gateway/epistemic-boot-barrier.ss` and `server/actor-protocol/features/epistemic-control/short-circuit-serving.ss` remain pure thin leaf adapters. */
    }

    requirement <'REQ-DECODE-SAMPLER-CONFIG-SINGLE-AUTHORITY'> 'singleAuthorityDecodeSamplerConfigContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/sampler-config/` (`types.ss`, `engine.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +sampler-config)` (`sampling-params`, `SamplerConfigIface`, `DecodeSamplerConfigFeatureContract`) is the sole authoritative runtime owner for OpenAI sampling parameter validation and parsing, deterministic choice-seed derivation, portable 0-ULP batch-row sampling, and calibrated OpenAI logprobs payload construction with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/sampler-config.ss` remains a pure thin leaf adapter. */
    }

    requirement <'REQ-DECODE-PLAN-REPAIR-VERIFIER-SINGLE-AUTHORITY'> 'singleAuthorityDecodePlanRepairVerifierContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/plan-repair-verifier/` (`types.ss`, `repair.ss`, `verifier.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +plan-repair-verifier)` (`PlanRepairIface`, `CandidateParallelExecutorIface`, `ProgramVerifierIface`, `DecodePlanRepairVerifierFeatureContract`) is the sole authoritative runtime owner for contextual BPE bitset digit-masking, repair receipt synthesis, built-in structural/regex candidate verification, gated isolated external subprocess verification, and executor-injected parallel batch verification with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/{plan-repair,program-verifiers}.ss` remain thin leaf adapters. */
    }

    requirement <'REQ-DECODE-COMPUTE-DAG-INSTALLER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeComputeDagInstallerContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/compute-dag-installer/` (`types.ss`, `installer.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +compute-dag-installer)` (`ComputeDagInstallerIface`, `DecodeComputeDagInstallerFeatureContract`) is the sole authoritative runtime owner for model architecture DAG classification, atomic lowered-DAG and Plan Bytecode installation, O(1) incremental regime hot-swapping, closed-loop hysteresis regime synchronization, private auxiliary engine DAG installation, and DAG health payload generation with strict `RUNTIME_IMPORTS_SERVER = 0`. `server/actor-protocol/features/epistemic-control/dag-compiler.ss` remains a thin `server-state` leaf adapter. */
    }

    requirement <'REQ-EMMU-KV-GGUF-TENSOR-INDEX-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvGgufTensorIndexContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/gguf-tensor-index/` (`types.ss`, `parser.ss`, `wire.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +gguf-tensor-index)` (`GgufTensorTaxonomyContract`, `GgufTensorIndexIface`, `EmmuKvGgufTensorIndexFeatureContract`) is the sole authoritative runtime owner for AOT Scheme GGUF binary header parsing, declarative tensor taxonomy classification, pure-numeric wire projections (sparse pager, dense router, embd-head, bitplane split, spectral basis), and cyclic Jacobi PCA orthonormal basis construction with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-BITPLANE-PAGER-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvBitplanePagerContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/bitplane-pager/` (`types.ss`, `pager.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +bitplane-pager)` (`BitplanePager.`, `BitplanePagerIface`, `EmmuKvBitplanePagerFeatureContract`) is the sole authoritative runtime owner for `.kbp` 16 KiB bit-plane header parsing, atomic close/borrow lifetime fencing, idempotent Plane-1 bilinear residual upgrade, and Plane-0/Q4_0 matmul dispatch with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-KBP-BILINEAR-DECODER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeKbpBilinearDecoderContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/kbp-bilinear-decoder/` (`types.ss`, `decoder.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +kbp-bilinear-decoder)` (`kbp-progressive-bitplane-decoder`, `LiveSubstrateActuatorCollector.`, `KbpBilinearDecoderFactoryIface`, `DecodeKbpBilinearDecoderFeatureContract`) is the sole authoritative runtime owner for `ProgressiveBitPlaneIface` live `.kbp` and pure-Scheme bilinear Q4_0 residual decoding, bounded FIFO residual caching, hybrid offload router floor-budget coupling, and 128B `still` telemetry collection with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-EPISTEMIC-SLOT-SLAB-SINGLE-AUTHORITY'> 'singleAuthorityDecodeEpistemicSlotSlabContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/epistemic-slot-slab/` (`types.ss`, `slab.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +epistemic-slot-slab)` (`epistemic-slot-slab`, `EpistemicSlotSlabIface`, `DecodeEpistemicSlotSlabFeatureContract`) is the sole authoritative runtime owner for monolithic 128B-aligned `still` slot metadata slabs, per-bit causal-epoch freshness checks, and SRFI-230 atomic seqlock read/write fences with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-EPISTEMIC-FRAME-SCHEDULER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeEpistemicFrameSchedulerContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/epistemic-frame-scheduler/` (`types.ss`, `scheduler.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +epistemic-frame-scheduler)` (`epistemic-request-desc`, `epistemic-dispatch-verdict`, `epistemic-frame-scheduler`, `EpistemicFrameSchedulerIface`, `DecodeEpistemicFrameSchedulerFeatureContract`) is the sole authoritative runtime owner for Symbolic-First routing, L0 epistemic TLB short-circuiting, 120Hz `FrameQuantumBank` admission, fault-elevator ticking, sealed policy evolution, and SLC quota guards with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-PREDICTIVE-PAGER-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvPredictivePagerContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/predictive-pager/` (`types.ss`, `pager.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +predictive-pager)` (`PredictivePager.`, `PredictivePagerIface`, `EmmuKvPredictivePagerFeatureContract`) is the sole authoritative runtime owner for actor-driven predictive lookahead paging (`F_RDADVISE` / `MADV_WILLNEED`), proactive cold-page eviction, residency auditing, and sparse Plane-1 Top-K residual refinement with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-SPECTRAL-BASIS-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvSpectralBasisContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/spectral-basis/` (`types.ss`, `basis.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +spectral-basis)` (`SpectralBank.`, `SpectralBasisIface`, `EmmuKvSpectralBasisFeatureContract`) is the sole authoritative runtime owner for Scheme-owned orthonormal spectral manifold banks, quotient coefficient projection, manifold forward inference, and sparse orthogonal residual upgrades with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-TENSOR-ABI-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvTensorAbiContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/tensor-abi/` (`types.ss`, `abi.ss`, `objects.ss`, `interface.ss`, `protocols/platform-hardware-catalog.json`) mounted via Yuanxu Feature `(emmu-kv +tensor-abi)` (`OpenJevHeadContract`, `QwenModelConfigContract`, `PlatformHardwareCatalogContract`, `TensorAbiIface`, `EmmuKvTensorAbiFeatureContract`) is the sole authoritative runtime owner for Safetensors header parsing, model config wire serialization, and the declarative hardware platform catalog with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-DENSE-ROUTER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeDenseRouterContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/dense-router/` (`types.ss`, `router.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +dense-router)` (`ZeroCopyDenseRouter.`, `DenseRouterIface`, `DecodeDenseRouterFeatureContract`) is the sole authoritative runtime owner for zero-copy layer-streaming dense skeleton routing, softmax Top-K selection, SwiGLU shared-expert FFN, and RMSNorm orchestration with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-EXPERT-PLANNER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeExpertPlannerContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/expert-planner/` (`types.ss`, `planner.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +expert-planner)` (`ExpertPlannerPolicyContract`, `ExpertPlannerIface`, `DecodeExpertPlannerFeatureContract`) is the sole authoritative runtime owner for AOT Scheme MoE expert wavefront planning, analytic L2-LDA variance-preserving weight alignment, and Spine AnchorFloor/Hysteresis LFU migration rings with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-GGUF-TOKENIZER-SINGLE-AUTHORITY'> 'singleAuthorityDecodeGgufTokenizerContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/gguf-tokenizer/` (`types.ss`, `tokenizer.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +gguf-tokenizer)` (`GgufBpeTokenizer.`, `GgufTokenizerIface`, `DecodeGgufTokenizerFeatureContract`) is the sole authoritative runtime owner for pure-Scheme Gerbil-stdlib GGUF BPE tokenization backed by still-object homogeneous vectors with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-WAVEFRONT-RUNTIME-SINGLE-AUTHORITY'> 'singleAuthorityDecodeWavefrontRuntimeContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/wavefront-runtime/` (`types.ss`, `runtime.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +wavefront-runtime)` (`SchemeWavefrontRuntime.`, `WavefrontRuntimeIface`, `DecodeWavefrontRuntimeFeatureContract`) is the sole authoritative runtime owner for AOT Scheme MoE wavefront scheduling, multi-layer superblock fusion, double-buffered async cold lookahead, and depth-gated early-exit with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-SPINE-LDA-WAVEFRONT-SINGLE-AUTHORITY'> 'singleAuthorityDecodeSpineLdaWavefrontContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/spine-lda-wavefront/` (`types.ss`, `wavefront.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +spine-lda-wavefront)` (`SpineLdaWavefront.`, `SpineLdaWavefrontIface`, `DecodeSpineLdaWavefrontFeatureContract`) is the sole authoritative runtime owner for persistent hot-spine pinning, analytic L2-LDA alignment, and scatter-proof elastic wavefront execution with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-CORE-SCHEDULERS-SINGLE-AUTHORITY'> 'singleAuthorityDecodeCoreSchedulersContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/core-schedulers/` (`types.ss`, `schedulers.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +core-schedulers)` (`HdsBeamPolicyContract`, `CoreSchedulersIface`, `DecodeCoreSchedulersFeatureContract`) is the sole authoritative runtime owner for fiber-native hierarchical decision-tree beam search, O(1) hash Radix TTL prefix caching, and deterministic PLAS scheduling with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-PINGPONG-LFU-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvPingpongLfuContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/pingpong-lfu/` (`types.ss`, `lfu.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +pingpong-lfu)` (`PingpongLfuIface`, `EmmuKvPingpongLfuFeatureContract`) is the sole authoritative runtime owner for bounded LFU-Zipf L1 caching and native Actor double-buffered ping-pong ring orchestration with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-MESH-EMMU-CACHE-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvMeshEmmuCacheContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/mesh-emmu-cache/` (`types.ss`, `cache.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +mesh-emmu-cache)` (`UnifiedMeshEmmuCache.`, `MeshEmmuCacheIface`, `EmmuKvMeshEmmuCacheFeatureContract`) is the sole authoritative runtime owner for dual-plane EMMU arena management, split-Merkle session identity, O(1) virtual capability session forking, and tiered content-addressed PackStore recall/compaction with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-ELASTIC-WAVEFRONT-MOE-SINGLE-AUTHORITY'> 'singleAuthorityDecodeElasticWavefrontMoeContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/elastic-wavefront-moe/` (`types.ss`, `moe.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +elastic-wavefront-moe)` (`EpistemicElasticWavefront.`, `ElasticWavefrontMoeIface`, `DecodeElasticWavefrontMoeFeatureContract`) is the sole authoritative runtime owner for epistemic elastic cumulative-mass Top-K wavefront MoE orchestration and cosine similarity drift checks with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-SPINE-MIGRATION-SINGLE-AUTHORITY'> 'singleAuthorityDecodeSpineMigrationContract' : 'KontinuumInvariant' {
        doc /* `runtime/wavefront/features/spine-migration/` (`types.ss`, `migration.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +spine-migration)` (`AscentSpineMigrator.`, `SpineMigrationIface`, `DecodeSpineMigrationFeatureContract`) is the sole authoritative runtime owner for stratified Datalog-driven hot-spine migration, disjoint eviction verification, and hysteresis-guarded atomic hot-reload with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-MESH-EMMU-FEEDBACK-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvMeshEmmuFeedbackContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/mesh-emmu-feedback/` (`types.ss`, `feedback.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +mesh-emmu-feedback)` (`UnifiedMeshEmmuFeedback.`, `MeshEmmuFeedbackIface`, `EmmuKvMeshEmmuFeedbackFeatureContract`) is the sole authoritative runtime owner for closed-loop CEGAR feedback absorption, verifier counterexample DRed rollback, and columnar Super32 interval pruning with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-PACKSTORE-INTEGRITY-GUARD-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvPackstoreIntegrityGuardContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/packstore-integrity-guard/` (`types.ss`, `guard.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +packstore-integrity-guard)` (`MeshPackstoreIntegrityGuard.`, `PackstoreIntegrityGuardIface`, `EmmuKvPackstoreIntegrityGuardFeatureContract`) is the sole authoritative runtime owner for canonical PackStore manifest sealing, fail-closed strict JSON parsing, cryptographic tamper rejection, and generation-lock verification with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-EMMU-SCOPE-RUNTIME-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvEmmuScopeRuntimeContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/emmu-scope-runtime/` (`types.ss`, `scope.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +emmu-scope-runtime)` (`EmmuScopeRuntimeIface`, `EmmuKvEmmuScopeRuntimeFeatureContract`) is the sole authoritative runtime owner for pure-Scheme EMMU runtime lifecycle, CoW scope forking, MemTree recall, and PackStore persistence with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-EPISTEMIC-MMU-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvEpistemicMmuContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/epistemic-mmu/` (`types.ss`, `arena.ss`, `frame.ss`, `policy.ss`, `cst.ss`, `expert-vm.ss`, `coordinator.ss`, `agent-protocol.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +epistemic-mmu)` (`EpistemicMmuIface`, `EpistemicMmuWorkflowIface`, `EmmuKvEpistemicMmuFeatureContract`) is the sole authoritative runtime owner for unified hybrid EMMU state arenas, columnar Super32 interval pruner and interop frames, composable POO model memory policies, Split-Merkle CST differ and BPE token-span cache, demand-paged expert residency VM, Tier-3 PackStore session coordinator, and versioned agent protocol boundary with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-SUBSPACE-HEAD-BANK-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvSubspaceHeadBankContract' : 'KontinuumInvariant' {
        doc /* `runtime/residency/features/subspace-head-bank/` (`types.ss`, `bank.ss`, `scorer.ss`, `governor.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +subspace-head-bank)` (`SubspaceHeadBankIface`, `EmmuKvSubspaceHeadBankFeatureContract`) is the sole authoritative runtime owner for bounded resident Q6_K subspace head-handle leasing, sparse CEGAR wavefront scoring, live UMA byte-budget governance, and cold-vs-warm amortization profiling with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-DECODE-SPEC-VERIFY-LANES-SINGLE-AUTHORITY'> 'singleAuthorityDecodeSpecVerifyLanesContract' : 'KontinuumInvariant' {
        doc /* `runtime/epistemic-collapse/features/spec-verify-lanes/` (`types.ss`, `lanes.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(decode +spec-verify-lanes)` (`SpecVerifyLanesIface`, `DecodeSpecVerifyLanesFeatureContract`) is the sole authoritative runtime owner for per-lane zero-allocation speculative verification scratch pools, four-state DFA/bitset pruning, and keyed host verification helpers with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-BRANCH-LEASE-LANE-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvBranchLeaseLaneContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/branch-lease-lane/` (`types.ss`, `lane.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +branch-lease-lane)` (`BranchLeaseLaneIface`, `EmmuKvBranchLeaseLaneFeatureContract`) is the sole authoritative runtime owner for bi-temporal causal Merkle KV-prefix helpers and the wait-free 128B-isolated drain-before-destroy branch lease table with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-SLAB-BUFFER-POOL-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvSlabBufferPoolContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/slab-buffer-pool/` (`types.ss`, `pool.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +slab-buffer-pool)` (`SlabBufferPoolIface`, `EmmuKvSlabBufferPoolFeatureContract`) is the sole authoritative runtime owner for the lock-free bounded reusable KV-slab buffer pool and atomic one-shot release lease with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-EPOCH-LEDGER-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvEpochLedgerContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/features/epoch-ledger/` (`types.ss`, `ledger.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(emmu-kv +epoch-ledger)` (`EpochLedgerIface`, `EmmuKvEpochLedgerFeatureContract`) is the sole authoritative runtime owner for the crash-safe POSIX atomic monotonic coordinator epoch ledger with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-CONCURRENCY-ADAPTIVE-ACTOR-PLAN-SINGLE-AUTHORITY'> 'singleAuthorityConcurrencyAdaptiveActorPlanContract' : 'KontinuumInvariant' {
        doc /* `runtime/concurrency/features/adaptive-actor-plan/` (`types.ss`, `plan.ss`, `objects.ss`, `interface.ss`) mounted via Yuanxu Feature `(concurrency +adaptive-actor-plan)` (`AdaptiveActorPlanIface`, `ConcurrencyAdaptiveActorPlanFeatureContract`) is the sole authoritative runtime owner for hardware-adaptive supervised actor sizing, policy prototypes, sealed plan value structs, and 128B still telemetry collection with strict `RUNTIME_IMPORTS_SERVER = 0`. Callers import directly from the runtime feature with zero server forwarding shim. */
    }

    requirement <'REQ-EMMU-KV-SINGLE-EMMU-ROOT-AUTHORITY'> 'singleAuthorityUnifiedEmmuKvRuntimeRootContract' : 'KontinuumInvariant' {
        doc /* `runtime/emmu-kv/` (`EmmuKv`, `EmmuKvScopeType`, `EmmuKvBaseScope.`) is the sole authoritative EMMU runtime module root under `runtime/`. All former `runtime/emmu/` engines and Yuanxu Features (super-warp, stratified GDN, pipeline, silicon-bank, durable checkpoints, federated fabric, serving-lifecycle governance, and epistemic TLB) are unified directly into `runtime/emmu-kv/` and `runtime/emmu-kv/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero `csrc/ffi` imports, and zero forwarding shims. Parallel `runtime/emmu/` roots are mechanically forbidden by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-SINGLE-RESIDENCY-CONCURRENCY-WAVE-ROOTS'> 'singleAuthorityUnifiedResidencyConcurrencyWaveRootsContract' : 'KontinuumInvariant' {
        doc /* Under `runtime/`, residency governance converges onto the sole root `runtime/residency/` (mounting `+residency-guard` with zero parallel `runtime/residency-guard/` root), thread and actor scheduling converges onto the sole root `runtime/concurrency/` (mounting `+actor-worker-pool` and `+thread-scenarios` with zero parallel `runtime/thread-scheduler/` or `runtime/fiber-scheduler/` roots), and wave compilation plus dynamic work-stealing pipeline execution converges onto the sole root `runtime/wave-compiler/` (mounting `+dynamic-pipeline` with zero parallel `runtime/wave-pipeline/` root). All five retired duplicate runtime roots (`runtime/emmu`, `runtime/residency-guard`, `runtime/thread-scheduler`, `runtime/fiber-scheduler`, `runtime/wave-pipeline`) are mechanically forbidden by `dev/check-actuator-boundary.ss`, and all legacy server forwarding shims (`mcone-stratum-scheduler` and `actor-protocol/idwr-*` re-export shells) are physically removed. */
    }

    requirement <'REQ-EMMU-KV-DAG-ASCENT-WIRE-PLAS-SELFGATE-SINGLE-AUTHORITY'> 'singleAuthorityEmmuKvDagAscentWirePlasSelfGateContract' : 'KontinuumInvariant' {
        doc /* Five pure-runtime engines converge as Yuanxu Features under `runtime/emmu-kv/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, zero `csrc/ffi`, and zero server forwarding shims: `(emmu-kv +dag-sealing)` (`DagSealingIface`, canonical FNV-64 DAG timeline sealing and diamond dedup), `(emmu-kv +ascent-governance)` (`AscentGovernanceIface`, stratified `:gerbil-ascent` Datalog cluster rollout/drain/snapshot, multi-tenant RBAC/health, and traffic canary/admission cross-oracles), `(emmu-kv +wire-frame-codec)` (`WireFrameCodecIface`, requiring `slab-buffer-pool`, zero-allocation binary wire framing and fast-lane control RPC codec), `(emmu-kv +plas-epistemic-wavefront)` (`PlasEpistemicWavefrontIface`, actor-native epistemic lineage, Merkle affine-monoid DAG, and completion-backed wavefront actor), and `(emmu-kv +endogenous-self-gate)` (`EndogenousSelfGateIface`, pure-Scheme Pythagorean escape and normalized Shannon entropy controller). Their superseded `server/` source files are physically deleted and mechanically guarded against re-introduction by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-ACTOR-DISPATCH-SUPERVISOR-SLAB-AB-DEMAND-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeActorDispatchSupervisorSlabAbDemandContract' : 'KontinuumInvariant' {
        doc /* Five foundational pure-runtime engines converge as Yuanxu Features across `runtime/concurrency/features/`, `runtime/emmu-kv/features/`, and `runtime/continuation/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, zero `csrc/ffi`, and zero server forwarding shims: `(concurrency +actor-dispatch-pool)` (`ActorDispatchPoolIface`, persistent native actor dispatch pool and zero-hop direct-forward reply engine), `(concurrency +adaptive-actor-supervisor)` (`AdaptiveActorSupervisorIface`, inline-atomic shard supervisor, effect capabilities, and hardware-adaptive serving supervisor runtime), `(emmu-kv +pd-slab-stage)` (`PdSlabStageIface`, requiring `slab-buffer-pool`, lock-free Treiber slab staging and disconnect purge), `(emmu-kv +packstore-ab-rotation)` (`PackstoreAbRotationIface`, requiring `ascent-governance` and `packstore-integrity-guard`, dual-slot atomic manifest rotation and primary self-healing), and `(continuation +demand-ascent)` (`ContinuationDemandAscentIface`, requiring `control-sync-governor`, stratified `:gerbil-ascent` Datalog demand and continuation invalidation bridge). All superseded `server/` files and the retired `server/scheduler-plane/plane-roots.ss` shell are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-EFFECTS-PIPELINE-KDT-PRESSURE-OOPP-REGISTRY-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeEffectsPipelineKdtPressureOoppRegistryContract' : 'KontinuumInvariant' {
        doc /* Seven pure-runtime effect, scheduling, residency-governance, and protocol-descriptor engines converge as Yuanxu Features under `runtime/{continuation,emmu-kv,residency}/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, zero `csrc/ffi`, and zero server forwarding shims: `(continuation +effect-handlers)` (`EffectHandlersIface`, delimited algebraic effect handlers and syntax), `(continuation +dual-slot-pipeline)` (`DualSlotPipelineIface`, lock-free packed CAS dual-slot async pipeline), `(continuation +dag-effects)` (`DagEffectsIface`, branch verifier and epistemic merge judge), `(emmu-kv +protocol-registry)` (`ProtocolRegistryIface`, atomic protocol descriptor registry and discovery projection), `(residency +pareto-kdt-governor)` (`ParetoKdtGovernorIface`, lock-free Pareto KDT segment and custody governor), `(residency +pressure-policy)` (`PressurePolicyIface`, host VM pressure, RSS OOM budget, and TDP QoS effect policy), and `(residency +oopp-effect-handlers)` (`OoppEffectHandlersIface`, OOPP delta-strata and hybrid-wave algebraic effect handlers). All nine superseded `server/` files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-IO-ORCHESTRATOR-MOE-SPECTREE-THINK-OOPP-BRIDGE-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeIoOrchestratorMoeSpecTreeThinkOoppBridgeContract' : 'KontinuumInvariant' {
        doc /* Six pure-runtime actor, continuation-orchestration, MoE residency, speculative tree, governed think-trap, and zero-rollback OOPP wave bridge engines converge as Yuanxu Features under `runtime/{concurrency,continuation,residency}/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, and zero server forwarding shims: `(concurrency +worker-io-lane)` (`WorkerIoLaneIface`, dedicated completion-gated I/O worker lane), `(continuation +certified-orchestrator)` (`CertifiedOrchestratorIface`, certified tail routing, failover guard, and evacuation migration orchestrator), `(residency +moe-strata-cache)` (`MoeStrataCacheIface`, lookahead MoE strata residency cache and dual-epoch reclamation), `(residency +spec-tree-actors)` (`SpecTreeActorsIface`, parallel actor speculative tree frontier builder), `(residency +think-continuation-trap)` (`ThinkContinuationTrapIface`, governed algebraic-effect think-trap execution loop), and `(residency +oopp-wave-bridge)` (`OoppWaveBridgeIface`, cached RMSNorm and zero-rollback OOPP wave effect bridge). All six superseded `server/` files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-HOLE-SPAN-BITPLANE-ACTORS-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeHoleSpanBitplaneActorsContract' : 'KontinuumInvariant' {
        doc /* Three complete pure-runtime actor-effect execution clusters converge as Yuanxu Features under `runtime/residency/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, and zero server forwarding shims: `(residency +hole-dag-actors)` (`HoleDagActorsIface`, space-like M-Cone hole-DAG algebraic effects, turn executor, and supervised actor), `(residency +span-serving-actors)` (`SpanServingActorsIface`, span-first serving effects, entropy gate, turn executor, and supervised actor), and `(residency +bitplane-fastweight-actors)` (`BitplaneFastweightActorsIface`, requiring `hole-dag-actors`, progressive bitplane and symbolic fast-weight effects, turn executor, and supervised actor). All ten superseded `server/` files including the retired `server/actor-protocol/features/epistemic-control/bitplane-fastweight-mop.ss` shim are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-KV-SCOPE-GRAPH-CHECKPOINT-POLICY-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeKvScopeGraphCheckpointPolicyContract' : 'KontinuumInvariant' {
        doc /* Four foundational KV isolation, linearized graph-KV session, unified inference checkpoint, and atomic memory-envelope policy engines converge as Yuanxu Features under `runtime/{emmu-kv,residency}/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, zero `csrc/ffi` inside `runtime/emmu-kv/`, and zero server forwarding shims: `(emmu-kv +kv-scope)` (`KvScopeIface`, four-tuple physical KV prefix isolation scope), `(emmu-kv +graph-kv-session)` (`GraphKvSessionIface`, requiring `kv-scope`, linearized graph-KV session compilation and bi-temporal retraction store), `(residency +memory-governor-policy)` (`MemoryGovernorPolicyIface`, atomic unified-memory policy snapshots and pressure-to-thermal coupling), and `(residency +checkpoint-protocol)` (`CheckpointProtocolIface`, unified recovery boundary checkpoint capture, revocation, and portable demand descriptors). All four superseded `runtime/emmu-kv/features/kv-tiering-projection/` files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-SERVING-SESSION-RECORDS-SCHEDULER-CREDIT-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeServingSessionRecordsSchedulerCreditContract' : 'KontinuumInvariant' {
        doc /* Lock-free serving session records, per-request egress mailbox, ingress lifecycle, request fact-invalidation lifecycle, global prefix-spine pinning, and four-dimensional scheduler credit/vsync ledger converge as two Yuanxu Features under `runtime/residency/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, and zero server forwarding shims: `(residency +serving-session-records)` (`ServingSessionRecordsIface`, requiring `checkpoint-protocol`) and `(residency +scheduler-credit)` (`SchedulerCreditIface`, requiring `serving-session-records`). All seven superseded `server/scheduler-plane/` files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-LINEAGE-SESSION-PROMPT-PREFIX-CACHE-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeLineageSessionPromptPrefixCacheContract' : 'KontinuumInvariant' {
        doc /* Request-lineage session binding and copy-on-write sub-block exact-prompt prefix caching converge as Yuanxu Features under `runtime/emmu-kv/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, zero `csrc/ffi` inside `runtime/emmu-kv/`, and zero server forwarding shims: `(emmu-kv +lineage-session)` (`LineageSessionIface`, requiring `kv-scope`, scope-salted lineage keys, residency-gated trajectory publication, and decoded speculative option projection over `std/algorithms/lineage-pool`) and `(emmu-kv +prompt-prefix-cache)` (`PromptPrefixCacheIface`, requiring `kv-scope`, TTL-first bounded sub-block prompt prefix reuse backed by `Std.Cache` and `Std.Telemetry`). The probationary distiller live bridge projection moves into `(evolution +probationary-distiller)`, and the serving host-share slot is named `host-share-pct`. All three superseded `server/` files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-RUNTIME-ACTOR-EXECUTOR-WORKER-CHAIN-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeActorExecutorWorkerChainContract' : 'KontinuumInvariant' {
        doc /* The persistent actor worker pool, delimited-continuation actor lane, and three-lane actor executor converge under `runtime/concurrency/features/` with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, and zero server forwarding shims: `(concurrency +actor-worker-pool)` (now also owning performance-lane worker placement through `runtime/substrate-bridge/host-os-probe` and speculative draft staging), `(concurrency +actor-continuation-lane)` (`ActorContinuationLaneIface`), and `(concurrency +actor-executor)` (`ActorExecutorIface`, requiring `actor-worker-pool`, `worker-io-lane`, and `actor-continuation-lane`). The three superseded `server/compute-plane/` files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-ACTOR-FANOUT-VOCABULARY'> 'actorFanoutVocabularyContract' : 'KontinuumInvariant' {
        doc /* Kontinuum is strictly No-Python with C/Objective-C confined to the blind GPU/hardware actuator boundary in `csrc/backends/`. All concurrency and runtime caching are expressed natively through Gerbil's Scheme triad: N:M green-thread Actors with `:std/sync/atomic` explicit memory ordering (`ws-steal-pool`, `layer-residency-pipeline`), native `:std/control` one-shot delimited continuations (`actor-continuation-lane`, zero `fiber` nomenclature), and `:clan/poo/object` lazy hash-memoized prototypes (`WaveLayerResidency.` with selective per-layer epoch invalidation). Data-parallel host kernels use the `-fanout` suffix, parallel helpers use the `fanout-` prefix, the executor uses `actor-exec-`, plane descriptors declare `'actor-plane`, and host worker counts use `host-workers` (never hardcoded, obeying single-writer VM-map safety and `W_outer * innerStripes <= hostProcs`). Mechanically guarded by `dev/check-actuator-boundary.ss` (`LEGACY_SMP_VOCABULARY`) and proved in `ActorStagingAndDelimitedContinuationOverlapLaw.lean` + `WaveLayerResidencyPipelineLaw.lean`. */
    }

    requirement <'REQ-RUNTIME-KV-TIERING-AND-RESIDENCY-GOVERNOR-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeKvTieringAndResidencyGovernorContract' : 'KontinuumInvariant' {
        doc /* Bounded-slice background KV copy workers, two-tier HBM-to-DRAM cold-KV offload/prefetch/admission, persistent content-addressed disk KV storage, the three-tier unified memory stability governor, and the RAII single-machine residency wave guard converge under `runtime/emmu-kv/features/` and `runtime/residency/features/` backed by the single-authority `std/ops/clock` module with strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, zero `csrc/ffi` inside `std/` and `runtime/emmu-kv/`, and zero server forwarding shims: `(emmu-kv +kv-slice-worker)` (`KvSliceWorkerIface`), `(emmu-kv +kv-tiering)` (`KvTieringIface`, requiring `emmu-kv/kv-slice-worker` and `emmu-kv/kv-scope`), `(emmu-kv +kv-disk-store)` (`KvDiskStoreIface`, requiring `concurrency/actor-executor`), `(residency +memory-governor)` (`MemoryGovernorIface`, requiring `residency/memory-governor-policy`, `emmu-kv/kv-tiering`, and `emmu-kv/kv-disk-store`), and `(residency +residency-wave-guard)` (`ResidencyWaveGuardIface`, requiring `residency/memory-governor` and `residency/residency-guard`). `runtime/emmu-kv/features/kv-tiering-projection/` retains only its thin leaf POO projection (`emmu-kv-server-plane.ss`), and all six superseded `server/` engine files are physically deleted and mechanically guarded by `dev/check-actuator-boundary.ss`. */
    }

    requirement <'REQ-KERNEL-TILE-PIPELINE-FEATURES-SINGLE-AUTHORITY'> 'singleAuthorityKernelTilePipelineFeaturesContract' : 'KontinuumInvariant' {
        doc /* All domain AST, shader staging, tile-op prototype lattice, VPT shader, portable graph-AST, and shader-bundle families inside `Kernel.tile-pipeline` are modularized into eight strictly acyclic Yuanxu Features under `kernel/tile-pipeline/features/` (`+msl-staging`, `+tile-op-lattice`, `+unary-quant-ast`, `+decode-ssm-ast`, `+attention-moe-ast`, `+vpt-shaders`, `+graph-ast`, `+shader-bundles`) declared in `kernel/tile-pipeline/{types,interface,build}.ss` and mounted in `init.ss`, with zero scattered top-level AST/shader files and zero forwarding shims. */
    }

    requirement <'REQ-RUNTIME-EPISTEMIC-BRIDGE-AND-COMPUTE-LEAVES-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeEpistemicBridgeAndComputeLeavesContract' : 'KontinuumInvariant' {
        doc /* The live epistemic serving bridge/pipeline, online clause-cut policy, layer-stream coherency coordinator, actor post-token egress broker, CAS MSL kernel staging, actor fan-out quant/dequant dispatch, and device stratum/mcone wave drivers converge as seven Yuanxu Features under `runtime/residency/features/` (`+epistemic-serving-bridge`, `+online-cut-policy`, `+layer-stream-coherency`, `+spec-egress-broker`, `+kernel-staging`, `+quant-dispatch`, `+device-wave-drivers`) with `:std/interface` contracts, scope-qualified `requires:`, strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, and zero forwarding shims. All eleven superseded `server/` files are physically deleted. */
    }

    requirement <'REQ-RUNTIME-BATCH-PREP-REPAIR-PEER-TX-CRUCIBLE-SINGLE-AUTHORITY'> 'singleAuthorityRuntimeBatchPrepRepairPeerTxCrucibleContract' : 'KontinuumInvariant' {
        doc /* Parallel batch preparation core/PLAS lanes, per-peer actor lock-free TX coalescing channels, delimited-continuation Byte-DFA COW semantic repair actors (backed by `std/ops/clock`), and autonomous crucible cadence/federated gossip stages converge as four Yuanxu Features under `runtime/residency/features/` (`+batch-prep-lanes`, `+ensemble-peer-tx`, `+semantic-repair-actor`, `+crucible-cadence`) with `:std/interface` contracts, scope-qualified `requires:`, strict `RUNTIME_IMPORTS_SERVER = 0`, zero raw mutexes, and zero forwarding shims. All six superseded `server/` files (`batch-prep-core.ss`, `batch-prep-lanes.ss`, `ensemble-peer-tx.ss`, `semantic-repair-actor.ss`, `crucible-cadence-stage.ss`, `crucible-federated-gossip.ss`) are physically deleted. */
    }

    requirement <'REQ-KERNEL-PARETO-TILE-ENGINE-AND-PEER-RX-CONVERGENCE'> 'singleAuthorityParetoTileEngineAndPeerRxContract' : 'KontinuumInvariant' {
        doc /* Legacy Apple-Silicon-only `unary-quant-roofline-ast.ss` and its `ptq-roofline` platform profile overlay are physically deleted in favor of the portable `Kernel.tile-lang` and Pareto `Q4_0_GPU` backbone; `Kernel.tile-schedule` retires the legacy `+roofline-tile-engine` Feature name in favor of `(tile-schedule +pareto-tile-engine)` (`pareto-sram-occupancy-dispatch-solver`) and splits the algebraic descriptor catalog (`tile-descriptor-catalog.ss`) out of `tile-dispatch-solver.ss` so every file stays strictly under 800 lines; and symmetric per-peer RX lane dispatch converges into `Runtime.residency` `(residency +ensemble-peer-rx)` (`EnsemblePeerRxIface`, requiring `residency/ensemble-peer-tx` and `emmu-kv/wire-frame-codec`) while physically deleting `server/actor-protocol/ensemble-peer-rx.ss`. */
    }

    requirement <'REQ-KERNEL-CRUCIBLE-PARETO-PURGE-AND-ASCENT-POLICY-CONE'> 'singleAuthorityCrucibleParetoAndAscentPolicyConeContract' : 'KontinuumInvariant' {
        doc /* Legacy `decode-stage-bw-ast.ss` (`p3c_decode_bw`) is physically deleted from `Kernel.tile-pipeline`; `Kernel.tile-crucible`, `profiles/config/tile-catalog.ss`, `runtime/residency/manifests/tile-crucible-open-tuning-openapi.json`, `runtime/residency/subspace-vocab-wavefront.ss`, and `server/http-plane/tile-crucible-serving.ss` retire legacy drift/fallback/subspace naming onto Pareto residual attribution (`pareto-model-when-unavailable`, `memory-transfer-bound`, `compute-normalized-pareto-drift-bps`, `pareto-drift-bps`, `pareto_residual_summary`) and BPAT savings (`compute-subspace-bpat-savings`); and the embedded `:gerbil-ascent` stratified Datalog policy dirty-cone oracle converges into `Runtime.residency` `(residency +ascent-policy-cone)` (`AscentPolicyConeIface`, requiring `emmu-kv/dag-sealing`) with zero `server/` imports while physically deleting `server/http-plane/features/microkernel-gateway/ascent-policy-cone.ss`. */
    }

    requirement <'REQ-DEAD-UNARY-SHADER-PURGE-AND-SUBSPACE-WAVEFRONT-CONVERGENCE'> 'singleAuthorityDeadUnaryShaderPurgeAndSubspaceWavefrontContract' : 'KontinuumInvariant' {
        doc /* Unused legacy Apple-Silicon-only shader ASTs (`unary-quant-pretrans-ast.ss`, `unary-quant-amx-wide-k-ast.ss`, and `ternary-quant-tile-ast.ss`) and their four retired codegen bundles (`ptq1_s20_pretrans`, `q2t_bm8_fast`, `q2t_bm8_audit`, `ptq1_amx`) are physically deleted from `Kernel.tile-pipeline` and `dev/codegen/metal-shader-gen.ss`; the multi-shot continuation branching wavefront, conjunctive relational oracle pruner, and zero-rollback GDN prefix commit engine converge into `Runtime.residency` `(residency +subspace-wavefront)` (`SubspaceWavefrontIface`, requiring `emmu-kv/dag-sealing` and `oopp-effect-handlers`) with zero `server/` imports while `server/http-plane/features/microkernel-gateway/subspace-wavefront.ss` retains only the thin HTTP route adapter (`dispatch-subspace-wavefront-route`) with zero forwarding shims; and `server/http-plane/features/delimited-gateway/proof-ledger.ss` stays strictly under 800 lines. */
    }

    requirement <'REQ-POLICY-PROOF-AUDIT-CONVERGENCE-AND-RUNTIME-LOC-HYGIENE'> 'singleAuthorityPolicyProofAuditAndRuntimeLocHygieneContract' : 'KontinuumInvariant' {
        doc /* The proof-carrying Merkle DAG auditor, `WitnessTree` diff, sub-layer KV dirty-range analyzer, and Ascent-verified transitive swap dirty-cone engine converge into `Runtime.residency` `(residency +policy-proof-audit)` (`PolicyProofAuditIface`, requiring `emmu-kv/dag-sealing` and `ascent-policy-cone`) with zero `server/` imports while `server/http-plane/features/microkernel-gateway/proof-audit.ss` retains only the thin HTTP route adapter (`dispatch-policy-proof-audit-route`) with zero forwarding shims; `runtime/emmu-kv/resumable-silicon-bank.ss` and `runtime/continuation/features/effect-handlers/handlers.ss` remain strictly under 800 lines. */
    }

    requirement <'REQ-DEVICE-PROGRAM-WAVE-SPLIT-AND-POLICY-TIMELINE-CONVERGENCE'> 'singleAuthorityDeviceProgramWaveSplitAndPolicyTimelineContract' : 'KontinuumInvariant' {
        doc /* Pure-Scheme GPU wave staging, KV tree compaction, and recurrent snapshot/replay split cleanly out of `runtime/wavefront/device-program.ss` into `runtime/wavefront/device-program-waves.ss` so both modules remain strictly under 800 lines with zero forwarding shims; and the atomic FNV-64 policy-bound session timeline and adapted model-spec parser converge into `Runtime.residency` `(residency +policy-timeline)` (`PolicyTimelineIface`, requiring `emmu-kv/dag-sealing`) with zero `server/` imports while `server/http-plane/features/microkernel-gateway/timeline-binding.ss` retains only the thin HTTP route adapter (`dispatch-policy-timeline-route`). */
    }

    requirement <'REQ-ZERO-LEGACY-PARETO-OVERLAP-CONVERGENCE'> 'singleAuthorityZeroLegacyParetoOverlapContract' : 'KontinuumInvariant' {
        doc /* Legacy `std/algorithms/smooth-roofline.ss` and `std/algorithms/features/smooth-roofline/` are physically deleted and replaced by `std/algorithms/pareto-overlap-model.ss` (`ParetoOverlapOptimizer.`, `pareto-overlap-step-us`) and `(algorithms +pareto-overlap-model)` across `Std.Algorithms`, `Kernel.tile-schedule`, `Runtime.decode`, `Runtime.residency`, and `Server`; `Runtime.residency` crucible cadence and residency governors converge onto `make-crucible-pareto-cadence-stage`, `crucible-pareto-calibration`, `within-pareto-envelope`, and `adaptive-pareto`, achieving zero legacy bandwidth-envelope terminology across `std/`, `kernel/`, `runtime/`, `server/`, `profiles/`, and `init.ss`. */
    }

    part 'placements' {
        part 'rootSelection' { doc /* init.ss + config.ss + build.ss + gerbil.pkg */ }
        part 'profiles' { doc /* profiles/inference/ (Mount: Profiles) */ }
        part 'models' { doc /* models/{spec,qwen2,qwen3,llama,mla-moe,looped-depth,oracles}/ (Mount: Models — declarative POO C4 ModelSpecs, orthogonal MLA/DSA/Sparse-MoE mixins, and zero-POO pure Scheme reference oracles, zero Any types, zero hardcoded version presets) */ }
        part 'runtime' { doc /* runtime/{emmu-kv,decode,concurrency,residency,wave-compiler,continuation,batch-coalescer,recurrent-state,inference-engine,temporal-causality,evolution,evidence,substrate-bridge,config,epistemic-attention,oopp-prefill}/ (Mount: Runtime; strict RUNTIME_IMPORTS_SERVER=0) */ }
        part 'compiler' { doc /* compiler/{graph-ir,c4-graph-kv,extension-registry,contract-decoder,ascent-scheduler}/ (Mount: Compiler — includes zero-POO `graph-ir/dag-lowerer.ss` shared between Yuanxu and AOT Actor-Fanout `kontinuum-serve`) */ }
        part 'kernel' { doc /* kernel/{tile-schedule,tile-pipeline,ring-buffer,substrate}/ (Mount: Kernel) + csrc/ (Engine ABI, 64B `kont_dag_desc_t` Core Registry, MLA/DSA/MoE, Spec Batch, Formats, Tokenizers, Backends) + benchmarks/ */ }
        part 'server' { doc /* server/{route-contract,http-json,sampler-config,fact-store,plan-repair,dag-compiler,runtime-profile,memory-governor,kernel-staging,fanout-pool,fanout-prep,fanout-spec-verify,kv-scope,kv-disk-store,graph-kv-serve,serve-types,kv-slice-worker,kv-offload,kv-tiering,lineage-pool,spec-pipeline,self-spec,dfa-tools,hw-calibration,mode-selector,spec-batch,prefill-coalescer,causal-dispatch,online-cut-policy,metrics-routes,rollback-engine,scheduler-core,continuation-vm}.ss + bin/kontinuum-serve.ss (Sealed 5-route Actor-Fanout OpenAI HTTP/SSE inference server + POO Runtime Profile & 4--5 GB closed-loop memory governor + pure-AST Metal PSO staging + unified Delimited-Continuation & Actor-Fanout concurrent host/spec/tiering substrate; ZERO gateway routing or governance policy per ADR-0015) */ }
        part 'scenarios' { doc /* scenarios/mvp-phase0/ (Mount: Scenarios) */ }
        part 'devArchitecture' { doc /* docs/architecture/ (six-layer foundation, Weaver-Kontinuum boundary, Scheme Compute DAG sovereignty & zero-legacy C-ABI, ADR-0002..0038 + ADR-0040..0043 True Gambit-Multicore host prep, persistent zero-alloc worker pool & 5.47x tail elimination, pure-Scheme core oracles, portable fan-out toolchain sync, live spec-batch parallel staging, shared-reader RWLock lineage pool, direct Scheme-vs-C11 MXFP4/core-ops oracle parity & CBMC 11 harnesses/35 mutants, runtime convergence specs, hybrid SSM SIMD/lineage/rollback, frontier audit) + dev/evidence/ + project.sysml */ }
        part 'devProofs' { doc /* dev/proofs/{funflow,quint,lean,cbmc}/ (Mounts: Proofs.Funflow + Proofs.Quint — filtered out of production build.ss — plus Lean 4 + CBMC C11/PSO + Interface-Mounted PureCAS FunFlow DAG verification) */ }
        part 'tests' { doc /* t/yanxu/<Mount>/<owner>/*-test.ss + t/integration/module-publication/loader-ownership-test.ss */ }
    }
}
