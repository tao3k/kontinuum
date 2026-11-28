// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 System Architecture Model for Kontinuum.
// Declares the six-layer engineering-grade decoupled foundation, Yuanxu mount
// boundaries, dependency edges, compiler contracts, and invariants.
package 'Kontinuum' {
    doc /* Rule-driven, incrementally-compiled, continuation-native inference foundation on true-SMP Gambit/Gerbil (zero Rust/Tokio sidecar per ADR-0002). */

    part def 'ArchitecturalPlane';
    part def 'YuanxuModule';
    part def 'FormalArtifact';
    part def 'NativeSubstrate';

    part <'KONT-SYS'> 'kontinuumEngine' {
        part 'profilesPlane' : 'ArchitecturalPlane' {
            doc /* 3-axis orthogonal profile namespace (exec.*, tiering.*, assurance.*) and Band-5 monotonic governance floor. */
            part 'inferenceProfiles' : 'YuanxuModule';
        }

        part 'runtimePlane' : 'ArchitecturalPlane' {
            doc /* Layer 5 Unified True-SMP Execution: SRFI-226 continuations, work-stealing Fibers/ActorNursery, Continuous Batching Coalescer (PLAS + Radix-TTL), and off-heap linear COW KV/MLA/SSM arenas. */
            part 'continuation' : 'YuanxuModule';
            part 'fiberScheduler' : 'YuanxuModule';
            part 'batchCoalescer' : 'YuanxuModule';
            part 'recurrentState' : 'YuanxuModule';
            part 'inferenceEngine' : 'YuanxuModule';
        }

        part 'compilerPlane' : 'ArchitecturalPlane' {
            doc /* Layer 2 Semantic Compute Graph IR (POO local incremental repair) + Layer 3 Optimization & Contract Admission (CompilerExtensionManifest + Ascent checked admissibility + LR/POO semantic decoding). */
            part 'graphIr' : 'YuanxuModule';
            part 'extensionRegistry' : 'YuanxuModule';
            part 'contractDecoder' : 'YuanxuModule';
            part 'ascentScheduler' : 'YuanxuModule';
        }

        part 'kernelPlane' : 'ArchitecturalPlane' {
            doc /* Layer 4 Decoupled Compilation & Native Extensions (ADR-0002 & ADR-0003 sealed: zero Rust sidecar, zero TileLang/Python/TVM core dependency): Unified Scheme Tile Pipeline (POO open targets), audited C11 + Apple Accelerate AMX / Metal / CUDA VMM + lock-free ring buffers. */
            part 'tileSchedule' : 'YuanxuModule';
            part 'tilePipeline' : 'YuanxuModule';
            part 'ringBuffer' : 'YuanxuModule';
            part 'nativeSubstrate' : 'YuanxuModule';
            part 'c11AccelerateAbi' : 'NativeSubstrate';
            part 'nativeCudaNixlAbi' : 'NativeSubstrate';
        }

        part 'verificationPlane' : 'ArchitecturalPlane' {
            doc /* Layer 6 Formal & Empirical Evidence Plane: executable RFC scenarios plus Quint/Lean protocol proofs (KV COW lifecycle + Tile Task effect linearity) and C_token evidence receipts. */
            part 'mvpPhase0' : 'YuanxuModule';
            part 'quintKvLifecycle' : 'FormalArtifact';
            part 'quintTileTaskEffectSafety' : 'FormalArtifact';
            part 'leanRefcountConservation' : 'FormalArtifact';
        }
    }

    // Core architectural dependency edges
    dependency 'runtime-uses-profiles'
        from 'kontinuumEngine'::'runtimePlane'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'extension-registry-uses-graph-ir'
        from 'kontinuumEngine'::'compilerPlane'::'extensionRegistry'
        to 'kontinuumEngine'::'compilerPlane'::'graphIr';
    dependency 'extension-registry-dispatches-native'
        from 'kontinuumEngine'::'compilerPlane'::'extensionRegistry'
        to 'kontinuumEngine'::'kernelPlane'::'nativeSubstrate';
    dependency 'compiler-uses-runtime-cont'
        from 'kontinuumEngine'::'compilerPlane'::'contractDecoder'
        to 'kontinuumEngine'::'runtimePlane'::'continuation';
    dependency 'compiler-uses-runtime-state'
        from 'kontinuumEngine'::'compilerPlane'::'contractDecoder'
        to 'kontinuumEngine'::'runtimePlane'::'recurrentState';
    dependency 'engine-uses-ascent-scheduler'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'compilerPlane'::'ascentScheduler';
    dependency 'fiber-scheduler-drives-native-c11'
        from 'kontinuumEngine'::'runtimePlane'::'fiberScheduler'
        to 'kontinuumEngine'::'kernelPlane'::'nativeSubstrate';
    dependency 'batch-coalescer-drives-native-c11'
        from 'kontinuumEngine'::'runtimePlane'::'batchCoalescer'
        to 'kontinuumEngine'::'kernelPlane'::'nativeSubstrate';
    dependency 'kernel-uses-profiles'
        from 'kontinuumEngine'::'kernelPlane'::'tileSchedule'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'runtime-drives-native-cuda'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'kernelPlane'::'nativeCudaNixlAbi';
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

    // Architectural Requirements & Invariants
    requirement def 'KontinuumInvariant';
    requirement <'REQ-CONT-COW'> 'zeroCopyContinuationFork' : 'KontinuumInvariant' {
        doc /* Multi-shot continuation fork and structured Fiber nursery cancellation MUST share/reclaim ancestor KV/MLA/SSM blocks in O(1) with exact C11 atomic refcount conservation. */
    }
    requirement <'REQ-COMPILER-CONTRACT'> 'semanticGraphAndExtensionAdmission' : 'KontinuumInvariant' {
        doc /* Every compiler/kernel extension MUST declare machine-checkable Requirements, Effects, Invalidation scope, and Evidence receipts; Gerbil-Ascent MUST enforce admissibility at compile/regime-shift boundaries (never in the per-token hot path), and POO local incremental repair MUST preserve unaffected IR nodes equivalently to cold compilation. */
    }
    requirement <'REQ-POO-PARSER'> 'structuralAndSemanticRollback' : 'KontinuumInvariant' {
        doc /* Gerbil-Parser LR checkpoints MUST mask syntactically illegal tokens via arbitrary-size vocab bitsets pre-sample, and Gerbil-POO ObjectContract violations MUST trigger mid-stream continuation rollback with instant KV reclamation. */
    }
    requirement <'REQ-DUAL-SPEED-SCHED'> 'fastPathPlasAndAsyncAscent' : 'KontinuumInvariant' {
        doc /* Per-token batch formation MUST execute in a sub-50us Fast-Path using Token-Budget coalescing and Autellix PLAS program-level fairness, while a retained Gerbil-Ascent Slow-Path incrementally derives Radix-TTL tiering, ETA prefetch, and cross-node spillover plans. */
    }
    requirement <'REQ-NO-HOTPATH-MIDDLEWARE'> 'directGambitToNativeAbi' : 'KontinuumInvariant' {
        doc /* Per-token control flow, Fiber/Actor scheduling, safetensors mmap loading, and off-heap slab/ring submission MUST run directly in native Gambit-SMP -> audited C11/Accelerate/Metal/CUDA ABI with ZERO Rust/Tokio sidecar or Python/IPC middleware (ADR-0002 sealed). */
    }
    requirement <'REQ-BATCH-INVARIANCE'> 'deterministicEvidenceGate' : 'KontinuumInvariant' {
        doc /* Kernel optimizations and RLVR/GRPO rollout modes MUST guarantee 0-ULP batch-invariant deterministic reductions (RMSNorm and fixed-tile GEMM) gated by reproducible evidence. */
    }

    part 'placements' {
        part 'rootSelection' { doc /* init.ss + config.ss + build.ss + gerbil.pkg */ }
        part 'profiles' { doc /* profiles/inference-profiles/ (Mount: Profiles) */ }
        part 'runtime' { doc /* runtime/{continuation,fiber-scheduler,batch-coalescer,recurrent-state,inference-engine}/ (Mount: Runtime) */ }
        part 'compiler' { doc /* compiler/{graph-ir,extension-registry,contract-decoder,ascent-scheduler}/ (Mount: Compiler) */ }
        part 'kernel' { doc /* kernel/{tile-schedule,tile-pipeline,ring-buffer,native-substrate}/ (Mount: Kernel) + csrc/kontinuum_substrate.{h,c} + benchmarks/{aot-hotpath-bench.ss,smp-fiber-inference-bench.ss,smp-coalesced-batch-bench.ss} */ }
        part 'scenarios' { doc /* scenarios/mvp-phase0/ (Mount: Scenarios) */ }
        part 'devArchitecture' { doc /* dev/architecture/ (Org review pack + ADR-0002 + ADR-0003 + six-layer decoupled foundation + frontier audit) + dev/evidence/ + project.sysml */ }
        part 'devProofs' { doc /* dev/proofs/{quint,lean}/ (Mount: Proofs.Quint) */ }
        part 'tests' { doc /* t/yanxu/<Mount>/<owner>/*-test.ss + t/integration/module-publication/loader-ownership-test.ss (admit-module-test-layout!) */ }
    }
}
