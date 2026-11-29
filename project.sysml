// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 System Architecture Model for Kontinuum.
// Declares the six-layer engineering-grade decoupled foundation, Yuanxu mount
// boundaries and dependencies. Behavioral models and requirements live in dev/sysml/.
package 'Kontinuum' {
    doc /* Rule-driven, incrementally-compiled, continuation-native inference foundation on true-SMP Gambit/Gerbil (zero Rust/Tokio sidecar per ADR-0002). */

    part def 'ArchitecturalPlane';
    part def 'YuanxuModule';
    part def 'FormalArtifact';
    part def 'SubstrateAbi';

    requirement def 'KontinuumInvariant';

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
            part 'graphIr' : 'YuanxuModule' {
                part residentPooGraph;
            }
            part 'extensionRegistry' : 'YuanxuModule';
            part 'contractDecoder' : 'YuanxuModule';
            part 'ascentScheduler' : 'YuanxuModule';
        }

        part 'kernelPlane' : 'ArchitecturalPlane' {
            doc /* Layer 4 Decoupled Compilation & Native Extensions (ADR-0002 & ADR-0003 sealed: zero Rust sidecar, zero TileLang/Python/TVM core dependency): Unified Scheme Tile Pipeline (POO open targets), audited C11 + Apple Accelerate AMX / Metal / CUDA VMM + lock-free ring buffers. */
            part 'tileSchedule' : 'YuanxuModule';
            part 'tilePipeline' : 'YuanxuModule';
            part 'ringBuffer' : 'YuanxuModule';
            part 'substrate' : 'YuanxuModule';
            part 'c11AccelerateAbi' : 'SubstrateAbi';
            part 'cudaVmmAbi' : 'SubstrateAbi';
        }

        part 'verificationPlane' : 'ArchitecturalPlane' {
            doc /* Layer 6 Formal & Empirical Evidence Plane: executable RFC scenarios plus Quint/Lean protocol proofs (KV COW lifecycle + Tile Task effect linearity) and C_token evidence receipts. */
            part 'mvpPhase0' : 'YuanxuModule';
            part 'quintKvLifecycle' : 'FormalArtifact';
            part 'quintTileTaskEffectSafety' : 'FormalArtifact';
            part 'leanRefcountConservation' : 'FormalArtifact';
            part graphHandoffModel : 'FormalArtifact';
            part graphCancelCustodyProof : 'FormalArtifact';
        }
    }

    // Core architectural dependency edges
    dependency 'runtime-uses-profiles'
        from 'kontinuumEngine'::'runtimePlane'
        to 'kontinuumEngine'::'profilesPlane';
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
    dependency 'fiber-scheduler-drives-substrate'
        from 'kontinuumEngine'::'runtimePlane'::'fiberScheduler'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'batch-coalescer-drives-substrate'
        from 'kontinuumEngine'::'runtimePlane'::'batchCoalescer'
        to 'kontinuumEngine'::'kernelPlane'::'substrate';
    dependency 'kernel-uses-profiles'
        from 'kontinuumEngine'::'kernelPlane'::'tileSchedule'
        to 'kontinuumEngine'::'profilesPlane';
    dependency 'runtime-drives-cuda'
        from 'kontinuumEngine'::'runtimePlane'::'inferenceEngine'
        to 'kontinuumEngine'::'kernelPlane'::'cudaVmmAbi';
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

    part 'placements' {
        part 'rootSelection' { doc /* init.ss + config.ss + build.ss + gerbil.pkg */ }
        part 'profiles' { doc /* profiles/inference-profiles/ (Mount: Profiles) */ }
        part 'runtime' { doc /* runtime/{continuation,fiber-scheduler,batch-coalescer,recurrent-state,inference-engine}/ (Mount: Runtime) */ }
        part 'compiler' { doc /* compiler/{graph-ir,extension-registry,contract-decoder,ascent-scheduler}/ (Mount: Compiler) */ }
        part 'kernel' { doc /* kernel/{tile-schedule,tile-pipeline,ring-buffer,substrate}/ (Mount: Kernel) + csrc/ (modular C11/Metal/CUDA substrate & ffi.ss) + benchmarks/ */ }
        part 'scenarios' { doc /* scenarios/mvp-phase0/ (Mount: Scenarios) */ }
        part 'devArchitecture' { doc /* dev/architecture/ (designs and ADRs), dev/sysml/ (requirements, protocols and allocation to these modules), dev/evidence/ (measurements) */ }
        part 'devProofs' { doc /* dev/proofs/{quint,lean}/ (Mount: Proofs.Quint) */ }
        part 'tests' { doc /* t/yanxu/<Mount>/<owner>/*-test.ss + t/integration/module-publication/loader-ownership-test.ss (admit-module-test-layout!) */ }
    }
}
