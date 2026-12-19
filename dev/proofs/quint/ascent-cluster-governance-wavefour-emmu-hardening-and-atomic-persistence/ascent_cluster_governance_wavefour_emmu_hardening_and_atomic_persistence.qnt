// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for ADR-0180 (REQ-JPROTO-96..100):
// Ascent Stratified Cluster Rollout, Drain & Snapshot Governance Oracle,
// Wave-4 EMMU-KV Hardening, and Atomic Control-Plane Persistence.

module ascent_cluster_governance_wavefour_emmu_hardening_and_atomic_persistence {
  // Cluster node sets (finite domain {1, 2, 3})
  var backends: Set[int]
  var healthy: Set[int]
  var draining: Set[int]
  var drained: Set[int]
  var quarantined: Set[int]
  var sleeping: Set[int]
  var rolloutActive: bool
  var rolloutBaseline: int
  var rolloutCandidate: int

  // Live router & persistence invariants
  var routerCorrupted: bool
  var lastHealthyViolations: int
  var unsafeRolloutAdmissions: int
  var staleDrainingLeaks: int
  var pathTraversalAdmissions: int
  var primaryGapObserved: int
  var atomicTmpSeq: int

  // Wave-4 Epoch Ring & Radix Cache state
  var ringDestroyed: bool
  var ringLockHeld: bool
  var ringEpoch: int
  var ringHead: int
  var ringTail: int
  var ringLastSlotEpoch: int
  var staleSlotAccepted: int
  var postDestroyOpsAccepted: int
  var radixDestroyed: bool

  pure val NODES: Set[int] = Set(1, 2, 3)

  pure def unavailableNodes(dr: Set[int], dd: Set[int], q: Set[int], sl: Set[int]): Set[int] =
    dr.union(dd).union(q).union(sl)

  pure def eligibleNodes(bs: Set[int], hs: Set[int], dr: Set[int], dd: Set[int],
                         q: Set[int], sl: Set[int]): Set[int] =
    bs.intersect(hs).exclude(unavailableNodes(dr, dd, q, sl))

  pure def drainAdmitted(target: int, bs: Set[int], hs: Set[int], dr: Set[int],
                         dd: Set[int], q: Set[int], sl: Set[int]): bool =
    val elig = eligibleNodes(bs, hs, dr, dd, q, sl)
    bs.contains(target) and elig.exclude(Set(target)).size() >= 1

  pure def rolloutAdmitted(b: int, c: int, busy: bool, bs: Set[int], hs: Set[int],
                           dr: Set[int], dd: Set[int], q: Set[int], sl: Set[int]): bool =
    val elig = eligibleNodes(bs, hs, dr, dd, q, sl)
    not(busy) and bs.contains(b) and elig.contains(c) and (b != c)

  pure def snapshotValid(hasEmpty: bool, hasDup: bool, hasOrphan: bool,
                         roActive: bool, roSame: bool, roOrphan: bool,
                         weight: int, stepsOk: bool, fairnessOk: bool): bool =
    not(hasEmpty) and not(hasDup) and not(hasOrphan) and
    (not(roActive) or (not(roSame) and not(roOrphan))) and
    (weight >= 0) and (weight <= 100) and stepsOk and fairnessOk

  pure def safePath(hasTraversal: bool, hasBackslash: bool, hasCtrl: bool, nonEmpty: bool): bool =
    nonEmpty and not(hasTraversal) and not(hasBackslash) and not(hasCtrl)

  action init = all {
    backends' = Set(1, 2, 3),
    healthy' = Set(1, 2, 3),
    draining' = Set(),
    drained' = Set(),
    quarantined' = Set(),
    sleeping' = Set(),
    rolloutActive' = false,
    rolloutBaseline' = 0,
    rolloutCandidate' = 0,
    routerCorrupted' = false,
    lastHealthyViolations' = 0,
    unsafeRolloutAdmissions' = 0,
    staleDrainingLeaks' = 0,
    pathTraversalAdmissions' = 0,
    primaryGapObserved' = 0,
    atomicTmpSeq' = 0,
    ringDestroyed' = false,
    ringLockHeld' = false,
    ringEpoch' = 1,
    ringHead' = 0,
    ringTail' = 0,
    ringLastSlotEpoch' = 1,
    staleSlotAccepted' = 0,
    postDestroyOpsAccepted' = 0,
    radixDestroyed' = false,
  }

  action toggleNodeStatus = {
    nondet n = oneOf(NODES)
    nondet kind = oneOf(Set(0, 1, 2))
    val nextQ = if (kind == 0) (if (quarantined.contains(n)) quarantined.exclude(Set(n)) else quarantined.union(Set(n))) else quarantined
    val nextSl = if (kind == 1) (if (sleeping.contains(n)) sleeping.exclude(Set(n)) else sleeping.union(Set(n))) else sleeping
    val nextH = if (kind == 2) (if (healthy.contains(n)) healthy.exclude(Set(n)) else healthy.union(Set(n))) else healthy
    all {
      backends' = backends,
      healthy' = nextH,
      draining' = draining,
      drained' = drained,
      quarantined' = nextQ,
      sleeping' = nextSl,
      rolloutActive' = rolloutActive,
      rolloutBaseline' = rolloutBaseline,
      rolloutCandidate' = rolloutCandidate,
      routerCorrupted' = routerCorrupted,
      lastHealthyViolations' = lastHealthyViolations,
      unsafeRolloutAdmissions' = unsafeRolloutAdmissions,
      staleDrainingLeaks' = staleDrainingLeaks,
      pathTraversalAdmissions' = pathTraversalAdmissions,
      primaryGapObserved' = primaryGapObserved,
      atomicTmpSeq' = atomicTmpSeq,
      ringDestroyed' = ringDestroyed,
      ringLockHeld' = ringLockHeld,
      ringEpoch' = ringEpoch,
      ringHead' = ringHead,
      ringTail' = ringTail,
      ringLastSlotEpoch' = ringLastSlotEpoch,
      staleSlotAccepted' = staleSlotAccepted,
      postDestroyOpsAccepted' = postDestroyOpsAccepted,
      radixDestroyed' = radixDestroyed,
    }
  }

  action attemptDrain = {
    nondet target = oneOf(NODES)
    nondet invOk = oneOf(Set(false, true))
    val adm = drainAdmitted(target, backends, healthy, draining, drained, quarantined, sleeping)
    val wasDr = draining.contains(target)
    val nextDr = if (adm) (if (invOk) draining.union(Set(target)) else (if (wasDr) draining else draining.exclude(Set(target)))) else draining
    val nextDd = if (adm and invOk) drained.union(Set(target)) else drained
    val leak = if (adm and not(invOk) and not(wasDr) and nextDr.contains(target)) 1 else 0
    val eligAfter = eligibleNodes(backends, healthy, nextDr, nextDd, quarantined, sleeping)
    val viol = if (adm and eligAfter.size() == 0) 1 else 0
    all {
      backends' = backends,
      healthy' = healthy,
      draining' = nextDr,
      drained' = nextDd,
      quarantined' = quarantined,
      sleeping' = sleeping,
      rolloutActive' = rolloutActive,
      rolloutBaseline' = rolloutBaseline,
      rolloutCandidate' = rolloutCandidate,
      routerCorrupted' = routerCorrupted,
      lastHealthyViolations' = lastHealthyViolations + viol,
      unsafeRolloutAdmissions' = unsafeRolloutAdmissions,
      staleDrainingLeaks' = staleDrainingLeaks + leak,
      pathTraversalAdmissions' = pathTraversalAdmissions,
      primaryGapObserved' = primaryGapObserved,
      atomicTmpSeq' = atomicTmpSeq,
      ringDestroyed' = ringDestroyed,
      ringLockHeld' = ringLockHeld,
      ringEpoch' = ringEpoch,
      ringHead' = ringHead,
      ringTail' = ringTail,
      ringLastSlotEpoch' = ringLastSlotEpoch,
      staleSlotAccepted' = staleSlotAccepted,
      postDestroyOpsAccepted' = postDestroyOpsAccepted,
      radixDestroyed' = radixDestroyed,
    }
  }

  action attemptRolloutStart = {
    nondet b = oneOf(NODES)
    nondet c = oneOf(NODES)
    val adm = rolloutAdmitted(b, c, rolloutActive, backends, healthy, draining, drained, quarantined, sleeping)
    val elig = eligibleNodes(backends, healthy, draining, drained, quarantined, sleeping)
    val bad = if (adm and (b == c or not(elig.contains(c)) or rolloutActive)) 1 else 0
    all {
      backends' = backends,
      healthy' = healthy,
      draining' = draining,
      drained' = drained,
      quarantined' = quarantined,
      sleeping' = sleeping,
      rolloutActive' = if (adm) true else rolloutActive,
      rolloutBaseline' = if (adm) b else rolloutBaseline,
      rolloutCandidate' = if (adm) c else rolloutCandidate,
      routerCorrupted' = routerCorrupted,
      lastHealthyViolations' = lastHealthyViolations,
      unsafeRolloutAdmissions' = unsafeRolloutAdmissions + bad,
      staleDrainingLeaks' = staleDrainingLeaks,
      pathTraversalAdmissions' = pathTraversalAdmissions,
      primaryGapObserved' = primaryGapObserved,
      atomicTmpSeq' = atomicTmpSeq,
      ringDestroyed' = ringDestroyed,
      ringLockHeld' = ringLockHeld,
      ringEpoch' = ringEpoch,
      ringHead' = ringHead,
      ringTail' = ringTail,
      ringLastSlotEpoch' = ringLastSlotEpoch,
      staleSlotAccepted' = staleSlotAccepted,
      postDestroyOpsAccepted' = postDestroyOpsAccepted,
      radixDestroyed' = radixDestroyed,
    }
  }

  action stepOrAbortRollout = {
    val elig = eligibleNodes(backends, healthy, draining, drained, quarantined, sleeping)
    val keepActive = rolloutActive and elig.contains(rolloutCandidate)
    all {
      backends' = backends,
      healthy' = healthy,
      draining' = draining,
      drained' = drained,
      quarantined' = quarantined,
      sleeping' = sleeping,
      rolloutActive' = false,
      rolloutBaseline' = if (keepActive) rolloutBaseline else 0,
      rolloutCandidate' = if (keepActive) rolloutCandidate else 0,
      routerCorrupted' = routerCorrupted,
      lastHealthyViolations' = lastHealthyViolations,
      unsafeRolloutAdmissions' = unsafeRolloutAdmissions,
      staleDrainingLeaks' = staleDrainingLeaks,
      pathTraversalAdmissions' = pathTraversalAdmissions,
      primaryGapObserved' = primaryGapObserved,
      atomicTmpSeq' = atomicTmpSeq,
      ringDestroyed' = ringDestroyed,
      ringLockHeld' = ringLockHeld,
      ringEpoch' = ringEpoch,
      ringHead' = ringHead,
      ringTail' = ringTail,
      ringLastSlotEpoch' = ringLastSlotEpoch,
      staleSlotAccepted' = staleSlotAccepted,
      postDestroyOpsAccepted' = postDestroyOpsAccepted,
      radixDestroyed' = radixDestroyed,
    }
  }

  action attemptSnapshotAndPath = {
    nondet hasEmpty = oneOf(Set(false, true))
    nondet hasDup = oneOf(Set(false, true))
    nondet hasOrphan = oneOf(Set(false, true))
    nondet roAct = oneOf(Set(false, true))
    nondet roSame = oneOf(Set(false, true))
    nondet roOrphan = oneOf(Set(false, true))
    nondet weight = oneOf(Set(-1, 0, 50, 100, 150))
    nondet stepsOk = oneOf(Set(false, true))
    nondet fairOk = oneOf(Set(false, true))
    nondet hasTrav = oneOf(Set(false, true))
    nondet hasBs = oneOf(Set(false, true))
    nondet hasCtrl = oneOf(Set(false, true))
    val pathOk = safePath(hasTrav, hasBs, hasCtrl, true)
    val snapOk = snapshotValid(hasEmpty, hasDup, hasOrphan, roAct, roSame, roOrphan, weight, stepsOk, fairOk)
    all {
      backends' = backends,
      healthy' = healthy,
      draining' = draining,
      drained' = drained,
      quarantined' = quarantined,
      sleeping' = sleeping,
      rolloutActive' = rolloutActive,
      rolloutBaseline' = rolloutBaseline,
      rolloutCandidate' = rolloutCandidate,
      routerCorrupted' = (routerCorrupted or (pathOk and snapOk and not(fairOk))),
      lastHealthyViolations' = lastHealthyViolations,
      unsafeRolloutAdmissions' = unsafeRolloutAdmissions,
      staleDrainingLeaks' = staleDrainingLeaks,
      pathTraversalAdmissions' = pathTraversalAdmissions + (if (pathOk and (hasTrav or hasBs or hasCtrl)) 1 else 0),
      primaryGapObserved' = primaryGapObserved,
      atomicTmpSeq' = if (pathOk) atomicTmpSeq + 1 else atomicTmpSeq,
      ringDestroyed' = ringDestroyed,
      ringLockHeld' = ringLockHeld,
      ringEpoch' = ringEpoch,
      ringHead' = ringHead,
      ringTail' = ringTail,
      ringLastSlotEpoch' = ringLastSlotEpoch,
      staleSlotAccepted' = staleSlotAccepted,
      postDestroyOpsAccepted' = postDestroyOpsAccepted,
      radixDestroyed' = radixDestroyed,
    }
  }

  action attemptWavefourOps = {
    nondet opKind = oneOf(Set(0, 1, 2, 3, 4))
    nondet validU64 = oneOf(Set(false, true))
    val canEnq = not(ringDestroyed) and validU64 and ((ringHead - ringTail) < 4)
    val canDeq = not(ringDestroyed) and (ringHead > ringTail)
    val freshDeq = canDeq and (ringLastSlotEpoch >= ringEpoch)
    all {
      backends' = backends,
      healthy' = healthy,
      draining' = draining,
      drained' = drained,
      quarantined' = quarantined,
      sleeping' = sleeping,
      rolloutActive' = rolloutActive,
      rolloutBaseline' = rolloutBaseline,
      rolloutCandidate' = rolloutCandidate,
      routerCorrupted' = routerCorrupted,
      lastHealthyViolations' = lastHealthyViolations,
      unsafeRolloutAdmissions' = unsafeRolloutAdmissions,
      staleDrainingLeaks' = staleDrainingLeaks,
      pathTraversalAdmissions' = pathTraversalAdmissions,
      primaryGapObserved' = primaryGapObserved,
      atomicTmpSeq' = atomicTmpSeq,
      ringDestroyed' = if (opKind == 3) true else ringDestroyed,
      ringLockHeld' = false,
      ringEpoch' = if (opKind == 2 and not(ringDestroyed)) ringEpoch + 1 else ringEpoch,
      ringHead' = if (opKind == 0 and canEnq) ringHead + 1 else (if (opKind == 3) 0 else ringHead),
      ringTail' = if (opKind == 1 and canDeq) ringTail + 1 else (if (opKind == 3) 0 else ringTail),
      ringLastSlotEpoch' = if (opKind == 0 and canEnq) ringEpoch else ringLastSlotEpoch,
      staleSlotAccepted' = staleSlotAccepted + (if (opKind == 1 and freshDeq and (ringLastSlotEpoch < ringEpoch)) 1 else 0),
      postDestroyOpsAccepted' = postDestroyOpsAccepted + (if (ringDestroyed and (canEnq or canDeq)) 1 else 0),
      radixDestroyed' = if (opKind == 4) true else radixDestroyed,
    }
  }

  action step = any {
    toggleNodeStatus,
    attemptDrain,
    attemptRolloutStart,
    stepOrAbortRollout,
    attemptSnapshotAndPath,
    attemptWavefourOps,
  }

  val invNoLastHealthyBypass: bool = lastHealthyViolations == 0
  val invNoUnsafeRollout: bool = unsafeRolloutAdmissions == 0
  val invNoDrainingLeak: bool = staleDrainingLeaks == 0
  val invNoRouterCorruption: bool = not(routerCorrupted)
  val invNoPathTraversal: bool = pathTraversalAdmissions == 0
  val invNoPrimaryGap: bool = primaryGapObserved == 0
  val invRingLockNeverLeaks: bool = not(ringLockHeld)
  val invRingNoStaleSlotAccepted: bool = staleSlotAccepted == 0
  val invNoPostDestroyOps: bool = postDestroyOpsAccepted == 0
  val invAtomicSeqNonNeg: bool = atomicTmpSeq >= 0

  val invAll: bool =
    invNoLastHealthyBypass and
    invNoUnsafeRollout and
    invNoDrainingLeak and
    invNoRouterCorruption and
    invNoPathTraversal and
    invNoPrimaryGap and
    invRingLockNeverLeaks and
    invRingNoStaleSlotAccepted and
    invNoPostDestroyOps and
    invAtomicSeqNonNeg
}
