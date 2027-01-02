/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Structural Contract (`ADR-0086`):
 *   - REQ-SHLP-1: Lock-free atomic generation dispatch & Dekker spin-then-park
 *                 wakeup safety for the shared CPU thread pool
 *   - REQ-SHLP-2: 4-accumulator saturated NEON GQA attention dot & 32-wide
 *                 symmetric Q8_0 KV quantizer (0-ULP NEON == Scalar parity)
 *   - REQ-SHLP-3: 4-wide NEON NeoX RoPE disjoint-half rotation safety
 */
package KontinuumSingleHostLockFreePoolGqaKvRopeProtocols {
    private import ScalarValues::*;

    requirement def ReqLockFreePoolSpinPark {
        doc /* Shared CPU thread pool (`cpu_simd_q4.h`) MUST use seq-cst Dekker
             * visibility between generation store and sleeping_workers count,
             * bounded spin budget transitioning to park, and exact
             * `pending == numThreads - 1`. */
    }

    requirement def ReqFourAccGqaAndQ8KvQuant {
        doc /* GQA KV dot (`cpu_gqa_simd.h`) MUST never overread `headDim` with
             * 16-wide 4-accumulator loops, and 32-wide NEON Q8_0 KV quantizer
             * (`cpu_kernels.c`) MUST clamp strictly inside symmetric `[-127, 127]`. */
    }

    requirement def ReqNeonRopeNeoxDisjoint {
        doc /* NEON NeoX RoPE rotation (`cpu_kernels.c`) MUST maintain disjoint
             * pair indices `i < i + half < headDim` and exact 4-wide + tail cover. */
    }

    requirement <'REQ-SHLP-1'> reqLockFreePool : ReqLockFreePoolSpinPark;
    requirement <'REQ-SHLP-2'> reqGqaAndQ8Kv   : ReqFourAccGqaAndQ8KvQuant;
    requirement <'REQ-SHLP-3'> reqNeonRope     : ReqNeonRopeNeoxDisjoint;

    calc def PoolWakeupSafe {
        in sleepingWorkers : Integer;
        in didBroadcast    : Boolean;
        in spinIter        : Integer;
        in maxSpin         : Integer;
        in didPark         : Boolean;
        in numThreads      : Integer;
        in pendingInit     : Integer;
        return ok : Boolean =
            (numThreads >= 2) and
            (pendingInit == numThreads - 1) and
            ((sleepingWorkers == 0) or didBroadcast) and
            (maxSpin >= 1) and
            ((spinIter < maxSpin) or didPark);
    }

    calc def Gqa4AccAndQ8KvSafe {
        in headDim    : Integer;
        in body16End  : Integer;
        in qMinClamped : Integer;
        in qMaxClamped : Integer;
        in amaxZero   : Boolean;
        in invScaleZero : Boolean;
        return ok : Boolean =
            (headDim >= 1) and
            (body16End <= headDim) and
            (body16End >= 0) and
            ((headDim - body16End) < 16) and
            (qMinClamped >= -127) and
            (qMaxClamped <= 127) and
            ((not amaxZero) or invScaleZero);
    }

    calc def RopeNeoxSafe {
        in pairIdx   : Integer;
        in halfDim   : Integer;
        in headDim   : Integer;
        in vecBody4  : Integer;
        in tailElems : Integer;
        return ok : Boolean =
            (halfDim >= 1) and
            (pairIdx >= 0) and
            (pairIdx < halfDim) and
            (pairIdx + halfDim < headDim) and
            (vecBody4 >= 0) and
            (tailElems >= 0) and
            (tailElems < 4) and
            (vecBody4 + tailElems == halfDim);
    }

    calc def Audit {
        /* 4 admitted witnesses */
        attribute w1_pool_warm_zero_syscall : Boolean =
            PoolWakeupSafe(0, false, 128, 2048, false, 6, 5);
        attribute w2_pool_cold_broadcast_and_park : Boolean =
            PoolWakeupSafe(5, true, 2048, 2048, true, 6, 5);
        attribute w3_gqa_q8kv_gemma4_hd256 : Boolean =
            Gqa4AccAndQ8KvSafe(256, 256, -127, 127, true, true);
        attribute w4_rope_neox_qwen4_hd128 : Boolean =
            RopeNeoxSafe(63, 64, 128, 64, 0);

        /* 8 rejected adversarial witnesses */
        attribute r1_pool_skip_wakeup_broadcast : Boolean =
            not PoolWakeupSafe(3, false, 2048, 2048, true, 6, 5);
        attribute r2_pool_infinite_spin_no_park : Boolean =
            not PoolWakeupSafe(0, false, 2048, 2048, false, 6, 5);
        attribute r3_pool_pending_off_by_one : Boolean =
            not PoolWakeupSafe(0, false, 64, 2048, false, 6, 6);
        attribute r4_gqa_4acc_body_overread : Boolean =
            not Gqa4AccAndQ8KvSafe(137, 144, -127, 127, false, false);
        attribute r5_q8kv_allow_neg128 : Boolean =
            not Gqa4AccAndQ8KvSafe(128, 128, -128, 127, false, false);
        attribute r6_q8kv_zero_amax_divzero : Boolean =
            not Gqa4AccAndQ8KvSafe(128, 128, -127, 127, true, false);
        attribute r7_rope_neox_half_overlap : Boolean =
            not RopeNeoxSafe(64, 64, 128, 64, 0);
        attribute r8_rope_neox_oob_hi : Boolean =
            not RopeNeoxSafe(63, 64, 127, 64, 0);

        return passed : Boolean =
            w1_pool_warm_zero_syscall and
            w2_pool_cold_broadcast_and_park and
            w3_gqa_q8kv_gemma4_hd256 and
            w4_rope_neox_qwen4_hd128 and
            r1_pool_skip_wakeup_broadcast and
            r2_pool_infinite_spin_no_park and
            r3_pool_pending_off_by_one and
            r4_gqa_4acc_body_overread and
            r5_q8kv_allow_neg128 and
            r6_q8kv_zero_amax_divzero and
            r7_rope_neox_half_overlap and
            r8_rope_neox_oob_hi;
    }
}
