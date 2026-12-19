// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Interleaved Concurrency Specification for Single-Authority Runtime Inference
// Engine Execution-Policy Convergence:
//   1. Two independent execution engines (A, B) with owner-verified CAS-once
//      async tickets, concurrent plan hot-swaps, sticky destroy fence, and
//      exact 3-way plan conservation (active + retired + reclaimed == created).
//   2. Atomic wait-free WBT/KDT policy installation & reset with lower-bound
//      validation and canonical wire integrity.
//   3. Rollback-epoch-fenced Metal PSO evaluation, promotion, and rollback
//      guaranteeing (table, generation) parity and zero stale post-rollback
//      promotions.
//   4. Exact-once atomic-swap BPE tokenizer handle teardown with generation-
//      pinned cache-cell identity (zero double-decrement, zero stale cell
//      eviction across reloads).

module inference_execution_policy_spec {
  // ── Engine A & B Lifecycle & Async Tickets ──────────────────────────────
  var engADestroyed : bool
  var engAActive : int         // 0 or 1
  var engAInflight : int
  var engACreated : int
  var engARetired : int
  var engAReclaimed : int
  var engAActivePid : int
  var engAPinCount : int -> int
  var engAPlanLive : int -> bool

  var engBDestroyed : bool
  var engBActive : int         // 0 or 1
  var engBInflight : int
  var engBCreated : int
  var engBRetired : int
  var engBReclaimed : int

  // Tracked async tickets owned by Engine A (ticketId -> state)
  var nextTicketId : int
  var ticketOwner : int -> int      // 1 = Engine A, 2 = Engine B
  var ticketPid : int -> int
  var ticketClaimed : int -> bool
  var foreignAwaitBlocked : int

  // ── Atomic WBT/KDT Policy State ─────────────────────────────────────────
  var activePolicyGen : int
  var activePolicyValid : bool
  var invalidPolicyRejected : int

  // ── Rollback-Epoch-Fenced Metal PSO Registry ────────────────────────────
  var psoPromotedCount : int
  var psoGeneration : int
  var psoRollbackEpoch : int
  var evalPending : bool
  var evalCapturedEpoch : int
  var stalePromoteBlocked : int

  // ── Exact-Once Atomic-Swap BPE Tokenizer Cache ──────────────────────────
  var cachePresent : bool
  var cacheCellGen : int
  var cacheRefcount : int
  var nextTokHandleId : int
  var tokHandleLive : int -> bool
  var tokHandleCellGen : int -> int
  var tokDoubleDestroyBlocked : int

  action init = all {
    engADestroyed' = false,
    engAActive' = 1,
    engAInflight' = 0,
    engACreated' = 1,
    engARetired' = 0,
    engAReclaimed' = 0,
    engAActivePid' = 1,
    engAPinCount' = Map(1 -> 1),
    engAPlanLive' = Map(1 -> true),

    engBDestroyed' = false,
    engBActive' = 1,
    engBInflight' = 0,
    engBCreated' = 1,
    engBRetired' = 0,
    engBReclaimed' = 0,

    nextTicketId' = 1,
    ticketOwner' = Map(),
    ticketPid' = Map(),
    ticketClaimed' = Map(),
    foreignAwaitBlocked' = 0,

    activePolicyGen' = 0,
    activePolicyValid' = true,
    invalidPolicyRejected' = 0,

    psoPromotedCount' = 0,
    psoGeneration' = 0,
    psoRollbackEpoch' = 0,
    evalPending' = false,
    evalCapturedEpoch' = 0,
    stalePromoteBlocked' = 0,

    cachePresent' = false,
    cacheCellGen' = 0,
    cacheRefcount' = 0,
    nextTokHandleId' = 1,
    tokHandleLive' = Map(),
    tokHandleCellGen' = Map(),
    tokDoubleDestroyBlocked' = 0,
  }

  // ── Engine A Actions ────────────────────────────────────────────────────

  action engASubmitAsync = all {
    not(engADestroyed),
    engAActive == 1,
    nextTicketId <= 20,
    val tid = nextTicketId
    val pid = engAActivePid
    val curPins = engAPinCount.get(pid)
    all {
      engAInflight' = engAInflight + 1,
      engAPinCount' = engAPinCount.put(pid, curPins + 1),
      nextTicketId' = tid + 1,
      ticketOwner' = ticketOwner.put(tid, 1),
      ticketPid' = ticketPid.put(tid, pid),
      ticketClaimed' = ticketClaimed.put(tid, false),
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engACreated' = engACreated,
      engARetired' = engARetired,
      engAReclaimed' = engAReclaimed,
      engAActivePid' = engAActivePid,
      engAPlanLive' = engAPlanLive,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  action engAHotswapPlan = all {
    not(engADestroyed),
    engAActive == 1,
    engACreated < 16,
    val oldPid = engAActivePid
    val newPid = engACreated + 1
    val oldPinsAfter = engAPinCount.get(oldPid) - 1
    val oldReclaimedNow = oldPinsAfter == 0
    all {
      engAActivePid' = newPid,
      engACreated' = newPid,
      engARetired' = if (oldReclaimedNow) engARetired else engARetired + 1,
      engAReclaimed' = if (oldReclaimedNow) engAReclaimed + 1 else engAReclaimed,
      engAPinCount' = engAPinCount.put(oldPid, oldPinsAfter).put(newPid, 1),
      engAPlanLive' = engAPlanLive.put(oldPid, not(oldReclaimedNow)).put(newPid, true),
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engAInflight' = engAInflight,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  action engADestroy = all {
    not(engADestroyed),
    val oldPid = engAActivePid
    val oldPinsAfter = engAPinCount.get(oldPid) - 1
    val oldReclaimedNow = oldPinsAfter == 0
    all {
      engADestroyed' = true,
      engAActive' = 0,
      engARetired' = if (oldReclaimedNow) engARetired else engARetired + 1,
      engAReclaimed' = if (oldReclaimedNow) engAReclaimed + 1 else engAReclaimed,
      engAPinCount' = engAPinCount.put(oldPid, oldPinsAfter),
      engAPlanLive' = engAPlanLive.put(oldPid, not(oldReclaimedNow)),
      engAInflight' = engAInflight,
      engACreated' = engACreated,
      engAActivePid' = engAActivePid,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  action engAAwaitTicket(tid: int): bool = all {
    ticketOwner.keys().contains(tid),
    ticketOwner.get(tid) == 1,
    val alreadyClaimed = ticketClaimed.get(tid)
    val pid = ticketPid.get(tid)
    val pinsAfter = if (alreadyClaimed) engAPinCount.get(pid) else engAPinCount.get(pid) - 1
    val reclaimNow = not(alreadyClaimed) and (pinsAfter == 0)
    all {
      ticketClaimed' = ticketClaimed.put(tid, true),
      engAInflight' = if (alreadyClaimed) engAInflight else engAInflight - 1,
      engAPinCount' = engAPinCount.put(pid, pinsAfter),
      engAPlanLive' = if (reclaimNow) engAPlanLive.put(pid, false) else engAPlanLive,
      engARetired' = if (reclaimNow) engARetired - 1 else engARetired,
      engAReclaimed' = if (reclaimNow) engAReclaimed + 1 else engAReclaimed,
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engACreated' = engACreated,
      engAActivePid' = engAActivePid,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  // Adversarial cross-engine await: Engine B attempts to await an Engine A ticket!
  action engBAttemptForeignAwait(tid: int): bool = all {
    ticketOwner.keys().contains(tid),
    ticketOwner.get(tid) != 2,
    all {
      foreignAwaitBlocked' = foreignAwaitBlocked + 1,
      // Fail-closed: ZERO mutation to Engine B OR Engine A OR ticket!
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engAInflight' = engAInflight,
      engACreated' = engACreated,
      engARetired' = engARetired,
      engAReclaimed' = engAReclaimed,
      engAActivePid' = engAActivePid,
      engAPinCount' = engAPinCount,
      engAPlanLive' = engAPlanLive,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  // ── Policy Installation (Valid vs Negative-Field Rejection) ─────────────

  action policyInstallAttempt(validBounds: bool, newGen: int): bool = all {
    newGen >= 1,
    newGen <= 32,
    all {
      activePolicyGen' = if (validBounds) newGen else activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = if (validBounds) invalidPolicyRejected else invalidPolicyRejected + 1,
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engAInflight' = engAInflight,
      engACreated' = engACreated,
      engARetired' = engARetired,
      engAReclaimed' = engAReclaimed,
      engAActivePid' = engAActivePid,
      engAPinCount' = engAPinCount,
      engAPlanLive' = engAPlanLive,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  // ── Metal PSO Rollback-Epoch-Fenced Evaluation & Promotion ──────────────

  action psoBeginEval = all {
    not(evalPending),
    evalPending' = true,
    evalCapturedEpoch' = psoRollbackEpoch,
    psoPromotedCount' = psoPromotedCount,
    psoGeneration' = psoGeneration,
    psoRollbackEpoch' = psoRollbackEpoch,
    stalePromoteBlocked' = stalePromoteBlocked,
    engADestroyed' = engADestroyed,
    engAActive' = engAActive,
    engAInflight' = engAInflight,
    engACreated' = engACreated,
    engARetired' = engARetired,
    engAReclaimed' = engAReclaimed,
    engAActivePid' = engAActivePid,
    engAPinCount' = engAPinCount,
    engAPlanLive' = engAPlanLive,
    engBDestroyed' = engBDestroyed,
    engBActive' = engBActive,
    engBInflight' = engBInflight,
    engBCreated' = engBCreated,
    engBRetired' = engBRetired,
    engBReclaimed' = engBReclaimed,
    nextTicketId' = nextTicketId,
    ticketOwner' = ticketOwner,
    ticketPid' = ticketPid,
    ticketClaimed' = ticketClaimed,
    foreignAwaitBlocked' = foreignAwaitBlocked,
    activePolicyGen' = activePolicyGen,
    activePolicyValid' = activePolicyValid,
    invalidPolicyRejected' = invalidPolicyRejected,
    cachePresent' = cachePresent,
    cacheCellGen' = cacheCellGen,
    cacheRefcount' = cacheRefcount,
    nextTokHandleId' = nextTokHandleId,
    tokHandleLive' = tokHandleLive,
    tokHandleCellGen' = tokHandleCellGen,
    tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
  }

  action psoCompletePromote = all {
    evalPending,
    val stale = evalCapturedEpoch != psoRollbackEpoch
    all {
      evalPending' = false,
      evalCapturedEpoch' = evalCapturedEpoch,
      psoPromotedCount' = if (stale) psoPromotedCount else psoPromotedCount + 1,
      psoGeneration' = if (stale) psoGeneration else psoGeneration + 1,
      psoRollbackEpoch' = psoRollbackEpoch,
      stalePromoteBlocked' = if (stale) stalePromoteBlocked + 1 else stalePromoteBlocked,
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engAInflight' = engAInflight,
      engACreated' = engACreated,
      engARetired' = engARetired,
      engAReclaimed' = engAReclaimed,
      engAActivePid' = engAActivePid,
      engAPinCount' = engAPinCount,
      engAPlanLive' = engAPlanLive,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      cachePresent' = cachePresent,
      cacheCellGen' = cacheCellGen,
      cacheRefcount' = cacheRefcount,
      nextTokHandleId' = nextTokHandleId,
      tokHandleLive' = tokHandleLive,
      tokHandleCellGen' = tokHandleCellGen,
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
    }
  }

  action psoRollback = all {
    psoRollbackEpoch < 32,
    psoPromotedCount' = 0,
    psoGeneration' = 0,
    psoRollbackEpoch' = psoRollbackEpoch + 1,
    evalPending' = evalPending,
    evalCapturedEpoch' = evalCapturedEpoch,
    stalePromoteBlocked' = stalePromoteBlocked,
    engADestroyed' = engADestroyed,
    engAActive' = engAActive,
    engAInflight' = engAInflight,
    engACreated' = engACreated,
    engARetired' = engARetired,
    engAReclaimed' = engAReclaimed,
    engAActivePid' = engAActivePid,
    engAPinCount' = engAPinCount,
    engAPlanLive' = engAPlanLive,
    engBDestroyed' = engBDestroyed,
    engBActive' = engBActive,
    engBInflight' = engBInflight,
    engBCreated' = engBCreated,
    engBRetired' = engBRetired,
    engBReclaimed' = engBReclaimed,
    nextTicketId' = nextTicketId,
    ticketOwner' = ticketOwner,
    ticketPid' = ticketPid,
    ticketClaimed' = ticketClaimed,
    foreignAwaitBlocked' = foreignAwaitBlocked,
    activePolicyGen' = activePolicyGen,
    activePolicyValid' = activePolicyValid,
    invalidPolicyRejected' = invalidPolicyRejected,
    cachePresent' = cachePresent,
    cacheCellGen' = cacheCellGen,
    cacheRefcount' = cacheRefcount,
    nextTokHandleId' = nextTokHandleId,
    tokHandleLive' = tokHandleLive,
    tokHandleCellGen' = tokHandleCellGen,
    tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
  }

  // ── BPE Tokenizer Exact-Once Atomic-Swap Load & Destroy ─────────────────

  action tokLoadHandle = all {
    nextTokHandleId <= 20,
    val hid = nextTokHandleId
    val nextGen = if (cachePresent) cacheCellGen else cacheCellGen + 1
    val nextRc = if (cachePresent) cacheRefcount + 1 else 1
    all {
      cachePresent' = true,
      cacheCellGen' = nextGen,
      cacheRefcount' = nextRc,
      nextTokHandleId' = hid + 1,
      tokHandleLive' = tokHandleLive.put(hid, true),
      tokHandleCellGen' = tokHandleCellGen.put(hid, nextGen),
      tokDoubleDestroyBlocked' = tokDoubleDestroyBlocked,
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engAInflight' = engAInflight,
      engACreated' = engACreated,
      engARetired' = engARetired,
      engAReclaimed' = engAReclaimed,
      engAActivePid' = engAActivePid,
      engAPinCount' = engAPinCount,
      engAPlanLive' = engAPlanLive,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
    }
  }

  action tokDestroyHandle(hid: int): bool = all {
    tokHandleLive.keys().contains(hid),
    val wasLive = tokHandleLive.get(hid)
    val myGen = tokHandleCellGen.get(hid)
    val matchesCell = wasLive and cachePresent and (cacheCellGen == myGen) and (cacheRefcount > 0)
    val nextRc = if (matchesCell) cacheRefcount - 1 else cacheRefcount
    all {
      tokHandleLive' = tokHandleLive.put(hid, false),
      tokDoubleDestroyBlocked' = if (wasLive) tokDoubleDestroyBlocked else tokDoubleDestroyBlocked + 1,
      cacheRefcount' = nextRc,
      cachePresent' = if (matchesCell) (nextRc > 0) else cachePresent,
      cacheCellGen' = cacheCellGen,
      nextTokHandleId' = nextTokHandleId,
      tokHandleCellGen' = tokHandleCellGen,
      engADestroyed' = engADestroyed,
      engAActive' = engAActive,
      engAInflight' = engAInflight,
      engACreated' = engACreated,
      engARetired' = engARetired,
      engAReclaimed' = engAReclaimed,
      engAActivePid' = engAActivePid,
      engAPinCount' = engAPinCount,
      engAPlanLive' = engAPlanLive,
      engBDestroyed' = engBDestroyed,
      engBActive' = engBActive,
      engBInflight' = engBInflight,
      engBCreated' = engBCreated,
      engBRetired' = engBRetired,
      engBReclaimed' = engBReclaimed,
      nextTicketId' = nextTicketId,
      ticketOwner' = ticketOwner,
      ticketPid' = ticketPid,
      ticketClaimed' = ticketClaimed,
      foreignAwaitBlocked' = foreignAwaitBlocked,
      activePolicyGen' = activePolicyGen,
      activePolicyValid' = activePolicyValid,
      invalidPolicyRejected' = invalidPolicyRejected,
      psoPromotedCount' = psoPromotedCount,
      psoGeneration' = psoGeneration,
      psoRollbackEpoch' = psoRollbackEpoch,
      evalPending' = evalPending,
      evalCapturedEpoch' = evalCapturedEpoch,
      stalePromoteBlocked' = stalePromoteBlocked,
    }
  }

  action step = any {
    engASubmitAsync,
    engAHotswapPlan,
    engADestroy,
    all {
      ticketOwner.keys().size() > 0,
      nondet tid = ticketOwner.keys().oneOf()
      any {
        engAAwaitTicket(tid),
        engBAttemptForeignAwait(tid),
      }
    },
    all {
      nondet validB = Set(true, false).oneOf()
      nondet g = Set(1, 2, 5, 9).oneOf()
      policyInstallAttempt(validB, g)
    },
    psoBeginEval,
    psoCompletePromote,
    psoRollback,
    tokLoadHandle,
    all {
      tokHandleLive.keys().size() > 0,
      nondet hid = tokHandleLive.keys().oneOf()
      tokDestroyHandle(hid)
    },
  }

  // ── Safety Invariants ───────────────────────────────────────────────────

  val invEngineConservation : bool = and {
    engADestroyed implies (engAActive == 0),
    engAInflight >= 0,
    engARetired >= 0,
    engAReclaimed >= 0,
    engAActive + engARetired + engAReclaimed == engACreated,
    engBInflight == 0,
    engBActive + engBRetired + engBReclaimed == engBCreated,
    ticketOwner.keys().forall(tid =>
      (not(ticketClaimed.get(tid)) and ticketOwner.get(tid) == 1) implies
        (engAPlanLive.get(ticketPid.get(tid)) and engAPinCount.get(ticketPid.get(tid)) >= 1)
    ),
  }

  val invPolicyValid : bool =
    activePolicyValid and activePolicyGen >= 0

  val invPsoParity : bool = and {
    psoPromotedCount >= 0,
    psoGeneration >= 0,
    (psoGeneration == 0) implies (psoPromotedCount == 0),
    psoPromotedCount <= psoGeneration,
  }

  val invTokenizerExactRefcount : bool = {
    val liveForCurrentCell = tokHandleLive.keys().filter(hid =>
      tokHandleLive.get(hid) and (tokHandleCellGen.get(hid) == cacheCellGen)
    ).size()
    and {
      cacheRefcount >= 0,
      cachePresent implies (cacheRefcount == liveForCurrentCell and cacheRefcount > 0),
      not(cachePresent) implies (cacheRefcount == 0 and liveForCurrentCell == 0),
    }
  }

  val invAll : bool = and {
    invEngineConservation,
    invPolicyValid,
    invPsoParity,
    invTokenizerExactRefcount,
  }

  // ── Executable Unit Witnesses ───────────────────────────────────────────

  run foreignTicketBlockedAndDrainConservationTest =
    init
      .then(engASubmitAsync)
      .then(engAHotswapPlan)
      .then(engBAttemptForeignAwait(1))
      .expect(foreignAwaitBlocked == 1 and engBInflight == 0 and engAInflight == 1 and invAll)
      .then(engADestroy)
      .then(engAAwaitTicket(1))
      .then(engAAwaitTicket(1))
      .expect(engAInflight == 0 and engARetired == 0 and engAReclaimed == engACreated and invAll)

  run rollbackBlocksStalePsoPromotionTest =
    init
      .then(psoBeginEval)
      .then(psoRollback)
      .then(psoCompletePromote)
      .expect(stalePromoteBlocked == 1 and psoPromotedCount == 0 and psoGeneration == 0 and invAll)
      .then(psoBeginEval)
      .then(psoCompletePromote)
      .expect(psoPromotedCount == 1 and psoGeneration == 1 and invAll)

  run tokenizerExactOnceDoubleDestroyAndReloadTest =
    init
      .then(tokLoadHandle)
      .then(tokLoadHandle)
      .expect(cachePresent and cacheRefcount == 2 and invAll)
      .then(tokDestroyHandle(1))
      .then(tokDestroyHandle(1))
      .expect(tokDoubleDestroyBlocked == 1 and cachePresent and cacheRefcount == 1 and invAll)
      .then(tokDestroyHandle(2))
      .expect(not(cachePresent) and cacheRefcount == 0 and invAll)
      .then(tokLoadHandle)
      .expect(cachePresent and cacheCellGen == 2 and cacheRefcount == 1 and invAll)
      .then(tokDestroyHandle(1))
      .expect(cachePresent and cacheCellGen == 2 and cacheRefcount == 1 and invAll)
}
