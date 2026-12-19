// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Strict Formal Verification Protocol #38 (ADR-0118):
//   Pressure-Resumable Resident Dual-Substrate Silicon Bank
//   (Metal 3 MoE Ring + ARM64 I8MM Q6_K Sparse LM-Head).

package KontinuumEmmuResumableSiliconBankProtocols {
  private import ScalarValues::*;

  part def ResumableSiliconBankSpec {
    attribute maxSlots : Integer = 64;
    attribute maxParkedWaves : Integer = 256;
    attribute maxTtlMs : Integer = 600000;
    attribute minAvailFloorMib : Integer = 2048;
    attribute maxTenantDomain : Integer = 4294967295;
  }

  requirement def <'REQ-RSB-01'> BoundedDualSubstrateConservation {
    doc /* Resident dual-substrate bank MUST maintain active + opening + idle + empty == max_slots <= 64 and opened == active + idle + closed. */
  }

  requirement def <'REQ-RSB-02'> StrictTenantSlotIsolation {
    doc /* Resident slot reuse and checkpoint resume MUST enforce 1 <= tenant <= 2^32 - 1 and exact tenant equality. */
  }

  requirement def <'REQ-RSB-03'> PressureReactiveIdleEvictionSafety {
    doc /* UMA pressure eviction MUST never exceed idle_slots (never evicting active/opening leases) and MUST drain all idle slots under critical pressure. */
  }

  requirement def <'REQ-RSB-04'> ZeroPinPressureAutoPark {
    doc /* Under critical OS pressure or low headroom, incoming waves MUST auto-park with pinned_leases == 0 whenever parked < max_parked. */
  }

  requirement def <'REQ-RSB-05'> MonotonicTtlAndSingleShotResume {
    doc /* Resume MUST reject non-parked checkpoints (409) and expired or backwards-clock checkpoints (410) with 0 pinned leases. */
  }

  requirement def <'REQ-RSB-06'> LiveFirewallReverificationOnResume {
    doc /* If a tenant Causal Firewall tripped while parked, resume MUST enforce quarantine execution with effective_audit_exact = true and allow_escape = false. */
  }

  requirement <'REQ-RSB-01'> reqRsb1 : BoundedDualSubstrateConservation;
  requirement <'REQ-RSB-02'> reqRsb2 : StrictTenantSlotIsolation;
  requirement <'REQ-RSB-03'> reqRsb3 : PressureReactiveIdleEvictionSafety;
  requirement <'REQ-RSB-04'> reqRsb4 : ZeroPinPressureAutoPark;
  requirement <'REQ-RSB-05'> reqRsb5 : MonotonicTtlAndSingleShotResume;
  requirement <'REQ-RSB-06'> reqRsb6 : LiveFirewallReverificationOnResume;

  calc def ConservationOk {
    in act : Integer; in opn : Integer; in idl : Integer; in emp : Integer;
    in maxS : Integer; in opened : Integer; in closed : Integer;
    return ok : Boolean =
      (maxS >= 1) and (maxS <= 64) and
      ((act + opn + idl + emp) == maxS) and
      (opened == (act + idl + closed));
  }

  calc def ValidTenant {
    in t : Integer;
    return ok : Boolean = (t >= 1) and (t <= 4294967295);
  }

  calc def WarnEvictExact {
    in idle : Integer; in target : Integer;
    return ok : Boolean =
      (target >= 0) and (target <= idle) and
      ((2 * target) >= idle) and ((2 * target) <= (idle + 1));
  }

  calc def CriticalEvictDrainsAll {
    in osPress : Integer; in availMib : Integer; in floorMib : Integer;
    in idle : Integer; in target : Integer;
    attribute effFl : Integer = if floorMib < 2048 ? 2048 else floorMib;
    return ok : Boolean =
      if (osPress >= 2) or (availMib < effFl) ? (target == idle) else (target <= idle);
  }

  calc def CanAutoPark {
    in tenant : Integer; in audit : Boolean; in fwQ : Boolean;
    in osPress : Integer; in availMib : Integer; in floorMib : Integer;
    in parked : Integer; in maxParked : Integer;
    attribute effFl : Integer = if floorMib < 2048 ? 2048 else floorMib;
    attribute susp : Boolean = (not audit) and (not fwQ) and ((osPress >= 2) or (availMib < effFl));
    return ok : Boolean = ValidTenant(tenant) and susp and (maxParked > 0) and (parked < maxParked);
  }

  calc def ResumeFresh {
    in createdMs : Integer; in nowMs : Integer; in ttlMs : Integer;
    attribute cttl : Integer = if ttlMs > 600000 ? 600000 else ttlMs;
    return ok : Boolean = (nowMs >= createdMs) and ((nowMs - createdMs) <= cttl);
  }

  calc def ResumeAllowsAccel {
    in caller : Integer; in owner : Integer; in isParked : Boolean;
    in createdMs : Integer; in nowMs : Integer; in ttlMs : Integer;
    in audit : Boolean; in liveFwQ : Boolean;
    in osPress : Integer; in availMib : Integer; in floorMib : Integer;
    attribute effFl : Integer = if floorMib < 2048 ? 2048 else floorMib;
    return ok : Boolean =
      ValidTenant(caller) and ValidTenant(owner) and (caller == owner) and
      isParked and ResumeFresh(createdMs, nowMs, ttlMs) and
      (not audit) and (not liveFwQ) and (osPress < 2) and (availMib >= effFl);
  }

  calc def ResumeForcesQuarantine {
    in caller : Integer; in owner : Integer; in isParked : Boolean;
    in createdMs : Integer; in nowMs : Integer; in ttlMs : Integer;
    in audit : Boolean; in liveFwQ : Boolean;
    return q : Boolean =
      ValidTenant(caller) and ValidTenant(owner) and (caller == owner) and
      isParked and ResumeFresh(createdMs, nowMs, ttlMs) and (audit or liveFwQ);
  }

  calc def Audit {
    // 12 Executable Positive + Adversarial Negative Witnesses
    attribute w1_conservation_balanced_ok : Boolean = ConservationOk(2, 0, 3, 3, 8, 9, 4);
    attribute w2_conservation_leak_rejected : Boolean = not ConservationOk(2, 0, 3, 3, 8, 10, 4);
    attribute w3_zero_and_overflow_tenant_blocked : Boolean = (not ValidTenant(0)) and (not ValidTenant(4294967296));
    attribute w4_critical_pressure_drains_all_idle : Boolean =
      CriticalEvictDrainsAll(2, 16384, 4096, 5, 5) and (not CriticalEvictDrainsAll(2, 16384, 4096, 5, 2));
    attribute w5_warn_pressure_evicts_half_ceil : Boolean =
      WarnEvictExact(5, 3) and (not WarnEvictExact(5, 2)) and (not WarnEvictExact(5, 6));
    attribute w6_nominal_pressure_evicts_zero : Boolean =
      CriticalEvictDrainsAll(0, 16384, 4096, 5, 0);
    attribute w7_autopark_admitted_under_pressure : Boolean = CanAutoPark(7, false, false, 2, 16384, 4096, 3, 64);
    attribute w8_autopark_blocked_when_full : Boolean = not CanAutoPark(7, false, false, 2, 16384, 4096, 64, 64);
    attribute w9_cross_tenant_resume_blocked : Boolean = not ResumeAllowsAccel(8, 7, true, 1000, 2000, 60000, false, false, 0, 16384, 4096);
    attribute w10_expired_resume_blocked : Boolean = not ResumeAllowsAccel(7, 7, true, 1000, 62000, 60000, false, false, 0, 16384, 4096);
    attribute w11_firewall_tripped_while_parked_forces_quarantine : Boolean =
      (not ResumeAllowsAccel(7, 7, true, 1000, 2000, 60000, false, true, 0, 16384, 4096)) and
      ResumeForcesQuarantine(7, 7, true, 1000, 2000, 60000, false, true);
    attribute w12_clean_recovered_resume_admitted : Boolean =
      ResumeAllowsAccel(7, 7, true, 1000, 2000, 60000, false, false, 0, 16384, 4096);
    return passed : Boolean =
      w1_conservation_balanced_ok and
      w2_conservation_leak_rejected and
      w3_zero_and_overflow_tenant_blocked and
      w4_critical_pressure_drains_all_idle and
      w5_warn_pressure_evicts_half_ceil and
      w6_nominal_pressure_evicts_zero and
      w7_autopark_admitted_under_pressure and
      w8_autopark_blocked_when_full and
      w9_cross_tenant_resume_blocked and
      w10_expired_resume_blocked and
      w11_firewall_tripped_while_parked_forces_quarantine and
      w12_clean_recovered_resume_admitted;
  }
}
