// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Package #35 for ADR-0115:
//   13-Lever Graded-K & Block-Sparse-DN Mega-Wave Engine x Online Fixed-Point
//   Integer EMA Self-Calibrating Multi-Session Serving Plane
//   (`Runtime.emmu +graded-sparse-serving` & `server/emmu-unified-serving-plane.ss`).

package KontinuumEmmuGradedSparseServingProtocols {
    private import ScalarValues::*;

    requirement def <'REQ-EMMUGSS-1'> ThirteenLeverAuditExactClosure {
        doc /* Composes REQ-EMMU-78 (Graded-K) and REQ-EMMU-79 (K64 Block-Sparse DN)
             * atop ADR-0112's 11 levers; requires Compact-Act in nominal mode and
             * strictly closes all sparse/quantized levers under Audit-Exact. */
    }

    requirement def <'REQ-EMMUGSS-2'> DeterministicIntegerEmaCalibration {
        doc /* Online fixed-point integer EMA `(3*prev + obs + 2) / 4` has zero
             * floating-point drift, preserves `[lo, hi]`, and keeps fixed points exact. */
    }

    requirement def <'REQ-EMMUGSS-3'> ClosedLoopCegarMarginAutoTightening {
        doc /* CEGAR dirty-rate controller monotonically tightens margin when
             * `dirty_bps > target_bps`, locks max margin in Audit-Exact, and
             * rate-limits relaxation via `relax_streak_min` bounded below by `min_margin`. */
    }

    requirement <'REQ-EMMUGSS-1'> reqEmmuGss1 : ThirteenLeverAuditExactClosure;
    requirement <'REQ-EMMUGSS-2'> reqEmmuGss2 : DeterministicIntegerEmaCalibration;
    requirement <'REQ-EMMUGSS-3'> reqEmmuGss3 : ClosedLoopCegarMarginAutoTightening;

    calc def EffGradedCeil {
        in audit : Boolean; in compact : Boolean; in reqCeil : Integer;
        return ceil : Integer = if (audit or (not compact)) ? 0 else reqCeil;
    }

    calc def EffDnMass {
        in audit : Boolean; in compact : Boolean; in reqMass : Integer;
        return mass : Integer = if (audit or (not compact)) ? 10000 else reqMass;
    }

    calc def EmaMatchesFixedPoint {
        in prev : Integer; in obs : Integer; in expected : Integer;
        attribute num : Integer = 3 * prev + obs + 2;
        return ok : Boolean = (4 * expected <= num) and (num < 4 * (expected + 1));
    }

    calc def AdaptMargin {
        in cur : Integer; in lo : Integer; in hi : Integer;
        in stepUp : Integer; in stepDn : Integer;
        in dirtyBps : Integer; in targetBps : Integer;
        in dirtyCnt : Integer; in streak : Integer; in relaxMin : Integer;
        in audit : Boolean;
        attribute grown : Integer = if (cur + stepUp) > hi ? hi else (cur + stepUp);
        attribute shrunk : Integer = if cur > (lo + stepDn) ? (cur - stepDn) else lo;
        return nextM : Integer =
            if audit ? hi
            else if dirtyBps > targetBps ? grown
            else if (dirtyCnt == 0) and ((streak + 1) >= relaxMin) ? shrunk
            else cur;
    }

    calc def Audit {
        // 12 Executable Positive + Adversarial Negative Witnesses
        attribute w1_nom_graded_active : Boolean = (EffGradedCeil(false, true, 6500) == 6500);
        attribute w2_nom_dn_sparse_active : Boolean = (EffDnMass(false, true, 9000) == 9000);
        attribute w3_audit_closes_graded : Boolean = (EffGradedCeil(true, true, 6500) == 0);
        attribute w4_audit_closes_dn : Boolean = (EffDnMass(true, true, 9000) == 10000);
        attribute w5_no_compact_closes_graded : Boolean = (EffGradedCeil(false, false, 6500) == 0);
        attribute w6_no_compact_closes_dn : Boolean = (EffDnMass(false, false, 9000) == 10000);
        attribute w7_ema_fixed_point : Boolean = EmaMatchesFixedPoint(3200, 3200, 3200);
        attribute w8_ema_converges_up : Boolean = EmaMatchesFixedPoint(150, 3550, 1000);
        attribute w9_cegar_tightens : Boolean = (AdaptMargin(300, 100, 1200, 150, 50, 1250, 500, 4, 0, 4, false) == 450);
        attribute w10_cegar_audit_locks_hi : Boolean = (AdaptMargin(300, 100, 1200, 150, 50, 0, 500, 0, 3, 4, true) == 1200);
        attribute w11_cegar_clean_relaxes : Boolean = (AdaptMargin(300, 100, 1200, 150, 50, 0, 500, 0, 3, 4, false) == 250);
        attribute w12_cegar_floor_clamped : Boolean = (AdaptMargin(120, 100, 1200, 150, 50, 0, 500, 0, 3, 4, false) == 100);

        return ok : Boolean =
            w1_nom_graded_active and w2_nom_dn_sparse_active and
            w3_audit_closes_graded and w4_audit_closes_dn and
            w5_no_compact_closes_graded and w6_no_compact_closes_dn and
            w7_ema_fixed_point and w8_ema_converges_up and
            w9_cegar_tightens and w10_cegar_audit_locks_hi and
            w11_cegar_clean_relaxes and w12_cegar_floor_clamped;
    }
}
