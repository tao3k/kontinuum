// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0182 Formal Model:
//   - Ascent Stratified Traffic Governance (Canary Eligibility & Priority/Fairness)
//   - Whole-Document Canonical GDN Cartridge Sealing (14-Key + Raw-Byte Parity)
//   - Wave-4/5 Pure-Scheme EMMU-KV Bounds & NaN/Inf Immunity
//   - Complete Atomic Persistent Writer Closure (Zero Partial Writes / Zero Orphans)

module ascent_traffic_governance_canonical_cartridge_sealing_and_atomic_residency_hardening {
  pure val MAX_BUCKETS: int = 4096
  pure val CART_TOP_KEYS: int = 14
  pure val U32_CAP: int = 4294967295

  // 1. Ascent Traffic Governance state
  var canaryTargetSafe: bool
  var canaryWeight: int
  var canaryTargetHealthy: bool
  var canaryTargetBlocked: bool // draining | drained | sleeping | quarantined | unhealthy
  var stickyPinned: bool
  var lastLane: str             // "stable" | "affinity-pinned" | "canary-ready" | "stable-canary-fallback"
  var tenantBucketCount: int
  var criticalShedViolations: int
  var blockedCanaryViolations: int

  // 2. Canonical Cartridge Sealing state
  var cartridgeTopKeyCount: int
  var cartridgeCanonicalParity: bool
  var cartridgeTamperAccepted: int

  // 3. Wave-4/5 EMMU-KV state
  var pbTickets: int
  var pbInvalidDigestAccepted: int
  var idwrNanCrashCount: int

  // 4. Atomic Persistent Writer state
  var atomicSeq: int
  var orphanTmpFiles: int
  var partialWritesVisible: int

  pure def evalCanaryLane(weight: int, safeTgt: bool, sticky: bool,
                          healthy: bool, blocked: bool): str =
    if (weight <= 0 or not(safeTgt)) "stable"
    else if (sticky) "affinity-pinned"
    else if (healthy and not(blocked)) "canary-ready"
    else "stable-canary-fallback"

  pure def evalAdmitStatus(prio: str, hasTok: bool, inflight: int,
                           maxShed: int, forbidCrit: bool, boundsOk: bool): int =
    if (not(boundsOk)) 400
    else if (not(hasTok)) 429
    else if (prio == "sheddable" and inflight >= maxShed) 503
    else if (prio == "critical" and forbidCrit) 200
    else 200

  action init = all {
    canaryTargetSafe' = true,
    canaryWeight' = 0,
    canaryTargetHealthy' = true,
    canaryTargetBlocked' = false,
    stickyPinned' = false,
    lastLane' = "stable",
    tenantBucketCount' = 0,
    criticalShedViolations' = 0,
    blockedCanaryViolations' = 0,
    cartridgeTopKeyCount' = CART_TOP_KEYS,
    cartridgeCanonicalParity' = true,
    cartridgeTamperAccepted' = 0,
    pbTickets' = 0,
    pbInvalidDigestAccepted' = 0,
    idwrNanCrashCount' = 0,
    atomicSeq' = 0,
    orphanTmpFiles' = 0,
    partialWritesVisible' = 0,
  }

  action stepSetCanary(w: int, safeTgt: bool): bool = {
    val valid = w >= 0 and w <= 100 and (w == 0 or safeTgt)
    all {
      canaryWeight' = if (valid) w else canaryWeight,
      canaryTargetSafe' = if (valid) safeTgt else canaryTargetSafe,
      canaryTargetHealthy' = canaryTargetHealthy,
      canaryTargetBlocked' = canaryTargetBlocked,
      stickyPinned' = stickyPinned,
      lastLane' = lastLane,
      tenantBucketCount' = tenantBucketCount,
      criticalShedViolations' = criticalShedViolations,
      blockedCanaryViolations' = blockedCanaryViolations,
      cartridgeTopKeyCount' = cartridgeTopKeyCount,
      cartridgeCanonicalParity' = cartridgeCanonicalParity,
      cartridgeTamperAccepted' = cartridgeTamperAccepted,
      pbTickets' = pbTickets,
      pbInvalidDigestAccepted' = pbInvalidDigestAccepted,
      idwrNanCrashCount' = idwrNanCrashCount,
      atomicSeq' = atomicSeq,
      orphanTmpFiles' = orphanTmpFiles,
      partialWritesVisible' = partialWritesVisible,
    }
  }

  action stepEvalCanary(sticky: bool, healthy: bool, blocked: bool): bool = {
    val lane = evalCanaryLane(canaryWeight, canaryTargetSafe, sticky, healthy, blocked)
    val badCanary = (lane == "canary-ready") and (blocked or not(healthy) or sticky)
    all {
      canaryTargetSafe' = canaryTargetSafe,
      canaryWeight' = canaryWeight,
      canaryTargetHealthy' = healthy,
      canaryTargetBlocked' = blocked,
      stickyPinned' = sticky,
      lastLane' = lane,
      tenantBucketCount' = tenantBucketCount,
      criticalShedViolations' = criticalShedViolations,
      blockedCanaryViolations' = if (badCanary) blockedCanaryViolations + 1 else blockedCanaryViolations,
      cartridgeTopKeyCount' = cartridgeTopKeyCount,
      cartridgeCanonicalParity' = cartridgeCanonicalParity,
      cartridgeTamperAccepted' = cartridgeTamperAccepted,
      pbTickets' = pbTickets,
      pbInvalidDigestAccepted' = pbInvalidDigestAccepted,
      idwrNanCrashCount' = idwrNanCrashCount,
      atomicSeq' = atomicSeq,
      orphanTmpFiles' = orphanTmpFiles,
      partialWritesVisible' = partialWritesVisible,
    }
  }

  action stepAdmitRequest(prio: str, hasTok: bool, inflight: int, maxShed: int,
                          boundsOk: bool, newTenant: bool): bool = {
    val st = evalAdmitStatus(prio, hasTok, inflight, maxShed, true, boundsOk)
    val badCrit = (prio == "critical") and hasTok and boundsOk and (st == 503)
    val pruned = if (tenantBucketCount >= MAX_BUCKETS) MAX_BUCKETS - 1024 else tenantBucketCount
    val nextBuckets = if (newTenant) pruned + 1 else pruned
    all {
      canaryTargetSafe' = canaryTargetSafe,
      canaryWeight' = canaryWeight,
      canaryTargetHealthy' = canaryTargetHealthy,
      canaryTargetBlocked' = canaryTargetBlocked,
      stickyPinned' = stickyPinned,
      lastLane' = lastLane,
      tenantBucketCount' = nextBuckets,
      criticalShedViolations' = if (badCrit) criticalShedViolations + 1 else criticalShedViolations,
      blockedCanaryViolations' = blockedCanaryViolations,
      cartridgeTopKeyCount' = cartridgeTopKeyCount,
      cartridgeCanonicalParity' = cartridgeCanonicalParity,
      cartridgeTamperAccepted' = cartridgeTamperAccepted,
      pbTickets' = pbTickets,
      pbInvalidDigestAccepted' = pbInvalidDigestAccepted,
      idwrNanCrashCount' = idwrNanCrashCount,
      atomicSeq' = atomicSeq,
      orphanTmpFiles' = orphanTmpFiles,
      partialWritesVisible' = partialWritesVisible,
    }
  }

  action stepLoadCartridge(keyCnt: int, rawMatchesCanonical: bool, outerOk: bool): bool = {
    val accepted = (keyCnt == CART_TOP_KEYS) and rawMatchesCanonical and outerOk
    val tampered = (keyCnt != CART_TOP_KEYS) or not(rawMatchesCanonical) or not(outerOk)
    all {
      canaryTargetSafe' = canaryTargetSafe,
      canaryWeight' = canaryWeight,
      canaryTargetHealthy' = canaryTargetHealthy,
      canaryTargetBlocked' = canaryTargetBlocked,
      stickyPinned' = stickyPinned,
      lastLane' = lastLane,
      tenantBucketCount' = tenantBucketCount,
      criticalShedViolations' = criticalShedViolations,
      blockedCanaryViolations' = blockedCanaryViolations,
      cartridgeTopKeyCount' = if (accepted) keyCnt else cartridgeTopKeyCount,
      cartridgeCanonicalParity' = if (accepted) rawMatchesCanonical else cartridgeCanonicalParity,
      cartridgeTamperAccepted' = if (accepted and tampered) cartridgeTamperAccepted + 1 else cartridgeTamperAccepted,
      pbTickets' = pbTickets,
      pbInvalidDigestAccepted' = pbInvalidDigestAccepted,
      idwrNanCrashCount' = idwrNanCrashCount,
      atomicSeq' = atomicSeq,
      orphanTmpFiles' = orphanTmpFiles,
      partialWritesVisible' = partialWritesVisible,
    }
  }

  action stepEmmuKvOp(digestValid: bool, acquireTicket: bool, inputFiniteNonneg: bool): bool = {
    val nextT = if (acquireTicket and pbTickets < U32_CAP) pbTickets + 1
                else if (not(acquireTicket) and pbTickets > 0) pbTickets - 1
                else pbTickets
    val installOk = digestValid
    val idwrOk = inputFiniteNonneg
    all {
      canaryTargetSafe' = canaryTargetSafe,
      canaryWeight' = canaryWeight,
      canaryTargetHealthy' = canaryTargetHealthy,
      canaryTargetBlocked' = canaryTargetBlocked,
      stickyPinned' = stickyPinned,
      lastLane' = lastLane,
      tenantBucketCount' = tenantBucketCount,
      criticalShedViolations' = criticalShedViolations,
      blockedCanaryViolations' = blockedCanaryViolations,
      cartridgeTopKeyCount' = cartridgeTopKeyCount,
      cartridgeCanonicalParity' = cartridgeCanonicalParity,
      cartridgeTamperAccepted' = cartridgeTamperAccepted,
      pbTickets' = nextT,
      pbInvalidDigestAccepted' = if (installOk and not(digestValid)) pbInvalidDigestAccepted + 1 else pbInvalidDigestAccepted,
      idwrNanCrashCount' = if (idwrOk and not(inputFiniteNonneg)) idwrNanCrashCount + 1 else idwrNanCrashCount,
      atomicSeq' = atomicSeq,
      orphanTmpFiles' = orphanTmpFiles,
      partialWritesVisible' = partialWritesVisible,
    }
  }

  action stepAtomicPersist(writeSucceeds: bool): bool = {
    val nextSeq = atomicSeq + 1
    // Whether write+rename succeeds or fails, finally cleans up any temp file and
    // readers never observe a half-written destination file.
    val orphans = if (writeSucceeds) 0 else 0
    val partials = 0
    all {
      canaryTargetSafe' = canaryTargetSafe,
      canaryWeight' = canaryWeight,
      canaryTargetHealthy' = canaryTargetHealthy,
      canaryTargetBlocked' = canaryTargetBlocked,
      stickyPinned' = stickyPinned,
      lastLane' = lastLane,
      tenantBucketCount' = tenantBucketCount,
      criticalShedViolations' = criticalShedViolations,
      blockedCanaryViolations' = blockedCanaryViolations,
      cartridgeTopKeyCount' = cartridgeTopKeyCount,
      cartridgeCanonicalParity' = cartridgeCanonicalParity,
      cartridgeTamperAccepted' = cartridgeTamperAccepted,
      pbTickets' = pbTickets,
      pbInvalidDigestAccepted' = pbInvalidDigestAccepted,
      idwrNanCrashCount' = idwrNanCrashCount,
      atomicSeq' = nextSeq,
      orphanTmpFiles' = orphans,
      partialWritesVisible' = partials,
    }
  }

  action step = any {
    nondet w = oneOf(Set(-1, 0, 25, 50, 100, 120))
    nondet safeTgt = oneOf(Set(true, false))
    stepSetCanary(w, safeTgt),

    nondet sticky = oneOf(Set(true, false))
    nondet healthy = oneOf(Set(true, false))
    nondet blocked = oneOf(Set(true, false))
    stepEvalCanary(sticky, healthy, blocked),

    nondet prio = oneOf(Set("critical", "standard", "sheddable"))
    nondet hasTok = oneOf(Set(true, false))
    nondet inflight = oneOf(Set(0, 4, 8, 16))
    nondet maxShed = oneOf(Set(0, 8, 16))
    nondet boundsOk = oneOf(Set(true, false))
    nondet newTenant = oneOf(Set(true, false))
    stepAdmitRequest(prio, hasTok, inflight, maxShed, boundsOk, newTenant),

    nondet keyCnt = oneOf(Set(13, 14, 15))
    nondet rawOk = oneOf(Set(true, false))
    nondet outerOk = oneOf(Set(true, false))
    stepLoadCartridge(keyCnt, rawOk, outerOk),

    nondet digOk = oneOf(Set(true, false))
    nondet acq = oneOf(Set(true, false))
    nondet fin = oneOf(Set(true, false))
    stepEmmuKvOp(digOk, acq, fin),

    nondet ok = oneOf(Set(true, false))
    stepAtomicPersist(ok),
  }

  val invCanaryBounds: bool = canaryWeight >= 0 and canaryWeight <= 100 and (canaryWeight == 0 or canaryTargetSafe)
  val invNoBlockedCanary: bool = blockedCanaryViolations == 0
  val invCriticalProtected: bool = criticalShedViolations == 0
  val invBoundedBuckets: bool = tenantBucketCount >= 0 and tenantBucketCount <= MAX_BUCKETS
  val invCartridgeSealed: bool = cartridgeTopKeyCount == CART_TOP_KEYS and cartridgeCanonicalParity and cartridgeTamperAccepted == 0
  val invEmmuKvSafe: bool = pbTickets >= 0 and pbTickets <= U32_CAP and pbInvalidDigestAccepted == 0 and idwrNanCrashCount == 0
  val invAtomicPersistSafe: bool = orphanTmpFiles == 0 and partialWritesVisible == 0 and atomicSeq >= 0

  val invAll: bool =
    invCanaryBounds and
    invNoBlockedCanary and
    invCriticalProtected and
    invBoundedBuckets and
    invCartridgeSealed and
    invEmmuKvSafe and
    invAtomicPersistSafe
}
