// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Strict Formal Verification Protocol #36 (ADR-0116):
//   Context-Governed Active-Shared & Spine-Pure Mega-Wave Engine
//   x Live Native UMA Pressure Sensor x Governed Online EMA Dispatch.

package KontinuumEmmuCtxGovernedWaveProtocols {
  private import ScalarValues::*;

  part def CtxGovernedWaveEngineSpec {
    attribute maxTenantDomain : Integer = 4294967295;
    attribute bpsScale : Integer = 10000;
    attribute minRouterMassBps : Integer = 5000;
    attribute minRetentionFloorBps : Integer = 2500;
    attribute minAvailFloorMib : Integer = 2048;
  }

  requirement def <'REQ-CGW-01'> StrictTenantSeal {
    doc /* Tenant domain MUST satisfy 1 <= tenant <= 2^32 - 1 (zero and u32 overflow rejected). */
  }

  requirement def <'REQ-CGW-02'> DesktopSmoothnessPressureClosure {
    doc /* OS pressure > 0 or live_avail_mib < min_avail_mib MUST force admit_accel_wave = 0 and host fallback. */
  }

  requirement def <'REQ-CGW-03'> AuditExactTotalClosure {
    doc /* Audit-Exact MUST lock retention = 10000, active_shared = 0, router_mass = 10000, eff_k_min = top_k, dn_mass = 10000. */
  }

  requirement def <'REQ-CGW-04'> CompactActHardwareGate {
    doc /* Active-Shared, Spine-Pure, and Block-Sparse DN MUST be disabled whenever compact_act = 0. */
  }

  requirement def <'REQ-CGW-05'> EffectiveKminMonotonicClosure {
    doc /* Effective k_min MUST stay in [1..top_k], lock to top_k at full mass, and be monotonic in router mass. */
  }

  requirement def <'REQ-CGW-06'> PressureForcedInlineDispatch {
    doc /* Under OS memory pressure (admit_accel_wave = 0), head dispatch MUST fail closed to INLINE mode. */
  }

  requirement <'REQ-CGW-01'> reqCgw1 : StrictTenantSeal;
  requirement <'REQ-CGW-02'> reqCgw2 : DesktopSmoothnessPressureClosure;
  requirement <'REQ-CGW-03'> reqCgw3 : AuditExactTotalClosure;
  requirement <'REQ-CGW-04'> reqCgw4 : CompactActHardwareGate;
  requirement <'REQ-CGW-05'> reqCgw5 : EffectiveKminMonotonicClosure;
  requirement <'REQ-CGW-06'> reqCgw6 : PressureForcedInlineDispatch;

  calc def ValidTenant {
    in tenant : Integer;
    return ok : Boolean = (tenant >= 1) and (tenant <= 4294967295);
  }

  calc def AdmitAccel {
    in liveAvailMib : Integer; in minAvailMib : Integer; in osPressure : Integer;
    return ok : Boolean = (osPressure == 0) and (liveAvailMib >= minAvailMib);
  }

  calc def EffActiveShared {
    in admit : Boolean; in audit : Boolean; in compact : Boolean; in reqAsh : Boolean;
    return active : Boolean = admit and (not audit) and compact and reqAsh;
  }

  calc def EffSpinePure {
    in admit : Boolean; in compact : Boolean; in reqSpp : Boolean;
    return active : Boolean = admit and compact and reqSpp;
  }

  calc def EffRouterMass {
    in admit : Boolean; in audit : Boolean; in govMass : Integer;
    return mass : Integer = if (not admit) or audit ? 10000 else govMass;
  }

  calc def KminMatches {
    in topK : Integer; in baseK : Integer; in rmass : Integer; in expected : Integer;
    attribute lift : Integer = expected - baseK;
    attribute prod : Integer = (topK - baseK) * (rmass - 5000);
    return ok : Boolean =
      (expected >= baseK) and (expected <= topK) and
      (5000 * lift <= prod) and (prod < 5000 * (lift + 1));
  }

  calc def DispatchUsesAsync {
    in admit : Boolean; in audit : Boolean; in inlineUs : Integer; in asyncUs : Integer;
    return useAsync : Boolean = admit and (not audit) and (asyncUs < inlineUs);
  }

  calc def Audit {
    // 12 Executable Positive + Adversarial Negative Witnesses
    attribute w1_zero_tenant_rej : Boolean = not ValidTenant(0);
    attribute w2_u32_overflow_rej : Boolean = (ValidTenant(4294967295) and (not ValidTenant(4294967296)));
    attribute w3_pressure_blocks_accel : Boolean = not AdmitAccel(16384, 4096, 1);
    attribute w4_low_avail_blocks_accel : Boolean = not AdmitAccel(1536, 4096, 0);
    attribute w5_nominal_admits_accel : Boolean = AdmitAccel(16384, 4096, 0);
    attribute w6_audit_blocks_active_sh : Boolean = not EffActiveShared(true, true, true, true);
    attribute w7_compact_gate_blocks_ash_spp : Boolean =
      (not EffActiveShared(true, false, false, true)) and (not EffSpinePure(true, false, true));
    attribute w8_nominal_enables_ash_spp : Boolean =
      EffActiveShared(true, false, true, true) and EffSpinePure(true, true, true);
    attribute w9_pressure_and_audit_lock_rmass : Boolean =
      (EffRouterMass(false, false, 7500) == 10000) and (EffRouterMass(true, true, 7500) == 10000);
    attribute w10_kmin_mid_exact : Boolean = KminMatches(8, 2, 7500, 5);
    attribute w11_pressure_forces_inline : Boolean = not DispatchUsesAsync(false, false, 6700, 4700);
    attribute w12_nominal_picks_async_and_audit_inline : Boolean =
      DispatchUsesAsync(true, false, 6700, 4700) and (not DispatchUsesAsync(true, true, 6700, 4700));

    return ok : Boolean =
      w1_zero_tenant_rej and w2_u32_overflow_rej and
      w3_pressure_blocks_accel and w4_low_avail_blocks_accel and
      w5_nominal_admits_accel and w6_audit_blocks_active_sh and
      w7_compact_gate_blocks_ash_spp and w8_nominal_enables_ash_spp and
      w9_pressure_and_audit_lock_rmass and w10_kmin_mid_exact and
      w11_pressure_forces_inline and w12_nominal_picks_async_and_audit_inline;
  }
}
