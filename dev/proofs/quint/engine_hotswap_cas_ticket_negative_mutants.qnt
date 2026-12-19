// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative Mutant Suite for Execution-Engine Plan Hot-Swap &
// CAS-Once Async Ticket Lifecycle (`refcount_safe_engine_hotswap_cas_ticket_spec.qnt`).
//
// Each module injects ONE surgical concurrency or lifecycle defect while keeping
// the EXACT production safety invariants (`invAll`). Every module MUST fail
// `quint run --invariant=invAll` (`[NEG-CAUGHT]`) to prove zero tautological
// invariants before production edits.
//
// Mutants:
//   1. `neg_hotswap_unpinned_submit_uaf`          — TOCTOU submit retains plan outside `plan-mu` after hotswap reclaims it
//   2. `neg_hotswap_non_atomic_double_await`      — competing await skips `status == 2` CAS guard, double-releasing plan & inflight
//   3. `neg_hotswap_post_destroy_resurrection`    — hotswap omits sticky `destroyed` fence, resurrecting active plan after destroy
//   4. `neg_hotswap_lost_update_unlocked_merge`   — unlocked DAG hotswap merges stale bytecode version, losing concurrent bytecode swap
//   5. `neg_hotswap_premature_reclaim_while_pinned` — hotswap reclaims retired plan even while in-flight tickets still pin it
//   6. `neg_hotswap_unfused_inflight_window`      — submit retains plan refcount without atomically incrementing `inflight` inside `plan-mu`

// ── Mutant 1: Unpinned submit TOCTOU UAF ─────────────────────────────────────
module neg_hotswap_unpinned_submit_uaf {
  type PlanRec = { id: int, refcount: int, active: bool, reclaimed: bool, dagVer: int, bcVer: int }
  type TicketRec = { id: int, planId: int, status: int }

  var plans: int -> PlanRec
  var activePlanId: int
  var nextPlanId: int
  var destroyed: bool
  var tickets: int -> TicketRec
  var nextTicketId: int
  var inflight: int
  var plansCreated: int
  var plansReclaimed: int
  var reclaimedIds: Set[int]
  var uafFaults: int
  var observedPlanId: int // stashed outside plan-mu before retain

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
    uafFaults' = 0,
    observedPlanId' = 0
  }

  // FAULT: snapshot activePlanId outside `plan-mu` without retaining!
  action peekActiveOutsideLock = all {
    observedPlanId == 0,
    activePlanId != 0,
    observedPlanId' = activePlanId,
    plans' = plans, activePlanId' = activePlanId, nextPlanId' = nextPlanId,
    destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId,
    inflight' = inflight, plansCreated' = plansCreated,
    plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds, uafFaults' = uafFaults
  }

  action atomicHotswap = all {
    not(destroyed), activePlanId != 0, nextPlanId <= 10,
    val oldP = plans.get(activePlanId)
    val oldNextRc = oldP.refcount - 1
    val oldRec = (oldNextRc == 0)
    val updOld = { ...oldP, active: false, refcount: oldNextRc, reclaimed: oldRec }
    val newP = { id: nextPlanId, refcount: 1, active: true, reclaimed: false, dagVer: oldP.dagVer + 1, bcVer: oldP.bcVer }
    all {
      plans' = plans.put(activePlanId, updOld).put(nextPlanId, newP),
      activePlanId' = nextPlanId,
      nextPlanId' = nextPlanId + 1,
      destroyed' = destroyed, tickets' = tickets, nextTicketId' = nextTicketId,
      inflight' = inflight, plansCreated' = plansCreated + 1,
      plansReclaimed' = if (oldRec) plansReclaimed + 1 else plansReclaimed,
      reclaimedIds' = if (oldRec) reclaimedIds.union(Set(oldP.id)) else reclaimedIds,
      uafFaults' = uafFaults, observedPlanId' = observedPlanId
    }
  }

  // FAULT: blind retain on stashed plan after concurrent hotswap may have reclaimed it!
  action finishUnpinnedSubmit = all {
    observedPlanId != 0,
    val p = plans.get(observedPlanId)
    val isUaf = p.reclaimed or p.refcount <= 0
    val updP = { ...p, refcount: p.refcount + 1 }
    val tk = { id: nextTicketId, planId: p.id, status: 0 }
    all {
      plans' = plans.put(p.id, updP),
      activePlanId' = activePlanId, nextPlanId' = nextPlanId, destroyed' = destroyed,
      tickets' = tickets.put(nextTicketId, tk), nextTicketId' = nextTicketId + 1,
      inflight' = inflight + 1, plansCreated' = plansCreated,
      plansReclaimed' = plansReclaimed, reclaimedIds' = reclaimedIds,
      uafFaults' = if (isUaf) uafFaults + 1 else uafFaults,
      observedPlanId' = 0
    }
  }

  action step = any { peekActiveOutsideLock, atomicHotswap, finishUnpinnedSubmit }

  val invAll = all {
    uafFaults == 0,
    plans.keys().forall(pid => {
      val p = plans.get(pid)
      val activeRef = if (p.active) 1 else 0
      p.refcount == activeRef + liveUnawaitedTicketsForPlan(tickets, pid) and
      (p.reclaimed == (p.refcount == 0))
    }),
    plansCreated == (if (activePlanId != 0) 1 else 0) + retiredPinnedCount(plans) + plansReclaimed
  }
}

// ── Mutant 2: Non-atomic double await skipping CAS status == 2 guard ─────────
module neg_hotswap_non_atomic_double_await {
  type PlanRec = { id: int, refcount: int, active: bool, reclaimed: bool }
  type TicketRec = { id: int, planId: int, status: int }

  var plans: int -> PlanRec
  var activePlanId: int
  var tickets: int -> TicketRec
  var nextTicketId: int
  var inflight: int
  var doubleAwaitFaults: int

  pure def liveUnawaitedTicketsForPlan(ts: int -> TicketRec, pid: int): int =
    ts.keys().filter(tid => ts.get(tid).planId == pid and ts.get(tid).status < 2).size()

  action init = all {
    plans' = Map(1 -> { id: 1, refcount: 1, active: true, reclaimed: false }),
    activePlanId' = 1,
    tickets' = Map(),
    nextTicketId' = 1,
    inflight' = 0,
    doubleAwaitFaults' = 0
  }

  action submit = all {
    nextTicketId <= 8,
    val curP = plans.get(activePlanId)
    all {
      plans' = plans.put(curP.id, { ...curP, refcount: curP.refcount + 1 }),
      activePlanId' = activePlanId,
      tickets' = tickets.put(nextTicketId, { id: nextTicketId, planId: curP.id, status: 1 }),
      nextTicketId' = nextTicketId + 1,
      inflight' = inflight + 1,
      doubleAwaitFaults' = doubleAwaitFaults
    }
  }

  // FAULT: omits `if (tk.status == 2)` CAS-once check and releases again!
  action brokenAwait(tid: int): bool = all {
    tickets.keys().contains(tid),
    val tk = tickets.get(tid)
    val p = plans.get(tk.planId)
    val wasAlreadyAwaited = (tk.status == 2)
    val nextRc = p.refcount - 1
    all {
      plans' = plans.put(p.id, { ...p, refcount: nextRc, reclaimed: nextRc <= 0 }),
      activePlanId' = activePlanId,
      tickets' = tickets.put(tid, { ...tk, status: 2 }),
      nextTicketId' = nextTicketId,
      inflight' = inflight - 1,
      doubleAwaitFaults' = if (wasAlreadyAwaited) doubleAwaitFaults + 1 else doubleAwaitFaults
    }
  }

  action step = any {
    submit,
    if (tickets.keys().size() > 0) {
      nondet tid = tickets.keys().oneOf()
      brokenAwait(tid)
    } else submit
  }

  val invAll = all {
    doubleAwaitFaults == 0,
    inflight >= 0,
    inflight == tickets.keys().filter(tid => tickets.get(tid).status < 2).size(),
    plans.keys().forall(pid => {
      val p = plans.get(pid)
      p.refcount == (if (p.active) 1 else 0) + liveUnawaitedTicketsForPlan(tickets, pid)
    })
  }
}

// ── Mutant 3: Post-destroy zombie plan resurrection ──────────────────────────
module neg_hotswap_post_destroy_resurrection {
  type PlanRec = { id: int, refcount: int, active: bool, reclaimed: bool }

  var plans: int -> PlanRec
  var activePlanId: int
  var nextPlanId: int
  var destroyed: bool
  var plansCreated: int
  var plansReclaimed: int

  action init = all {
    plans' = Map(1 -> { id: 1, refcount: 1, active: true, reclaimed: false }),
    activePlanId' = 1,
    nextPlanId' = 2,
    destroyed' = false,
    plansCreated' = 1,
    plansReclaimed' = 0
  }

  action stickyDestroy = all {
    not(destroyed),
    val curP = plans.get(activePlanId)
    all {
      plans' = plans.put(curP.id, { ...curP, active: false, refcount: 0, reclaimed: true }),
      activePlanId' = 0,
      nextPlanId' = nextPlanId,
      destroyed' = true,
      plansCreated' = plansCreated,
      plansReclaimed' = plansReclaimed + 1
    }
  }

  // FAULT: omits sticky `destroyed` fence and installs a new active plan after destroy!
  action brokenPostDestroyHotswap = all {
    destroyed,
    nextPlanId <= 10,
    val newP = { id: nextPlanId, refcount: 1, active: true, reclaimed: false }
    all {
      plans' = plans.put(nextPlanId, newP),
      activePlanId' = nextPlanId,
      nextPlanId' = nextPlanId + 1,
      destroyed' = destroyed,
      plansCreated' = plansCreated + 1,
      plansReclaimed' = plansReclaimed
    }
  }

  action step = any { stickyDestroy, brokenPostDestroyHotswap }

  val invAll = all {
    destroyed implies activePlanId == 0,
    destroyed implies plansReclaimed == plansCreated
  }
}

// ── Mutant 4: Unlocked DAG/bytecode merge loses concurrent update ────────────
module neg_hotswap_lost_update_unlocked_merge {
  type PlanRec = { id: int, dagVer: int, bcVer: int }

  var plans: int -> PlanRec
  var activePlanId: int
  var nextPlanId: int
  var expectedDagVer: int
  var expectedBcVer: int
  var lostUpdateFaults: int
  var stashedBcVer: int

  action init = all {
    plans' = Map(1 -> { id: 1, dagVer: 1, bcVer: 1 }),
    activePlanId' = 1,
    nextPlanId' = 2,
    expectedDagVer' = 1,
    expectedBcVer' = 1,
    lostUpdateFaults' = 0,
    stashedBcVer' = 0
  }

  // FAULT: DAG updater reads bcVer outside `plan-mu`
  action readStaleBcOutsideLock = all {
    stashedBcVer == 0,
    stashedBcVer' = plans.get(activePlanId).bcVer,
    plans' = plans, activePlanId' = activePlanId, nextPlanId' = nextPlanId,
    expectedDagVer' = expectedDagVer, expectedBcVer' = expectedBcVer,
    lostUpdateFaults' = lostUpdateFaults
  }

  action atomicBytecodeSwap = all {
    nextPlanId <= 10,
    val oldP = plans.get(activePlanId)
    val newP = { id: nextPlanId, dagVer: oldP.dagVer, bcVer: oldP.bcVer + 1 }
    all {
      plans' = plans.put(nextPlanId, newP),
      activePlanId' = nextPlanId,
      nextPlanId' = nextPlanId + 1,
      expectedDagVer' = expectedDagVer,
      expectedBcVer' = expectedBcVer + 1,
      lostUpdateFaults' = lostUpdateFaults,
      stashedBcVer' = stashedBcVer
    }
  }

  // FAULT: installs new DAG paired with stale `stashedBcVer`, clobbering concurrent bytecode swap!
  action brokenDagInstallWithStaleBc = all {
    stashedBcVer != 0,
    nextPlanId <= 10,
    val oldP = plans.get(activePlanId)
    val newDag = oldP.dagVer + 1
    val newExpDag = expectedDagVer + 1
    val newP = { id: nextPlanId, dagVer: newDag, bcVer: stashedBcVer }
    all {
      plans' = plans.put(nextPlanId, newP),
      activePlanId' = nextPlanId,
      nextPlanId' = nextPlanId + 1,
      expectedDagVer' = newExpDag,
      expectedBcVer' = expectedBcVer,
      lostUpdateFaults' = if (stashedBcVer != expectedBcVer) lostUpdateFaults + 1 else lostUpdateFaults,
      stashedBcVer' = 0
    }
  }

  action step = any { readStaleBcOutsideLock, atomicBytecodeSwap, brokenDagInstallWithStaleBc }

  val invAll = all {
    lostUpdateFaults == 0,
    plans.get(activePlanId).dagVer == expectedDagVer,
    plans.get(activePlanId).bcVer == expectedBcVer
  }
}

// ── Mutant 5: Premature reclamation of pinned retired plan ───────────────────
module neg_hotswap_premature_reclaim_while_pinned {
  type PlanRec = { id: int, refcount: int, active: bool, reclaimed: bool }
  type TicketRec = { id: int, planId: int, status: int }

  var plans: int -> PlanRec
  var activePlanId: int
  var nextPlanId: int
  var tickets: int -> TicketRec
  var nextTicketId: int
  var inflight: int
  var plansCreated: int
  var plansReclaimed: int
  var uafFaults: int

  pure def liveUnawaitedTicketsForPlan(ts: int -> TicketRec, pid: int): int =
    ts.keys().filter(tid => ts.get(tid).planId == pid and ts.get(tid).status < 2).size()

  action init = all {
    plans' = Map(1 -> { id: 1, refcount: 1, active: true, reclaimed: false }),
    activePlanId' = 1,
    nextPlanId' = 2,
    tickets' = Map(),
    nextTicketId' = 1,
    inflight' = 0,
    plansCreated' = 1,
    plansReclaimed' = 0,
    uafFaults' = 0
  }

  action atomicSubmit = all {
    nextTicketId <= 8,
    val curP = plans.get(activePlanId)
    all {
      plans' = plans.put(curP.id, { ...curP, refcount: curP.refcount + 1 }),
      activePlanId' = activePlanId, nextPlanId' = nextPlanId,
      tickets' = tickets.put(nextTicketId, { id: nextTicketId, planId: curP.id, status: 0 }),
      nextTicketId' = nextTicketId + 1, inflight' = inflight + 1,
      plansCreated' = plansCreated, plansReclaimed' = plansReclaimed, uafFaults' = uafFaults
    }
  }

  // FAULT: marks retired plan `reclaimed: true` unconditionally even while `oldNextRc > 0`!
  action brokenHotswapPrematureReclaim = all {
    nextPlanId <= 10,
    val oldP = plans.get(activePlanId)
    val oldNextRc = oldP.refcount - 1
    val updOld = { ...oldP, active: false, refcount: oldNextRc, reclaimed: true }
    val newP = { id: nextPlanId, refcount: 1, active: true, reclaimed: false }
    all {
      plans' = plans.put(activePlanId, updOld).put(nextPlanId, newP),
      activePlanId' = nextPlanId, nextPlanId' = nextPlanId + 1,
      tickets' = tickets, nextTicketId' = nextTicketId, inflight' = inflight,
      plansCreated' = plansCreated + 1, plansReclaimed' = plansReclaimed + 1,
      uafFaults' = if (oldNextRc > 0) uafFaults + 1 else uafFaults
    }
  }

  action step = any { atomicSubmit, brokenHotswapPrematureReclaim }

  val invAll = all {
    uafFaults == 0,
    plans.keys().forall(pid => {
      val p = plans.get(pid)
      p.refcount == (if (p.active) 1 else 0) + liveUnawaitedTicketsForPlan(tickets, pid) and
      (p.reclaimed == (p.refcount == 0))
    })
  }
}

// ── Mutant 6: Unfused retain/inflight window in async submit ─────────────────
// Reproduces the exact SMP window where `submit-async!` retains `plan.refcount`
// inside `plan-mu` and increments `inflight` AFTER releasing `plan-mu`: a
// concurrent `stickyDestroy` observes `destroyed = true`, `inflight = 0`, yet
// `retiredPinned = 1` (`plansReclaimed < plansCreated`), violating both
// `invActiveAndRetiredBoundedByInflight` and `invStickyDestroyAndZeroLeak`!
module neg_hotswap_unfused_inflight_window {
  type PlanRec = { id: int, refcount: int, active: bool, reclaimed: bool }

  var plans: int -> PlanRec
  var activePlanId: int
  var destroyed: bool
  var inflight: int
  var plansCreated: int
  var plansReclaimed: int
  var pendingInflightBump: bool

  pure def retiredPinnedCount(ps: int -> PlanRec): int =
    ps.keys().filter(pid => not(ps.get(pid).active) and not(ps.get(pid).reclaimed)).size()

  action init = all {
    plans' = Map(1 -> { id: 1, refcount: 1, active: true, reclaimed: false }),
    activePlanId' = 1,
    destroyed' = false,
    inflight' = 0,
    plansCreated' = 1,
    plansReclaimed' = 0,
    pendingInflightBump' = false
  }

  // FAULT: retains activePlan inside `plan-mu` WITHOUT atomically bumping `inflight`!
  action unfusedSubmitRetainOnly = all {
    not(destroyed), activePlanId != 0, not(pendingInflightBump),
    val curP = plans.get(activePlanId)
    all {
      plans' = plans.put(curP.id, { ...curP, refcount: curP.refcount + 1 }),
      activePlanId' = activePlanId,
      destroyed' = destroyed,
      inflight' = inflight,
      plansCreated' = plansCreated,
      plansReclaimed' = plansReclaimed,
      pendingInflightBump' = true
    }
  }

  action stickyDestroy = all {
    not(destroyed),
    val curP = plans.get(activePlanId)
    val nextRc = curP.refcount - 1
    val recNow = (nextRc == 0)
    all {
      plans' = plans.put(curP.id, { ...curP, active: false, refcount: nextRc, reclaimed: recNow }),
      activePlanId' = 0,
      destroyed' = true,
      inflight' = inflight,
      plansCreated' = plansCreated,
      plansReclaimed' = if (recNow) plansReclaimed + 1 else plansReclaimed,
      pendingInflightBump' = pendingInflightBump
    }
  }

  action step = any { unfusedSubmitRetainOnly, stickyDestroy }

  val invAll = all {
    ((if (activePlanId != 0) plans.get(activePlanId).refcount - 1 else 0) + retiredPinnedCount(plans)) <= inflight,
    (destroyed and inflight == 0) implies (plansReclaimed == plansCreated)
  }
}
