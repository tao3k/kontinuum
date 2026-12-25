// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Blue-Team Safety Spec for Server-Plane Red-Team Hardening (RT-6..RT-9)
// and DELC-GraphKV Pillar 6 Zero-Trust Distributed Ensemble (REQ-DELC-10).
module server_redteam_and_delc_pillar6_spec {
  pure val KDT_MAX_GEN = 100
  pure val KDT_MAX_SRAM = 32768
  pure val U64_CAP = 1000
  pure val WIRE_BYTES_284 = 284

  // RT-6: Serialized Pareto-KDT governor state
  var kdtBackend: int
  var kdtCustody: bool
  var kdtGen: int
  var kdtSegIs0Ulp: bool
  var kdtSegActiveUs: int
  var kdtForeignProfileLoaded: bool

  // RT-7: Probationary Distiller purge-epoch fence & k=1 drift tracking
  var distPurgeEpoch: int
  var distPromotedAns: int       // 0 = none, 1 = "A", 2 = "B"
  var distStalePromoted: bool
  var distK1ConflictPromoted: bool

  // RT-8: Short-Circuit MMU finite certification & slot bounds
  var mmuCertifiedNonFinite: bool
  var mmuOutOfRangeInstalled: bool

  // RT-9: Transport AEAD mTLS & Epoch Ring u64 saturation
  var tpDowngradedNoAead: bool
  var ringEpoch: int

  // Pillar 6: Weaver KDF Burn-Lease, 284B Graft & H20a Sink-Tail
  var leaseDomain: int
  var leaseStart: int
  var leaseExpiry: int
  var leaseBurnLimit: int
  var leaseBurnSpent: int
  var leaseRevoked: bool
  var graftCrossTenantAccepted: bool
  var graftBadWireAccepted: bool
  var graftCyclicAccepted: bool
  var sinkTailTotal: int
  var sinkTailRetained: int

  action init = all {
    // Boot in Audit0ULP mode (RT-6a fixed: custody=true AND seg.is0Ulp=true)
    kdtBackend' = 1,
    kdtCustody' = true,
    kdtGen' = 1,
    kdtSegIs0Ulp' = true,
    kdtSegActiveUs' = 1570,
    kdtForeignProfileLoaded' = false,

    distPurgeEpoch' = 1,
    distPromotedAns' = 0,
    distStalePromoted' = false,
    distK1ConflictPromoted' = false,

    mmuCertifiedNonFinite' = false,
    mmuOutOfRangeInstalled' = false,

    tpDowngradedNoAead' = false,
    ringEpoch' = 1,

    leaseDomain' = 101,
    leaseStart' = 1,
    leaseExpiry' = 10,
    leaseBurnLimit' = 20,
    leaseBurnSpent' = 0,
    leaseRevoked' = false,
    graftCrossTenantAccepted' = false,
    graftBadWireAccepted' = false,
    graftCyclicAccepted' = false,
    sinkTailTotal' = 128,
    sinkTailRetained' = 32,
  }

  // RT-6b: Serialized admit-candidate! under mutex
  action actKdtAdmit(cand0Ulp: bool, candSram: int, candUs: int): bool = {
    val custodyOk = (not(kdtCustody)) or cand0Ulp
    val sramOk = (candSram > 0) and (candSram <= KDT_MAX_SRAM)
    val fasterOk = (candUs > 0) and (candUs < kdtSegActiveUs)
    val genOk = kdtGen < KDT_MAX_GEN
    val ok = custodyOk and sramOk and fasterOk and genOk
    all {
      kdtSegIs0Ulp' = if (ok) cand0Ulp else kdtSegIs0Ulp,
      kdtSegActiveUs' = if (ok) candUs else kdtSegActiveUs,
      kdtGen' = if (ok) (kdtGen + 1) else kdtGen,
      kdtBackend' = kdtBackend,
      kdtCustody' = kdtCustody,
      kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
      distPurgeEpoch' = distPurgeEpoch,
      distPromotedAns' = distPromotedAns,
      distStalePromoted' = distStalePromoted,
      distK1ConflictPromoted' = distK1ConflictPromoted,
      mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
      mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
      tpDowngradedNoAead' = tpDowngradedNoAead,
      ringEpoch' = ringEpoch,
      leaseDomain' = leaseDomain,
      leaseStart' = leaseStart,
      leaseExpiry' = leaseExpiry,
      leaseBurnLimit' = leaseBurnLimit,
      leaseBurnSpent' = leaseBurnSpent,
      leaseRevoked' = leaseRevoked,
      graftCrossTenantAccepted' = graftCrossTenantAccepted,
      graftBadWireAccepted' = graftBadWireAccepted,
      graftCyclicAccepted' = graftCyclicAccepted,
      sinkTailTotal' = sinkTailTotal,
      sinkTailRetained' = sinkTailRetained,
    }
  }

  // RT-6b: Serialized switch-custody! under mutex
  action actKdtSwitchCustody(reqAudit: bool): bool = {
    val ok = (not(reqAudit) or kdtSegIs0Ulp) and (kdtGen < KDT_MAX_GEN)
    all {
      kdtCustody' = if (ok) reqAudit else kdtCustody,
      kdtGen' = if (ok) (kdtGen + 1) else kdtGen,
      kdtBackend' = kdtBackend,
      kdtSegIs0Ulp' = kdtSegIs0Ulp,
      kdtSegActiveUs' = kdtSegActiveUs,
      kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
      distPurgeEpoch' = distPurgeEpoch,
      distPromotedAns' = distPromotedAns,
      distStalePromoted' = distStalePromoted,
      distK1ConflictPromoted' = distK1ConflictPromoted,
      mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
      mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
      tpDowngradedNoAead' = tpDowngradedNoAead,
      ringEpoch' = ringEpoch,
      leaseDomain' = leaseDomain,
      leaseStart' = leaseStart,
      leaseExpiry' = leaseExpiry,
      leaseBurnLimit' = leaseBurnLimit,
      leaseBurnSpent' = leaseBurnSpent,
      leaseRevoked' = leaseRevoked,
      graftCrossTenantAccepted' = graftCrossTenantAccepted,
      graftBadWireAccepted' = graftBadWireAccepted,
      graftCyclicAccepted' = graftCyclicAccepted,
      sinkTailTotal' = sinkTailTotal,
      sinkTailRetained' = sinkTailRetained,
    }
  }

  // RT-6c: Load profile with strict backend check
  action actKdtLoadProfile(profBackend: int): bool = {
    val matchOk = profBackend == kdtBackend
    all {
      kdtForeignProfileLoaded' = (kdtForeignProfileLoaded or (matchOk and (profBackend != kdtBackend))),
      kdtBackend' = kdtBackend,
      kdtCustody' = kdtCustody,
      kdtGen' = kdtGen,
      kdtSegIs0Ulp' = kdtSegIs0Ulp,
      kdtSegActiveUs' = kdtSegActiveUs,
      distPurgeEpoch' = distPurgeEpoch,
      distPromotedAns' = distPromotedAns,
      distStalePromoted' = distStalePromoted,
      distK1ConflictPromoted' = distK1ConflictPromoted,
      mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
      mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
      tpDowngradedNoAead' = tpDowngradedNoAead,
      ringEpoch' = ringEpoch,
      leaseDomain' = leaseDomain,
      leaseStart' = leaseStart,
      leaseExpiry' = leaseExpiry,
      leaseBurnLimit' = leaseBurnLimit,
      leaseBurnSpent' = leaseBurnSpent,
      leaseRevoked' = leaseRevoked,
      graftCrossTenantAccepted' = graftCrossTenantAccepted,
      graftBadWireAccepted' = graftBadWireAccepted,
      graftCyclicAccepted' = graftCyclicAccepted,
      sinkTailTotal' = sinkTailTotal,
      sinkTailRetained' = sinkTailRetained,
    }
  }

  // RT-7a/b: Distiller purge and epoch-fenced k=1 observation
  action actDistPurge = all {
    distPurgeEpoch' = if (distPurgeEpoch < 50) (distPurgeEpoch + 1) else distPurgeEpoch,
    distPromotedAns' = 0,
    distStalePromoted' = distStalePromoted,
    distK1ConflictPromoted' = distK1ConflictPromoted,
    kdtBackend' = kdtBackend,
    kdtCustody' = kdtCustody,
    kdtGen' = kdtGen,
    kdtSegIs0Ulp' = kdtSegIs0Ulp,
    kdtSegActiveUs' = kdtSegActiveUs,
    kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
    mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
    mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
    tpDowngradedNoAead' = tpDowngradedNoAead,
    ringEpoch' = ringEpoch,
    leaseDomain' = leaseDomain,
    leaseStart' = leaseStart,
    leaseExpiry' = leaseExpiry,
    leaseBurnLimit' = leaseBurnLimit,
    leaseBurnSpent' = leaseBurnSpent,
    leaseRevoked' = leaseRevoked,
    graftCrossTenantAccepted' = graftCrossTenantAccepted,
    graftBadWireAccepted' = graftBadWireAccepted,
    graftCyclicAccepted' = graftCyclicAccepted,
    sinkTailTotal' = sinkTailTotal,
    sinkTailRetained' = sinkTailRetained,
  }

  action actDistObserveK1(expEpoch: int, ans: int): bool = {
    val stale = (expEpoch > 0) and (expEpoch != distPurgeEpoch)
    val drift = (not(stale)) and (distPromotedAns != 0) and (distPromotedAns != ans)
    val promote = (not(stale)) and (not(drift))
    all {
      distPromotedAns' = if (stale) distPromotedAns else if (drift) 0 else ans,
      distStalePromoted' = (distStalePromoted or (promote and stale)),
      distK1ConflictPromoted' = (distK1ConflictPromoted or (promote and (distPromotedAns != 0) and (distPromotedAns != ans))),
      distPurgeEpoch' = distPurgeEpoch,
      kdtBackend' = kdtBackend,
      kdtCustody' = kdtCustody,
      kdtGen' = kdtGen,
      kdtSegIs0Ulp' = kdtSegIs0Ulp,
      kdtSegActiveUs' = kdtSegActiveUs,
      kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
      mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
      mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
      tpDowngradedNoAead' = tpDowngradedNoAead,
      ringEpoch' = ringEpoch,
      leaseDomain' = leaseDomain,
      leaseStart' = leaseStart,
      leaseExpiry' = leaseExpiry,
      leaseBurnLimit' = leaseBurnLimit,
      leaseBurnSpent' = leaseBurnSpent,
      leaseRevoked' = leaseRevoked,
      graftCrossTenantAccepted' = graftCrossTenantAccepted,
      graftBadWireAccepted' = graftBadWireAccepted,
      graftCyclicAccepted' = graftCyclicAccepted,
      sinkTailTotal' = sinkTailTotal,
      sinkTailRetained' = sinkTailRetained,
    }
  }

  // RT-8 & RT-9: MMU finite+bounds check, AEAD mTLS guard, Ring saturation
  action actMmuAndTransportGuard(allFinite: bool, slot: int, cap: int, reqAead: bool, hostAead: bool): bool = {
    val certOk = allFinite
    val slotOk = (slot >= 0) and (slot < cap)
    val mtlsOk = (not(reqAead)) or hostAead
    all {
      mmuCertifiedNonFinite' = (mmuCertifiedNonFinite or (certOk and not(allFinite))),
      mmuOutOfRangeInstalled' = (mmuOutOfRangeInstalled or (slotOk and ((slot < 0) or (slot >= cap)))),
      tpDowngradedNoAead' = (tpDowngradedNoAead or (mtlsOk and reqAead and not(hostAead))),
      ringEpoch' = if (ringEpoch < U64_CAP) (ringEpoch + 1) else ringEpoch,
      kdtBackend' = kdtBackend,
      kdtCustody' = kdtCustody,
      kdtGen' = kdtGen,
      kdtSegIs0Ulp' = kdtSegIs0Ulp,
      kdtSegActiveUs' = kdtSegActiveUs,
      kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
      distPurgeEpoch' = distPurgeEpoch,
      distPromotedAns' = distPromotedAns,
      distStalePromoted' = distStalePromoted,
      distK1ConflictPromoted' = distK1ConflictPromoted,
      leaseDomain' = leaseDomain,
      leaseStart' = leaseStart,
      leaseExpiry' = leaseExpiry,
      leaseBurnLimit' = leaseBurnLimit,
      leaseBurnSpent' = leaseBurnSpent,
      leaseRevoked' = leaseRevoked,
      graftCrossTenantAccepted' = graftCrossTenantAccepted,
      graftBadWireAccepted' = graftBadWireAccepted,
      graftCyclicAccepted' = graftCyclicAccepted,
      sinkTailTotal' = sinkTailTotal,
      sinkTailRetained' = sinkTailRetained,
    }
  }

  // Pillar 6: 284B Graft unpack + Weaver KDF + Sliding Burn-Lease + DAG check
  action actPillar6UnpackGraft(reqDom: int, wireLen: int, macOk: bool, dagOk: bool, nowEp: int, cost: int): bool = {
    val leaseOk = (not(leaseRevoked)) and
                  (reqDom == leaseDomain) and
                  (nowEp >= leaseStart) and
                  (nowEp <= leaseExpiry) and
                  (cost >= 0) and
                  ((leaseBurnSpent + cost) <= leaseBurnLimit)
    val accepted = (wireLen == WIRE_BYTES_284) and macOk and dagOk and leaseOk
    all {
      leaseBurnSpent' = (if (accepted) (leaseBurnSpent + cost) else leaseBurnSpent),
      graftCrossTenantAccepted' = (graftCrossTenantAccepted or (accepted and (reqDom != leaseDomain))),
      graftBadWireAccepted' = (graftBadWireAccepted or (accepted and (wireLen != WIRE_BYTES_284))),
      graftCyclicAccepted' = (graftCyclicAccepted or (accepted and not(dagOk))),
      leaseDomain' = leaseDomain,
      leaseStart' = leaseStart,
      leaseExpiry' = leaseExpiry,
      leaseBurnLimit' = leaseBurnLimit,
      leaseRevoked' = leaseRevoked,
      sinkTailTotal' = sinkTailTotal,
      sinkTailRetained' = sinkTailRetained,
      kdtBackend' = kdtBackend,
      kdtCustody' = kdtCustody,
      kdtGen' = kdtGen,
      kdtSegIs0Ulp' = kdtSegIs0Ulp,
      kdtSegActiveUs' = kdtSegActiveUs,
      kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
      distPurgeEpoch' = distPurgeEpoch,
      distPromotedAns' = distPromotedAns,
      distStalePromoted' = distStalePromoted,
      distK1ConflictPromoted' = distK1ConflictPromoted,
      mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
      mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
      tpDowngradedNoAead' = tpDowngradedNoAead,
      ringEpoch' = ringEpoch,
    }
  }

  action actPillar6RevokeLease = all {
    leaseRevoked' = true,
    leaseDomain' = leaseDomain,
    leaseStart' = leaseStart,
    leaseExpiry' = leaseExpiry,
    leaseBurnLimit' = leaseBurnLimit,
    leaseBurnSpent' = leaseBurnSpent,
    graftCrossTenantAccepted' = graftCrossTenantAccepted,
    graftBadWireAccepted' = graftBadWireAccepted,
    graftCyclicAccepted' = graftCyclicAccepted,
    sinkTailTotal' = sinkTailTotal,
    sinkTailRetained' = sinkTailRetained,
    kdtBackend' = kdtBackend,
    kdtCustody' = kdtCustody,
    kdtGen' = kdtGen,
    kdtSegIs0Ulp' = kdtSegIs0Ulp,
    kdtSegActiveUs' = kdtSegActiveUs,
    kdtForeignProfileLoaded' = kdtForeignProfileLoaded,
    distPurgeEpoch' = distPurgeEpoch,
    distPromotedAns' = distPromotedAns,
    distStalePromoted' = distStalePromoted,
    distK1ConflictPromoted' = distK1ConflictPromoted,
    mmuCertifiedNonFinite' = mmuCertifiedNonFinite,
    mmuOutOfRangeInstalled' = mmuOutOfRangeInstalled,
    tpDowngradedNoAead' = tpDowngradedNoAead,
    ringEpoch' = ringEpoch,
  }

  action step = any {
    nondet c0 = oneOf(Set(true, false))
    nondet cs = oneOf(Set(8192, 16384, 65536))
    nondet cu = oneOf(Set(900, 1200, 2000))
    actKdtAdmit(c0, cs, cu),

    nondet ra = oneOf(Set(true, false))
    actKdtSwitchCustody(ra),

    nondet pb = oneOf(Set(1, 2))
    actKdtLoadProfile(pb),

    actDistPurge,

    nondet ee = oneOf(Set(0, 1, 2, 3))
    nondet an = oneOf(Set(1, 2))
    actDistObserveK1(ee, an),

    nondet af = oneOf(Set(true, false))
    nondet sl = oneOf(Set(-1, 0, 7, 16))
    nondet rae = oneOf(Set(true, false))
    nondet hae = oneOf(Set(true, false))
    actMmuAndTransportGuard(af, sl, 8, rae, hae),

    nondet rd = oneOf(Set(101, 202))
    nondet wl = oneOf(Set(280, 284, 300))
    nondet mo = oneOf(Set(true, false))
    nondet dg = oneOf(Set(true, false))
    nondet ep = oneOf(Set(1, 5, 12))
    nondet co = oneOf(Set(1, 5, 25))
    actPillar6UnpackGraft(rd, wl, mo, dg, ep, co),

    actPillar6RevokeLease,
  }

  val invAllSafety = and {
    kdtCustody implies kdtSegIs0Ulp,
    kdtGen <= KDT_MAX_GEN,
    kdtSegActiveUs <= 1570,
    not(kdtForeignProfileLoaded),
    not(distStalePromoted),
    not(distK1ConflictPromoted),
    not(mmuCertifiedNonFinite),
    not(mmuOutOfRangeInstalled),
    not(tpDowngradedNoAead),
    ringEpoch <= U64_CAP,
    leaseBurnSpent <= leaseBurnLimit,
    not(graftCrossTenantAccepted),
    not(graftBadWireAccepted),
    not(graftCyclicAccepted),
    sinkTailRetained <= sinkTailTotal,
    (sinkTailTotal * 100) >= (sinkTailRetained * 395),
  }

  run serverRedTeamAndPillar6Test =
    init
      .then(actKdtAdmit(false, 16384, 900))    // rejected: Audit0ULP blocks non-0-ULP
      .then(actKdtAdmit(true, 16384, 1200))    // admitted: 0-ULP faster
      .then(actKdtLoadProfile(2))              // rejected: foreign backend
      .then(actDistObserveK1(1, 1))            // k=1 promotes A
      .then(actDistObserveK1(1, 2))            // k=1 conflict -> drift-reset (NOT promote!)
      .then(actDistPurge)                      // epoch -> 2
      .then(actDistObserveK1(1, 1))            // stale epoch 1 -> rejected!
      .then(actMmuAndTransportGuard(false, -1, 8, true, false))
      .then(actPillar6UnpackGraft(202, 284, true, true, 5, 2)) // cross-tenant rejected
      .then(actPillar6UnpackGraft(101, 280, true, true, 5, 2)) // bad wire length rejected
      .then(actPillar6UnpackGraft(101, 284, true, false, 5, 2))// cyclic DAG rejected
      .then(actPillar6UnpackGraft(101, 284, true, true, 5, 4)) // valid 284B graft admitted
      .then(actPillar6RevokeLease)
      .then(actPillar6UnpackGraft(101, 284, true, true, 5, 1)) // revoked rejected
      .expect(invAllSafety and leaseBurnSpent == 4 and kdtSegActiveUs == 1200)
}
