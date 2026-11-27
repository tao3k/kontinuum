// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 System Architecture Model for Kontinuum.
// Declares architectural planes, Yuanxu mount boundaries, dependency edges,
// non-functional invariants, and repository placements.
package 'Kontinuum' {
    doc /* Continuation-native, POO-typed, Ascent-scheduled inference engine on true-SMP Gambit/Gerbil. */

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
            doc /* True-SMP single-address-space execution plane with off-heap linear KV/tensor arenas. */
            part 'continuation' : 'YuanxuModule';
            part 'recurrentState' : 'YuanxuModule';
            part 'inferenceEngine' : 'YuanxuModule';
        }

        part 'compilerPlane' : 'ArchitecturalPlane' {
            doc /* Typed structural LR parsing (gerbil-parser), POO semantic contracts (gerbil-poo), and incremental Datalog scheduling (gerbil-ascent). */
            part 'contractDecoder' : 'YuanxuModule';
            part 'ascentScheduler' : 'YuanxuModule';
        }

        part 'kernelPlane' : 'ArchitecturalPlane' {
            doc /* Two-tier GPU execution: Tier-1 audited C11/CUDA substrate + lock-free ring buffer; Tier-2 Ascent Persistent Megakernel waves & batch-invariant kernels. */
            part 'tileSchedule' : 'YuanxuModule';
            part 'ringBuffer' : 'YuanxuModule';
            part 'nativeSubstrate' : 'YuanxuModule';
            part 'nativeCudaAbi' : 'NativeSubstrate';
            part 'optionalRustAdapters' : 'NativeSubstrate';
        }

        part 'verificationPlane' : 'ArchitecturalPlane' {
            doc /* Executable RFC scenarios plus Quint/Lean formal protocol proofs under dev/proofs. */
            part 'mvpPhase0' : 'YuanxuModule';
            part 'quintKvLifecycle' : 'FormalArtifact';
            part 'leanRefcountConservation' : 'FormalArtifact';
        }
    }

    // Core architectural dependency edges
    dependency 'runtime-uses-profiles'
        from 'kontinuumEngine'::'runtimePlane'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'compiler-uses-runtime-cont'
        from 'kontinuumEngine'::'compilerPlane'::'contractDecoder'
        to 'kontinuumEngine'::'runtimePlane'::'continuation';
    dependency 'compiler-uses-runtime-state'
        from 'kontinuumEngine'::'compilerPlane'::'contractDecoder'
        to 'kontinuumEngine'::'runtimePlane'::'recurrentState';
    dependency 'engine-uses-ascent-scheduler'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'compilerPlane'::'ascentScheduler';
    dependency 'kernel-uses-profiles'
        from 'kontinuumEngine'::'kernelPlane'::'tileSchedule'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'runtime-drives-native-cuda'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'kernelPlane'::'nativeCudaAbi';
    dependency 'phase0-verifies-all-planes'
        from 'kontinuumEngine'::'verificationPlane'::'mvpPhase0'
        to 'kontinuumEngine'::'runtimePlane'::'inferenceEngine';
    dependency 'proofs-verify-kv-lifecycle'
        from 'kontinuumEngine'::'verificationPlane'::'quintKvLifecycle'
        to 'kontinuumEngine'::'runtimePlane'::'recurrentState';

    // Architectural Requirements & Invariants
    requirement def 'KontinuumInvariant';
    requirement <'REQ-CONT-COW'> 'zeroCopyContinuationFork' : 'KontinuumInvariant' {
        doc /* Multi-shot continuation fork MUST share ancestor KV/MLA/SSM blocks in O(1) with exact refcount conservation. */
    }
    requirement <'REQ-POO-PARSER'> 'structuralAndSemanticRollback' : 'KontinuumInvariant' {
        doc /* Gerbil-Parser LR checkpoints MUST mask syntactically illegal tokens pre-sample, and Gerbil-POO ObjectContract violations MUST trigger mid-stream continuation rollback with instant KV reclamation. */
    }
    requirement <'REQ-ASCENT-DELTA'> 'incrementalOnlineScheduling' : 'KontinuumInvariant' {
        doc /* Online KV offload, predictive prefetch, and branch reclaim decisions MUST be derived incrementally by a retained Gerbil-Ascent Datalog session. */
    }
    requirement <'REQ-NO-HOTPATH-FFI'> 'zeroHotPathMiddlewareTax' : 'KontinuumInvariant' {
        doc /* Per-token control flow MUST run directly in native Gambit-SMP -> C/CUDA ABI and pinned ring buffers with zero mandatory Rust/Tokio or Python/IPC middleware in the hot path. */
    }
    requirement <'REQ-BATCH-INVARIANCE'> 'deterministicEvidenceGate' : 'KontinuumInvariant' {
        doc /* Kernel optimizations and RLVR/GRPO rollout modes MUST support batch-invariant deterministic reductions gated by reproducible evidence. */
    }

    part 'placements' {
        part 'rootSelection' { doc /* init.ss + config.ss + build.ss + gerbil.pkg */ }
        part 'profiles' { doc /* profiles/inference-profiles/ (Mount: Profiles) */ }
        part 'runtime' { doc /* runtime/{continuation,recurrent-state,inference-engine}/ (Mount: Runtime) */ }
        part 'compiler' { doc /* compiler/{contract-decoder,ascent-scheduler}/ (Mount: Compiler) */ }
        part 'kernel' { doc /* kernel/{tile-schedule,ring-buffer,native-substrate}/ (Mount: Kernel) + csrc/kontinuum_substrate.{h,c} + benchmarks/aot-hotpath-bench.ss */ }
        part 'scenarios' { doc /* scenarios/mvp-phase0/ (Mount: Scenarios) */ }
        part 'devArchitecture' { doc /* dev/architecture/ (Org review pack + ADRs) + dev/evidence/ + project.sysml */ }
        part 'devProofs' { doc /* dev/proofs/{quint,lean}/ (Mount: Proofs.Quint) */ }
        part 'tests' { doc /* t/yanxu/<Mount>/<owner>/*-test.ss + t/integration/module-publication/loader-ownership-test.ss (admit-module-test-layout!) */ }
    }
}
