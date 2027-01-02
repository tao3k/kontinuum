// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Resumable Two-Phase Async Epistemic Microkernel
// Wave, 8D Endogenous Spectral-Paged Co-Governance & Live ADR-0113 I8MM Q6_K
// Sparse LM-Head Bridge (`ADR-0125`, `REQ-SUSP-1..5`).
// Pure-integer constraints only (zero floating-point division).

package KontinuumResumableAsyncMicrokernel {
    public import ScalarValues::*;

    requirement <'REQ-SUSP-1'> ResumableTwoPhaseWaveConservation {
        doc /* Phase A suspends mid-wave with WATCH-ONLY pin detach when expected wait
             * exceeds 10 ms; S_0 stays untouched while suspended. Linear one-shot FSM
             * enforces suspended + committed + aborted + expired == issued, leakedK == 0,
             * and replay/expired rejection with HTTP 409. */
        attribute pinDetachThresholdMs : Integer = 10;
        attribute replayRejectHttp     : Integer = 409;
        attribute issuedWaves          : Integer = 20;
        attribute suspendedWaves       : Integer = 3;
        attribute committedWaves       : Integer = 10;
        attribute abortedWaves         : Integer = 4;
        attribute expiredWaves         : Integer = 3;
        attribute s0MutatedSuspended   : Integer = 0;
        attribute leakedContinuations  : Integer = 0;
        attribute newCLines            : Integer = 0;

        require constraint {
            pinDetachThresholdMs == 10 and
            replayRejectHttp == 409 and
            suspendedWaves + committedWaves + abortedWaves + expiredWaves == issuedWaves and
            s0MutatedSuspended == 0 and
            leakedContinuations == 0 and
            newCLines == 0
        }
    }

    requirement <'REQ-SUSP-2'> AntiDosAndFull64Isolation {
        doc /* Cross-tenant / u32 collision (42 vs 2^32+42) probes fail closed with 403
             * and tampered KLTC capsules fail with 422 without killing the live
             * suspended wave (unless abort_on_error=true). */
        attribute tenantLow       : Integer = 42;
        attribute u32Modulus      : Integer = 4294967296;
        attribute tenantCollide   : Integer = 4294967338;
        attribute authRejectHttp  : Integer = 403;
        attribute tamperHttp      : Integer = 422;

        require constraint {
            tenantLow > 0 and
            tenantCollide == u32Modulus + tenantLow and
            tenantCollide != tenantLow and
            authRejectHttp == 403 and
            tamperHttp == 422
        }
    }

    requirement <'REQ-SUSP-3'> EightDEndogenousCoGovernance {
        doc /* Unifies ADR-0112 conv-skip (0 under audit_exact), REQ-EMMU-78..79
             * graded-K routing (k_min <= k_active <= k_max), REQ-IDWR-69 7D mincore
             * residency gate, and REQ-IDWR-70..71 8D spectral orthogonal escape
             * (escape >= 450 milli blocks early exit & restores k_max). */
        attribute gradedKMin         : Integer = 2;
        attribute gradedKActive      : Integer = 4;
        attribute gradedKMax         : Integer = 8;
        attribute convSkipAuditTau   : Integer = 0;
        attribute escapeThreshMilli  : Integer = 450;
        attribute exitConfThreshMilli: Integer = 600;
        attribute mincoreFloorBps    : Integer = 8500;
        attribute bpsScale           : Integer = 10000;
        attribute liveEngineCount    : Integer = 3;

        require constraint {
            gradedKMin >= 1 and
            gradedKMin <= gradedKActive and
            gradedKActive <= gradedKMax and
            convSkipAuditTau == 0 and
            escapeThreshMilli > 0 and
            escapeThreshMilli <= 1000 and
            exitConfThreshMilli > 0 and
            exitConfThreshMilli <= 1000 and
            mincoreFloorBps > 0 and
            mincoreFloorBps <= bpsScale and
            liveEngineCount == 3
        }
    }

    requirement <'REQ-SUSP-4'> CausalLeafTailAndCegarGate {
        doc /* Causal leaf-tail index tail(r) = (r + 1) * seqLen - 1 extracts exactly
             * 1 tail token per request (seqLen-x cut over flat batch B = nReqs * seqLen).
             * CEGAR freezes clean slots (0-ULP) and marks audit_exact 100% dirty. */
        attribute nReqs          : Integer = 16;
        attribute seqLen         : Integer = 64;
        attribute logicalTokens  : Integer = 1024;
        attribute reqZeroTail    : Integer = 63;
        attribute reqLastTail    : Integer = 1023;
        attribute marginTauMilli : Integer = 250;
        attribute hiddenDimMin   : Integer = 256;

        require constraint {
            nReqs * seqLen == logicalTokens and
            reqZeroTail == (0 + 1) * seqLen - 1 and
            reqLastTail == nReqs * seqLen - 1 and
            reqLastTail < logicalTokens and
            marginTauMilli >= 0 and
            hiddenDimMin == 256
        }
    }

    requirement <'REQ-SUSP-5'> ModuleCeilingAndAsyncHttp {
        doc /* Completing F4/F11 split keeps every touched file strictly below 800L
             * and exposes 4 normalized 3-value async microkernel HTTP routes. */
        attribute locCeiling       : Integer = 800;
        attribute asyncRouteCount  : Integer = 4;
        attribute httpReturnArity  : Integer = 3;

        require constraint {
            locCeiling == 800 and
            asyncRouteCount == 4 and
            httpReturnArity == 3
        }
    }

    calc def Audit {
        return ok : Boolean =
            (3 + 10 + 4 + 3 == 20) and
            (4294967296 + 42 != 42) and
            (2 <= 4) and (4 <= 8) and
            (16 * 64 == 1024) and
            ((0 + 1) * 64 - 1 == 63) and
            (16 * 64 - 1 == 1023) and
            (8500 <= 10000) and
            (4 * 3 == 12);
    }
}
