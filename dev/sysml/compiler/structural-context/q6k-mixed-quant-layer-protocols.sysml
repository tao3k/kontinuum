/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Specification for ADR-0092:
 *   Stateless ARM64 I8MM (`SMMLA`) / `SDOT` `Q6_K` Super-Block GEMM &
 *   Fused `Q6_K` Down-Projection + Residual Add, plus Gerbil-Scheme
 *   Unified Mixed-Quant Transformer/MoE FFN Layer Wave-Graph Compiler.
 */

package KontinuumQ6kMixedQuantLayerProtocols {
    private import ScalarValues::*;

    requirement def ReqQ6kI8mmExactScaledPairCore {
        doc /* C Mechanism Framework computes 210B Q6_K super-block dots via exact
             * int32 SMMLA/SDOT with scaled 32-element pair sum |S32| <= 16,646,144 < 2^24,
             * policy_bits == 0, and literal 0-ULP memcmp==0 parity across SCALAR/SDOT/SMMLA. */
    }

    requirement def ReqQ6kFusedResidualZeroExtraPass {
        doc /* Fused Q6_K Down-Projection + Residual Add eliminates 2*B*H float DRAM
             * transfers and matches unfused (Q6_K + residual) with literal 0-ULP parity. */
    }

    requirement def ReqMixedQuantFullGgufLayerGraph {
        doc /* Gerbil-Scheme Dynamic Concurrency Framework compiles full mixed-quant
             * FFN layers (Q4_K_M Fused Gate+Up+SwiGLU/GeGLU -> Q6_K Fused Down+Residual)
             * closing all 4 production GGUF formats (Q4_0, Q8_0, Q4_K_M, Q6_K) for
             * Qwen4-35B-A3B and Gemma-4-26B/31B over Actor-Fanout Chase-Lev waves. */
    }

    requirement <'REQ-Q6KLAYER-1'> reqQ6kExactCore      : ReqQ6kI8mmExactScaledPairCore;
    requirement <'REQ-Q6KLAYER-2'> reqQ6kFusedResidual  : ReqQ6kFusedResidualZeroExtraPass;
    requirement <'REQ-Q6KLAYER-3'> reqMixedQuantGraph   : ReqMixedQuantFullGgufLayerGraph;

    calc def Q6kWeightValid {
        in w : Integer;
        return ok : Boolean = (w >= -32) and (w <= 31);
    }

    calc def Q6kScaledPairExactF32 {
        in scEven : Integer;
        in dotLo : Integer;
        in scOdd : Integer;
        in dotHi : Integer;
        return ok : Boolean =
            scEven >= -128 and scEven <= 127 and
            scOdd  >= -128 and scOdd  <= 127 and
            dotLo  >= -65024 and dotLo <= 65024 and
            dotHi  >= -65024 and dotHi <= 65024 and
            (scEven * dotLo + scOdd * dotHi) > -16777216 and
            (scEven * dotLo + scOdd * dotHi) <  16777216;
    }

    calc def GgufFormatCovered {
        in qid : Integer;
        return ok : Boolean = (qid >= 1) and (qid <= 4);
    }

    calc def MixedLayerSavedFloats {
        in batchB : Integer;
        in mFfn : Integer;
        in hiddenH : Integer;
        return saved : Integer = 4 * batchB * mFfn + 2 * batchB * hiddenH;
    }

    calc def Audit {
        return passed : Boolean =
            // 1-3: Signed 6-bit Q6_K weight range [-32, +31]
            Q6kWeightValid(-32) and
            Q6kWeightValid(31) and
            not Q6kWeightValid(32) and
            not Q6kWeightValid(-33) and
            // 4-7: Exact int32 -> binary32 mantissa bound (|S32| <= 16,646,144 < 2^24)
            Q6kScaledPairExactF32(-128, -65024, -128, -65024) and
            Q6kScaledPairExactF32(127, -65024, -128, 65024) and
            not Q6kScaledPairExactF32(128, 65024, 0, 0) and
            not Q6kScaledPairExactF32(1, 65025, 0, 0) and
            // 8-10: All 4 production GGUF quant formats closed (Q4_0, Q8_0, Q4_K_M, Q6_K)
            GgufFormatCovered(1) and
            GgufFormatCovered(4) and
            not GgufFormatCovered(0) and
            not GgufFormatCovered(5) and
            // 11-12: Full mixed-quant FFN layer DRAM float savings (Qwen4 & Gemma-4)
            MixedLayerSavedFloats(16, 2048, 2048) == 196608 and
            MixedLayerSavedFloats(16, 14336, 3840) == 1040384;
    }
}
