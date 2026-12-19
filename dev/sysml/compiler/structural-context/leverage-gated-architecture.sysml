// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumLeverageGatedArchitecture {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-LEVERAGE-GATED-ARCHITECTURE'> leverageGatedArchitectureContract : 'KontinuumInvariant' {
        doc /* Leverage-Gated Inference Engine Architecture:
           (1) Kontinuum replaces vLLM/SGLang directly — NEVER wrapping vLLM/SGLang or introducing Python / heavy libtorch glue on the inference hot path;
           (2) Core architectural moat (100% owned): Gerbil Actor distributed & concurrent protocol (`:std/actor`, `:std/ensemble`, typed proto, supervision, nursery) over Gambit multicore performance foundation (SRFI-226 delimited continuations/marks, SRFI-230 lock-free atomics, full Fiber protocol, multi-core fan-out saturation);
           (3) Owned GPU/memory semantic levers: single-writer C11 COW KV slab arena, GPU-fenced proactive zombie-KV reclamation (Lever B), Byte-DFA / sparse LM-head, model-conditional DAG-Attention (Lever A), and non-blocking hardware completion fences;
           (4) Commodity dense/quantized linear ops (`κ -> 1.0`) MUST be decoupled behind a thin zero-Python bare-device-pointer C ABI (`csrc/backends/linear/`) supporting `FastCommodity` (mode 0, default: vendor/open C/C++ primitives such as cuBLASLt/CUTLASS/FlashInfer, Apple MPS/Accelerate, or pluggable ggml/mlx-c) and explicit `Audit0ULP` (mode 1, fail-closed cross-batch bit-exact audit kernels). Hand-writing commodity GEMMs outside explicit verified `Audit0ULP` mode is formally forbidden.
           NOTE (ADR-0071): Non-commodity raw `1.75 bpw PTQ1_0` ternary blocks are NOT commodity FP16 GEMMs (standalone M2 Pro benchmark: Apple MPS FP16 = 4.362 ms vs raw PTQ1_0 `16x32_clut` = 1.570 ms, 2.78x faster at 1/9 weight footprint). Custom `PTQ1_0` kernels MUST still obey single-source build-time codegen (`REQ-SINGLE-SOURCE-KERNEL-CODEGEN`) with zero hand-written shadow shaders. */
    }

    part def LeverageGatedEngineContract {
        attribute replacesVllmZeroPython : Boolean;
        attribute zeroHeavyLibtorchGlue : Boolean;
        attribute ownsGerbilActorProtocol : Boolean;
        attribute ownsGambitFanoutRuntime : Boolean;
        attribute ownsKvArenaAndAttentionLevers : Boolean;
        attribute bareDevicePointerLinearAbi : Boolean;
        // linearExecMode: 0 = FastCommodity (default kappa -> 1.0), 1 = Audit0ULP (explicit bit-exact audit)
        attribute linearExecMode : Integer;
        attribute handWrittenCommodityGemm : Boolean;
        attribute auditMode0UlpVerified : Boolean;
        attribute failClosedUnknownLinearMode : Boolean;
        attribute noSilentAuditDowngrade : Boolean;
    }

    calc def LinearPolicyAdmitted {
        in c : LeverageGatedEngineContract;
        return : Boolean =
            // Mode 0 (FastCommodity): forbids hand-written commodity GEMMs; requires bare-pointer C/C++ reuse
            (c.linearExecMode == 0 and not c.handWrittenCommodityGemm) or
            // Mode 1 (Audit0ULP): admits verified 0-ULP kernels ONLY with fail-closed non-downgrade
            (c.linearExecMode == 1 and c.auditMode0UlpVerified and c.noSilentAuditDowngrade);
    }

    calc def LeverageArchitectureAdmitted {
        in c : LeverageGatedEngineContract;
        return : Boolean =
            c.replacesVllmZeroPython and
            c.zeroHeavyLibtorchGlue and
            c.ownsGerbilActorProtocol and
            c.ownsGambitFanoutRuntime and
            c.ownsKvArenaAndAttentionLevers and
            c.bareDevicePointerLinearAbi and
            c.failClosedUnknownLinearMode and
            c.noSilentAuditDowngrade and
            LinearPolicyAdmitted(c);
    }

    part admittedFastCommodityEngine : LeverageGatedEngineContract {
        attribute :>> replacesVllmZeroPython = true;
        attribute :>> zeroHeavyLibtorchGlue = true;
        attribute :>> ownsGerbilActorProtocol = true;
        attribute :>> ownsGambitFanoutRuntime = true;
        attribute :>> ownsKvArenaAndAttentionLevers = true;
        attribute :>> bareDevicePointerLinearAbi = true;
        attribute :>> linearExecMode = 0;
        attribute :>> handWrittenCommodityGemm = false;
        attribute :>> auditMode0UlpVerified = true;
        attribute :>> failClosedUnknownLinearMode = true;
        attribute :>> noSilentAuditDowngrade = true;
    }

    part admittedAudit0UlpEngine : LeverageGatedEngineContract {
        attribute :>> replacesVllmZeroPython = true;
        attribute :>> zeroHeavyLibtorchGlue = true;
        attribute :>> ownsGerbilActorProtocol = true;
        attribute :>> ownsGambitFanoutRuntime = true;
        attribute :>> ownsKvArenaAndAttentionLevers = true;
        attribute :>> bareDevicePointerLinearAbi = true;
        attribute :>> linearExecMode = 1;
        attribute :>> handWrittenCommodityGemm = true;
        attribute :>> auditMode0UlpVerified = true;
        attribute :>> failClosedUnknownLinearMode = true;
        attribute :>> noSilentAuditDowngrade = true;
    }

    part rejectedHandWrittenCommodityGemm : LeverageGatedEngineContract {
        attribute :>> replacesVllmZeroPython = true;
        attribute :>> zeroHeavyLibtorchGlue = true;
        attribute :>> ownsGerbilActorProtocol = true;
        attribute :>> ownsGambitFanoutRuntime = true;
        attribute :>> ownsKvArenaAndAttentionLevers = true;
        attribute :>> bareDevicePointerLinearAbi = true;
        attribute :>> linearExecMode = 0;
        attribute :>> handWrittenCommodityGemm = true;
        attribute :>> auditMode0UlpVerified = true;
        attribute :>> failClosedUnknownLinearMode = true;
        attribute :>> noSilentAuditDowngrade = true;
    }

    part rejectedVllmOrPythonWrapper : LeverageGatedEngineContract {
        attribute :>> replacesVllmZeroPython = false;
        attribute :>> zeroHeavyLibtorchGlue = true;
        attribute :>> ownsGerbilActorProtocol = true;
        attribute :>> ownsGambitFanoutRuntime = true;
        attribute :>> ownsKvArenaAndAttentionLevers = true;
        attribute :>> bareDevicePointerLinearAbi = true;
        attribute :>> linearExecMode = 0;
        attribute :>> handWrittenCommodityGemm = false;
        attribute :>> auditMode0UlpVerified = true;
        attribute :>> failClosedUnknownLinearMode = true;
        attribute :>> noSilentAuditDowngrade = true;
    }

    part rejectedHeavyLibtorchGlue : LeverageGatedEngineContract {
        attribute :>> replacesVllmZeroPython = true;
        attribute :>> zeroHeavyLibtorchGlue = false;
        attribute :>> ownsGerbilActorProtocol = true;
        attribute :>> ownsGambitFanoutRuntime = true;
        attribute :>> ownsKvArenaAndAttentionLevers = true;
        attribute :>> bareDevicePointerLinearAbi = true;
        attribute :>> linearExecMode = 0;
        attribute :>> handWrittenCommodityGemm = false;
        attribute :>> auditMode0UlpVerified = true;
        attribute :>> failClosedUnknownLinearMode = true;
        attribute :>> noSilentAuditDowngrade = true;
    }

    part rejectedUnverifiedAuditDowngrade : LeverageGatedEngineContract {
        attribute :>> replacesVllmZeroPython = true;
        attribute :>> zeroHeavyLibtorchGlue = true;
        attribute :>> ownsGerbilActorProtocol = true;
        attribute :>> ownsGambitFanoutRuntime = true;
        attribute :>> ownsKvArenaAndAttentionLevers = true;
        attribute :>> bareDevicePointerLinearAbi = true;
        attribute :>> linearExecMode = 1;
        attribute :>> handWrittenCommodityGemm = true;
        attribute :>> auditMode0UlpVerified = false;
        attribute :>> failClosedUnknownLinearMode = true;
        attribute :>> noSilentAuditDowngrade = false;
    }

    calc def LeverageGatedArchitectureBoundary {
        return : Boolean =
            LeverageArchitectureAdmitted(admittedFastCommodityEngine) and
            LeverageArchitectureAdmitted(admittedAudit0UlpEngine) and
            not LeverageArchitectureAdmitted(rejectedHandWrittenCommodityGemm) and
            not LeverageArchitectureAdmitted(rejectedVllmOrPythonWrapper) and
            not LeverageArchitectureAdmitted(rejectedHeavyLibtorchGlue) and
            not LeverageArchitectureAdmitted(rejectedUnverifiedAuditDowngrade);
    }
}
