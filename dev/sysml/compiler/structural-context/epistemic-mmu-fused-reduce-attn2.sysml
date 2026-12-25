/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural & Parametric Contract for Zero-Barrier Fused Reduce+Next-RMSNorm,
 * Half-Core M64 FP16-Input Router, ATTN-2 Intensional Zero-Mask Predicate & OS Live VM
 * Pressure Oracle (`REQ-EMMU-56..57`, `ADR-0097`).
 */

package KontinuumEmmuFusedReduceAttn2 {
    private import ScalarValues::*;

    requirement <'REQ-EMMU-56'> FusedReduceNextRmsNormAndM64RouterReq {
        doc /* Stage-5 residual+shared+sparse reduction MUST fuse with Layer-(l+1)
               Stage-1 RMSNorm + FP16 projection + ShGate in 256-thread register space
               (<= 4 float4/thr, 160 B SRAM, 0 DRAM re-reads) strictly iff cur_B == next_B
               and Layer-(l+1) does not mutate the residual buffer in place; and M64 x N32 x K64
               FP16-input / FP32-acc router MUST stay within half-core SRAM (13,824 B <= 16,384 B)
               with in-place FP32 output staging (8,192 B <= 9,216 B). */
    }

    requirement <'REQ-EMMU-57'> Attn2IntensionalPredicateAndOsPressureOracleReq {
        doc /* ATTN-2 intensional zero-mask predicate MUST replace O(N^2) mask storage
               with exact O(1) DFS-interval ancestry and 2-bit Dusa mutual-exclusion
               disjointness (fail-closed on malformed intervals or conflicting branches),
               and live OS VM pressure classification MUST reserve >= 25% nominal headroom
               and open the admission circuit-breaker at < 15% available RAM. */
    }

    part def FusedReduceRmsNormProfile {
        attribute tgThreads : Integer = 256;
        attribute maxHiddenDim : Integer = 4096;
        attribute maxFloat4PerThread : Integer = 4;
        attribute sramBytes : Integer = 160;
        attribute halfCoreCapBytes : Integer = 16384;
        attribute barriersSaved40L : Integer = 39;
        attribute barriersSaved30L : Integer = 29;
    }

    part def RouterM64Fp16Profile {
        attribute tileM : Integer = 64;
        attribute tileN : Integer = 32;
        attribute tileK : Integer = 64;
        attribute sramStride : Integer = 72;
        attribute sramBytes : Integer = 13824;
        attribute xTileBytes : Integer = 9216;
        attribute outStageBytes : Integer = 8192;
        attribute halfCoreCapBytes : Integer = 16384;
        attribute weightReuseFactor : Integer = 4;
    }

    part def Attn2AndOsPressureProfile {
        attribute maskMatrixBytes : Integer = 0;
        attribute predicateOps : Integer = 3;
        attribute dusaMaskBits : Integer = 2;
        attribute nominalMinAvailPct : Integer = 25;
        attribute warnMinAvailPct : Integer = 15;
    }

    part fusedReduceProfile : FusedReduceRmsNormProfile;
    part routerM64Profile   : RouterM64Fp16Profile;
    part attn2PressureProf  : Attn2AndOsPressureProfile;

    calc def Audit {
        return ok : Boolean =
            (fusedReduceProfile.tgThreads == 256) and
            (fusedReduceProfile.tgThreads * fusedReduceProfile.maxFloat4PerThread * 4 == fusedReduceProfile.maxHiddenDim) and
            (fusedReduceProfile.sramBytes == 160) and
            (fusedReduceProfile.sramBytes <= fusedReduceProfile.halfCoreCapBytes) and
            (fusedReduceProfile.barriersSaved40L == 39) and
            (fusedReduceProfile.barriersSaved30L == 29) and
            (routerM64Profile.sramBytes == (routerM64Profile.tileM + routerM64Profile.tileN) * routerM64Profile.sramStride * 2) and
            (routerM64Profile.sramBytes <= routerM64Profile.halfCoreCapBytes) and
            (routerM64Profile.xTileBytes == routerM64Profile.tileM * routerM64Profile.sramStride * 2) and
            (routerM64Profile.outStageBytes == routerM64Profile.tileM * routerM64Profile.tileN * 4) and
            (routerM64Profile.outStageBytes <= routerM64Profile.xTileBytes) and
            (routerM64Profile.weightReuseFactor == 4) and
            (attn2PressureProf.maskMatrixBytes == 0) and
            (attn2PressureProf.predicateOps == 3) and
            (attn2PressureProf.dusaMaskBits == 2) and
            (attn2PressureProf.nominalMinAvailPct >= 25) and
            (attn2PressureProf.warnMinAvailPct > 0) and
            (attn2PressureProf.warnMinAvailPct < attn2PressureProf.nominalMinAvailPct);
    }
}
