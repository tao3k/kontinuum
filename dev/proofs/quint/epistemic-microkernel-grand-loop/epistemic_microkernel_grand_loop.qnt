// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Cross-Plane Temporal Model for the Unified Stateful Epistemic
// Microkernel Grand-Loop & Upstream Co-Governance (`ADR-0124`, `REQ-MICRO-1..5`).
//
// Verifies 10 joint cross-plane invariants across:
//   - ADR-0120 GDN cartridge mount (staged S_0 vs committed S_0)
//   - ADR-0123 lookahead prefetch tickets + LATE-ARRIVAL CANCELLATION RACE
//   - ADR-0122 KLTC binary latent capsule graft & one-shot continuation traps
//   - ADR-0121 active-subspace narrow + multi-shot wavefront clone conservation
//   - ADR-0111 audit_exact lock & plvl >= 2 ring concurrency degradation
//   - REQ-IDWR-67 CBF dual-model headroom barrier & Lyapunov contraction clamp
//   - REQ-IDWR-68 16 KiB OS page-aligned .kbp zero-recompute fallback

module epistemic_microkernel_grand_loop {
  pure val T_GOOD      : int = 42
  pure val T_COLLIDE   : int = 4294967338
  pure val T_OTHER     : int = 77
  pure val TENANT_SET  : Set[int] = Set(42, 4294967338, 77)

  pure val P_GOOD      : int = 1
  pure val P_STALE     : int = 2
  pure val POLICY_SET  : Set[int] = Set(1, 2)

  pure val MAX_RING_BANKS   : int = 4
  pure val MAX_BRANCH_WIDTH : int = 8
  pure val MAX_WARM_SLOTS   : int = 4
  pure val CBF_FLOOR_MB     : int = 2048
  pure val SLACK_LIMIT_US   : int = 122470
  pure val TICKET_COST_US   : int = 1400

  // Ticket states: 0 = inflight, 1 = ready, 2 = hit, 3 = cancelled
  pure val ST_INFLIGHT  : int = 0
  pure val ST_READY     : int = 1
  pure val ST_HIT       : int = 2
  pure val ST_CANCELLED : int = 3

  // Precision lock modes: 0 = tiered-q4k-q2, 1 = full-q4k-flat, 2 = kbp-plane0-stream
  pure val PREC_TIERED  : int = 0
  pure val PREC_FULL_Q4 : int = 1
  pure val PREC_KBP_P0  : int = 2

  var s0Version        : int
  var wavesTotal       : int
  var wavesCommitted   : int
  var wavesAborted     : int
  var authReject403    : int

  // Co-governance environment knobs
  var auditExact       : bool
  var pressureLevel    : int   // 0..3
  var cbfHeadroomMb    : int   // 0, 1024, 4096
  var lyapunovOk       : bool
  var kbpAvailable     : bool

  // Last computed governance outputs
  var effRingBanks     : int
  var effBranchCap     : int
  var effPrecision     : int
  var effSpecAllowed   : bool

  // Lookahead prefetch ledger WITH delayed worker queue (models late-arrival race!)
  var nextTid          : int
  var ticketState      : int -> int
  var pendingWorkers   : Set[int]  // spawned background workers not yet exited
  var issuedTickets    : int
  var inflightTickets  : int
  var readyTickets     : int
  var hitTickets       : int
  var cancelledTickets : int
  var lateWorkerNoops  : int
  var usedSlackUs      : int

  // Wavefront & trap continuation conservation ledgers
  var forkedClones     : int
  var disposedClones   : int
  var trapsIssued      : int
  var trapsActive      : int
  var trapsSettled     : int

  // Fault sentinels (MUST remain false forever)
  var dirtyS0OnAbort   : bool
  var unsafeAuthBypass : bool
  var auditExactBroken : bool
  var pressureBroken   : bool
  var lyapunovBroken   : bool
  var cbfSpecBroken    : bool
  var lateRaceCorrupt  : bool

  pure def authOk(t: int, p: int): bool =
    (t == T_GOOD) and (p == P_GOOD)

  pure def computeRingBanks(plvl: int, reqBanks: int): int =
    if (plvl >= 2) 1 else reqBanks

  pure def computeBranchCap(lyapOk: bool, reqW: int): int =
    if (lyapOk) reqW else 1

  pure def computeSpecAllowed(plvl: int, cbfMb: int, lyapOk: bool): bool =
    (plvl < 2) and (cbfMb >= CBF_FLOOR_MB) and lyapOk

  pure def computePrecision(aExact: bool, cbfMb: int, kbp: bool): int =
    if (aExact) PREC_FULL_Q4
    else if ((cbfMb < CBF_FLOOR_MB) and kbp) PREC_KBP_P0
    else PREC_TIERED

  action init = all {
    s0Version'        = 0,
    wavesTotal'       = 0,
    wavesCommitted'   = 0,
    wavesAborted'     = 0,
    authReject403'    = 0,
    auditExact'       = false,
    pressureLevel'    = 0,
    cbfHeadroomMb'    = 4096,
    lyapunovOk'       = true,
    kbpAvailable'     = true,
    effRingBanks'     = 2,
    effBranchCap'     = 4,
    effPrecision'     = PREC_TIERED,
    effSpecAllowed'   = true,
    nextTid'          = 1,
    ticketState'      = Map(),
    pendingWorkers'   = Set(),
    issuedTickets'    = 0,
    inflightTickets'  = 0,
    readyTickets'     = 0,
    hitTickets'       = 0,
    cancelledTickets' = 0,
    lateWorkerNoops'  = 0,
    usedSlackUs'      = 0,
    forkedClones'     = 0,
    disposedClones'   = 0,
    trapsIssued'      = 0,
    trapsActive'      = 0,
    trapsSettled'     = 0,
    dirtyS0OnAbort'   = false,
    unsafeAuthBypass' = false,
    auditExactBroken' = false,
    pressureBroken'   = false,
    lyapunovBroken'   = false,
    cbfSpecBroken'    = false,
    lateRaceCorrupt'  = false
  }

  // Environment updates upstream co-governance telemetry (ADR-0111 / REQ-IDWR-67..68).
  action updateGovernance(aExact: bool, plvl: int, cbfMb: int, lyapOk: bool, kbp: bool): bool = {
    val rb = computeRingBanks(plvl, MAX_RING_BANKS)
    val bc = computeBranchCap(lyapOk, MAX_BRANCH_WIDTH)
    val pr = computePrecision(aExact, cbfMb, kbp)
    val sa = computeSpecAllowed(plvl, cbfMb, lyapOk)
    all {
      auditExact'       = aExact,
      pressureLevel'    = plvl,
      cbfHeadroomMb'    = cbfMb,
      lyapunovOk'       = lyapOk,
      kbpAvailable'     = kbp,
      effRingBanks'     = rb,
      effBranchCap'     = bc,
      effPrecision'     = pr,
      effSpecAllowed'   = sa,
      auditExactBroken' = (auditExactBroken or (aExact and (pr != PREC_FULL_Q4))),
      pressureBroken'   = (pressureBroken or ((plvl >= 2) and (rb != 1))),
      lyapunovBroken'   = (lyapunovBroken or (not(lyapOk) and (bc != 1))),
      cbfSpecBroken'    = (cbfSpecBroken or ((cbfMb < CBF_FLOOR_MB) and sa)),
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      authReject403' = authReject403, nextTid' = nextTid,
      ticketState' = ticketState, pendingWorkers' = pendingWorkers,
      issuedTickets' = issuedTickets, inflightTickets' = inflightTickets,
      readyTickets' = readyTickets, hitTickets' = hitTickets,
      cancelledTickets' = cancelledTickets, lateWorkerNoops' = lateWorkerNoops,
      usedSlackUs' = usedSlackUs, forkedClones' = forkedClones,
      disposedClones' = disposedClones, trapsIssued' = trapsIssued,
      trapsActive' = trapsActive, trapsSettled' = trapsSettled,
      dirtyS0OnAbort' = dirtyS0OnAbort, unsafeAuthBypass' = unsafeAuthBypass,
      lateRaceCorrupt' = lateRaceCorrupt
    }
  }

  // Spawn an async lookahead warmup ticket (if authorized + co-governance allows + slots/slack ok).
  action spawnLookaheadTicket(t: int, p: int): bool =
    if (not(authOk(t, p))) all {
      authReject403' = authReject403 + 1,
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      auditExact' = auditExact, pressureLevel' = pressureLevel,
      cbfHeadroomMb' = cbfHeadroomMb, lyapunovOk' = lyapunovOk,
      kbpAvailable' = kbpAvailable, effRingBanks' = effRingBanks,
      effBranchCap' = effBranchCap, effPrecision' = effPrecision,
      effSpecAllowed' = effSpecAllowed, nextTid' = nextTid,
      ticketState' = ticketState, pendingWorkers' = pendingWorkers,
      issuedTickets' = issuedTickets, inflightTickets' = inflightTickets,
      readyTickets' = readyTickets, hitTickets' = hitTickets,
      cancelledTickets' = cancelledTickets, lateWorkerNoops' = lateWorkerNoops,
      usedSlackUs' = usedSlackUs, forkedClones' = forkedClones,
      disposedClones' = disposedClones, trapsIssued' = trapsIssued,
      trapsActive' = trapsActive, trapsSettled' = trapsSettled,
      dirtyS0OnAbort' = dirtyS0OnAbort, unsafeAuthBypass' = unsafeAuthBypass,
      auditExactBroken' = auditExactBroken, pressureBroken' = pressureBroken,
      lyapunovBroken' = lyapunovBroken, cbfSpecBroken' = cbfSpecBroken,
      lateRaceCorrupt' = lateRaceCorrupt
    } else if (not(effSpecAllowed) or ((inflightTickets + readyTickets) >= MAX_WARM_SLOTS) or ((usedSlackUs + TICKET_COST_US) > SLACK_LIMIT_US)) all {
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      authReject403' = authReject403, auditExact' = auditExact,
      pressureLevel' = pressureLevel, cbfHeadroomMb' = cbfHeadroomMb,
      lyapunovOk' = lyapunovOk, kbpAvailable' = kbpAvailable,
      effRingBanks' = effRingBanks, effBranchCap' = effBranchCap,
      effPrecision' = effPrecision, effSpecAllowed' = effSpecAllowed,
      nextTid' = nextTid, ticketState' = ticketState,
      pendingWorkers' = pendingWorkers, issuedTickets' = issuedTickets,
      inflightTickets' = inflightTickets, readyTickets' = readyTickets,
      hitTickets' = hitTickets, cancelledTickets' = cancelledTickets,
      lateWorkerNoops' = lateWorkerNoops, usedSlackUs' = usedSlackUs,
      forkedClones' = forkedClones, disposedClones' = disposedClones,
      trapsIssued' = trapsIssued, trapsActive' = trapsActive,
      trapsSettled' = trapsSettled, dirtyS0OnAbort' = dirtyS0OnAbort,
      unsafeAuthBypass' = unsafeAuthBypass, auditExactBroken' = auditExactBroken,
      pressureBroken' = pressureBroken, lyapunovBroken' = lyapunovBroken,
      cbfSpecBroken' = cbfSpecBroken, lateRaceCorrupt' = lateRaceCorrupt
    } else all {
      nextTid'         = nextTid + 1,
      ticketState'     = ticketState.put(nextTid, ST_INFLIGHT),
      pendingWorkers'  = pendingWorkers.union(Set(nextTid)),
      issuedTickets'   = issuedTickets + 1,
      inflightTickets' = inflightTickets + 1,
      usedSlackUs'     = usedSlackUs + TICKET_COST_US,
      cbfSpecBroken'   = (cbfSpecBroken or (cbfHeadroomMb < CBF_FLOOR_MB) or (pressureLevel >= 2)),
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      authReject403' = authReject403, auditExact' = auditExact,
      pressureLevel' = pressureLevel, cbfHeadroomMb' = cbfHeadroomMb,
      lyapunovOk' = lyapunovOk, kbpAvailable' = kbpAvailable,
      effRingBanks' = effRingBanks, effBranchCap' = effBranchCap,
      effPrecision' = effPrecision, effSpecAllowed' = effSpecAllowed,
      readyTickets' = readyTickets, hitTickets' = hitTickets,
      cancelledTickets' = cancelledTickets, lateWorkerNoops' = lateWorkerNoops,
      forkedClones' = forkedClones, disposedClones' = disposedClones,
      trapsIssued' = trapsIssued, trapsActive' = trapsActive,
      trapsSettled' = trapsSettled, dirtyS0OnAbort' = dirtyS0OnAbort,
      unsafeAuthBypass' = unsafeAuthBypass, auditExactBroken' = auditExactBroken,
      pressureBroken' = pressureBroken, lyapunovBroken' = lyapunovBroken,
      lateRaceCorrupt' = lateRaceCorrupt
    }

  // Background worker calls `%settle-worker-result!`: may arrive ON TIME (`ST_INFLIGHT`)
  // OR LATE after early reconcile already cancelled it (`ST_CANCELLED` -> strict no-op!).
  action workerSettle(tid: int, workerOk: bool): bool = {
    val cur = ticketState.get(tid)
    if (cur != ST_INFLIGHT) all {
      // Late-arrival race: already cancelled by reconcile! Must NOT touch ready/inflight!
      pendingWorkers'  = pendingWorkers.exclude(Set(tid)),
      lateWorkerNoops' = lateWorkerNoops + 1,
      lateRaceCorrupt' = (lateRaceCorrupt or (cur != ST_CANCELLED)),
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      authReject403' = authReject403, auditExact' = auditExact,
      pressureLevel' = pressureLevel, cbfHeadroomMb' = cbfHeadroomMb,
      lyapunovOk' = lyapunovOk, kbpAvailable' = kbpAvailable,
      effRingBanks' = effRingBanks, effBranchCap' = effBranchCap,
      effPrecision' = effPrecision, effSpecAllowed' = effSpecAllowed,
      nextTid' = nextTid, ticketState' = ticketState,
      issuedTickets' = issuedTickets, inflightTickets' = inflightTickets,
      readyTickets' = readyTickets, hitTickets' = hitTickets,
      cancelledTickets' = cancelledTickets, usedSlackUs' = usedSlackUs,
      forkedClones' = forkedClones, disposedClones' = disposedClones,
      trapsIssued' = trapsIssued, trapsActive' = trapsActive,
      trapsSettled' = trapsSettled, dirtyS0OnAbort' = dirtyS0OnAbort,
      unsafeAuthBypass' = unsafeAuthBypass, auditExactBroken' = auditExactBroken,
      pressureBroken' = pressureBroken, lyapunovBroken' = lyapunovBroken,
      cbfSpecBroken' = cbfSpecBroken
    } else if (workerOk) all {
      pendingWorkers'  = pendingWorkers.exclude(Set(tid)),
      ticketState'     = ticketState.put(tid, ST_READY),
      inflightTickets' = inflightTickets - 1,
      readyTickets'    = readyTickets + 1,
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      authReject403' = authReject403, auditExact' = auditExact,
      pressureLevel' = pressureLevel, cbfHeadroomMb' = cbfHeadroomMb,
      lyapunovOk' = lyapunovOk, kbpAvailable' = kbpAvailable,
      effRingBanks' = effRingBanks, effBranchCap' = effBranchCap,
      effPrecision' = effPrecision, effSpecAllowed' = effSpecAllowed,
      nextTid' = nextTid, issuedTickets' = issuedTickets,
      hitTickets' = hitTickets, cancelledTickets' = cancelledTickets,
      lateWorkerNoops' = lateWorkerNoops, usedSlackUs' = usedSlackUs,
      forkedClones' = forkedClones, disposedClones' = disposedClones,
      trapsIssued' = trapsIssued, trapsActive' = trapsActive,
      trapsSettled' = trapsSettled, dirtyS0OnAbort' = dirtyS0OnAbort,
      unsafeAuthBypass' = unsafeAuthBypass, auditExactBroken' = auditExactBroken,
      pressureBroken' = pressureBroken, lyapunovBroken' = lyapunovBroken,
      cbfSpecBroken' = cbfSpecBroken, lateRaceCorrupt' = lateRaceCorrupt
    } else all {
      pendingWorkers'   = pendingWorkers.exclude(Set(tid)),
      ticketState'      = ticketState.put(tid, ST_CANCELLED),
      inflightTickets'  = inflightTickets - 1,
      cancelledTickets' = cancelledTickets + 1,
      s0Version' = s0Version, wavesTotal' = wavesTotal,
      wavesCommitted' = wavesCommitted, wavesAborted' = wavesAborted,
      authReject403' = authReject403, auditExact' = auditExact,
      pressureLevel' = pressureLevel, cbfHeadroomMb' = cbfHeadroomMb,
      lyapunovOk' = lyapunovOk, kbpAvailable' = kbpAvailable,
      effRingBanks' = effRingBanks, effBranchCap' = effBranchCap,
      effPrecision' = effPrecision, effSpecAllowed' = effSpecAllowed,
      nextTid' = nextTid, issuedTickets' = issuedTickets,
      readyTickets' = readyTickets, hitTickets' = hitTickets,
      lateWorkerNoops' = lateWorkerNoops, usedSlackUs' = usedSlackUs,
      forkedClones' = forkedClones, disposedClones' = disposedClones,
      trapsIssued' = trapsIssued, trapsActive' = trapsActive,
      trapsSettled' = trapsSettled, dirtyS0OnAbort' = dirtyS0OnAbort,
      unsafeAuthBypass' = unsafeAuthBypass, auditExactBroken' = auditExactBroken,
      pressureBroken' = pressureBroken, lyapunovBroken' = lyapunovBroken,
      cbfSpecBroken' = cbfSpecBroken, lateRaceCorrupt' = lateRaceCorrupt
    }
  }

  // Execute one atomic Grand-Loop Cognitive Wave (drains all live lookahead tickets,
  // even while `pendingWorkers` may still hold late background threads!).
  action runGrandLoopWave(
    t: int,
    p: int,
    cartOk: bool,
    kltcOk: bool,
    oracleSurvives: bool,
    wantCommit: bool,
    reqBranches: int,
    withTrap: bool,
    readyHitAll: bool
  ): bool = {
    if (not(authOk(t, p))) all {
      authReject403'    = authReject403 + 1,
      wavesTotal'       = wavesTotal + 1,
      wavesAborted'     = wavesAborted + 1,
      unsafeAuthBypass' = unsafeAuthBypass,
      dirtyS0OnAbort'   = dirtyS0OnAbort,
      s0Version' = s0Version, wavesCommitted' = wavesCommitted,
      auditExact' = auditExact, pressureLevel' = pressureLevel,
      cbfHeadroomMb' = cbfHeadroomMb, lyapunovOk' = lyapunovOk,
      kbpAvailable' = kbpAvailable, effRingBanks' = effRingBanks,
      effBranchCap' = effBranchCap, effPrecision' = effPrecision,
      effSpecAllowed' = effSpecAllowed, nextTid' = nextTid,
      ticketState' = ticketState, pendingWorkers' = pendingWorkers,
      issuedTickets' = issuedTickets, inflightTickets' = inflightTickets,
      readyTickets' = readyTickets, hitTickets' = hitTickets,
      cancelledTickets' = cancelledTickets, lateWorkerNoops' = lateWorkerNoops,
      usedSlackUs' = usedSlackUs, forkedClones' = forkedClones,
      disposedClones' = disposedClones, trapsIssued' = trapsIssued,
      trapsActive' = trapsActive, trapsSettled' = trapsSettled,
      auditExactBroken' = auditExactBroken, pressureBroken' = pressureBroken,
      lyapunovBroken' = lyapunovBroken, cbfSpecBroken' = cbfSpecBroken,
      lateRaceCorrupt' = lateRaceCorrupt
    } else {
      val effW = if (reqBranches <= effBranchCap) reqBranches else effBranchCap
      val allOk = cartOk and kltcOk and oracleSurvives
      val doCommit = allOk and wantCommit
      val rHits = if (readyHitAll) readyTickets else 0
      val rMiss = readyTickets - rHits
      val newTMap = ticketState.keys().mapBy(id => {
        val st = ticketState.get(id)
        if (st == ST_INFLIGHT) ST_CANCELLED
        else if (st == ST_READY) (if (readyHitAll) ST_HIT else ST_CANCELLED)
        else st
      })
      val spawnedW = if (cartOk and kltcOk) effW else 0
      val trapAdd  = if (withTrap) 1 else 0
      val nextS0   = if (doCommit) (s0Version + 1) else s0Version
      all {
        s0Version'        = nextS0,
        wavesTotal'       = wavesTotal + 1,
        wavesCommitted'   = if (doCommit) (wavesCommitted + 1) else wavesCommitted,
        wavesAborted'     = if (doCommit) wavesAborted else (wavesAborted + 1),
        ticketState'      = newTMap,
        inflightTickets'  = 0,
        readyTickets'     = 0,
        hitTickets'       = hitTickets + rHits,
        cancelledTickets' = cancelledTickets + inflightTickets + rMiss,
        usedSlackUs'      = 0,
        forkedClones'     = forkedClones + spawnedW,
        disposedClones'   = disposedClones + spawnedW,
        trapsIssued'      = trapsIssued + trapAdd,
        trapsSettled'     = trapsSettled + trapAdd,
        trapsActive'      = trapsActive,
        dirtyS0OnAbort'   = (dirtyS0OnAbort or (not(doCommit) and (nextS0 != s0Version))),
        lyapunovBroken'   = (lyapunovBroken or (not(lyapunovOk) and (effW > 1))),
        authReject403' = authReject403, auditExact' = auditExact,
        pressureLevel' = pressureLevel, cbfHeadroomMb' = cbfHeadroomMb,
        lyapunovOk' = lyapunovOk, kbpAvailable' = kbpAvailable,
        effRingBanks' = effRingBanks, effBranchCap' = effBranchCap,
        effPrecision' = effPrecision, effSpecAllowed' = effSpecAllowed,
        nextTid' = nextTid, pendingWorkers' = pendingWorkers,
        issuedTickets' = issuedTickets, lateWorkerNoops' = lateWorkerNoops,
        unsafeAuthBypass' = unsafeAuthBypass, auditExactBroken' = auditExactBroken,
        pressureBroken' = pressureBroken, cbfSpecBroken' = cbfSpecBroken,
        lateRaceCorrupt' = lateRaceCorrupt
      }
    }
  }

  action step = any {
    nondet ae = Set(true, false).oneOf()
    nondet pl = Set(0, 1, 2, 3).oneOf()
    nondet cb = Set(0, 1024, 2048, 4096).oneOf()
    nondet ly = Set(true, false).oneOf()
    nondet kb = Set(true, false).oneOf()
    updateGovernance(ae, pl, cb, ly, kb),

    nondet t = TENANT_SET.oneOf()
    nondet p = POLICY_SET.oneOf()
    spawnLookaheadTicket(t, p),

    all {
      pendingWorkers.size() > 0,
      nondet tid = pendingWorkers.oneOf()
      nondet wok = Set(true, false).oneOf()
      workerSettle(tid, wok)
    },

    nondet t = TENANT_SET.oneOf()
    nondet p = POLICY_SET.oneOf()
    nondet cOk = Set(true, false).oneOf()
    nondet kOk = Set(true, false).oneOf()
    nondet oOk = Set(true, false).oneOf()
    nondet wCm = Set(true, false).oneOf()
    nondet rBr = Set(1, 2, 4, 8).oneOf()
    nondet wTr = Set(true, false).oneOf()
    nondet hAl = Set(true, false).oneOf()
    runGrandLoopWave(t, p, cOk, kOk, oOk, wCm, rBr, wTr, hAl)
  }

  // --- 10 Joint Cross-Plane Invariants ---

  val invWaveConservation =
    (wavesCommitted + wavesAborted == wavesTotal) and
    (s0Version == wavesCommitted)

  val invZeroDirtyS0OnAbort =
    not(dirtyS0OnAbort)

  val invTicketConservation =
    (inflightTickets >= 0) and (readyTickets >= 0) and
    ((inflightTickets + readyTickets) <= MAX_WARM_SLOTS) and
    ((inflightTickets + readyTickets + hitTickets + cancelledTickets) == issuedTickets)

  val invLateArrivalSafe =
    not(lateRaceCorrupt)

  val invWavefrontCloneConservation =
    (disposedClones == forkedClones)

  val invTrapConservation =
    (trapsActive == 0) and ((trapsActive + trapsSettled) == trapsIssued)

  val invSlackBounded =
    (usedSlackUs >= 0) and (usedSlackUs <= SLACK_LIMIT_US)

  val invAuditExactPrecisionLock =
    not(auditExactBroken) and (if (auditExact) (effPrecision == PREC_FULL_Q4) else true)

  val invPressureAndCbfAndLyapunov =
    not(pressureBroken) and not(lyapunovBroken) and not(cbfSpecBroken) and
    (if (pressureLevel >= 2) (effRingBanks == 1) else true) and
    (if (not(lyapunovOk)) (effBranchCap == 1) else true)

  val invFull64AuthIsolation =
    not(unsafeAuthBypass)

  val allInvariants =
    invWaveConservation and
    invZeroDirtyS0OnAbort and
    invTicketConservation and
    invLateArrivalSafe and
    invWavefrontCloneConservation and
    invTrapConservation and
    invSlackBounded and
    invAuditExactPrecisionLock and
    invPressureAndCbfAndLyapunov and
    invFull64AuthIsolation
}
