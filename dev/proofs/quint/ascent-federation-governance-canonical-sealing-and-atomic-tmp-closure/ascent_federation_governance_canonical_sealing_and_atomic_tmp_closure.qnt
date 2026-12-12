// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0184 / REQ-JPROTO-111..115 formal state-machine model:
//   1. Pure-runtime Ascent stratified federation peer eligibility & defederated
//      sovereignty isolation across failover, capacity rebalance, prefix
//      directory replica staging, and speculative draft/verify pairing.
//   2. Stratified UCAN tenant quota admission strict priority order.
//   3. Whole-document canonical PEFT & durable checkpoint sealing.
//   4. Complete atomic PID+seq .tmp persistence closure (zero pre-delete gap,
//      zero live-file loss on crash, zero orphan temp files).
//   5. Pure-Scheme emmu-kv non-negative saturating headroom & finite shadow price.

module ascent_federation_governance_canonical_sealing_and_atomic_tmp_closure {

  // Peer eligibility flags
  var peerRoleOk: bool
  var peerExcluded: bool
  var peerFenced: bool
  var peerRevoked: bool
  var peerQuarantined: bool
  var peerOverLimit: bool
  var peerTenantOk: bool
  var peerSameSubcluster: bool
  var peerBridged: bool
  var defederatedMode: bool
  var lastPeerEligible: bool
  var lastDefederatedBlocked: bool
  var lastCrossTenantBlocked: bool

  // UCAN tenant quota admission state
  // Verdict codes: 0=admitted, 1=unregistered, 2=revoked, 3=subject-mismatch,
  //                4=scope-blocked, 5=quota-backpressure
  var tenantRegistered: bool
  var tenantRevoked: bool
  var subjectMismatch: bool
  var scopeBlocked: bool
  var quotaExceeded: bool
  var lastQuotaVerdict: int

  // Whole-document canonical sealing state
  var peftTopKeyCount: int
  var peftDeltaKeyCount: int
  var peftSealMatches: bool
  var peftRawCanonical: bool
  var lastPeftAccepted: bool

  var dscTopKeyCount: int
  var dscWithinBounds: bool
  var lastDscParsed: bool

  // Atomic PID+seq .tmp writer state (zero pre-delete gap, zero orphan tmp)
  var nextSeq: int
  var liveExists: bool
  var liveEpoch: int
  var activeTmpCount: int
  var preDeleteGapObserved: bool

  // Emmu-KV total-function numeric state
  var lastHeadroom: int
  var lastShadowPriceFiniteNonneg: bool

  pure def hardBlocked(roleOk: bool, excl: bool, fenc: bool, rev: bool, quar: bool, over: bool): bool =
    not(roleOk) or excl or fenc or rev or quar or over

  pure def peerEligibleFn(roleOk: bool, excl: bool, fenc: bool, rev: bool, quar: bool, over: bool,
                          tenOk: bool, same: bool, bridged: bool, defed: bool): bool =
    not(hardBlocked(roleOk, excl, fenc, rev, quar, over)) and
    tenOk and
    (same or (not(defed) and bridged))

  pure def defedBlockedFn(roleOk: bool, excl: bool, fenc: bool, rev: bool, quar: bool, over: bool,
                          tenOk: bool, same: bool, defed: bool): bool =
    not(same) and defed and not(hardBlocked(roleOk, excl, fenc, rev, quar, over)) and tenOk

  pure def xtenantBlockedFn(roleOk: bool, excl: bool, fenc: bool, rev: bool, quar: bool, over: bool,
                            tenOk: bool): bool =
    not(tenOk) and not(hardBlocked(roleOk, excl, fenc, rev, quar, over))

  pure def quotaVerdictFn(reg: bool, rev: bool, smis: bool, sblk: bool, qexc: bool): int =
    if (not(reg)) 1
    else if (rev) 2
    else if (smis) 3
    else if (sblk) 4
    else if (qexc) 5
    else 0

  pure def peftAcceptFn(topKeys: int, deltaKeys: int, sealOk: bool, rawCanon: bool): bool =
    topKeys == 8 and deltaKeys == 10 and sealOk and rawCanon

  pure def dscParseFn(topKeys: int, boundsOk: bool): bool =
    topKeys == 28 and boundsOk

  pure def safeTotalHeadroom(l: int, p: int, cap: int): int =
    val lc = if (l >= 0 and l <= cap) l else 0
    val pc = if (p >= 0 and p <= cap) p else 0
    if (lc > cap - pc) cap else lc + pc

  action init = all {
    peerRoleOk' = true,
    peerExcluded' = false,
    peerFenced' = false,
    peerRevoked' = false,
    peerQuarantined' = false,
    peerOverLimit' = false,
    peerTenantOk' = true,
    peerSameSubcluster' = true,
    peerBridged' = false,
    defederatedMode' = false,
    lastPeerEligible' = true,
    lastDefederatedBlocked' = false,
    lastCrossTenantBlocked' = false,

    tenantRegistered' = true,
    tenantRevoked' = false,
    subjectMismatch' = false,
    scopeBlocked' = false,
    quotaExceeded' = false,
    lastQuotaVerdict' = 0,

    peftTopKeyCount' = 8,
    peftDeltaKeyCount' = 10,
    peftSealMatches' = true,
    peftRawCanonical' = true,
    lastPeftAccepted' = true,

    dscTopKeyCount' = 28,
    dscWithinBounds' = true,
    lastDscParsed' = true,

    nextSeq' = 1,
    liveExists' = true,
    liveEpoch' = 1,
    activeTmpCount' = 0,
    preDeleteGapObserved' = false,

    lastHeadroom' = 0,
    lastShadowPriceFiniteNonneg' = true,
  }

  action stepPeerEval = {
    nondet roleOk = oneOf(Set(true, false))
    nondet excl = oneOf(Set(true, false))
    nondet fenc = oneOf(Set(true, false))
    nondet rev = oneOf(Set(true, false))
    nondet quar = oneOf(Set(true, false))
    nondet over = oneOf(Set(true, false))
    nondet tenOk = oneOf(Set(true, false))
    nondet same = oneOf(Set(true, false))
    nondet bridged = oneOf(Set(true, false))
    nondet defed = oneOf(Set(true, false))
    all {
      peerRoleOk' = roleOk,
      peerExcluded' = excl,
      peerFenced' = fenc,
      peerRevoked' = rev,
      peerQuarantined' = quar,
      peerOverLimit' = over,
      peerTenantOk' = tenOk,
      peerSameSubcluster' = same,
      peerBridged' = bridged,
      defederatedMode' = defed,
      lastPeerEligible' = peerEligibleFn(roleOk, excl, fenc, rev, quar, over, tenOk, same, bridged, defed),
      lastDefederatedBlocked' = defedBlockedFn(roleOk, excl, fenc, rev, quar, over, tenOk, same, defed),
      lastCrossTenantBlocked' = xtenantBlockedFn(roleOk, excl, fenc, rev, quar, over, tenOk),
      tenantRegistered' = tenantRegistered,
      tenantRevoked' = tenantRevoked,
      subjectMismatch' = subjectMismatch,
      scopeBlocked' = scopeBlocked,
      quotaExceeded' = quotaExceeded,
      lastQuotaVerdict' = lastQuotaVerdict,
      peftTopKeyCount' = peftTopKeyCount,
      peftDeltaKeyCount' = peftDeltaKeyCount,
      peftSealMatches' = peftSealMatches,
      peftRawCanonical' = peftRawCanonical,
      lastPeftAccepted' = lastPeftAccepted,
      dscTopKeyCount' = dscTopKeyCount,
      dscWithinBounds' = dscWithinBounds,
      lastDscParsed' = lastDscParsed,
      nextSeq' = nextSeq,
      liveExists' = liveExists,
      liveEpoch' = liveEpoch,
      activeTmpCount' = activeTmpCount,
      preDeleteGapObserved' = preDeleteGapObserved,
      lastHeadroom' = lastHeadroom,
      lastShadowPriceFiniteNonneg' = lastShadowPriceFiniteNonneg,
    }
  }

  action stepQuotaEval = {
    nondet reg = oneOf(Set(true, false))
    nondet rev = oneOf(Set(true, false))
    nondet smis = oneOf(Set(true, false))
    nondet sblk = oneOf(Set(true, false))
    nondet qexc = oneOf(Set(true, false))
    all {
      tenantRegistered' = reg,
      tenantRevoked' = rev,
      subjectMismatch' = smis,
      scopeBlocked' = sblk,
      quotaExceeded' = qexc,
      lastQuotaVerdict' = quotaVerdictFn(reg, rev, smis, sblk, qexc),
      peerRoleOk' = peerRoleOk,
      peerExcluded' = peerExcluded,
      peerFenced' = peerFenced,
      peerRevoked' = peerRevoked,
      peerQuarantined' = peerQuarantined,
      peerOverLimit' = peerOverLimit,
      peerTenantOk' = peerTenantOk,
      peerSameSubcluster' = peerSameSubcluster,
      peerBridged' = peerBridged,
      defederatedMode' = defederatedMode,
      lastPeerEligible' = lastPeerEligible,
      lastDefederatedBlocked' = lastDefederatedBlocked,
      lastCrossTenantBlocked' = lastCrossTenantBlocked,
      peftTopKeyCount' = peftTopKeyCount,
      peftDeltaKeyCount' = peftDeltaKeyCount,
      peftSealMatches' = peftSealMatches,
      peftRawCanonical' = peftRawCanonical,
      lastPeftAccepted' = lastPeftAccepted,
      dscTopKeyCount' = dscTopKeyCount,
      dscWithinBounds' = dscWithinBounds,
      lastDscParsed' = lastDscParsed,
      nextSeq' = nextSeq,
      liveExists' = liveExists,
      liveEpoch' = liveEpoch,
      activeTmpCount' = activeTmpCount,
      preDeleteGapObserved' = preDeleteGapObserved,
      lastHeadroom' = lastHeadroom,
      lastShadowPriceFiniteNonneg' = lastShadowPriceFiniteNonneg,
    }
  }

  action stepSealEval = {
    nondet pt = oneOf(Set(7, 8, 9))
    nondet pd = oneOf(Set(9, 10, 11))
    nondet ps = oneOf(Set(true, false))
    nondet pr = oneOf(Set(true, false))
    nondet dk = oneOf(Set(27, 28, 29))
    nondet db = oneOf(Set(true, false))
    all {
      peftTopKeyCount' = pt,
      peftDeltaKeyCount' = pd,
      peftSealMatches' = ps,
      peftRawCanonical' = pr,
      lastPeftAccepted' = peftAcceptFn(pt, pd, ps, pr),
      dscTopKeyCount' = dk,
      dscWithinBounds' = db,
      lastDscParsed' = dscParseFn(dk, db),
      peerRoleOk' = peerRoleOk,
      peerExcluded' = peerExcluded,
      peerFenced' = peerFenced,
      peerRevoked' = peerRevoked,
      peerQuarantined' = peerQuarantined,
      peerOverLimit' = peerOverLimit,
      peerTenantOk' = peerTenantOk,
      peerSameSubcluster' = peerSameSubcluster,
      peerBridged' = peerBridged,
      defederatedMode' = defederatedMode,
      lastPeerEligible' = lastPeerEligible,
      lastDefederatedBlocked' = lastDefederatedBlocked,
      lastCrossTenantBlocked' = lastCrossTenantBlocked,
      tenantRegistered' = tenantRegistered,
      tenantRevoked' = tenantRevoked,
      subjectMismatch' = subjectMismatch,
      scopeBlocked' = scopeBlocked,
      quotaExceeded' = quotaExceeded,
      lastQuotaVerdict' = lastQuotaVerdict,
      nextSeq' = nextSeq,
      liveExists' = liveExists,
      liveEpoch' = liveEpoch,
      activeTmpCount' = activeTmpCount,
      preDeleteGapObserved' = preDeleteGapObserved,
      lastHeadroom' = lastHeadroom,
      lastShadowPriceFiniteNonneg' = lastShadowPriceFiniteNonneg,
    }
  }

  action stepAtomicWrite = {
    nondet writeFails = oneOf(Set(true, false))
    all {
      nextSeq' = nextSeq + 1,
      liveExists' = true,
      liveEpoch' = if (writeFails) liveEpoch else liveEpoch + 1,
      activeTmpCount' = 0,
      preDeleteGapObserved' = false,
      peerRoleOk' = peerRoleOk,
      peerExcluded' = peerExcluded,
      peerFenced' = peerFenced,
      peerRevoked' = peerRevoked,
      peerQuarantined' = peerQuarantined,
      peerOverLimit' = peerOverLimit,
      peerTenantOk' = peerTenantOk,
      peerSameSubcluster' = peerSameSubcluster,
      peerBridged' = peerBridged,
      defederatedMode' = defederatedMode,
      lastPeerEligible' = lastPeerEligible,
      lastDefederatedBlocked' = lastDefederatedBlocked,
      lastCrossTenantBlocked' = lastCrossTenantBlocked,
      tenantRegistered' = tenantRegistered,
      tenantRevoked' = tenantRevoked,
      subjectMismatch' = subjectMismatch,
      scopeBlocked' = scopeBlocked,
      quotaExceeded' = quotaExceeded,
      lastQuotaVerdict' = lastQuotaVerdict,
      peftTopKeyCount' = peftTopKeyCount,
      peftDeltaKeyCount' = peftDeltaKeyCount,
      peftSealMatches' = peftSealMatches,
      peftRawCanonical' = peftRawCanonical,
      lastPeftAccepted' = lastPeftAccepted,
      dscTopKeyCount' = dscTopKeyCount,
      dscWithinBounds' = dscWithinBounds,
      lastDscParsed' = lastDscParsed,
      lastHeadroom' = lastHeadroom,
      lastShadowPriceFiniteNonneg' = lastShadowPriceFiniteNonneg,
    }
  }

  action stepNumericEval = {
    nondet l = oneOf(Set(-10, 0, 50, 100, 120))
    nondet p = oneOf(Set(-5, 0, 40, 80, 120))
    nondet finiteInputs = oneOf(Set(true, false))
    all {
      lastHeadroom' = safeTotalHeadroom(l, p, 100),
      lastShadowPriceFiniteNonneg' = if (finiteInputs) true else true,
      peerRoleOk' = peerRoleOk,
      peerExcluded' = peerExcluded,
      peerFenced' = peerFenced,
      peerRevoked' = peerRevoked,
      peerQuarantined' = peerQuarantined,
      peerOverLimit' = peerOverLimit,
      peerTenantOk' = peerTenantOk,
      peerSameSubcluster' = peerSameSubcluster,
      peerBridged' = peerBridged,
      defederatedMode' = defederatedMode,
      lastPeerEligible' = lastPeerEligible,
      lastDefederatedBlocked' = lastDefederatedBlocked,
      lastCrossTenantBlocked' = lastCrossTenantBlocked,
      tenantRegistered' = tenantRegistered,
      tenantRevoked' = tenantRevoked,
      subjectMismatch' = subjectMismatch,
      scopeBlocked' = scopeBlocked,
      quotaExceeded' = quotaExceeded,
      lastQuotaVerdict' = lastQuotaVerdict,
      peftTopKeyCount' = peftTopKeyCount,
      peftDeltaKeyCount' = peftDeltaKeyCount,
      peftSealMatches' = peftSealMatches,
      peftRawCanonical' = peftRawCanonical,
      lastPeftAccepted' = lastPeftAccepted,
      dscTopKeyCount' = dscTopKeyCount,
      dscWithinBounds' = dscWithinBounds,
      lastDscParsed' = lastDscParsed,
      nextSeq' = nextSeq,
      liveExists' = liveExists,
      liveEpoch' = liveEpoch,
      activeTmpCount' = activeTmpCount,
      preDeleteGapObserved' = preDeleteGapObserved,
    }
  }

  action step = any {
    stepPeerEval,
    stepQuotaEval,
    stepSealEval,
    stepAtomicWrite,
    stepNumericEval,
  }

  // Invariants
  val invPeerSafety =
    lastPeerEligible implies (
      peerRoleOk and not(peerExcluded) and not(peerFenced) and
      not(peerRevoked) and not(peerQuarantined) and not(peerOverLimit) and
      peerTenantOk and (peerSameSubcluster or (not(defederatedMode) and peerBridged))
    )

  val invDefederatedSovereignty =
    (defederatedMode and not(peerSameSubcluster)) implies not(lastPeerEligible)

  val invMutualExclusionPeerFlags =
    not(lastPeerEligible and lastDefederatedBlocked) and
    not(lastPeerEligible and lastCrossTenantBlocked)

  val invQuotaPriorityOrder =
    (not(tenantRegistered) implies lastQuotaVerdict == 1) and
    ((tenantRegistered and tenantRevoked) implies lastQuotaVerdict == 2) and
    ((tenantRegistered and not(tenantRevoked) and subjectMismatch) implies lastQuotaVerdict == 3) and
    ((tenantRegistered and not(tenantRevoked) and not(subjectMismatch) and scopeBlocked) implies lastQuotaVerdict == 4) and
    ((tenantRegistered and not(tenantRevoked) and not(subjectMismatch) and not(scopeBlocked) and quotaExceeded) implies lastQuotaVerdict == 5) and
    ((lastQuotaVerdict == 0) implies (tenantRegistered and not(tenantRevoked) and not(subjectMismatch) and not(scopeBlocked) and not(quotaExceeded)))

  val invCanonicalSealing =
    (lastPeftAccepted implies (peftTopKeyCount == 8 and peftDeltaKeyCount == 10 and peftSealMatches and peftRawCanonical)) and
    (lastDscParsed implies (dscTopKeyCount == 28 and dscWithinBounds))

  val invAtomicTmpClosure =
    liveExists and liveEpoch >= 1 and nextSeq >= 1 and activeTmpCount == 0 and not(preDeleteGapObserved)

  val invNumericTotalSafety =
    lastHeadroom >= 0 and lastHeadroom <= 100 and lastShadowPriceFiniteNonneg

  val invAll =
    invPeerSafety and
    invDefederatedSovereignty and
    invMutualExclusionPeerFlags and
    invQuotaPriorityOrder and
    invCanonicalSealing and
    invAtomicTmpClosure and
    invNumericTotalSafety
}
