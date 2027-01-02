// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Strict Formal Verification Protocol #37 (ADR-0117):
//   Escape-Velocity Residual Compaction x Autonomous Cold-Tail VPT Residency
//   x Anti-Trap Causal Firewall Closed-Loop Mega-Wave Engine.

package KontinuumEmmuEscapeResidencyProtocols {
  private import ScalarValues::*;

  part def EscapeResidencyWaveSpec {
    attribute maxTenantDomain : Integer = 4294967295;
    attribute maxDraftWindow : Integer = 63;
    attribute bpsScale : Integer = 10000;
    attribute minAvailFloorMib : Integer = 2048;
  }

  requirement def <'REQ-ERW-01'> CausalFirewallQuarantineClosure {
    doc /* Trip MUST quarantine immediately; reset MUST fail closed unless recovery is verified and DRed is clean. */
  }

  requirement def <'REQ-ERW-02'> AuditAndQuarantineFullRestore {
    doc /* Audit-Exact or Causal Firewall quarantine MUST restore Full Q4_K whenever cold tier is active. */
  }

  requirement def <'REQ-ERW-03'> DesktopPressureSuspendGuard {
    doc /* Critical OS pressure (>= 2) or live_avail_mib below desktop floor MUST suspend accelerator execution. */
  }

  requirement def <'REQ-ERW-04'> HotFloorProtectedColdMigration {
    doc /* Autonomous cold-tail migration MUST require n_hot_pinned >= min_hot_floor >= 1, n_hot < n_experts, and >= 2 VPT banks. */
  }

  requirement def <'REQ-ERW-05'> EscapeAdmissionAndResidualFloor {
    doc /* Escape elision/jump MUST disable under quarantine/audit/unverified/draft>63 and preserve residual >= 1. */
  }

  requirement def <'REQ-ERW-06'> HonestDualMetricAndTdpPacing {
    doc /* Effective task throughput equals raw neural throughput when residual == total; E-core pacing preserves P-cores when hidden. */
  }

  requirement <'REQ-ERW-01'> reqErw1 : CausalFirewallQuarantineClosure;
  requirement <'REQ-ERW-02'> reqErw2 : AuditAndQuarantineFullRestore;
  requirement <'REQ-ERW-03'> reqErw3 : DesktopPressureSuspendGuard;
  requirement <'REQ-ERW-04'> reqErw4 : HotFloorProtectedColdMigration;
  requirement <'REQ-ERW-05'> reqErw5 : EscapeAdmissionAndResidualFloor;
  requirement <'REQ-ERW-06'> reqErw6 : HonestDualMetricAndTdpPacing;

  calc def FirewallResetClears {
    in verifiedRec : Boolean; in dredClean : Boolean;
    return cleared : Boolean = verifiedRec and dredClean;
  }

  calc def MustRestoreFull {
    in auditExact : Boolean; in fwQ : Boolean; in coldActive : Boolean;
    return restore : Boolean = (auditExact or fwQ) and coldActive;
  }

  calc def MustSuspendHost {
    in auditExact : Boolean; in fwQ : Boolean;
    in osPressure : Integer; in liveAvailMib : Integer; in floorMib : Integer;
    return susp : Boolean =
      (not auditExact) and (not fwQ) and
      ((osPressure >= 2) or (liveAvailMib < floorMib));
  }

  calc def CanMigrateCold {
    in auditExact : Boolean; in fwQ : Boolean;
    in osPressure : Integer; in liveAvailMib : Integer; in floorMib : Integer;
    in triggerMib : Integer; in coldActive : Boolean; in autoReq : Boolean;
    in nExperts : Integer; in nHot : Integer; in minHot : Integer; in banks : Integer;
    attribute healthy : Boolean = (not auditExact) and (not fwQ) and (osPressure < 2) and (liveAvailMib >= floorMib);
    attribute wanted : Boolean = (osPressure >= 1) or (liveAvailMib < triggerMib) or autoReq;
    return mig : Boolean =
      healthy and (not coldActive) and wanted and
      (nExperts > 1) and (minHot >= 1) and (nHot >= minHot) and (nHot < nExperts) and (banks >= 2);
  }

  calc def EscapeAllowedB {
    in allowB : Boolean; in verifiedMs : Boolean; in dred : Boolean;
    in auditExact : Boolean; in fwQ : Boolean;
    return ok : Boolean = allowB and verifiedMs and dred and (not auditExact) and (not fwQ);
  }

  calc def EscapeAllowedA {
    in allowA : Boolean; in dred : Boolean; in auditExact : Boolean;
    in fwQ : Boolean; in draftW : Integer;
    return ok : Boolean = allowA and dred and (not auditExact) and (not fwQ) and (draftW >= 1) and (draftW <= 63);
  }

  calc def ResidualCount {
    in total : Integer; in saved : Integer;
    return res : Integer = if saved >= total ? 1 else (total - saved);
  }

  calc def TdpEfficiencyBg {
    in cpuUs : Integer; in gpuUs : Integer; in reserveP : Boolean;
    return effBg : Boolean = reserveP and (gpuUs > 0) and (cpuUs <= gpuUs);
  }

  calc def Audit {
    // 12 Executable Positive + Adversarial Negative Witnesses
    attribute w1_unver_fw_reset_blocked : Boolean = not FirewallResetClears(false, true);
    attribute w2_dirty_fw_reset_blocked : Boolean = not FirewallResetClears(true, false);
    attribute w3_verified_clean_fw_reset_ok : Boolean = FirewallResetClears(true, true);
    attribute w4_audit_restores_cold_tier : Boolean = MustRestoreFull(true, false, true);
    attribute w5_quarantine_restores_cold_tier : Boolean = MustRestoreFull(false, true, true);
    attribute w6_critical_pressure_suspends : Boolean = MustSuspendHost(false, false, 2, 16384, 4096);
    attribute w7_low_avail_suspends : Boolean = MustSuspendHost(false, false, 0, 1536, 4096);
    attribute w8_hot_floor_blocks_unsafe_mig : Boolean =
      not CanMigrateCold(false, false, 1, 8192, 4096, 10240, false, true, 64, 2, 4, 2);
    attribute w9_nominal_pressure_warn_migrates : Boolean =
      CanMigrateCold(false, false, 1, 8192, 4096, 10240, false, false, 64, 12, 4, 2);
    attribute w10_quarantine_and_draft_over63_block_escape : Boolean =
      (not EscapeAllowedB(true, true, true, false, true)) and
      (not EscapeAllowedA(true, true, false, false, 64));
    attribute w11_residual_positive_floor : Boolean =
      (ResidualCount(256, 300) == 1) and (ResidualCount(256, 208) == 48);
    attribute w12_tdp_efficiency_bg_hides_cpu : Boolean =
      TdpEfficiencyBg(200, 3000, true) and (not TdpEfficiencyBg(5000, 3000, true));

    return ok : Boolean =
      w1_unver_fw_reset_blocked and w2_dirty_fw_reset_blocked and
      w3_verified_clean_fw_reset_ok and w4_audit_restores_cold_tier and
      w5_quarantine_restores_cold_tier and w6_critical_pressure_suspends and
      w7_low_avail_suspends and w8_hot_floor_blocks_unsafe_mig and
      w9_nominal_pressure_warn_migrates and w10_quarantine_and_draft_over63_block_escape and
      w11_residual_positive_floor and w12_tdp_efficiency_bg_hides_cpu;
  }
}
