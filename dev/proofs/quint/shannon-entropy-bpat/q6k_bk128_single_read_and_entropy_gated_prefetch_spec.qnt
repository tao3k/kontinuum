// -*- Quint -*-
// Formal State-Machine Specification for:
//   1. Q6_K BK=128 Half-Superblock Single-Read MMA Tiles & Spill Exclusion
//   2. GQA Grouped-Verify (vgrp) D=512 & Narrow-Batch Barrier-Dominance Exclusion
//   3. Beyond-Bandwidth Entropy-Gated Async Prefetch, Monotone Tau(2) Pre-Draft Cap,
//      and Bounded In-RAM Consecutive-Eblk Short Pause with Immediate Low-Entropy Wakeup

module q6k_bk128_single_read_and_entropy_gated_prefetch_spec {

  // ---- Constants ----
  val BK128_SRAM_BYTES: int = 10560
  val SRAM_BUDGET_3TG: int = 10922
  val Q6K_BK128_READ_BYTES: int = 212
  val Q6K_BK64_READ_BYTES: int = 480
  val PREFETCH_H_GATE_MBITS: int = 1950
  val EBLK_TRIGGER: int = 3
  val EBLK_PAUSE_MAX: int = 3
  val EBLK_WAKE_H_MBITS: int = 900

  // ---- Pure Policy Functions ----
  pure def q6kZshiftSpillMilli(isLmHead: bool, bm: int): int =
    if (isLmHead) (if (bm >= 4) 2200 else 1000)
    else (if (bm >= 2) 2200 else 1000)

  pure def q6kBk128Wins(isLmHead: bool, bm: int): bool =
    if (bm <= 1) false
    else if (isLmHead and bm == 2) false
    else true

  pure def vgrpAdmissible(B: int, gsize: int, headDim: int): bool =
    headDim <= 256 and B >= 16 and gsize >= 4

  pure def prefetchEntropyAdmissible(liveHValid: bool, liveHMbits: int): bool =
    (not(liveHValid)) or (liveHMbits <= PREFETCH_H_GATE_MBITS)

  pure def predraftHCapMbits(tau2Milli: int): int =
    if (tau2Milli <= 1350) 2100
    else if (tau2Milli >= 1500) 1750
    else 2100 - ((tau2Milli - 1350) * 350) / 150

  // ---- State Variables ----
  var stepCount: int
  var liveHValid: bool
  var liveHMbits: int
  var tau2Milli: int
  var consecEblk: int
  var pauseRem: int
  var prefetchQueued: bool
  var highEntropyPrefetchViolations: int
  var d512VgrpViolations: int
  var q6kSpillViolations: int
  var pauseOverflowViolations: int
  var eblkCount: int
  var skippedPauseWaves: int

  action init = all {
    stepCount' = 0,
    liveHValid' = false,
    liveHMbits' = 1000,
    tau2Milli' = 1350,
    consecEblk' = 0,
    pauseRem' = 0,
    prefetchQueued' = false,
    highEntropyPrefetchViolations' = 0,
    d512VgrpViolations' = 0,
    q6kSpillViolations' = 0,
    pauseOverflowViolations' = 0,
    eblkCount' = 0,
    skippedPauseWaves' = 0,
  }

  // Action 1: Dispatch Q6_K verify tile & GQA attention for (B, gsize, headDim, isLmHead)
  action stepDispatchVerify = {
    nondet B = oneOf(Set(1, 2, 4, 8, 16))
    nondet gsize = oneOf(Set(2, 4, 8))
    nondet headDim = oneOf(Set(128, 256, 512))
    nondet isLmHead = oneOf(Set(true, false))
    val useVgrp = vgrpAdmissible(B, gsize, headDim)
    val badVgrp = useVgrp and (headDim >= 512 or B < 16 or gsize < 4)
    val useBk128 = q6kBk128Wins(isLmHead, B)
    val spill = q6kZshiftSpillMilli(isLmHead, B)
    val badQ6k = (not(useBk128)) and (spill > 1000)
    all {
      stepCount' = stepCount + 1,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      tau2Milli' = tau2Milli,
      consecEblk' = consecEblk,
      pauseRem' = pauseRem,
      prefetchQueued' = prefetchQueued,
      highEntropyPrefetchViolations' = highEntropyPrefetchViolations,
      d512VgrpViolations' = d512VgrpViolations + (if (badVgrp) 1 else 0),
      q6kSpillViolations' = q6kSpillViolations + (if (badQ6k) 1 else 0),
      pauseOverflowViolations' = pauseOverflowViolations,
      eblkCount' = eblkCount,
      skippedPauseWaves' = skippedPauseWaves,
    }
  }

  // Action 2: Observe live silicon entropy & tau(2), then commit wave with entropy-gated prefetch
  action stepCommitAndPrefetch = {
    nondet hVal = oneOf(Set(true, false))
    nondet hMb = oneOf(Set(400, 850, 1200, 1750, 1950, 2100, 2600))
    nondet t2 = oneOf(Set(1280, 1350, 1420, 1490, 1560))
    val wake = pauseRem > 0 and hVal and hMb <= EBLK_WAKE_H_MBITS
    val effPause = if (wake) 0 else pauseRem
    val wantPf = (effPause == 0) and prefetchEntropyAdmissible(hVal, hMb)
    val badPf = wantPf and hVal and (hMb > PREFETCH_H_GATE_MBITS)
    all {
      stepCount' = stepCount + 1,
      liveHValid' = hVal,
      liveHMbits' = hMb,
      tau2Milli' = t2,
      consecEblk' = if (wake) 0 else consecEblk,
      pauseRem' = effPause,
      prefetchQueued' = wantPf,
      highEntropyPrefetchViolations' = highEntropyPrefetchViolations + (if (badPf) 1 else 0),
      d512VgrpViolations' = d512VgrpViolations,
      q6kSpillViolations' = q6kSpillViolations,
      pauseOverflowViolations' = pauseOverflowViolations,
      eblkCount' = eblkCount,
      skippedPauseWaves' = skippedPauseWaves,
    }
  }

  // Action 3: Step DFlash proposal wave (either paused, spec-accepted, or eblk)
  action stepDflashWave = {
    nondet isEblk = oneOf(Set(true, false))
    if (pauseRem > 0) all {
      stepCount' = stepCount + 1,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      tau2Milli' = tau2Milli,
      consecEblk' = consecEblk,
      pauseRem' = pauseRem - 1,
      prefetchQueued' = false,
      highEntropyPrefetchViolations' = highEntropyPrefetchViolations,
      d512VgrpViolations' = d512VgrpViolations,
      q6kSpillViolations' = q6kSpillViolations,
      pauseOverflowViolations' = pauseOverflowViolations,
      eblkCount' = eblkCount,
      skippedPauseWaves' = skippedPauseWaves + 1,
    }
    else {
      val nextC = if (not(isEblk)) 0 else (if (consecEblk + 1 >= EBLK_TRIGGER) 0 else consecEblk + 1)
      val nextP = if (isEblk and (consecEblk + 1 >= EBLK_TRIGGER)) EBLK_PAUSE_MAX else 0
      val badP = nextP > EBLK_PAUSE_MAX
      all {
        stepCount' = stepCount + 1,
        liveHValid' = liveHValid,
        liveHMbits' = liveHMbits,
        tau2Milli' = tau2Milli,
        consecEblk' = nextC,
        pauseRem' = nextP,
        prefetchQueued' = false,
        highEntropyPrefetchViolations' = highEntropyPrefetchViolations,
        d512VgrpViolations' = d512VgrpViolations,
        q6kSpillViolations' = q6kSpillViolations,
        pauseOverflowViolations' = pauseOverflowViolations + (if (badP) 1 else 0),
        eblkCount' = eblkCount + (if (isEblk) 1 else 0),
        skippedPauseWaves' = skippedPauseWaves,
      }
    }
  }

  action step = any {
    stepDispatchVerify,
    stepCommitAndPrefetch,
    stepDflashWave,
  }

  // ---- Safety Invariants ----
  val invBk128SramAndTraffic: bool =
    BK128_SRAM_BYTES <= SRAM_BUDGET_3TG and Q6K_BK128_READ_BYTES * 2 < Q6K_BK64_READ_BYTES

  val invNoHighEntropyPrefetch: bool =
    highEntropyPrefetchViolations == 0 and
    (not(prefetchQueued) or (not(liveHValid)) or liveHMbits <= PREFETCH_H_GATE_MBITS)

  val invNoD512OrNarrowVgrp: bool =
    d512VgrpViolations == 0

  val invNoQ6kSpillDispatch: bool =
    q6kSpillViolations == 0

  val invPauseStrictlyBounded: bool =
    pauseOverflowViolations == 0 and pauseRem >= 0 and pauseRem <= EBLK_PAUSE_MAX and consecEblk >= 0 and consecEblk < EBLK_TRIGGER

  val invMonotonePredraftCap: bool =
    predraftHCapMbits(1500) <= predraftHCapMbits(1420) and
    predraftHCapMbits(1420) <= predraftHCapMbits(1350) and
    predraftHCapMbits(1500) == 1750 and
    predraftHCapMbits(1350) == 2100

  val invAll: bool = and {
    invBk128SramAndTraffic,
    invNoHighEntropyPrefetch,
    invNoD512OrNarrowVgrp,
    invNoQ6kSpillDispatch,
    invPauseStrictlyBounded,
    invMonotonePredraftCap,
  }
}
