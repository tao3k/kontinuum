// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-23: Windowed Zero-Copy Metal Prim Executor (`metal_prim_quant_moe.m`)
//   - REQ-EMMU-24: Native Multi-Shard GGUF Streaming Open-Strata `KEXB1` Compiler
//   - REQ-EMMU-25: Plane-2 (Scheme/POO Brain) <-> Plane-3 (C11/Metal Actuator)
//                  Boundary Contract & Open Composable Residency Mesh (`N >= 1` strata)

package KontinuumComposableResidencyMesh {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-23'> windowedZeroCopyMetalPrimExec : 'KontinuumInvariant' {
        doc /* `kont_metal_prim_exec_t` (`metal_prim_quant_moe.m`) MUST reuse
             * `kont_metal_mmap_window.h` to partition `mmap` checkpoints
             * exceeding `[dev maxBufferLength]` (such as 19.11 GiB Qwen4
             * Shard 1 on 18.72 GiB M2 Pro) into OS-page-aligned zero-copy
             * `MTLBuffer` windows, MUST resolve window-straddling and unaligned
             * tensors via downward OS-page rounding (`page_lo = ptr & ~(p-1)`),
             * and MUST support zero-copy `KEXB1` expert-bundle GPU binding with
             * `0` anonymous weight copies. */
    }

    requirement <'REQ-EMMU-24'> streamingMultiShardGgufKexbCompiler : 'KontinuumInvariant' {
        doc /* The Native Multi-Shard GGUF Streaming Open-Strata `KEXB1` Compiler
             * MUST parse multi-shard GGUF checkpoints across arbitrary `>= 1`
             * shards (supporting both split `gate/up/down` and fused
             * `gate_up/down+scale` MoE tensor topologies), MUST apply Plane-2
             * per-expert open strata assignments (`strata_id` in open codec
             * mesh, never fixed 2/3-tier enums), MUST evict finished source
             * pages via `MADV_DONTNEED` per layer to bound streaming compile
             * RSS, and MUST fail closed on malformed headers, OOB spans, or
             * CRC mismatch. */
    }

    requirement <'REQ-EMMU-25'> planeTwoThreeComposableBoundaryContract : 'KontinuumInvariant' {
        doc /* Expert residency orchestration MUST enforce a strict bidirectional
             * Plane-2 / Plane-3 Contract across Scheme (`runtime/residency/`)
             * and C11/Metal (`csrc/`):
             *   1. Plane-2 (`:clan/poo/object` `ComposedResidencyMesh.` &
             *      `CadenceOrchestratorProto.`) OWNS open `N >= 1` composable
             *      strata registration, C4 precedence plans, hot/cold
             *      classification policy, lookahead evolution, and never runs
             *      raw page-fault/SIMD/byte-copy loops or syscalls.
             *   2. Plane-3 (C11/NEON/Metal actuators) OWNS lock-free zero-copy
             *      execution (`mmap`, Metal windows, SPSC E-Core prefetch,
             *      NEON codecs, QSBR reclaim) and MUST contain zero Scheme
             *      callbacks, zero hardcoded model names, and zero closed
             *      2-tier/3-tier cardinality limits.
             *   3. Every Plane-2 -> Plane-3 actuation MUST pass fail-closed
             *      `kont_residency_cmd_admitted` contract validation. */
    }

    part def PrimWindowExecWitness {
        attribute shardBytes : Integer;
        attribute maxBufBytes : Integer;
        attribute windowCount : Integer;
        attribute ggufZeroCopyFlag : Boolean;
        attribute kexbBound : Boolean;
        attribute anonCopies : Integer;
    }

    part def OpenStrataCompilerWitness {
        attribute shardCount : Integer;
        attribute totalLayers : Integer;
        attribute expertsPerLayer : Integer;
        attribute registeredStrataCount : Integer;
        attribute compiledSlots : Integer;
        attribute perLayerEvictEnabled : Boolean;
        attribute peakBuildRssMiB : Integer;
        attribute maxAllowedBuildRssMiB : Integer;
        attribute failClosedOnCorrupt : Boolean;
    }

    part def PlaneBoundaryWitness {
        attribute planeOrigin : Integer;          // 2 = Plane-2 Scheme Policy
        attribute openStrataCount : Integer;      // arbitrary N >= 1
        attribute zeroHotpathSchemeCallback : Boolean;
        attribute zeroHardcodedModelInPlane3 : Boolean;
        attribute zeroClosedCardinalityLock : Boolean;
        attribute contractAdmitted : Boolean;
    }

    part qwen4PrimExecWitness : PrimWindowExecWitness {
        attribute :>> shardBytes = 20519583744;
        attribute :>> maxBufBytes = 20100448256;
        attribute :>> windowCount = 3;
        attribute :>> ggufZeroCopyFlag = true;
        attribute :>> kexbBound = true;
        attribute :>> anonCopies = 0;
    }

    part qwen4MultiShardCompiler : OpenStrataCompilerWitness {
        attribute :>> shardCount = 2;
        attribute :>> totalLayers = 40;
        attribute :>> expertsPerLayer = 256;
        attribute :>> registeredStrataCount = 4;
        attribute :>> compiledSlots = 10240;
        attribute :>> perLayerEvictEnabled = true;
        attribute :>> peakBuildRssMiB = 48;
        attribute :>> maxAllowedBuildRssMiB = 256;
        attribute :>> failClosedOnCorrupt = true;
    }

    part gemma4ComposedMeshCompiler : OpenStrataCompilerWitness {
        attribute :>> shardCount = 1;
        attribute :>> totalLayers = 30;
        attribute :>> expertsPerLayer = 128;
        attribute :>> registeredStrataCount = 4;
        attribute :>> compiledSlots = 3840;
        attribute :>> perLayerEvictEnabled = true;
        attribute :>> peakBuildRssMiB = 42;
        attribute :>> maxAllowedBuildRssMiB = 256;
        attribute :>> failClosedOnCorrupt = true;
    }

    part validPlaneBoundary : PlaneBoundaryWitness {
        attribute :>> planeOrigin = 2;
        attribute :>> openStrataCount = 4;
        attribute :>> zeroHotpathSchemeCallback = true;
        attribute :>> zeroHardcodedModelInPlane3 = true;
        attribute :>> zeroClosedCardinalityLock = true;
        attribute :>> contractAdmitted = true;
    }

    calc def IsPrimExecValid {
        in p : PrimWindowExecWitness;
        return ok : Boolean =
            p.shardBytes > p.maxBufBytes and
            p.windowCount >= 2 and
            p.ggufZeroCopyFlag and
            p.kexbBound and
            p.anonCopies == 0;
    }

    calc def IsCompilerValid {
        in c : OpenStrataCompilerWitness;
        return ok : Boolean =
            c.shardCount >= 1 and
            c.totalLayers > 0 and
            c.expertsPerLayer > 0 and
            c.registeredStrataCount >= 1 and
            c.compiledSlots == (c.totalLayers * c.expertsPerLayer) and
            c.perLayerEvictEnabled and
            c.peakBuildRssMiB <= c.maxAllowedBuildRssMiB and
            c.failClosedOnCorrupt;
    }

    calc def IsPlaneBoundaryValid {
        in b : PlaneBoundaryWitness;
        return ok : Boolean =
            b.planeOrigin == 2 and
            b.openStrataCount >= 1 and
            b.zeroHotpathSchemeCallback and
            b.zeroHardcodedModelInPlane3 and
            b.zeroClosedCardinalityLock and
            b.contractAdmitted;
    }

    calc def Audit {
        return ok : Boolean =
            IsPrimExecValid(qwen4PrimExecWitness) and
            IsCompilerValid(qwen4MultiShardCompiler) and
            IsCompilerValid(gemma4ComposedMeshCompiler) and
            IsPlaneBoundaryValid(validPlaneBoundary);
    }

    satisfy windowedZeroCopyMetalPrimExec by qwen4PrimExecWitness;
    satisfy streamingMultiShardGgufKexbCompiler by qwen4MultiShardCompiler;
    satisfy streamingMultiShardGgufKexbCompiler by gemma4ComposedMeshCompiler;
    satisfy planeTwoThreeComposableBoundaryContract by validPlaneBoundary;
}
