/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Specification for ADR-0091:
 *   Stateless ARM64 I8MM (`SMMLA`) / `SDOT` `Q4_K_M` Super-Block GEMM,
 *   Zero-Intermediate Fused `Gate + Up + SwiGLU / GeGLU`, and Gerbil-Scheme
 *   Heterogeneous CPU-GPU Wave-Graph Compiler.
 */

package KontinuumQ4kFusedGluHeterogeneousProtocols {
    private import ScalarValues::*;

    requirement def ReqQ4kI8mmSuperblockExactCore {
        doc /* C Mechanism Framework computes 144B Q4_K_M super-block dots via
             * exact int32 SMMLA/SDOT (|dot| <= 60,960 < 2^24, |mn*sum_q| <= 256,032 < 2^24)
             * with policy_bits == 0 and 0-ULP memcmp==0 parity across SCALAR/SDOT/SMMLA. */
    }

    requirement def ReqFusedGluZeroIntermediateParity {
        doc /* Single-pass fused Gate+Up+SwiGLU (Qwen4-35B-A3B) and Gate+Up+GeGLU
             * (Gemma-4-26B/31B) eliminates 4*B*M intermediate DRAM floats and preserves
             * literal 0-ULP parity against unfused Q4_K_M + NEON Estrin activations. */
    }

    requirement def ReqSchemeHeterogeneousWaveSplit {
        doc /* Gerbil-Scheme Dynamic Concurrency Framework owns 100% of CPU-GPU row
             * splitting over wide LM-Head/FFN layers (Qwen4 V=151,665, Gemma-4 V=262,144),
             * enforcing 0 <= split <= M, 8-row SMMLA alignment, and cpu_rows + gpu_rows == M. */
    }

    requirement <'REQ-Q4KGLU-1'> reqQ4kExactCore   : ReqQ4kI8mmSuperblockExactCore;
    requirement <'REQ-Q4KGLU-2'> reqFusedGluParity : ReqFusedGluZeroIntermediateParity;
    requirement <'REQ-Q4KGLU-3'> reqHetWaveSplit   : ReqSchemeHeterogeneousWaveSplit;

    calc def GluActValid {
        in actKind : Integer;
        return ok : Boolean = (actKind == 1) or (actKind == 2);
    }

    calc def Q4kSubblockBoundsOk {
        in dotVal : Integer;
        in mnVal : Integer;
        in sumQ : Integer;
        return ok : Boolean =
            dotVal >= -60960 and dotVal <= 60960 and
            mnVal >= 0 and mnVal <= 63 and
            sumQ >= -4064 and sumQ <= 4064 and
            (mnVal * sumQ) >= -256032 and (mnVal * sumQ) <= 256032;
    }

    calc def HetSplitPartitionValid {
        in totalM : Integer;
        in gpuRows : Integer;
        in cpuRows : Integer;
        in align8Remainder : Integer;
        return ok : Boolean =
            gpuRows >= 0 and cpuRows >= 0 and
            (gpuRows + cpuRows == totalM) and
            (gpuRows == totalM or align8Remainder == 0);
    }

    calc def FusedGluTrafficReduction {
        in batchB : Integer;
        in rowsM : Integer;
        return savedFloats : Integer = 4 * batchB * rowsM;
    }

    calc def Audit {
        return passed : Boolean =
            // 1-3: Closed GLU activation kinds (Qwen4 SwiGLU=1, Gemma-4 GeGLU=2)
            GluActValid(1) and
            GluActValid(2) and
            not GluActValid(0) and
            not GluActValid(3) and
            // 4-6: Q4_K_M exact int32/f32 sub-block & min-offset bounds
            Q4kSubblockBoundsOk(60960, 63, 4064) and
            Q4kSubblockBoundsOk(-60960, 63, -4064) and
            not Q4kSubblockBoundsOk(60961, 0, 0) and
            not Q4kSubblockBoundsOk(0, 64, 1) and
            // 7-10: Heterogeneous CPU-GPU aligned partitions (Qwen4 V=151,665, Gemma-4 V=262,144)
            HetSplitPartitionValid(151665, 106160, 45505, 0) and
            HetSplitPartitionValid(262144, 183496, 78648, 0) and
            HetSplitPartitionValid(2048, 0, 2048, 0) and
            not HetSplitPartitionValid(2048, 1025, 1023, 1) and
            // 11-12: Fused Gate+Up+GLU intermediate DRAM float elimination
            FusedGluTrafficReduction(16, 4096) == 262144 and
            FusedGluTrafficReduction(32, 14336) == 1835008;
    }
}
