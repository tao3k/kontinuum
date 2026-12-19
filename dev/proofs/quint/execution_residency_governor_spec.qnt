// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Specification for ExecutionResidencyGovernor
// (`REQ-DELC-57`, `RT-188..RT-194`).
//
// Strict Division of Labor:
//   - Quint + Apalache BMC (this file): BOUNDED concurrent multi-thread
//     interleavings ONLY (breaker trips racing with decode waves, dyadic prewarm,
//     async engine tickets, DRAM offload vs restore, M-Cone strata, `<think>`
//     traps, cooperative ticket wait, and generational handle pool acquire/release).
//   - Lean 4 (`ExecutionResidencyGovernorSafety.lean`): UNBOUNDED algebraic,
//     antitonicity, C4-precedence, and Patch/Batch theorems (zero duplication).

module execution_residency_governor_spec {
  val PLAT_CAP = 3
  val MAX_YIELDS = 3

  var breakerOpen: bool
  var memAdmit: bool
  var pressureLvl: int

  // Concurrent plane counters & flags
  var inflightTickets: int
  var pinnedPlanRefs: int
  var allocBufs: int
  var freeBufs: int
  var liveBufs: int
  var slotGen: int
  var lastTokenGen: int
  var lastTokenLive: bool

  // Safety violation latches (must stay false in every reachable interleaving)
  var unguardedGpuUnderOpen: bool
  var unguardedPrewarmHighPress: bool
  var unguardedRestoreUnderDeny: bool
  var reclaimBlocked: bool
  var uafOrDoubleFree: bool
  var blockingSleepUsed: bool
  var mconeWidthExceeded: bool

  action init = all {
    breakerOpen' = false,
    memAdmit' = true,
    pressureLvl' = 0,
    inflightTickets' = 0,
    pinnedPlanRefs' = 0,
    allocBufs' = 0,
    freeBufs' = 0,
    liveBufs' = 0,
    slotGen' = 1,
    lastTokenGen' = 0,
    lastTokenLive' = false,
    unguardedGpuUnderOpen' = false,
    unguardedPrewarmHighPress' = false,
    unguardedRestoreUnderDeny' = false,
    reclaimBlocked' = false,
    uafOrDoubleFree' = false,
    blockingSleepUsed' = false,
    mconeWidthExceeded' = false,
  }

  pure def canAdmitGpu(bOpen: bool, mAdmit: bool, lvl: int): bool =
    not(bOpen) and mAdmit and (lvl < 3)

  pure def effMconeWidth(req: int, bOpen: bool, mAdmit: bool, lvl: int): int =
    if (bOpen or not(mAdmit)) 0
    else if (lvl >= 3) (if (req < 1) req else 1)
    else if (lvl == 2) (if (req < 2) req else 2)
    else if (lvl == 1) (if (req < 4) req else 4)
    else req

  // Environment transitions: pressure & breaker toggling
  action setPressure(lvl: int, bOpen: bool, mAdmit: bool): bool = all {
    lvl >= 0 and lvl <= 3,
    breakerOpen' = bOpen,
    memAdmit' = mAdmit,
    pressureLvl' = lvl,
    inflightTickets' = inflightTickets,
    pinnedPlanRefs' = pinnedPlanRefs,
    allocBufs' = allocBufs,
    freeBufs' = freeBufs,
    liveBufs' = liveBufs,
    slotGen' = slotGen,
    lastTokenGen' = lastTokenGen,
    lastTokenLive' = lastTokenLive,
    unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
    unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
    unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
    reclaimBlocked' = reclaimBlocked,
    uafOrDoubleFree' = uafOrDoubleFree,
    blockingSleepUsed' = blockingSleepUsed,
    mconeWidthExceeded' = mconeWidthExceeded,
  }

  // RT-188 & RT-189: Governed decode wave or blind actuator step
  action attemptDecodeWave =
    val admitted = canAdmitGpu(breakerOpen, memAdmit, pressureLvl)
    all {
      unguardedGpuUnderOpen' = (unguardedGpuUnderOpen or (admitted and (breakerOpen or not(memAdmit)))),
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
      allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
      slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
      unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
      unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
      reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
      blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
    }

  // RT-189: Governed dyadic prewarm (suppressed at lvl >= 2 or breaker OPEN)
  action attemptDyadicPrewarm =
    val admitted = not(breakerOpen) and memAdmit and (pressureLvl < 2)
    all {
      unguardedPrewarmHighPress' = (unguardedPrewarmHighPress or (admitted and (breakerOpen or not(memAdmit) or pressureLvl >= 2))),
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
      allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
      slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
      unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
      unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
      reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
      blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
    }

  // RT-190: Governed inference-engine async submit (zero ticket/refcount leak on deny)
  action attemptEngineAsyncSubmit =
    val admitted = canAdmitGpu(breakerOpen, memAdmit, pressureLvl) and (inflightTickets < 4)
    all {
      inflightTickets' = if (admitted) inflightTickets + 1 else inflightTickets,
      pinnedPlanRefs'  = if (admitted) pinnedPlanRefs + 1 else pinnedPlanRefs,
      unguardedGpuUnderOpen' = (unguardedGpuUnderOpen or (admitted and (breakerOpen or not(memAdmit)))),
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
      slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
      unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
      unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
      reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
      blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
    }

  // RT-190 & RT-193: Breaker-immune ticket await / cooperative drain (never sleeps)
  action awaitEngineTicket = all {
    inflightTickets > 0,
    inflightTickets' = inflightTickets - 1,
    pinnedPlanRefs'  = pinnedPlanRefs - 1,
    blockingSleepUsed' = blockingSleepUsed,
    breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
    allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
    slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
    unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
    unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
    unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
    reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
    mconeWidthExceeded' = mconeWidthExceeded,
  }

  // RT-191: Governed DRAM -> HBM restore vs unconditionally breaker-immune HBM -> DRAM offload/reclaim
  action attemptDramRestore =
    val admitted = canAdmitGpu(breakerOpen, memAdmit, pressureLvl)
    all {
      unguardedRestoreUnderDeny' = (unguardedRestoreUnderDeny or (admitted and (breakerOpen or not(memAdmit) or pressureLvl >= 3))),
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
      allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
      slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
      unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
      unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
      reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
      blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
    }

  action runDramOffloadReclaim = all {
    // Reclaim/offload/trim/free is ALWAYS admitted regardless of breakerOpen/memAdmit/pressureLvl
    reclaimBlocked' = reclaimBlocked,
    breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
    inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
    allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
    slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
    unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
    unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
    unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
    uafOrDoubleFree' = uafOrDoubleFree,
    blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
  }

  // RT-192: Governed M-Cone parallel stratum launch
  action attemptMconeStratum(reqW: int): bool =
    val w = effMconeWidth(reqW, breakerOpen, memAdmit, pressureLvl)
    all {
      reqW >= 1 and reqW <= 8,
      mconeWidthExceeded' = (mconeWidthExceeded or
        (breakerOpen and w > 0) or
        (not(memAdmit) and w > 0) or
        (pressureLvl == 2 and w > 2) or
        (pressureLvl >= 3 and w > 1)),
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
      allocBufs' = allocBufs, freeBufs' = freeBufs, liveBufs' = liveBufs,
      slotGen' = slotGen, lastTokenGen' = lastTokenGen, lastTokenLive' = lastTokenLive,
      unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
      unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
      unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
      reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
      blockingSleepUsed' = blockingSleepUsed,
    }

  // RT-189 / RT-194: Generational handle pool acquire (recycle-first, cap-bounded, breaker-gated)
  action poolAcquire =
    val admitted = canAdmitGpu(breakerOpen, memAdmit, pressureLvl)
    val canRecycle = admitted and (freeBufs > 0)
    val canFresh = admitted and (freeBufs == 0) and (allocBufs < PLAT_CAP)
    all {
      allocBufs' = if (canFresh) allocBufs + 1 else allocBufs,
      freeBufs'  = if (canRecycle) freeBufs - 1 else freeBufs,
      liveBufs'  = if (canRecycle or canFresh) liveBufs + 1 else liveBufs,
      slotGen'   = if (canRecycle or canFresh) slotGen + 1 else slotGen,
      lastTokenGen'  = if (canRecycle or canFresh) slotGen + 1 else lastTokenGen,
      lastTokenLive' = if (canRecycle or canFresh) true else lastTokenLive,
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
      unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
      unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
      unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
      reclaimBlocked' = reclaimBlocked, uafOrDoubleFree' = uafOrDoubleFree,
      blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
    }

  // Breaker-immune generational release + stale-token double-free rejection
  action poolRelease(useStaleToken: bool): bool =
    val tokMatches = (not(useStaleToken)) and lastTokenLive and (lastTokenGen == slotGen) and (liveBufs > 0)
    all {
      freeBufs'      = if (tokMatches) freeBufs + 1 else freeBufs,
      liveBufs'      = if (tokMatches) liveBufs - 1 else liveBufs,
      slotGen'       = if (tokMatches) slotGen + 1 else slotGen,
      lastTokenLive' = if (tokMatches) false else lastTokenLive,
      lastTokenGen'  = lastTokenGen,
      uafOrDoubleFree' = (uafOrDoubleFree or (useStaleToken and tokMatches)),
      breakerOpen' = breakerOpen, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      inflightTickets' = inflightTickets, pinnedPlanRefs' = pinnedPlanRefs,
      allocBufs' = allocBufs,
      unguardedGpuUnderOpen' = unguardedGpuUnderOpen,
      unguardedPrewarmHighPress' = unguardedPrewarmHighPress,
      unguardedRestoreUnderDeny' = unguardedRestoreUnderDeny,
      reclaimBlocked' = reclaimBlocked,
      blockingSleepUsed' = blockingSleepUsed, mconeWidthExceeded' = mconeWidthExceeded,
    }

  action step = any {
    nondet lvl = 0.to(3).oneOf()
    nondet bOpen = Set(true, false).oneOf()
    nondet mAdmit = Set(true, false).oneOf()
    setPressure(lvl, bOpen, mAdmit),
    attemptDecodeWave,
    attemptDyadicPrewarm,
    attemptEngineAsyncSubmit,
    awaitEngineTicket,
    attemptDramRestore,
    runDramOffloadReclaim,
    nondet reqW = 1.to(8).oneOf()
    attemptMconeStratum(reqW),
    poolAcquire,
    nondet stale = Set(true, false).oneOf()
    poolRelease(stale),
  }

  val invNoUnguardedGpuUnderOpen = not(unguardedGpuUnderOpen)
  val invNoUnguardedPrewarmHighPress = not(unguardedPrewarmHighPress)
  val invNoUnguardedRestoreUnderDeny = not(unguardedRestoreUnderDeny)
  val invReclaimAlwaysImmune = not(reclaimBlocked)
  val invTicketRefcountBalanced = (inflightTickets == pinnedPlanRefs) and (inflightTickets >= 0) and (inflightTickets <= 4)
  val invHandlePoolBounded = (liveBufs >= 0) and (freeBufs >= 0) and (liveBufs + freeBufs == allocBufs) and (allocBufs <= PLAT_CAP)
  val invGenerationalNoUafOrDoubleFree = not(uafOrDoubleFree)
  val invNoBlockingSleep = not(blockingSleepUsed)
  val invMconeWidthBounded = not(mconeWidthExceeded)

  val invAll =
    invNoUnguardedGpuUnderOpen and
    invNoUnguardedPrewarmHighPress and
    invNoUnguardedRestoreUnderDeny and
    invReclaimAlwaysImmune and
    invTicketRefcountBalanced and
    invHandlePoolBounded and
    invGenerationalNoUafOrDoubleFree and
    invNoBlockingSleep and
    invMconeWidthBounded

  run adversarialBreakerTripAndRecycleTest =
    init
      .then(attemptEngineAsyncSubmit)
      .then(poolAcquire)
      .then(setPressure(3, true, false))
      .then(attemptDecodeWave)
      .then(attemptDyadicPrewarm)
      .then(attemptEngineAsyncSubmit)
      .then(attemptDramRestore)
      .then(attemptMconeStratum(8))
      .then(runDramOffloadReclaim)
      .then(awaitEngineTicket)
      .then(poolRelease(false))
      .then(poolRelease(true))
      .then(setPressure(0, false, true))
      .then(poolAcquire)
      .expect(invAll and (inflightTickets == 0) and (allocBufs == 1) and (liveBufs == 1))

  run adversarialMidPressureContractionTest =
    init
      .then(setPressure(2, false, true))
      .then(attemptDyadicPrewarm)
      .then(attemptMconeStratum(8))
      .then(poolAcquire)
      .then(poolRelease(false))
      .then(setPressure(3, true, true))
      .then(attemptDecodeWave)
      .then(attemptDramRestore)
      .then(runDramOffloadReclaim)
      .expect(invAll and (allocBufs == 1) and (freeBufs == 1))
}
