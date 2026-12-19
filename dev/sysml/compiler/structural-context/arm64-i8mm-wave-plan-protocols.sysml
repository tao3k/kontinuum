/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Specification for ADR-0090:
 *   Gerbil-Scheme Dynamic Quantized Wave-Plan & MoE Expert-Coalescing Compiler
 *   over Stateless ARM64 I8MM (`SMMLA`) / `SDOT` C Mechanism Microkernels.
 */

package KontinuumArm64I8mmWavePlanProtocols {
    private import ScalarValues::*;

    requirement def ReqI8mmStatelessMicrokernelParity {
        doc /* C Mechanism Framework exposes stateless ARM64 SMMLA (I8MM), SDOT, and
             * scalar Q4_0/Q8_0 x Q8_0 microkernels with strict policy_bits == 0 and
             * 0-ULP bit-exact 32-element int32 dot parity (|dot| <= 520,192 < 2^24). */
    }

    requirement def ReqSchemeDynamicPrecisionAndCapGate {
        doc /* Gerbil-Scheme Dynamic Concurrency Framework owns 100% of kernel dispatch
             * policy: enforces F32 K-tiled path under require_f32_0ulp and gates SMMLA
             * and SDOT strictly on FNV-64-verified substrate capability bits. */
    }

    requirement def ReqMoeCsrCoalescingAndLptWaveOrder {
        doc /* Gerbil-Scheme compiles canonical CSR MoE expert buckets in deterministic
             * LPT order (count desc, expert_id asc) for Qwen4-35B-A3B (E=256, K=8) and
             * Gemma-4-26B-A4B (E=128, K=8), strictly bounding DRAM weight reads to
             * active_experts <= min(E, B * topK). */
    }

    requirement <'REQ-I8MM-1'> reqI8mmParity     : ReqI8mmStatelessMicrokernelParity;
    requirement <'REQ-I8MM-2'> reqSchemeCapGate  : ReqSchemeDynamicPrecisionAndCapGate;
    requirement <'REQ-I8MM-3'> reqMoeCsrCoalesce : ReqMoeCsrCoalescingAndLptWaveOrder;

    calc def ModeAdmissible {
        in mode : Integer;
        in hasSdot : Boolean;
        in hasI8mm : Boolean;
        in policyBits : Integer;
        return ok : Boolean =
            policyBits == 0 and (
                mode == 1 or
                (mode == 2 and hasSdot) or
                (mode == 3 and hasI8mm)
            );
    }

    calc def SelectDispatchMode {
        in requireF32Exact : Boolean;
        in batchSize : Integer;
        in hasI8mm : Boolean;
        in hasSdot : Boolean;
        return mode : Integer =
            if (requireF32Exact or batchSize < 4) ? 0
            else if hasI8mm ? 3
            else if hasSdot ? 2
            else 1;
    }

    calc def Q4EvenOddSlot {
        in half : Integer;
        in isOdd : Boolean;
        return slot : Integer =
            if isOdd ? (16 + half) else half;
    }

    calc def SmmlaPairOffset {
        in chunk : Integer;
        in batchLane : Integer;
        in lane8 : Integer;
        return off : Integer = chunk * 16 + batchLane * 8 + lane8;
    }

    calc def MoeCoalescingValid {
        in activeExperts : Integer;
        in totalExperts : Integer;
        in batchSize : Integer;
        in topK : Integer;
        return ok : Boolean =
            activeExperts >= 0 and
            activeExperts <= totalExperts and
            activeExperts <= batchSize * topK;
    }

    calc def Audit {
        return passed : Boolean =
            // 1-3: C mechanism zero-policy & ISA capability gate
            ModeAdmissible(3, true, true, 0) and
            not ModeAdmissible(3, true, false, 0) and
            not ModeAdmissible(3, true, true, 1) and
            // 4-6: Gerbil-Scheme dynamic dispatch (F32 0-ULP preserved, B>=4 selects I8MM/SDOT)
            SelectDispatchMode(true, 32, true, true) == 0 and
            SelectDispatchMode(false, 2, true, true) == 0 and
            SelectDispatchMode(false, 16, true, true) == 3 and
            SelectDispatchMode(false, 16, false, true) == 2 and
            // 7-9: Q4 even/odd bijection & SMMLA 2-batch pair offset bounds
            Q4EvenOddSlot(0, false) == 0 and
            Q4EvenOddSlot(0, true) == 16 and
            Q4EvenOddSlot(15, true) == 31 and
            SmmlaPairOffset(0, 0, 0) == 0 and
            SmmlaPairOffset(3, 1, 7) == 63 and
            // 10-12: Qwen4-35B-A3B (E=256, topK=8) & Gemma-4-26B-A4B (E=128, topK=8) CSR coalescing
            MoeCoalescingValid(48, 256, 32, 8) and
            MoeCoalescingValid(40, 128, 32, 8) and
            not MoeCoalescingValid(257, 256, 64, 8);
    }
}
