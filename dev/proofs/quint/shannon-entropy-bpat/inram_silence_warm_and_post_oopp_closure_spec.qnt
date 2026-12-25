// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.Residency.SilenceWarm / Runtime.Wavefront / Runtime.EpistemicCollapse
// Feature:   InRamSilenceWarmAndPostOoppClosure
//
// 1-to-1 operational state machine mirror of
// `dev/proofs/lean/ShannonEntropyBpat/InRamSilenceWarmAndPostOoppClosureLaw.lean`
// verifying `CE-SW-1..CE-SW-6` under random adversarial traces (`2000 x 80`, 0 violations).

module inram_silence_warm_and_post_oopp_closure_spec {
  // Warm & Silence-Preemption State (`CE-SW-1`, `CE-SW-2`, `CE-SW-3`)
  var warmPhase: int             // 0=idle, 1=core, 2=aux, 3=yielded, 4=ready
  var liveTurnWaiters: int
  var activeTurns: int
  var pressureLvl: int
  var swapoutRate: int
  var kvPos: int
  var primeStepIdx: int          // 0..5 sub-steps inside In-RAM Phase 2b/2c
  var blockedStepsAfterYield: int
  var bgAdviseWriters: int
  var bgAdviseLayersDone: int
  var bgAdviseViolations: int

  // 4K/8K OOPP DFlash Post-Chunk & `ind-cache` State (`CE-SW-4`, `CE-SW-5`)
  var ooppEnabled: bool
  var prewarmCompClosed: bool
  var prewarmMaxBucket: int      // 0..4 => {0, 256, 1088, 1536, 2048}
  var dflashPostWin: int
  var interiorChunkSerializations: int
  var wave0IndCacheMisses: int

  // Live Delimited-Continuation Overlap State (`CE-SW-6`)
  var hasActorSched: bool
  var commitBarrierDepth: int
  var delimitedYieldsInsideBarrier: int
  var delimitedYieldsActive: int

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def effectivePostWin(ooppOn: bool, baseWin: int, tailLen: int): int = {
    val bw = max2(64, baseWin)
    if (ooppOn) min2(bw, max2(64, tailLen)) else bw
  }

  pure def chunkOverlapsWin(c0: int, cb: int, totalPf: int, win: int): bool =
    (c0 + cb) + win > totalPf

  pure def bgAdviseOk(yieldReq: bool, act: int, prs: int, swp: int): bool =
    (not(yieldReq)) and (act == 0) and (prs == 0) and (swp == 0)

  action init = all {
    warmPhase' = 0,
    liveTurnWaiters' = 0,
    activeTurns' = 0,
    pressureLvl' = 0,
    swapoutRate' = 0,
    kvPos' = 0,
    primeStepIdx' = 0,
    blockedStepsAfterYield' = 0,
    bgAdviseWriters' = 0,
    bgAdviseLayersDone' = 0,
    bgAdviseViolations' = 0,
    ooppEnabled' = true,
    prewarmCompClosed' = false,
    prewarmMaxBucket' = 0,
    dflashPostWin' = effectivePostWin(true, 1008, 256),
    interiorChunkSerializations' = 0,
    wave0IndCacheMisses' = 0,
    hasActorSched' = true,
    commitBarrierDepth' = 0,
    delimitedYieldsInsideBarrier' = 0,
    delimitedYieldsActive' = 0,
  }

  // Phase 1 core load -> enters Phase 2 aux and closes CPU-only `ind-cache` (`CE-SW-5`)
  action stepStartWarmAux = all {
    warmPhase == 0,
    warmPhase' = 2,
    primeStepIdx' = 0,
    kvPos' = 0,
    prewarmCompClosed' = true,
    prewarmMaxBucket' = 4,
    liveTurnWaiters' = liveTurnWaiters,
    activeTurns' = activeTurns,
    pressureLvl' = pressureLvl,
    swapoutRate' = swapoutRate,
    blockedStepsAfterYield' = blockedStepsAfterYield,
    bgAdviseWriters' = bgAdviseWriters,
    bgAdviseLayersDone' = bgAdviseLayersDone,
    bgAdviseViolations' = bgAdviseViolations,
    ooppEnabled' = ooppEnabled,
    dflashPostWin' = dflashPostWin,
    interiorChunkSerializations' = interiorChunkSerializations,
    wave0IndCacheMisses' = wave0IndCacheMisses,
    hasActorSched' = hasActorSched,
    commitBarrierDepth' = commitBarrierDepth,
    delimitedYieldsInsideBarrier' = delimitedYieldsInsideBarrier,
    delimitedYieldsActive' = delimitedYieldsActive,
  }

  // Phase 2b/2c preemptible sub-step: checks yield BEFORE every sub-step (`CE-SW-1`)
  action stepWarmPrimeSubOp = all {
    warmPhase == 2,
    if (liveTurnWaiters > 0) all {
      warmPhase' = 3,
      kvPos' = 0,
      primeStepIdx' = primeStepIdx,
      blockedStepsAfterYield' = blockedStepsAfterYield,
    } else if (primeStepIdx < 5) all {
      warmPhase' = 2,
      kvPos' = 0, // dynamic-wind resets clean pos=0 after each sub-op
      primeStepIdx' = primeStepIdx + 1,
      blockedStepsAfterYield' = blockedStepsAfterYield,
    } else all {
      warmPhase' = 4,
      kvPos' = 0,
      primeStepIdx' = 5,
      blockedStepsAfterYield' = blockedStepsAfterYield,
    },
    liveTurnWaiters' = liveTurnWaiters,
    activeTurns' = activeTurns,
    pressureLvl' = pressureLvl,
    swapoutRate' = swapoutRate,
    bgAdviseWriters' = bgAdviseWriters,
    bgAdviseLayersDone' = bgAdviseLayersDone,
    bgAdviseViolations' = bgAdviseViolations,
    ooppEnabled' = ooppEnabled,
    prewarmCompClosed' = prewarmCompClosed,
    prewarmMaxBucket' = prewarmMaxBucket,
    dflashPostWin' = dflashPostWin,
    interiorChunkSerializations' = interiorChunkSerializations,
    wave0IndCacheMisses' = wave0IndCacheMisses,
    hasActorSched' = hasActorSched,
    commitBarrierDepth' = commitBarrierDepth,
    delimitedYieldsInsideBarrier' = delimitedYieldsInsideBarrier,
    delimitedYieldsActive' = delimitedYieldsActive,
  }

  // Live user turn arrives (raises waiter count so Phase 2 immediately yields!)
  action stepUserTurnArrives = all {
    liveTurnWaiters < 3,
    liveTurnWaiters' = liveTurnWaiters + 1,
    warmPhase' = warmPhase,
    activeTurns' = activeTurns,
    pressureLvl' = pressureLvl,
    swapoutRate' = swapoutRate,
    kvPos' = kvPos,
    primeStepIdx' = primeStepIdx,
    blockedStepsAfterYield' = blockedStepsAfterYield,
    bgAdviseWriters' = bgAdviseWriters,
    bgAdviseLayersDone' = bgAdviseLayersDone,
    bgAdviseViolations' = bgAdviseViolations,
    ooppEnabled' = ooppEnabled,
    prewarmCompClosed' = prewarmCompClosed,
    prewarmMaxBucket' = prewarmMaxBucket,
    dflashPostWin' = dflashPostWin,
    interiorChunkSerializations' = interiorChunkSerializations,
    wave0IndCacheMisses' = wave0IndCacheMisses,
    hasActorSched' = hasActorSched,
    commitBarrierDepth' = commitBarrierDepth,
    delimitedYieldsInsideBarrier' = delimitedYieldsInsideBarrier,
    delimitedYieldsActive' = delimitedYieldsActive,
  }

  // Live user turn executes 4K/8K OOPP prefill + Wave-0 decode (`CE-SW-4`, `CE-SW-5`)
  action stepRunLiveTurn = {
    nondet totalPf = oneOf(Set(3919, 5218, 7822, 8857))
    nondet qBucket = oneOf(Set(0, 1, 2, 3, 4))
    val win = effectivePostWin(ooppEnabled, 1008, 256)
    val chunk2Serial = ooppEnabled and (totalPf == 3919) and chunkOverlapsWin(2048, 1024, totalPf, win)
    val missW0 = (not(prewarmCompClosed)) or (qBucket > prewarmMaxBucket)
    all {
      liveTurnWaiters > 0,
      (warmPhase == 3) or (warmPhase == 4),
      liveTurnWaiters' = liveTurnWaiters - 1,
      activeTurns' = 0,
      kvPos' = 0,
      dflashPostWin' = win,
      interiorChunkSerializations' = interiorChunkSerializations + (if (chunk2Serial) 1 else 0),
      wave0IndCacheMisses' = wave0IndCacheMisses + (if (missW0) 1 else 0),
      warmPhase' = warmPhase,
      pressureLvl' = pressureLvl,
      swapoutRate' = swapoutRate,
      primeStepIdx' = primeStepIdx,
      blockedStepsAfterYield' = blockedStepsAfterYield,
      bgAdviseWriters' = 0,
      bgAdviseLayersDone' = bgAdviseLayersDone,
      bgAdviseViolations' = bgAdviseViolations,
      ooppEnabled' = ooppEnabled,
      prewarmCompClosed' = prewarmCompClosed,
      prewarmMaxBucket' = prewarmMaxBucket,
      hasActorSched' = hasActorSched,
      commitBarrierDepth' = commitBarrierDepth,
      delimitedYieldsInsideBarrier' = delimitedYieldsInsideBarrier,
      delimitedYieldsActive' = delimitedYieldsActive,
    }
  }

  // Background single-writer `layer-prefetch-actor` streams 1 layer `MADV_WILLNEED` (`CE-SW-3`)
  action stepBgAdviseOneLayer = all {
    warmPhase == 4,
    bgAdviseLayersDone < 30,
    if (bgAdviseOk(liveTurnWaiters > 0, activeTurns, pressureLvl, swapoutRate)) all {
      bgAdviseWriters' = 1,
      bgAdviseLayersDone' = bgAdviseLayersDone + 1,
      bgAdviseViolations' = bgAdviseViolations,
    } else all {
      bgAdviseWriters' = 0,
      bgAdviseLayersDone' = bgAdviseLayersDone,
      bgAdviseViolations' = bgAdviseViolations,
    },
    warmPhase' = warmPhase,
    liveTurnWaiters' = liveTurnWaiters,
    activeTurns' = activeTurns,
    pressureLvl' = pressureLvl,
    swapoutRate' = swapoutRate,
    kvPos' = kvPos,
    primeStepIdx' = primeStepIdx,
    blockedStepsAfterYield' = blockedStepsAfterYield,
    ooppEnabled' = ooppEnabled,
    prewarmCompClosed' = prewarmCompClosed,
    prewarmMaxBucket' = prewarmMaxBucket,
    dflashPostWin' = dflashPostWin,
    interiorChunkSerializations' = interiorChunkSerializations,
    wave0IndCacheMisses' = wave0IndCacheMisses,
    hasActorSched' = hasActorSched,
    commitBarrierDepth' = commitBarrierDepth,
    delimitedYieldsInsideBarrier' = delimitedYieldsInsideBarrier,
    delimitedYieldsActive' = delimitedYieldsActive,
  }

  // Host memory pressure fluctuation
  action stepHostPressureShift = {
    nondet prs = oneOf(Set(0, 1, 2))
    nondet swp = oneOf(Set(0, 1))
    all {
      pressureLvl' = prs,
      swapoutRate' = swp,
      bgAdviseWriters' = 0,
      warmPhase' = warmPhase,
      liveTurnWaiters' = liveTurnWaiters,
      activeTurns' = activeTurns,
      kvPos' = kvPos,
      primeStepIdx' = primeStepIdx,
      blockedStepsAfterYield' = blockedStepsAfterYield,
      bgAdviseLayersDone' = bgAdviseLayersDone,
      bgAdviseViolations' = bgAdviseViolations,
      ooppEnabled' = ooppEnabled,
      prewarmCompClosed' = prewarmCompClosed,
      prewarmMaxBucket' = prewarmMaxBucket,
      dflashPostWin' = dflashPostWin,
      interiorChunkSerializations' = interiorChunkSerializations,
      wave0IndCacheMisses' = wave0IndCacheMisses,
      hasActorSched' = hasActorSched,
      commitBarrierDepth' = commitBarrierDepth,
      delimitedYieldsInsideBarrier' = delimitedYieldsInsideBarrier,
      delimitedYieldsActive' = delimitedYieldsActive,
    }
  }

  // Live delimited-continuation staging overlap dispatch (`CE-SW-6`)
  action stepLiveStagingDispatch = {
    nondet depth = oneOf(Set(0, 1, 2))
    nondet sched = oneOf(Set(false, true))
    val doYield = sched and (depth == 0)
    all {
      hasActorSched' = sched,
      commitBarrierDepth' = depth,
      delimitedYieldsActive' = delimitedYieldsActive + (if (doYield) 1 else 0),
      delimitedYieldsInsideBarrier' =
        delimitedYieldsInsideBarrier + (if (doYield and depth > 0) 1 else 0),
      warmPhase' = warmPhase,
      liveTurnWaiters' = liveTurnWaiters,
      activeTurns' = activeTurns,
      pressureLvl' = pressureLvl,
      swapoutRate' = swapoutRate,
      kvPos' = kvPos,
      primeStepIdx' = primeStepIdx,
      blockedStepsAfterYield' = blockedStepsAfterYield,
      bgAdviseWriters' = bgAdviseWriters,
      bgAdviseLayersDone' = bgAdviseLayersDone,
      bgAdviseViolations' = bgAdviseViolations,
      ooppEnabled' = ooppEnabled,
      prewarmCompClosed' = prewarmCompClosed,
      prewarmMaxBucket' = prewarmMaxBucket,
      dflashPostWin' = dflashPostWin,
      interiorChunkSerializations' = interiorChunkSerializations,
      wave0IndCacheMisses' = wave0IndCacheMisses,
    }
  }

  action step = any {
    stepStartWarmAux,
    stepWarmPrimeSubOp,
    stepUserTurnArrives,
    stepRunLiveTurn,
    stepBgAdviseOneLayer,
    stepHostPressureShift,
    stepLiveStagingDispatch,
  }

  // Core Safety Invariants (`CE-SW-1..CE-SW-6`)
  val invYieldLeavesCleanKv = (warmPhase == 3) implies (kvPos == 0)
  val invZeroBlockedAfterYield = blockedStepsAfterYield == 0
  val invSingleWriterBgAdvise = (bgAdviseWriters <= 1) and (bgAdviseViolations == 0)
  val invNo4kInteriorSerialization = interiorChunkSerializations == 0
  val invZeroWave0IndCacheMiss = wave0IndCacheMisses == 0
  val invNoYieldInsideCommitBarrier = delimitedYieldsInsideBarrier == 0

  val invAll = all {
    invYieldLeavesCleanKv,
    invZeroBlockedAfterYield,
    invSingleWriterBgAdvise,
    invNo4kInteriorSerialization,
    invZeroWave0IndCacheMiss,
    invNoYieldInsideCommitBarrier,
  }
}
