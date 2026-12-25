// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Package #34 for ADR-0114:
//   Adaptive Inline-vs-Async UMA Head Dispatch Governor, Closed-Loop Surgical
//   CEGAR Audit-Exact Escalation & Live IoC HTTP/SSE Serving Plane
//   (`Runtime.emmu +adaptive-serving-wave` & `server/emmu-unified-serving-plane.ss`).

package KontinuumEmmuAdaptiveServingProtocols {
    private import ScalarValues::*;

    requirement def <'REQ-EMMUASG-1'> DominantInlineAsyncGovernor {
        doc /* UMA Head Dispatch Governor strictly dominates fixed-inline and fixed-async
             * in nominal mode (`chosen <= min(inline, async)`), selecting INLINE when
             * lmhead <= spawn_overhead and locking INLINE in Audit-Exact mode. */
    }

    requirement def <'REQ-EMMUASG-2'> ClosedLoopSurgicalCegarTermination {
        doc /* Closed-loop surgical CEGAR terminates in <= 1 round (0 when all clean,
             * 1 when dirty > 0 or Audit-Exact), conserving dirty + clean == nReqs. */
    }

    requirement def <'REQ-EMMUASG-3'> ServingWaveFailClosedAdmission {
        doc /* Live HTTP/SSE serving plane rejects zero tenant (403), empty subspace (422),
             * low RAM headroom, and critical OS pressure >= 3 (429) fail-closed. */
    }

    requirement <'REQ-EMMUASG-1'> reqEmmuAsg1 : DominantInlineAsyncGovernor;
    requirement <'REQ-EMMUASG-2'> reqEmmuAsg2 : ClosedLoopSurgicalCegarTermination;
    requirement <'REQ-EMMUASG-3'> reqEmmuAsg3 : ServingWaveFailClosedAdmission;

    calc def SelectHeadMode {
        in gpuUs : Integer; in lmhUs : Integer; in spawnUs : Integer; in auditExact : Boolean;
        attribute inl : Integer = gpuUs + lmhUs;
        attribute mx  : Integer = if gpuUs >= lmhUs ? gpuUs else lmhUs;
        attribute asy : Integer = mx + spawnUs;
        return mode : Integer = if ((not auditExact) and (asy < inl)) ? 1 else 0;
    }

    calc def CegarRounds {
        in dirtyCount : Integer; in auditExact : Boolean;
        return rounds : Integer = if (auditExact or (dirtyCount > 0)) ? 1 else 0;
    }

    calc def ServingAdmit {
        in dom : Integer; in cand : Integer; in availMib : Integer; in minH : Integer; in plvl : Integer;
        return ok : Boolean = (dom > 0) and (cand > 0) and (availMib >= minH) and (plvl < 3);
    }

    calc def Audit {
        // 12 Executable Positive + Adversarial Negative Witnesses
        attribute w1_small_lmh_inline : Boolean = (SelectHeadMode(3910, 150, 1500, false) == 0);
        attribute w2_boundary_lmh_inline : Boolean = (SelectHeadMode(3910, 1500, 1500, false) == 0);
        attribute w3_large_lmh_async : Boolean = (SelectHeadMode(3910, 3200, 1500, false) == 1);
        attribute w4_huge_lmh_async : Boolean = (SelectHeadMode(3910, 6690, 1500, false) == 1);
        attribute w5_audit_locks_inline : Boolean = (SelectHeadMode(3910, 6690, 1500, true) == 0);
        attribute w6_clean_zero_rounds : Boolean = (CegarRounds(0, false) == 0);
        attribute w7_dirty_one_round : Boolean = (CegarRounds(4, false) == 1);
        attribute w8_audit_one_round : Boolean = (CegarRounds(0, true) == 1);
        attribute w9_nominal_admitted : Boolean = (ServingAdmit(7, 256, 8192, 1024, 0) == true);
        attribute w10_zero_tenant_denied : Boolean = (ServingAdmit(0, 256, 8192, 1024, 0) == false);
        attribute w11_empty_subspace_denied : Boolean = (ServingAdmit(7, 0, 8192, 1024, 0) == false);
        attribute w12_critical_pressure_denied : Boolean = (ServingAdmit(7, 256, 8192, 1024, 3) == false);

        return ok : Boolean =
            w1_small_lmh_inline and w2_boundary_lmh_inline and w3_large_lmh_async and
            w4_huge_lmh_async and w5_audit_locks_inline and w6_clean_zero_rounds and
            w7_dirty_one_round and w8_audit_one_round and w9_nominal_admitted and
            w10_zero_tenant_denied and w11_empty_subspace_denied and w12_critical_pressure_denied;
    }
}
