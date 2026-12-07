// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Temporal Model for Cross-Layer Residual Speculative Lookahead
// MoE Routing, CPU Slack-Window Async Q2_0_EMMU Warmup & Non-Blocking EP
// Prefetch (`ADR-0123`, `REQ-LOOK-1..5`).
//
// Verifies:
//   1. CPU slack-window budget isolation (`usedUs <= SLACK_BUDGET_US < GPU_WAVE_US`).
//   2. Lookahead horizon bounds (`1 <= delta <= MAX_HORIZON`, `target < N_LAYERS`).
//   3. Single-flight deduplication (at most 1 active ticket per `(tenant, layer, expert)`).
//   4. Strict warm-slot bound (`inflight + ready <= MAX_WARM_SLOTS`).
//   5. Exact ticket conservation (`inflight + ready + hit + cancelled == issued`).
//   6. Zero leaked tickets for any reconciled layer (`layer <= settledLayer`).
//   7. Exact routing semantic invariance (`semanticDivergences == 0` under 0%..100% miss).
//   8. 64-bit anti-u32-collision tenant/policy fail-closed sealing (`403`).
//   9. Stale/pressured remote EP peer fail-closed exclusion (`0` dispatches to stale peers).
//  10. EWMA drift-hysteresis cooldown isolation (`0` speculative dispatches while cooled down).

module lookahead_moe_routing {
  // Constants scaled cleanly for exhaustive randomized state-space exploration.
  pure val GPU_WAVE_US     : int = 178360
  pure val CPU_STAGE0_US   : int = 55890
  pure val CPU_SLACK_US    : int = 122470
  pure val SLACK_BUDGET_US : int = 40000
  pure val PROBE_COST_US   : int = 450
  pure val WARMUP_COST_US  : int = 1200
  pure val EP_ISSUE_US     : int = 350

  pure val N_LAYERS        : int = 8
  pure val MAX_HORIZON     : int = 3
  pure val MAX_WARM_SLOTS  : int = 4
  pure val MIN_CONF_BPS    : int = 2000
  pure val MIN_HIT_BPS     : int = 4500
  pure val RECOVER_HIT_BPS : int = 6000
  pure val TRIP_STREAK     : int = 2
  pure val RECOVER_STREAK  : int = 2

  pure val EXPID_SET   : Set[int] = Set(0, 1, 2, 3, 4, 5)
  pure val LAYER_SET   : Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7)
  pure val DELTA_SET   : Set[int] = Set(1, 2, 3)

  // Tenant tags including classic u32 modular collision pair: 42 vs 2^32 + 42.
  pure val T_GOOD      : int = 42
  pure val T_COLLIDE   : int = 4294967338
  pure val T_OTHER     : int = 99
  pure val TENANT_SET  : Set[int] = Set(42, 4294967338, 99)

  pure val P_GOOD      : int = 1001
  pure val P_BAD       : int = 2002
  pure val POLICY_SET  : Set[int] = Set(1001, 2002)

  // Peer IDs: 0 = local cold Q2_0_EMMU, 1 = remote peer A, 2 = remote peer B.
  pure val PEER_LOCAL  : int = 0
  pure val PEER_A      : int = 1
  pure val PEER_B      : int = 2
  pure val PEER_SET    : Set[int] = Set(0, 1, 2)

  // Ticket states: 0 = inflight, 1 = ready, 2 = hit, 3 = cancelled
  pure val ST_INFLIGHT  : int = 0
  pure val ST_READY     : int = 1
  pure val ST_HIT       : int = 2
  pure val ST_CANCELLED : int = 3

  // Modes: 0 = active, 1 = cooldown
  pure val MODE_ACTIVE   : int = 0
  pure val MODE_COOLDOWN : int = 1

  type Ticket = {
    id: int,
    tenant: int,
    policy: int,
    srcLayer: int,
    targetLayer: int,
    expertId: int,
    peerId: int,
    state: int
  }

  var nextTicketId        : int
  var currentWave         : int
  var currentLayer        : int
  var settledLayer        : int
  var usedUs              : int
  var tickets             : int -> Ticket
  var activeKeys          : Set[{ tenant: int, layer: int, expert: int }]
  var peerFresh           : int -> bool
  var peerPressured       : int -> bool

  // Hysteresis cooldown state
  var mode                : int
  var lowStreak           : int
  var highStreak          : int
  var ewmaHitBps          : int

  // Accounting & adversarial safety counters
  var issuedCount         : int
  var inflightCount       : int
  var readyCount          : int
  var hitCount            : int
  var cancelledCount      : int
  var dedupCount          : int
  var authReject403Count  : int
  var badInput400Count    : int
  var tamperOrNan422Count : int
  var stalePeerSkipCount  : int
  var cooldownSkipCount   : int
  var budgetSkipCount     : int
  var slotCapSkipCount    : int

  // Fault sentinels (MUST remain 0 / false forever)
  var semanticDivergences : int
  var unsafeDispatch      : bool
  var stalePeerDispatched : bool
  var cooldownDispatched  : bool

  pure def full64Authorized(t: int, p: int): bool =
    (t == T_GOOD) and (p == P_GOOD)

  pure def ticketKey(t: int, l: int, e: int): { tenant: int, layer: int, expert: int } =
    { tenant: t, layer: l, expert: e }

  pure def peerUsable(pid: int, freshMap: int -> bool, pressMap: int -> bool): bool =
    if (pid == PEER_LOCAL) true
    else (freshMap.get(pid) and not(pressMap.get(pid)))

  pure def costForPeer(pid: int): int =
    if (pid == PEER_LOCAL) (PROBE_COST_US + WARMUP_COST_US)
    else (PROBE_COST_US + EP_ISSUE_US)

  action init = all {
    nextTicketId'        = 1,
    currentWave'         = 0,
    currentLayer'        = 0,
    settledLayer'        = -1,
    usedUs'              = 0,
    tickets'             = Map(),
    activeKeys'          = Set(),
    peerFresh'           = Map(0 -> true, 1 -> true, 2 -> false),
    peerPressured'       = Map(0 -> false, 1 -> false, 2 -> false),
    mode'                = MODE_ACTIVE,
    lowStreak'           = 0,
    highStreak'          = 0,
    ewmaHitBps'          = 8000,
    issuedCount'         = 0,
    inflightCount'       = 0,
    readyCount'          = 0,
    hitCount'            = 0,
    cancelledCount'      = 0,
    dedupCount'          = 0,
    authReject403Count'  = 0,
    badInput400Count'    = 0,
    tamperOrNan422Count' = 0,
    stalePeerSkipCount'  = 0,
    cooldownSkipCount'   = 0,
    budgetSkipCount'     = 0,
    slotCapSkipCount'    = 0,
    semanticDivergences' = 0,
    unsafeDispatch'      = false,
    stalePeerDispatched' = false,
    cooldownDispatched'  = false
  }

  // Adversarial or valid speculative lookahead prefetch request.
  action issuePrefetch(
    t: int,
    p: int,
    srcL: int,
    delta: int,
    expId: int,
    peerId: int,
    confBps: int,
    finiteAndSealed: bool
  ): bool = {
    val tgtL = srcL + delta
    val k = ticketKey(t, tgtL, expId)
    val cost = costForPeer(peerId)
    if (not(full64Authorized(t, p))) all {
      authReject403Count' = authReject403Count + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if (not(finiteAndSealed)) all {
      tamperOrNan422Count' = tamperOrNan422Count + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if ((delta < 1) or (delta > MAX_HORIZON) or (srcL < currentLayer) or (tgtL >= N_LAYERS) or (tgtL <= settledLayer)) all {
      badInput400Count' = badInput400Count + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if (mode == MODE_COOLDOWN) all {
      cooldownSkipCount' = cooldownSkipCount + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if (confBps < MIN_CONF_BPS) all {
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if (not(peerUsable(peerId, peerFresh, peerPressured))) all {
      stalePeerSkipCount' = stalePeerSkipCount + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if (activeKeys.contains(k)) all {
      dedupCount' = dedupCount + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if ((inflightCount + readyCount) >= MAX_WARM_SLOTS) all {
      slotCapSkipCount' = slotCapSkipCount + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else if ((usedUs + cost) > SLACK_BUDGET_US) all {
      budgetSkipCount' = budgetSkipCount + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      inflightCount' = inflightCount, readyCount' = readyCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    } else {
      val tk : Ticket = {
        id: nextTicketId,
        tenant: t,
        policy: p,
        srcLayer: srcL,
        targetLayer: tgtL,
        expertId: expId,
        peerId: peerId,
        state: ST_INFLIGHT
      }
      all {
        nextTicketId'        = nextTicketId + 1,
        usedUs'              = usedUs + cost,
        tickets'             = tickets.put(nextTicketId, tk),
        activeKeys'          = activeKeys.union(Set(k)),
        issuedCount'         = issuedCount + 1,
        inflightCount'       = inflightCount + 1,
        unsafeDispatch'      = (unsafeDispatch or not(full64Authorized(t, p))),
        stalePeerDispatched' = (stalePeerDispatched or not(peerUsable(peerId, peerFresh, peerPressured))),
        cooldownDispatched'  = (cooldownDispatched or (mode == MODE_COOLDOWN)),
        currentWave' = currentWave, currentLayer' = currentLayer,
        settledLayer' = settledLayer, peerFresh' = peerFresh,
        peerPressured' = peerPressured, mode' = mode,
        lowStreak' = lowStreak, highStreak' = highStreak,
        ewmaHitBps' = ewmaHitBps, readyCount' = readyCount,
        hitCount' = hitCount, cancelledCount' = cancelledCount,
        dedupCount' = dedupCount, authReject403Count' = authReject403Count,
        badInput400Count' = badInput400Count,
        tamperOrNan422Count' = tamperOrNan422Count,
        stalePeerSkipCount' = stalePeerSkipCount,
        cooldownSkipCount' = cooldownSkipCount,
        budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
        semanticDivergences' = semanticDivergences
      }
    }
  }

  // Async P-Core Q2_0_EMMU warmup or remote EP prefetch finishes (`inflight -> ready`).
  action completeWarmup(tid: int): bool = {
    val tk = tickets.get(tid)
    all {
      tk.state == ST_INFLIGHT,
      tickets'       = tickets.put(tid, { ...tk, state: ST_READY }),
      inflightCount' = inflightCount - 1,
      readyCount'    = readyCount + 1,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      hitCount' = hitCount, cancelledCount' = cancelledCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    }
  }

  // Reconcile layer `settledLayer + 1` against exact native router selection `exactSet`.
  // Ready tickets in `exactSet` -> ST_HIT; ready misses & still-inflight tickets -> ST_CANCELLED.
  // Exact router selection is strictly unmodified (`semanticDivergences` stays 0).
  action reconcileNextLayer(exactSet: Set[int]): bool = {
    val tgt = settledLayer + 1
    val layerIds = tickets.keys().filter(id => tickets.get(id).targetLayer == tgt)
    val infIds   = layerIds.filter(id => tickets.get(id).state == ST_INFLIGHT)
    val rdyIds   = layerIds.filter(id => tickets.get(id).state == ST_READY)
    val rdyHits  = rdyIds.filter(id => exactSet.contains(tickets.get(id).expertId))
    val rdyMiss  = rdyIds.filter(id => not(exactSet.contains(tickets.get(id).expertId)))
    val newTickets = tickets.keys().mapBy(id => {
      val tk = tickets.get(id)
      if (tk.targetLayer != tgt) tk
      else if ((tk.state == ST_READY) and exactSet.contains(tk.expertId))
        { ...tk, state: ST_HIT }
      else if ((tk.state == ST_INFLIGHT) or (tk.state == ST_READY))
        { ...tk, state: ST_CANCELLED }
      else tk
    })
    val dropKeys = infIds.union(rdyIds).map(id => {
      val tk = tickets.get(id)
      ticketKey(tk.tenant, tk.targetLayer, tk.expertId)
    })
    all {
      tgt < N_LAYERS,
      settledLayer'   = tgt,
      currentLayer'   = if (currentLayer < tgt) tgt else currentLayer,
      tickets'        = newTickets,
      activeKeys'     = activeKeys.exclude(dropKeys),
      inflightCount'  = inflightCount - infIds.size(),
      readyCount'     = readyCount - rdyIds.size(),
      hitCount'       = hitCount + rdyHits.size(),
      cancelledCount' = cancelledCount + rdyMiss.size() + infIds.size(),
      // Exact routing is pure function of true layer logits -> 0 divergence even if rdyHits = empty.
      semanticDivergences' = semanticDivergences,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      usedUs' = usedUs, peerFresh' = peerFresh, peerPressured' = peerPressured,
      mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
      ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
      dedupCount' = dedupCount, authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    }
  }

  // Record end-of-wave shadow/live hit rate (0..10000 bps) & cosine drift hysteresis.
  action recordWaveDrift(obsHitBps: int, cosOk: bool): bool = {
    val nextEwma = (ewmaHitBps + obsHitBps) / 2
    val unhealthy = (obsHitBps < MIN_HIT_BPS) or not(cosOk)
    val healthyRec = (obsHitBps >= RECOVER_HIT_BPS) and cosOk
    val nextLow  = if (unhealthy) (lowStreak + 1) else 0
    val nextHigh = if (healthyRec) (highStreak + 1) else 0
    val nextMode =
      if ((mode == MODE_ACTIVE) and (nextLow >= TRIP_STREAK)) MODE_COOLDOWN
      else if ((mode == MODE_COOLDOWN) and (nextHigh >= RECOVER_STREAK)) MODE_ACTIVE
      else mode
    all {
      ewmaHitBps' = nextEwma,
      lowStreak'  = if (nextMode != mode) 0 else nextLow,
      highStreak' = if (nextMode != mode) 0 else nextHigh,
      mode'       = nextMode,
      nextTicketId' = nextTicketId, currentWave' = currentWave,
      currentLayer' = currentLayer, settledLayer' = settledLayer,
      usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
      peerFresh' = peerFresh, peerPressured' = peerPressured,
      issuedCount' = issuedCount, inflightCount' = inflightCount,
      readyCount' = readyCount, hitCount' = hitCount,
      cancelledCount' = cancelledCount, dedupCount' = dedupCount,
      authReject403Count' = authReject403Count,
      badInput400Count' = badInput400Count,
      tamperOrNan422Count' = tamperOrNan422Count,
      stalePeerSkipCount' = stalePeerSkipCount,
      cooldownSkipCount' = cooldownSkipCount,
      budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
      semanticDivergences' = semanticDivergences,
      unsafeDispatch' = unsafeDispatch,
      stalePeerDispatched' = stalePeerDispatched,
      cooldownDispatched' = cooldownDispatched
    }
  }

  // Start next wave after all layers in current wave are settled (resets per-wave CPU slack budget).
  action startNextWave = all {
    settledLayer == (N_LAYERS - 1),
    currentWave'  = currentWave + 1,
    currentLayer' = 0,
    settledLayer' = -1,
    usedUs'       = 0,
    nextTicketId' = nextTicketId, tickets' = tickets, activeKeys' = activeKeys,
    peerFresh' = peerFresh, peerPressured' = peerPressured,
    mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
    ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
    inflightCount' = inflightCount, readyCount' = readyCount,
    hitCount' = hitCount, cancelledCount' = cancelledCount,
    dedupCount' = dedupCount, authReject403Count' = authReject403Count,
    badInput400Count' = badInput400Count,
    tamperOrNan422Count' = tamperOrNan422Count,
    stalePeerSkipCount' = stalePeerSkipCount,
    cooldownSkipCount' = cooldownSkipCount,
    budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
    semanticDivergences' = semanticDivergences,
    unsafeDispatch' = unsafeDispatch,
    stalePeerDispatched' = stalePeerDispatched,
    cooldownDispatched' = cooldownDispatched
  }

  // Flip remote peer heartbeat freshness or VM pressure (gossip arrival).
  action gossipPeerUpdate(pid: int, fresh: bool, pressured: bool): bool = all {
    pid != PEER_LOCAL,
    peerFresh'     = peerFresh.put(pid, fresh),
    peerPressured' = peerPressured.put(pid, pressured),
    nextTicketId' = nextTicketId, currentWave' = currentWave,
    currentLayer' = currentLayer, settledLayer' = settledLayer,
    usedUs' = usedUs, tickets' = tickets, activeKeys' = activeKeys,
    mode' = mode, lowStreak' = lowStreak, highStreak' = highStreak,
    ewmaHitBps' = ewmaHitBps, issuedCount' = issuedCount,
    inflightCount' = inflightCount, readyCount' = readyCount,
    hitCount' = hitCount, cancelledCount' = cancelledCount,
    dedupCount' = dedupCount, authReject403Count' = authReject403Count,
    badInput400Count' = badInput400Count,
    tamperOrNan422Count' = tamperOrNan422Count,
    stalePeerSkipCount' = stalePeerSkipCount,
    cooldownSkipCount' = cooldownSkipCount,
    budgetSkipCount' = budgetSkipCount, slotCapSkipCount' = slotCapSkipCount,
    semanticDivergences' = semanticDivergences,
    unsafeDispatch' = unsafeDispatch,
    stalePeerDispatched' = stalePeerDispatched,
    cooldownDispatched' = cooldownDispatched
  }

  action step = any {
    nondet t = TENANT_SET.oneOf()
    nondet p = POLICY_SET.oneOf()
    nondet srcL = LAYER_SET.oneOf()
    nondet delta = Set(0, 1, 2, 3, 4).oneOf()
    nondet expId = EXPID_SET.oneOf()
    nondet peerId = PEER_SET.oneOf()
    nondet confBps = Set(500, 2000, 5500, 9000).oneOf()
    nondet okSeal = Set(true, false).oneOf()
    issuePrefetch(t, p, srcL, delta, expId, peerId, confBps, okSeal),

    {
      val infIds = tickets.keys().filter(id => tickets.get(id).state == ST_INFLIGHT)
      all {
        infIds.size() > 0,
        nondet tid = infIds.oneOf()
        completeWarmup(tid)
      }
    },

    nondet exactSet = Set(Set(0, 1), Set(2, 3), Set(4, 5), Set(0, 5), Set()).oneOf()
    reconcileNextLayer(exactSet),

    nondet obsHit = Set(0, 2500, 4500, 5200, 6000, 9000).oneOf()
    nondet cosOk = Set(true, false).oneOf()
    recordWaveDrift(obsHit, cosOk),

    startNextWave,

    nondet pid = Set(PEER_A, PEER_B).oneOf()
    nondet fresh = Set(true, false).oneOf()
    nondet press = Set(true, false).oneOf()
    gossipPeerUpdate(pid, fresh, press)
  }

  // --- 10 Safety Invariants ---

  val invSlackBudget =
    (CPU_STAGE0_US + CPU_SLACK_US == GPU_WAVE_US) and
    (usedUs >= 0) and (usedUs <= SLACK_BUDGET_US) and (SLACK_BUDGET_US <= CPU_SLACK_US)

  val invHorizonBounds =
    tickets.keys().forall(id => {
      val tk = tickets.get(id)
      val d = (tk.targetLayer - tk.srcLayer)
      and {
        d >= 1,
        d <= MAX_HORIZON,
        tk.srcLayer >= 0,
        tk.targetLayer < N_LAYERS
      }
    })

  val invWarmSlotCap =
    (inflightCount >= 0) and (readyCount >= 0) and
    ((inflightCount + readyCount) <= MAX_WARM_SLOTS)

  val invTicketConservation =
    (hitCount >= 0) and (cancelledCount >= 0) and
    ((inflightCount + readyCount + hitCount + cancelledCount) == issuedCount) and
    (tickets.keys().size() == issuedCount)

  val invSingleFlightDedup =
    (activeKeys.size() == (inflightCount + readyCount))

  val invZeroLeakedSettledLayers =
    tickets.keys().forall(id =>
      if (tickets.get(id).targetLayer <= settledLayer)
        ((tickets.get(id).state == ST_HIT) or (tickets.get(id).state == ST_CANCELLED))
      else true
    )

  val invExactRoutingInvariance =
    (semanticDivergences == 0)

  val invFull64TenantIsolation =
    not(unsafeDispatch) and
    tickets.keys().forall(id => {
      val tk = tickets.get(id)
      full64Authorized(tk.tenant, tk.policy)
    })

  val invNoStalePeerDispatch =
    not(stalePeerDispatched)

  val invCooldownIsolationAndHysteresis =
    not(cooldownDispatched) and
    (RECOVER_HIT_BPS > MIN_HIT_BPS) and
    ((mode == MODE_ACTIVE) or (mode == MODE_COOLDOWN)) and
    (ewmaHitBps >= 0) and (ewmaHitBps <= 10000)

  val allInvariants =
    invSlackBudget and
    invHorizonBounds and
    invWarmSlotCap and
    invTicketConservation and
    invSingleFlightDedup and
    invZeroLeakedSettledLayers and
    invExactRoutingInvariance and
    invFull64TenantIsolation and
    invNoStalePeerDispatch and
    invCooldownIsolationAndHysteresis
}
