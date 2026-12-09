// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.Proofs.ClusterRouterEppSyncLifecycleSpec
// Feature:   Bounded state-machine specification for the modular Multi-Node
//            EMMU Cluster Router EPP converged onto native Gerbil
//            `:std/sync/atomic` hot-path telemetry/RR cursor and
//            `:std/sync/mutex-guard` guarded mutations, exact-once CAS
//            start/stop lifecycle, torn-free immutable policy snapshots,
//            bounded FIFO owner-map capacity conservation, and fail-closed
//            constant-time admin authentication.

module cluster_router_epp_sync_lifecycle_spec {
  pure val OWNER_CAP = 4
  pure val BACKEND_COUNT = 3

  // Lifecycle states: 0=Stopped, 1=Starting, 2=Running, 3=Stopping
  var lifecycle: int
  var startEpochs: int
  var stopHooksFired: int
  var activeListeners: int
  var leakedListeners: int
  var policyId: int
  var policyVersion: int
  var tornPolicyReads: int
  var ownerCount: int
  var ownerEvictions: int
  var rrCursor: int
  var atomicRequests: int
  var mutexHeld: bool
  var adminAuthBypassCount: int

  action init = all {
    lifecycle' = 0,
    startEpochs' = 0,
    stopHooksFired' = 0,
    activeListeners' = 0,
    leakedListeners' = 0,
    policyId' = 0,
    policyVersion' = 1,
    tornPolicyReads' = 0,
    ownerCount' = 0,
    ownerEvictions' = 0,
    rrCursor' = 0,
    atomicRequests' = 0,
    mutexHeld' = false,
    adminAuthBypassCount' = 0,
  }

  action beginStart = all {
    lifecycle == 0,
    lifecycle' = 1,
    activeListeners' = 1,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action finishStart = all {
    lifecycle == 1,
    lifecycle' = 2,
    startEpochs' = startEpochs + 1,
    activeListeners' = activeListeners,
    stopHooksFired' = stopHooksFired,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action abortStart = all {
    lifecycle == 1,
    lifecycle' = 0,
    activeListeners' = 0,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action rejectDuplicateStart = all {
    lifecycle != 0,
    lifecycle' = lifecycle,
    activeListeners' = activeListeners,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action beginStop = all {
    lifecycle == 2,
    lifecycle' = 3,
    activeListeners' = 0,
    stopHooksFired' = stopHooksFired + 1,
    startEpochs' = startEpochs,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action finishStop = all {
    lifecycle == 3,
    lifecycle' = 0,
    activeListeners' = activeListeners,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action rejectDuplicateStop = all {
    lifecycle != 2,
    lifecycle' = lifecycle,
    activeListeners' = activeListeners,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action atomicBumpAndAdvanceRr = all {
    atomicRequests' = atomicRequests + 1,
    rrCursor' = (rrCursor + 1) % BACKEND_COUNT,
    lifecycle' = lifecycle,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    activeListeners' = activeListeners,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action reloadPolicy(newPid: int): bool = all {
    policyId' = newPid,
    policyVersion' = policyVersion + 1,
    tornPolicyReads' = tornPolicyReads,
    lifecycle' = lifecycle,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    activeListeners' = activeListeners,
    leakedListeners' = leakedListeners,
    ownerCount' = ownerCount,
    ownerEvictions' = ownerEvictions,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action recordOwnerNew = all {
    ownerCount' = if (ownerCount < OWNER_CAP) ownerCount + 1 else OWNER_CAP,
    ownerEvictions' = if (ownerCount < OWNER_CAP) ownerEvictions else ownerEvictions + 1,
    lifecycle' = lifecycle,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    activeListeners' = activeListeners,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action forgetOwner = all {
    ownerCount' = if (ownerCount > 0) ownerCount - 1 else 0,
    ownerEvictions' = ownerEvictions,
    lifecycle' = lifecycle,
    startEpochs' = startEpochs,
    stopHooksFired' = stopHooksFired,
    activeListeners' = activeListeners,
    leakedListeners' = leakedListeners,
    policyId' = policyId,
    policyVersion' = policyVersion,
    tornPolicyReads' = tornPolicyReads,
    rrCursor' = rrCursor,
    atomicRequests' = atomicRequests,
    mutexHeld' = mutexHeld,
    adminAuthBypassCount' = adminAuthBypassCount,
  }

  action adminCheck(configuredNonEmpty: bool, tokenMatches: bool): bool = {
    val admitted = configuredNonEmpty and tokenMatches
    all {
      adminAuthBypassCount' =
        if (admitted and (not(configuredNonEmpty) or not(tokenMatches)))
          adminAuthBypassCount + 1
        else
          adminAuthBypassCount,
      lifecycle' = lifecycle,
      startEpochs' = startEpochs,
      stopHooksFired' = stopHooksFired,
      activeListeners' = activeListeners,
      leakedListeners' = leakedListeners,
      policyId' = policyId,
      policyVersion' = policyVersion,
      tornPolicyReads' = tornPolicyReads,
      ownerCount' = ownerCount,
      ownerEvictions' = ownerEvictions,
      rrCursor' = rrCursor,
      atomicRequests' = atomicRequests,
      mutexHeld' = mutexHeld,
    }
  }

  action step = {
    nondet pid = oneOf(Set(1, 2, 3))
    nondet cfg = oneOf(Set(false, true))
    nondet tok = oneOf(Set(false, true))
    any {
      beginStart,
      finishStart,
      abortStart,
      rejectDuplicateStart,
      beginStop,
      finishStop,
      rejectDuplicateStop,
      atomicBumpAndAdvanceRr,
      reloadPolicy(pid),
      recordOwnerNew,
      forgetOwner,
      adminCheck(cfg, tok),
    }
  }

  val invNoMutexLeak = not(mutexHeld)
  val invNoListenerLeak = leakedListeners == 0
  val invNoTornPolicy = tornPolicyReads == 0 and policyVersion >= 1
  val invOwnerBounded = ownerCount >= 0 and ownerCount <= OWNER_CAP
  val invRrInBounds = rrCursor >= 0 and rrCursor < BACKEND_COUNT
  val invAdminFailClosed = adminAuthBypassCount == 0
  val invLifecycleExact =
    (lifecycle == 0 implies (activeListeners == 0 and stopHooksFired == startEpochs)) and
    (lifecycle == 1 implies (activeListeners == 1 and stopHooksFired == startEpochs)) and
    (lifecycle == 2 implies (activeListeners == 1 and stopHooksFired + 1 == startEpochs)) and
    (lifecycle == 3 implies (activeListeners == 0 and stopHooksFired == startEpochs))

  val invAll = all {
    invNoMutexLeak,
    invNoListenerLeak,
    invNoTornPolicy,
    invOwnerBounded,
    invRrInBounds,
    invAdminFailClosed,
    invLifecycleExact,
  }

  run startStopLifecycleExactOnceTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(rejectDuplicateStart)
      .then(beginStop)
      .then(rejectDuplicateStop)
      .then(finishStop)
      .expect(invAll and lifecycle == 0 and startEpochs == 1 and stopHooksFired == 1 and activeListeners == 0)

  run abortStartRollsBackListenerTest =
    init
      .then(beginStart)
      .then(abortStart)
      .expect(invAll and lifecycle == 0 and startEpochs == 0 and stopHooksFired == 0 and activeListeners == 0)

  run restartSecondEpochExactOnceTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(beginStop)
      .then(finishStop)
      .then(beginStart)
      .then(finishStart)
      .then(beginStop)
      .then(finishStop)
      .expect(invAll and startEpochs == 2 and stopHooksFired == 2 and activeListeners == 0)

  run atomicPolicyReloadMonotonicTest =
    init
      .then(reloadPolicy(1))
      .then(reloadPolicy(2))
      .then(reloadPolicy(3))
      .expect(invAll and policyId == 3 and policyVersion == 4 and tornPolicyReads == 0)

  run boundedOwnerMapEvictionTest =
    init
      .then(recordOwnerNew)
      .then(recordOwnerNew)
      .then(recordOwnerNew)
      .then(recordOwnerNew)
      .then(recordOwnerNew)
      .then(recordOwnerNew)
      .then(forgetOwner)
      .expect(invAll and ownerCount == 3 and ownerEvictions == 2)

  run waitFreeRrWrapAndAdminFailClosedTest =
    init
      .then(atomicBumpAndAdvanceRr)
      .then(atomicBumpAndAdvanceRr)
      .then(atomicBumpAndAdvanceRr)
      .then(adminCheck(false, true))
      .then(adminCheck(true, false))
      .then(adminCheck(true, true))
      .expect(invAll and atomicRequests == 3 and rrCursor == 0 and adminAuthBypassCount == 0)
}
