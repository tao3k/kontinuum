// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Package #31 for ADR-0111:
//   Tiered Q4_K / Q2_EMMU On-GPU Requantized Pyramidal Mega-Wave x
//   0-ULP Radix Merkle Compaction x Open N-Bank Disjoint Async Ring
//   (`Runtime.emmu +tiered-pyramid-ring`).

package KontinuumEmmuTieredPyramidRingProtocols {
    private import ScalarValues::*;

    requirement def <'REQ-EMMUTPR-1'> PyramidMerklePinnedFloor {
        doc /* Pyramidal Mega-Wave compaction over Merkle-deduplicated rows preserves
             * sink + local_tail + Merkle-joined protected spine monotonically and stays
             * strictly flat in Audit-Exact mode. */
    }

    requirement def <'REQ-EMMUTPR-2'> TieredQ4kQ2AuditExactLock {
        doc /* Live on-GPU Q4_K->Q2_EMMU requantization retains full Q4_K on all
             * SLC-pinned hot experts and globally locks Q4_K in Audit-Exact mode. */
    }

    requirement def <'REQ-EMMUTPR-3'> OpenNBankRingPressureGuard {
        doc /* Open N-bank (2 <= n_banks <= 4) disjoint Mega-Wave ring enforces
             * non-zero tenant admission and degrades to 1 in-flight wave under plvl >= 2. */
    }

    requirement <'REQ-EMMUTPR-1'> reqEmmuTpr1 : PyramidMerklePinnedFloor;
    requirement <'REQ-EMMUTPR-2'> reqEmmuTpr2 : TieredQ4kQ2AuditExactLock;
    requirement <'REQ-EMMUTPR-3'> reqEmmuTpr3 : OpenNBankRingPressureGuard;

    calc def SafeDeepTokens {
        in bUniq : Integer; in quarterTarget : Integer; in pinned : Integer; in auditExact : Boolean;
        attribute raw : Integer = if quarterTarget >= pinned ? quarterTarget else pinned;
        return out : Integer = if auditExact ? bUniq else (if raw <= bUniq ? raw else bUniq);
    }

    calc def TieredExpertDtype {
        in isHot : Boolean; in auditExact : Boolean;
        return dtype : Integer = if (isHot or auditExact) ? 3 else 1;
    }

    calc def TieredLayerBlk32Bytes {
        in nExp : Integer; in nHot : Integer; in auditExact : Boolean;
        attribute coldB : Integer = if auditExact ? 18 else 10;
        return bytes : Integer = nHot * 18 + (nExp - nHot) * coldB;
    }

    calc def RingEffInflight {
        in dom : Integer; in nBanks : Integer; in plvl : Integer;
        return eff : Integer =
            if (dom <= 0 or nBanks < 2 or nBanks > 4) ? 0
            else if (plvl >= 2) ? 1
            else nBanks;
    }

    calc def Audit {
        // 12 Executable Positive + Adversarial Negative Witnesses
        attribute w1_pyramid_respects_pinned : Boolean = (SafeDeepTokens(568, 142, 200, false) == 200);
        attribute w2_pyramid_quarter_floor : Boolean = (SafeDeepTokens(2080, 520, 64, false) == 520);
        attribute w3_audit_exact_flat : Boolean = (SafeDeepTokens(568, 142, 64, true) == 568);
        attribute w4_hot_expert_q4k : Boolean = (TieredExpertDtype(true, false) == 3);
        attribute w5_cold_expert_q2 : Boolean = (TieredExpertDtype(false, false) == 1);
        attribute w6_audit_exact_locks_q4k : Boolean = (TieredExpertDtype(false, true) == 3);
        attribute w7_tiered_ram_cut : Boolean = (TieredLayerBlk32Bytes(128, 12, false) < TieredLayerBlk32Bytes(128, 12, true));
        attribute w8_audit_exact_full_bytes : Boolean = (TieredLayerBlk32Bytes(128, 12, true) == 2304);
        attribute w9_ring_2bank_nominal : Boolean = (RingEffInflight(7, 2, 0) == 2);
        attribute w10_ring_pressure_degrade : Boolean = (RingEffInflight(7, 3, 2) == 1);
        attribute w11_zero_tenant_rejected : Boolean = (RingEffInflight(0, 2, 0) == 0);
        attribute w12_invalid_banks_rejected : Boolean = (RingEffInflight(7, 5, 0) == 0);

        return ok : Boolean =
            w1_pyramid_respects_pinned and w2_pyramid_quarter_floor and w3_audit_exact_flat and
            w4_hot_expert_q4k and w5_cold_expert_q2 and w6_audit_exact_locks_q4k and
            w7_tiered_ram_cut and w8_audit_exact_full_bytes and w9_ring_2bank_nominal and
            w10_ring_pressure_degrade and w11_zero_tenant_rejected and w12_invalid_banks_rejected;
    }
}
