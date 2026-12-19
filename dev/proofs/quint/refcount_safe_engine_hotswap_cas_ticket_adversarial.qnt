// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/EngineHotswapCasTicketSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Refcount-Safe Engine Hotswap.

module refcount_safe_engine_hotswap_cas_ticket_adversarial {
  import refcount_safe_engine_hotswap_cas_ticket_spec.* from "./refcount_safe_engine_hotswap_cas_ticket_spec"

  action bugUnpinnedSubmitUaf: bool = all {
    (reclaimedIds.size() > 0),
    uafFaults' = (uafFaults + 1),
    plans' = plans, activePlanId' = activePlanId, nextPlanId' = nextPlanId, destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId,
    inflight' = inflight, plansCreated' = plansCreated, plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds, expectedDagVer' = expectedDagVer, expectedBcVer' = expectedBcVer,
    doubleAwaitFaults' = doubleAwaitFaults, resurrectionFaults' = resurrectionFaults, lostUpdateFaults' = lostUpdateFaults,
  }

  action bugNonAtomicDoubleAwait(tid: int): bool = all {
    tickets.keys().contains(tid),
    (tickets.get(tid).status == 2),
    inflight' = (inflight - 1),
    doubleAwaitFaults' = (doubleAwaitFaults + 1),
    plans' = plans, activePlanId' = activePlanId, nextPlanId' = nextPlanId, destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId,
    plansCreated' = plansCreated, plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds, expectedDagVer' = expectedDagVer, expectedBcVer' = expectedBcVer, uafFaults' = uafFaults,
    resurrectionFaults' = resurrectionFaults, lostUpdateFaults' = lostUpdateFaults,
  }

  action bugPostDestroyResurrection: bool = all {
    destroyed,
    activePlanId' = nextPlanId,
    nextPlanId' = (nextPlanId + 1),
    resurrectionFaults' = (resurrectionFaults + 1),
    plans' = plans, destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId, inflight' = inflight, plansCreated' = plansCreated,
    plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds, expectedDagVer' = expectedDagVer, expectedBcVer' = expectedBcVer, uafFaults' = uafFaults, doubleAwaitFaults' = doubleAwaitFaults,
    lostUpdateFaults' = lostUpdateFaults,
  }

  action bugUnlockedMergeLostUpdate: bool = all {
    (activePlanId != 0),
    expectedBcVer' = (expectedBcVer + 1),
    lostUpdateFaults' = (lostUpdateFaults + 1),
    plans' = plans, activePlanId' = activePlanId, nextPlanId' = nextPlanId, destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId,
    inflight' = inflight, plansCreated' = plansCreated, plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds, expectedDagVer' = expectedDagVer, uafFaults' = uafFaults,
    doubleAwaitFaults' = doubleAwaitFaults, resurrectionFaults' = resurrectionFaults,
  }

  action bugPrematureReclaimWhilePinned: bool = all {
    (activePlanId != 0),
    (plans.get(activePlanId).refcount > 1),
    plans' = plans.put(activePlanId, { ...plans.get(activePlanId), active: false, reclaimed: true }),
    plansReclaimed' = (plansReclaimed + 1),
    reclaimedIds' = reclaimedIds.union(Set(activePlanId)),
    uafFaults' = (uafFaults + 1),
    activePlanId' = activePlanId, nextPlanId' = nextPlanId, destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId, inflight' = inflight,
    plansCreated' = plansCreated, expectedDagVer' = expectedDagVer, expectedBcVer' = expectedBcVer, doubleAwaitFaults' = doubleAwaitFaults, resurrectionFaults' = resurrectionFaults, lostUpdateFaults' = lostUpdateFaults,
  }

  action bugUnfusedInflightWindow: bool = all {
    not(destroyed),
    (activePlanId != 0),
    plans' = plans.put(activePlanId, { ...plans.get(activePlanId), refcount: (plans.get(activePlanId).refcount + 1) }),
    activePlanId' = activePlanId, nextPlanId' = nextPlanId, destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId, inflight' = inflight,
    plansCreated' = plansCreated, plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds, expectedDagVer' = expectedDagVer, expectedBcVer' = expectedBcVer, uafFaults' = uafFaults,
    doubleAwaitFaults' = doubleAwaitFaults, resurrectionFaults' = resurrectionFaults, lostUpdateFaults' = lostUpdateFaults,
  }

  run posMultiWaveHotswapDrainZeroLeakTest =
    init
      .then(atomicSubmitAsync)
      .then(atomicHotswap(true, false))
      .then(atomicSubmitAsync)
      .then(atomicHotswap(false, true))
      .then(stickyDestroy)
      .then(casAwaitTicket(1))
      .then(casAwaitTicket(1))
      .then(casAwaitTicket(2))
      .expect(and {
    invAll,
    destroyed,
    (inflight == 0),
    (plansReclaimed == plansCreated)
  })

  run negUnpinnedSubmitUafCaughtTest =
    init
      .then(atomicHotswap(true, false))
      .then(bugUnpinnedSubmitUaf)
      .expect(not(invAll))

  run negNonAtomicDoubleAwaitCaughtTest =
    init
      .then(atomicSubmitAsync)
      .then(markTicketReady(1))
      .then(casAwaitTicket(1))
      .then(bugNonAtomicDoubleAwait(1))
      .expect(not(invAll))

  run negPostDestroyResurrectionCaughtTest =
    init
      .then(stickyDestroy)
      .then(bugPostDestroyResurrection)
      .expect(not(invAll))

  run negUnlockedMergeLostUpdateCaughtTest =
    init
      .then(atomicHotswap(true, false))
      .then(bugUnlockedMergeLostUpdate)
      .expect(not(invAll))

  run negPrematureReclaimWhilePinnedCaughtTest =
    init
      .then(atomicSubmitAsync)
      .then(bugPrematureReclaimWhilePinned)
      .expect(not(invAll))

  run negUnfusedInflightWindowCaughtTest =
    init
      .then(bugUnfusedInflightWindow)
      .expect(not(invAll))
}
