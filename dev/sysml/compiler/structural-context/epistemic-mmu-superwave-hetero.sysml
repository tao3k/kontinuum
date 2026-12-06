/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural & Parametric Contract for B<=1024 Super-Wave OOPP,
 * IQ4_XS 1-Cycle Register-Shuffle LUT, WS128 Weight-Stationary Router &
 * Heterogeneous CPU-P-Core + GPU-MoE Ping-Pong Engine (`REQ-EMMU-58..59`,
 * `ADR-0097`, `ADR-0104`, `ADR-0106`).
 */

package KontinuumEmmuSuperwaveHetero {
    private import ScalarValues::*;

    requirement <'REQ-EMMU-58'> SuperwaveB1024Ws128RouterAndSimdShuffleIq4Req {
        doc /* B <= 1024 Super-Wave OOPP MUST bound pairs <= 8,192 and groups <= 640
               with half-core OOPP-1 SRAM (12,288 B <= 16,384 B), half-core WS128-Router
               SRAM (12,800 B <= 16,384 B) with 2-pass FP32 in-place staging (8,192 B <= 10,240 B),
               and 0-B-SRAM 1-cycle register-shuffle IQ4_XS codebook decoding. */
    }

    requirement <'REQ-EMMU-59'> HeterogeneousCpuPcoreGpuMoePingPongReq {
        doc /* Heterogeneous CPU-P-Core (Q8_0 I8MM GDN + Super32 + Spec-Tree) and GPU-MoE
               FFN ping-pong execution MUST enforce open N-slot (N >= 2) disjoint active
               slots (cpu_slot != gpu_slot), bounded in-flight wave epochs, single-primary
               non-critical OS headroom gating, and max(T_cpu, T_gpu) wall-clock overlap. */
    }

    part def SuperwaveB1024Profile {
        attribute maxBatch : Integer = 1024;
        attribute maxPairs : Integer = 8192;
        attribute maxGroups : Integer = 640;
        attribute ooppB1024SramBytes : Integer = 12288;
        attribute routerWs128M : Integer = 128;
        attribute routerWs128N : Integer = 32;
        attribute routerWs128Stride : Integer = 40;
        attribute routerWs128SramBytes : Integer = 12800;
        attribute routerXBytes : Integer = 10240;
        attribute routerHalfOutBytes : Integer = 8192;
        attribute halfCoreCapBytes : Integer = 16384;
    }

    part def HeteroPingPongProfile {
        attribute minSlots : Integer = 2;
        attribute maxSlots : Integer = 8;
        attribute q8GdnCompressionRatio : Integer = 4;
        attribute gdnStateMib30L : Integer = 15;
        attribute maxActivePrimaries : Integer = 1;
        attribute desktopOsReservePct : Integer = 31;
    }

    part superwaveProf : SuperwaveB1024Profile;
    part heteroProf    : HeteroPingPongProfile;

    calc def Audit {
        return ok : Boolean =
            (superwaveProf.maxBatch == 1024) and
            (superwaveProf.maxPairs == 8192) and
            (superwaveProf.maxGroups == 640) and
            (superwaveProf.ooppB1024SramBytes == superwaveProf.maxBatch * 12) and
            (superwaveProf.ooppB1024SramBytes <= superwaveProf.halfCoreCapBytes) and
            (superwaveProf.routerWs128SramBytes == (superwaveProf.routerWs128M + superwaveProf.routerWs128N) * superwaveProf.routerWs128Stride * 2) and
            (superwaveProf.routerWs128SramBytes <= superwaveProf.halfCoreCapBytes) and
            (superwaveProf.routerXBytes == superwaveProf.routerWs128M * superwaveProf.routerWs128Stride * 2) and
            (superwaveProf.routerHalfOutBytes == (superwaveProf.routerWs128M / 2) * superwaveProf.routerWs128N * 4) and
            (superwaveProf.routerHalfOutBytes <= superwaveProf.routerXBytes) and
            (heteroProf.minSlots == 2) and
            (heteroProf.maxSlots >= heteroProf.minSlots) and
            (heteroProf.q8GdnCompressionRatio == 4) and
            (heteroProf.gdnStateMib30L == 15) and
            (heteroProf.maxActivePrimaries == 1) and
            (heteroProf.desktopOsReservePct >= 25);
    }
}
