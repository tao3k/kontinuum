// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Concurrent Multi-Actor Protocol:
// Refcount-Safe Pin-Once Execution-Engine Plan Hot-Swap, CAS-Once Async Ticket
// Lifecycle, Sticky Destroy-Fence & Atomic DAG/Bytecode Merge
// (`dev/proofs/quint/refcount_safe_engine_hotswap_cas_ticket_spec.qnt`).

module refcount_safe_engine_hotswap_cas_ticket_spec {

  type PlanRec = {
    id: int,
    refcount: int,
    active: bool,
    reclaimed: bool,
    dagVer: int,
    bcVer: int
  }

  type TicketRec = {
    id: int,
    planId: int,
    status: int // 0 = running, 1 = ready, 2 = awaited
  }

  pure val MAX_PLANS = 20
  pure val MAX_TICKETS = 24

  var plans: int -> PlanRec
  var activePlanId: int // 0 when destroyed
  var nextPlanId: int
  var destroyed: bool
  var tickets: int -> TicketRec
  var nextTicketId: int
  var inflight: int
  var plansCreated: int
  var plansReclaimed: int
  var reclaimedIds: Set[int]
  var expectedDagVer: int
  var expectedBcVer: int

  // Explicit fault counters (must stay strictly 0 across all traces!)
  var uafFaults: int
  var doubleAwaitFaults: int
  var resurrectionFaults: int
  var lostUpdateFaults: int

  pure def liveUnawaitedTicketsForPlan(ts: int -> TicketRec, pid: int): int =
    ts.keys().filter(tid => ts.get(tid).planId == pid and ts.get(tid).status < 2).size()

  pure def retiredPinnedCount(ps: int -> PlanRec): int =
    ps.keys().filter(pid => not(ps.get(pid).active) and not(ps.get(pid).reclaimed)).size()

  action init = all {
    plans' = Map(1 -> { id: 1, refcount: 1, active: true, reclaimed: false, dagVer: 1, bcVer: 1 }),
    activePlanId' = 1,
    nextPlanId' = 2,
    destroyed' = false,
    tickets' = Map(),
    nextTicketId' = 1,
    inflight' = 0,
    plansCreated' = 1,
    plansReclaimed' = 0,
    reclaimedIds' = Set(),
    expectedDagVer' = 1,
    expectedBcVer' = 1,
    uafFaults' = 0,
    doubleAwaitFaults' = 0,
    resurrectionFaults' = 0,
    lostUpdateFaults' = 0
  }

  // Atomic lock-held DAG or Bytecode hotswap (`plan-mu` protects read+merge+swap).
  action atomicHotswap(bumpDag: bool, bumpBc: bool): bool = all {
    nextPlanId <= MAX_PLANS,
    if (destroyed or activePlanId == 0) {
      // Fail-closed post-destroy rejection: zero resurrection!
      all {
        plans' = plans,
        activePlanId' = activePlanId,
        nextPlanId' = nextPlanId,
        destroyed' = destroyed,
        tickets' = tickets,
        nextTicketId' = nextTicketId,
        inflight' = inflight,
        plansCreated' = plansCreated,
        plansReclaimed' = plansReclaimed,
        reclaimedIds' = reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    } else {
      val oldP = plans.get(activePlanId)
      val newDag = if (bumpDag) oldP.dagVer + 1 else oldP.dagVer
      val newBc  = if (bumpBc) oldP.bcVer + 1 else oldP.bcVer
      val newExpDag = if (bumpDag) expectedDagVer + 1 else expectedDagVer
      val newExpBc  = if (bumpBc) expectedBcVer + 1 else expectedBcVer
      val oldNextRc = oldP.refcount - 1
      val oldReclaimedNow = (oldNextRc == 0)
      val updatedOld = { ...oldP, active: false, refcount: oldNextRc, reclaimed: oldReclaimedNow }
      val newP = { id: nextPlanId, refcount: 1, active: true, reclaimed: false, dagVer: newDag, bcVer: newBc }
      all {
        plans' = plans.put(activePlanId, updatedOld).put(nextPlanId, newP),
        activePlanId' = nextPlanId,
        nextPlanId' = nextPlanId + 1,
        destroyed' = destroyed,
        tickets' = tickets,
        nextTicketId' = nextTicketId,
        inflight' = inflight,
        plansCreated' = plansCreated + 1,
        plansReclaimed' = if (oldReclaimedNow) plansReclaimed + 1 else plansReclaimed,
        reclaimedIds' = if (oldReclaimedNow) reclaimedIds.union(Set(oldP.id)) else reclaimedIds,
        expectedDagVer' = newExpDag,
        expectedBcVer' = newExpBc,
        uafFaults' = uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = if (newDag != newExpDag or newBc != newExpBc) lostUpdateFaults + 1 else lostUpdateFaults
      }
    }
  }

  // Atomic acquire-and-retain submit inside `plan-mu` (simultaneously pins active plan and increments inflight).
  action atomicSubmitAsync: bool = all {
    nextTicketId <= MAX_TICKETS,
    if (destroyed or activePlanId == 0) {
      // Fail-closed rejection after destroy
      all {
        plans' = plans,
        activePlanId' = activePlanId,
        nextPlanId' = nextPlanId,
        destroyed' = destroyed,
        tickets' = tickets,
        nextTicketId' = nextTicketId,
        inflight' = inflight,
        plansCreated' = plansCreated,
        plansReclaimed' = plansReclaimed,
        reclaimedIds' = reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    } else {
      val curP = plans.get(activePlanId)
      val isUaf = curP.reclaimed or curP.refcount <= 0
      val updatedP = { ...curP, refcount: curP.refcount + 1 }
      val tk = { id: nextTicketId, planId: curP.id, status: 0 }
      all {
        plans' = plans.put(curP.id, updatedP),
        activePlanId' = activePlanId,
        nextPlanId' = nextPlanId,
        destroyed' = destroyed,
        tickets' = tickets.put(nextTicketId, tk),
        nextTicketId' = nextTicketId + 1,
        inflight' = inflight + 1,
        plansCreated' = plansCreated,
        plansReclaimed' = plansReclaimed,
        reclaimedIds' = reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = if (isUaf) uafFaults + 1 else uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    }
  }

  // Background worker marks running ticket ready (`0 -> 1`).
  action markTicketReady(tid: int): bool = all {
    tickets.keys().contains(tid),
    tickets.get(tid).status == 0,
    val tk = tickets.get(tid)
    val p = plans.get(tk.planId)
    all {
      plans' = plans,
      activePlanId' = activePlanId,
      nextPlanId' = nextPlanId,
      destroyed' = destroyed,
      tickets' = tickets.put(tid, { ...tk, status: 1 }),
      nextTicketId' = nextTicketId,
      inflight' = inflight,
      plansCreated' = plansCreated,
      plansReclaimed' = plansReclaimed,
      reclaimedIds' = reclaimedIds,
      expectedDagVer' = expectedDagVer,
      expectedBcVer' = expectedBcVer,
      uafFaults' = if (p.reclaimed or p.refcount <= 0) uafFaults + 1 else uafFaults,
      doubleAwaitFaults' = doubleAwaitFaults,
      resurrectionFaults' = resurrectionFaults,
      lostUpdateFaults' = lostUpdateFaults
    }
  }

  // CAS-once await: competing awaits on an already-awaited ticket
  // fail the CAS cleanly (idempotent no-op, zero double-release, zero underflow!).
  action casAwaitTicket(tid: int): bool = all {
    tickets.keys().contains(tid),
    val tk = tickets.get(tid)
    if (tk.status == 2) {
      // Competing second await sees status == 2 and returns cached result without releasing!
      all {
        plans' = plans,
        activePlanId' = activePlanId,
        nextPlanId' = nextPlanId,
        destroyed' = destroyed,
        tickets' = tickets,
        nextTicketId' = nextTicketId,
        inflight' = inflight,
        plansCreated' = plansCreated,
        plansReclaimed' = plansReclaimed,
        reclaimedIds' = reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    } else {
      val p = plans.get(tk.planId)
      val isBad = p.reclaimed or p.refcount <= 0 or inflight <= 0
      val nextRc = p.refcount - 1
      val recNow = (nextRc == 0)
      val alreadyRec = reclaimedIds.contains(p.id)
      val updatedP = { ...p, refcount: nextRc, reclaimed: recNow }
      all {
        plans' = plans.put(p.id, updatedP),
        activePlanId' = activePlanId,
        nextPlanId' = nextPlanId,
        destroyed' = destroyed,
        tickets' = tickets.put(tid, { ...tk, status: 2 }),
        nextTicketId' = nextTicketId,
        inflight' = inflight - 1,
        plansCreated' = plansCreated,
        plansReclaimed' = if (recNow) plansReclaimed + 1 else plansReclaimed,
        reclaimedIds' = if (recNow) reclaimedIds.union(Set(p.id)) else reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = if (isBad) uafFaults + 1 else uafFaults,
        doubleAwaitFaults' = if (recNow and alreadyRec) doubleAwaitFaults + 1 else doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    }
  }

  // Sticky idempotent destroy fence.
  action stickyDestroy: bool = all {
    if (destroyed) {
      all {
        plans' = plans,
        activePlanId' = activePlanId,
        nextPlanId' = nextPlanId,
        destroyed' = destroyed,
        tickets' = tickets,
        nextTicketId' = nextTicketId,
        inflight' = inflight,
        plansCreated' = plansCreated,
        plansReclaimed' = plansReclaimed,
        reclaimedIds' = reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = if (activePlanId != 0) resurrectionFaults + 1 else resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    } else {
      val curP = plans.get(activePlanId)
      val nextRc = curP.refcount - 1
      val recNow = (nextRc == 0)
      val updatedP = { ...curP, active: false, refcount: nextRc, reclaimed: recNow }
      all {
        plans' = plans.put(curP.id, updatedP),
        activePlanId' = 0,
        nextPlanId' = nextPlanId,
        destroyed' = true,
        tickets' = tickets,
        nextTicketId' = nextTicketId,
        inflight' = inflight,
        plansCreated' = plansCreated,
        plansReclaimed' = if (recNow) plansReclaimed + 1 else plansReclaimed,
        reclaimedIds' = if (recNow) reclaimedIds.union(Set(curP.id)) else reclaimedIds,
        expectedDagVer' = expectedDagVer,
        expectedBcVer' = expectedBcVer,
        uafFaults' = uafFaults,
        doubleAwaitFaults' = doubleAwaitFaults,
        resurrectionFaults' = resurrectionFaults,
        lostUpdateFaults' = lostUpdateFaults
      }
    }
  }

  action step = any {
    atomicHotswap(true, false),
    atomicHotswap(false, true),
    atomicSubmitAsync,
    if (tickets.keys().size() > 0) {
      nondet tid = tickets.keys().oneOf()
      any {
        markTicketReady(tid),
        casAwaitTicket(tid)
      }
    } else {
      atomicSubmitAsync
    },
    stickyDestroy
  }

  // ── Safety Invariants ─────────────────────────────────────────────────────

  val invZeroFaults = all {
    uafFaults == 0,
    doubleAwaitFaults == 0,
    resurrectionFaults == 0,
    lostUpdateFaults == 0
  }

  // Every plan's refcount equals `(if active then 1 else 0) + unawaitedTicketsForPlan`!
  val invExactPerPlanRefcountConservation =
    plans.keys().forall(pid => {
      val p = plans.get(pid)
      val activeRef = if (p.active) 1 else 0
      val ticketRefs = liveUnawaitedTicketsForPlan(tickets, pid)
      p.refcount == activeRef + ticketRefs and
      (p.reclaimed == (p.refcount == 0)) and
      (p.reclaimed == reclaimedIds.contains(pid))
    })

  // Exact 3-way global plan conservation:
  //   plansCreated == (if active then 1 else 0) + retiredPinned + plansReclaimed
  val invThreeWayPlanConservation =
    plansCreated == (if (activePlanId != 0) 1 else 0) + retiredPinnedCount(plans) + plansReclaimed and
    plansReclaimed == reclaimedIds.size()

  // Self-inductive ticket-refcount conservation matching Lean 4 `engineWellFormed`:
  // active-plan ticket refs plus retired-pinned plan count never exceed inflight!
  val invActiveAndRetiredBoundedByInflight =
    ((if (activePlanId != 0) plans.get(activePlanId).refcount - 1 else 0) + retiredPinnedCount(plans)) <= inflight

  // Exact inflight counter matches unawaited tickets
  val invInflightExact =
    inflight >= 0 and
    inflight == tickets.keys().filter(tid => tickets.get(tid).status < 2).size()

  // Sticky destroy fence: once destroyed, activePlanId stays 0 forever and
  // once inflight drains to 0, 100% of created plans are reclaimed!
  val invStickyDestroyAndZeroLeak =
    (destroyed implies activePlanId == 0) and
    ((destroyed and inflight == 0) implies plansReclaimed == plansCreated)

  // Zero lost updates on active plan DAG & bytecode versions
  val invAtomicDagBytecodeCoherence =
    (activePlanId != 0) implies (
      plans.get(activePlanId).dagVer == expectedDagVer and
      plans.get(activePlanId).bcVer == expectedBcVer
    )

  val invAll = all {
    invZeroFaults,
    invExactPerPlanRefcountConservation,
    invThreeWayPlanConservation,
    invActiveAndRetiredBoundedByInflight,
    invInflightExact,
    invStickyDestroyAndZeroLeak,
    invAtomicDagBytecodeCoherence
  }

  // ── Adversarial Deterministic Tests ───────────────────────────────────────

  // Test 1: Pinned async ticket survives hotswap & destroy without UAF,
  // and reclaims plan strictly once on final await!
  run pinnedTicketSurvivesHotswapAndDestroyTest = {
    init
      .then(atomicSubmitAsync)                  // ticket 1 pins plan 1 (rc=2)
      .then(atomicHotswap(true, false))         // plan 1 retired (rc=1), plan 2 active (rc=1)
      .expect(plans.get(1).refcount == 1 and not(plans.get(1).reclaimed) and plansReclaimed == 0)
      .then(stickyDestroy)                      // plan 2 reclaimed immediately (rc=0); plan 1 still pinned (rc=1)
      .expect(destroyed and plans.get(2).reclaimed and not(plans.get(1).reclaimed) and plansReclaimed == 1)
      .then(markTicketReady(1))
      .then(casAwaitTicket(1))                  // ticket 1 final release -> plan 1 reclaimed!
      .expect(inflight == 0 and plansReclaimed == 2 and plansCreated == 2 and invAll)
  }

  // Test 2: Competing double/triple CAS awaits on same ticket never underflow!
  run competingDoubleAwaitCasIdempotentTest = {
    init
      .then(atomicSubmitAsync)
      .then(markTicketReady(1))
      .then(casAwaitTicket(1))
      .then(casAwaitTicket(1))
      .then(casAwaitTicket(1))
      .expect(inflight == 0 and plans.get(1).refcount == 1 and doubleAwaitFaults == 0 and invAll)
  }

  // Test 3: Post-destroy hotswap, submit, and second destroy fail closed!
  run postDestroyZombieResurrectionBlockedTest = {
    init
      .then(stickyDestroy)
      .then(atomicHotswap(true, true))
      .then(atomicSubmitAsync)
      .then(stickyDestroy)
      .expect(destroyed and activePlanId == 0 and inflight == 0 and plansCreated == 1 and plansReclaimed == 1 and invAll)
  }

  // Test 4: Interleaved DAG + Bytecode atomic hotswaps lose zero updates!
  run interleavedDagAndBytecodeNoLostUpdateTest = {
    init
      .then(atomicHotswap(true, false))
      .then(atomicHotswap(false, true))
      .then(atomicHotswap(true, false))
      .then(atomicHotswap(false, true))
      .expect(plans.get(activePlanId).dagVer == 3 and plans.get(activePlanId).bcVer == 3 and lostUpdateFaults == 0 and invAll)
  }

  // Test 5: Multi-generation pinned plans drain cleanly to 0 leak!
  run multiGenerationPinnedPlansZeroLeakTest = {
    init
      .then(atomicSubmitAsync)                  // t1 -> p1 (rc=2)
      .then(atomicSubmitAsync)                  // t2 -> p1 (rc=3)
      .then(atomicHotswap(true, false))         // p1 retired (rc=2), p2 active (rc=1)
      .then(atomicSubmitAsync)                  // t3 -> p2 (rc=2)
      .then(atomicHotswap(false, true))         // p2 retired (rc=1), p3 active (rc=1)
      .then(stickyDestroy)                      // p3 reclaimed immediately (rc=0)
      .expect(plansReclaimed == 1 and retiredPinnedCount(plans) == 2 and inflight == 3)
      .then(casAwaitTicket(1))                  // p1 rc=1 (still live!)
      .expect(not(plans.get(1).reclaimed) and plansReclaimed == 1)
      .then(casAwaitTicket(3))                  // p2 rc=0 -> reclaimed!
      .expect(plans.get(2).reclaimed and plansReclaimed == 2)
      .then(casAwaitTicket(2))                  // p1 rc=0 -> reclaimed!
      .expect(inflight == 0 and plansReclaimed == 3 and plansCreated == 3 and invAll)
  }
}
