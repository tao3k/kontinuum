// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.Proofs.Server.ChatTurnPrefixAndWorkerLifecycleSpec
// Feature: Quint state-machine specification binding directly to REAL production
//   modules via `leanpoo-verify` ITF differential conformance + source mutation:
//     - `runtime/residency/features/idwr-mesh/full-rt-span-bridge.ss`
//         (longest-prefix KV/GDN reuse beating stale `mt-slot` prompt snapshots)
//     - `server/http-plane/features/cluster-gateway/moe-worker-main.ss`
//         (`--help` immediate exit, invalid-port reject, parent-pipe EOF zero-orphan shutdown)
//     - `runtime/residency/features/idwr-mesh/full-rt-rpc.ss` & `models/mtl-graph/chat-templates.ss`
//         (budget-bounded async prefetch floor safety + unified `enable_thinking` across Gemma-4/Qwen)

module chat_turn_prefix_and_worker_lifecycle_spec {
  pure val STRAT_COLD        = 0
  pure val STRAT_EXACT_SLOT  = 1
  pure val STRAT_LIVE_EXACT  = 2
  pure val STRAT_GQA_REWIND  = 3
  pure val STRAT_MT_SLOT     = 4
  pure val STRAT_PREFIX_SLOT = 5

  pure val PHASE_IDLE    = 0
  pure val PHASE_RUNNING = 1
  pure val PHASE_STOPPED = 2

  pure val FLOOR_RAM_MB  = 8192
  pure val PREFETCH_GUARD_MB = 512

  // Domain A: Multi-turn prefix reuse state (`full-rt-span-bridge.ss`)
  var mtLen: int
  var liveKvLen: int
  var liveLcp: int
  var nPids: int
  var hasRec: bool
  var lastStrategy: int
  var lastReuseLen: int
  var wastedRecompute: int
  var longTurnLiveHits: int
  var turnSeq: int

  // Domain B: Worker CLI & zero-orphan parent-pipe EOF lifecycle (`moe-worker-main.ss`)
  var workerPhase: int
  var parentAlive: bool
  var pipeArmed: bool
  var gpuBufs: int
  var helpExitCount: int
  var invalidExitCount: int
  var cleanEofStops: int
  var helpHangs: int
  var orphanLeaks: int

  // Domain C: Async prefetch floor & unified thinking (`full-rt-rpc.ss` + `chat-templates.ss`)
  var availRamMb: int
  var fileMb: int
  var prefetchMb: int
  var prefetchSeq: int
  var prefetchFloorViolations: int
  var thinkingEnabled: bool
  var gemmaOpenThink: bool
  var qwenOpenThink: bool

  pure def computePrefetchBudget(avail: int, floor: int, fmb: int): int = {
    val headroom = avail - (floor + PREFETCH_GUARD_MB)
    if (headroom <= 0) 0
    else if (headroom < fmb) headroom
    else fmb
  }

  // Canonical SSOT longest-prefix selector: strictly chooses the valid reuse
  // candidate with maximum reusable token count (breaking ties in favor of live KV).
  pure def selectReuseStrategy(
    np: int, mt: int, liveLen: int, lcp: int, rec: bool
  ): { strat: int, reuse: int } = {
    val liveExOk = liveLen > 0 and lcp > 0 and lcp == liveLen and lcp < np
    val gqaRwOk  = liveLen > 0 and not(rec) and lcp > 0 and lcp < liveLen and lcp < np
    val liveBest = if (liveExOk or gqaRwOk) lcp else 0
    val liveStr  = if (liveExOk) STRAT_LIVE_EXACT else if (gqaRwOk) STRAT_GQA_REWIND else STRAT_COLD
    val mtOk     = mt > 0 and mt < np
    val mtBest   = if (mtOk) mt else 0
    if (liveBest > 0 and liveBest >= mtBest)
      { strat: liveStr, reuse: liveBest }
    else if (mtBest > 0)
      { strat: STRAT_MT_SLOT, reuse: mtBest }
    else
      { strat: STRAT_COLD, reuse: 0 }
  }

  val invLongestPrefix = all {
    wastedRecompute == 0,
    lastReuseLen >= 0,
    lastReuseLen <= nPids,
  }

  val invZeroOrphanNoHelpHang = all {
    helpHangs == 0,
    orphanLeaks == 0,
    if (workerPhase == PHASE_STOPPED) gpuBufs == 0 else true,
    if (pipeArmed and not(parentAlive)) workerPhase == PHASE_STOPPED else true,
  }

  val invPrefetchAndThinking = all {
    prefetchFloorViolations == 0,
    prefetchMb >= 0,
    prefetchMb <= fileMb,
    if (availRamMb >= FLOOR_RAM_MB + PREFETCH_GUARD_MB)
      availRamMb - prefetchMb >= FLOOR_RAM_MB + PREFETCH_GUARD_MB
    else
      prefetchMb == 0,
    gemmaOpenThink == thinkingEnabled,
    qwenOpenThink == thinkingEnabled,
  }

  val invAll = all {
    invLongestPrefix,
    invZeroOrphanNoHelpHang,
    invPrefetchAndThinking,
  }

  // Goal-directed adversarial reachability predicates for `leanpoo-verify`
  val goalReachLongTurnLiveHit = not(longTurnLiveHits >= 1)
  val goalReachZeroOrphanAndHelp = not(cleanEofStops >= 1 and helpExitCount >= 1)

  action init = all {
    mtLen' = 0,
    liveKvLen' = 0,
    liveLcp' = 0,
    nPids' = 0,
    hasRec' = false,
    lastStrategy' = STRAT_COLD,
    lastReuseLen' = 0,
    wastedRecompute' = 0,
    longTurnLiveHits' = 0,
    turnSeq' = 0,

    workerPhase' = PHASE_IDLE,
    parentAlive' = true,
    pipeArmed' = false,
    gpuBufs' = 0,
    helpExitCount' = 0,
    invalidExitCount' = 0,
    cleanEofStops' = 0,
    helpHangs' = 0,
    orphanLeaks' = 0,

    availRamMb' = 16384,
    fileMb' = 14000,
    prefetchMb' = 0,
    prefetchSeq' = 0,
    prefetchFloorViolations' = 0,
    thinkingEnabled' = false,
    gemmaOpenThink' = false,
    qwenOpenThink' = false,
  }

  action keepDomainA = all {
    mtLen' = mtLen,
    liveKvLen' = liveKvLen,
    liveLcp' = liveLcp,
    nPids' = nPids,
    hasRec' = hasRec,
    lastStrategy' = lastStrategy,
    lastReuseLen' = lastReuseLen,
    wastedRecompute' = wastedRecompute,
    longTurnLiveHits' = longTurnLiveHits,
    turnSeq' = turnSeq,
  }

  action keepDomainB = all {
    workerPhase' = workerPhase,
    parentAlive' = parentAlive,
    pipeArmed' = pipeArmed,
    gpuBufs' = gpuBufs,
    helpExitCount' = helpExitCount,
    invalidExitCount' = invalidExitCount,
    cleanEofStops' = cleanEofStops,
    helpHangs' = helpHangs,
    orphanLeaks' = orphanLeaks,
  }

  action keepDomainC = all {
    availRamMb' = availRamMb,
    fileMb' = fileMb,
    prefetchMb' = prefetchMb,
    prefetchSeq' = prefetchSeq,
    prefetchFloorViolations' = prefetchFloorViolations,
    thinkingEnabled' = thinkingEnabled,
    gemmaOpenThink' = gemmaOpenThink,
    qwenOpenThink' = qwenOpenThink,
  }

  // Domain A1: Turn 1 runs, records short prompt snapshot `mtLen = 16`,
  // then generates a long story (`liveKvLen` advances to 1280).
  action runTurnOneStory(rec: bool): bool = all {
    mtLen' = 16,
    liveKvLen' = 1280,
    liveLcp' = 0,
    nPids' = 16,
    hasRec' = rec,
    lastStrategy' = STRAT_COLD,
    lastReuseLen' = 0,
    wastedRecompute' = wastedRecompute,
    longTurnLiveHits' = longTurnLiveHits,
    turnSeq' = turnSeq,
    keepDomainB,
    keepDomainC,
  }

  // Domain A2: Turn 2 follow-up arrives with `np = 1300` tokens matching live KV
  // (`lcp = 1280` exact or `lcp = 1260` partial GQA rewind), while `mtLen = 16` is also a prefix!
  action runTurnTwoFollowup(lcpCand: int): bool = {
    val np = 1300
    val effLcp = if (liveKvLen > 0) lcpCand else 0
    val sel = selectReuseStrategy(np, mtLen, liveKvLen, effLcp, hasRec)
    val optLive = if (liveKvLen > 0 and effLcp > 0 and (effLcp == liveKvLen or not(hasRec))) effLcp else 0
    val wasted = if (optLive > mtLen and sel.reuse < optLive) 1 else 0
    val longHit = if (mtLen > 0 and optLive > mtLen and sel.reuse == optLive) 1 else 0
    all {
      mtLen' = mtLen,
      liveKvLen' = np,
      liveLcp' = effLcp,
      nPids' = np,
      hasRec' = hasRec,
      lastStrategy' = sel.strat,
      lastReuseLen' = sel.reuse,
      wastedRecompute' = wastedRecompute + wasted,
      longTurnLiveHits' = longTurnLiveHits + longHit,
      turnSeq' = turnSeq + 1,
      keepDomainB,
      keepDomainC,
    }
  }

  // Domain B1: Invoke `kontinuum worker --help` (must exit immediately, NEVER hang).
  action workerCliHelp: bool = all {
    keepDomainA,
    workerPhase' = workerPhase,
    parentAlive' = parentAlive,
    pipeArmed' = pipeArmed,
    gpuBufs' = gpuBufs,
    helpExitCount' = helpExitCount + 1,
    invalidExitCount' = invalidExitCount,
    cleanEofStops' = cleanEofStops,
    helpHangs' = helpHangs,
    orphanLeaks' = orphanLeaks,
    keepDomainC,
  }

  // Domain B2: Invoke `kontinuum worker bogus-port` (must reject with rc=2, NEVER start).
  action workerCliInvalidPort: bool = all {
    keepDomainA,
    workerPhase' = workerPhase,
    parentAlive' = parentAlive,
    pipeArmed' = pipeArmed,
    gpuBufs' = gpuBufs,
    helpExitCount' = helpExitCount,
    invalidExitCount' = invalidExitCount + 1,
    cleanEofStops' = cleanEofStops,
    helpHangs' = helpHangs,
    orphanLeaks' = orphanLeaks,
    keepDomainC,
  }

  // Domain B3: Gateway spawns worker with parent-pipe `'A'` arm handshake and allocates GPU bufs.
  action workerStartArmed: bool = all {
    keepDomainA,
    workerPhase' = if (workerPhase == PHASE_IDLE) PHASE_RUNNING else workerPhase,
    parentAlive' = if (workerPhase == PHASE_IDLE) true else parentAlive,
    pipeArmed' = if (workerPhase == PHASE_IDLE) true else pipeArmed,
    gpuBufs' = if (workerPhase == PHASE_IDLE) 4 else gpuBufs,
    helpExitCount' = helpExitCount,
    invalidExitCount' = invalidExitCount,
    cleanEofStops' = cleanEofStops,
    helpHangs' = helpHangs,
    orphanLeaks' = orphanLeaks,
    keepDomainC,
  }

  // Domain B4: Parent gateway dies (SIGTERM/SIGKILL) -> OS delivers stdin pipe EOF ->
  // worker transitions immediately to STOPPED and frees all GPU buffers (0 orphans!).
  action parentDiesPipeEof: bool = all {
    keepDomainA,
    workerPhase' = if (workerPhase == PHASE_RUNNING and pipeArmed) PHASE_STOPPED else workerPhase,
    parentAlive' = if (workerPhase == PHASE_RUNNING and pipeArmed) false else parentAlive,
    pipeArmed' = pipeArmed,
    gpuBufs' = if (workerPhase == PHASE_RUNNING and pipeArmed) 0 else gpuBufs,
    helpExitCount' = helpExitCount,
    invalidExitCount' = invalidExitCount,
    cleanEofStops' = if (workerPhase == PHASE_RUNNING and pipeArmed) cleanEofStops + 1 else cleanEofStops,
    helpHangs' = helpHangs,
    orphanLeaks' = orphanLeaks,
    keepDomainC,
  }

  // Domain B5: Reset stopped worker back to IDLE for subsequent spawn cycles.
  action workerResetIdle: bool = all {
    keepDomainA,
    workerPhase' = if (workerPhase == PHASE_STOPPED) PHASE_IDLE else workerPhase,
    parentAlive' = if (workerPhase == PHASE_STOPPED) true else parentAlive,
    pipeArmed' = if (workerPhase == PHASE_STOPPED) false else pipeArmed,
    gpuBufs' = if (workerPhase == PHASE_STOPPED) 0 else gpuBufs,
    helpExitCount' = helpExitCount,
    invalidExitCount' = invalidExitCount,
    cleanEofStops' = cleanEofStops,
    helpHangs' = helpHangs,
    orphanLeaks' = orphanLeaks,
    keepDomainC,
  }

  // Domain C1: Async weight prefetch budget under varying available RAM (including tight 7.9 GiB!).
  action planAsyncPrefetch(avail: int, fmb: int): bool = {
    val bud = computePrefetchBudget(avail, FLOOR_RAM_MB, fmb)
    val viol = if (bud > 0 and avail - bud < FLOOR_RAM_MB + PREFETCH_GUARD_MB) 1 else 0
    all {
      keepDomainA,
      keepDomainB,
      availRamMb' = avail,
      fileMb' = fmb,
      prefetchMb' = bud,
      prefetchSeq' = prefetchSeq + 1,
      prefetchFloorViolations' = prefetchFloorViolations + viol,
      thinkingEnabled' = thinkingEnabled,
      gemmaOpenThink' = gemmaOpenThink,
      qwenOpenThink' = qwenOpenThink,
    }
  }

  // Domain C2: Toggle unified `enable_thinking` across BOTH Gemma-4 and OpenJEV-4B/Qwen4 templates.
  action toggleThinking(on: bool): bool = all {
    keepDomainA,
    keepDomainB,
    availRamMb' = availRamMb,
    fileMb' = fileMb,
    prefetchMb' = prefetchMb,
    prefetchSeq' = prefetchSeq,
    prefetchFloorViolations' = prefetchFloorViolations,
    thinkingEnabled' = on,
    gemmaOpenThink' = on,
    qwenOpenThink' = on,
  }

  action step = any {
    nondet rec = oneOf(Set(false, true))
    runTurnOneStory(rec),
    nondet lcp = oneOf(Set(1280, 1260))
    runTurnTwoFollowup(lcp),
    workerCliHelp,
    workerCliInvalidPort,
    workerStartArmed,
    parentDiesPipeEof,
    workerResetIdle,
    nondet avail = oneOf(Set(7900, 9000, 12000, 16384))
    nondet fmb = oneOf(Set(2380, 14000))
    planAsyncPrefetch(avail, fmb),
    nondet on = oneOf(Set(false, true))
    toggleThinking(on),
  }
}
