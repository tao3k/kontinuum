// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Closed-loop Quint specification for Zero-Lag Pre-Commit Silicon Entropy Sync,
// Calm-Accelerated Asymmetric Silicon Entropy EWMA, and Jitter-Robust B=1 t1 Filtering
// (`precommit_entropy_sync_calm_ewma_and_robust_t1_spec.qnt`).

module precommit_entropy_sync_calm_ewma_and_robust_t1_spec {
  pure val ENTROPY_INVALID_MBITS: int = 16000
  pure val ENTROPY_TIER1_CALM_MBITS: int = 1000
  pure val ENTROPY_TIER2_PROSE_MBITS: int = 3500
  pure val PREFETCH_STATIC_CAP_MBITS: int = 1950

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def predraftHCapMbits(tau2Milli: int): int =
    if (tau2Milli <= 1350) 2100
    else if (tau2Milli >= 1500) 1750
    else 2100 - ((tau2Milli - 1350) * 350) / 150

  pure def prefetchHCapMbits(tau2Milli: int): int =
    minInt(PREFETCH_STATIC_CAP_MBITS, predraftHCapMbits(tau2Milli))

  pure def prefetchLaunchAdmissible(
    preemptedByAux: bool,
    liveHValid: bool,
    liveHMbits: int,
    tau2Milli: int
  ): bool =
    (not(preemptedByAux)) and ((not(liveHValid)) or (liveHMbits <= prefetchHCapMbits(tau2Milli)))

  pure def preCommitSyncDispatch(hasSyncCb: bool, waveExecuted: bool): bool =
    hasSyncCb and waveExecuted

  pure def postWavePollRequired(polledPreCommit: bool): bool =
    not(polledPreCommit)

  pure def siliconEntropyEwmaNextMbits(
    prevValid: bool,
    sampleValid: bool,
    prevMbits: int,
    hMbits: int
  ): int =
    if (not(sampleValid)) ENTROPY_INVALID_MBITS
    else if (not(prevValid)) hMbits
    else if (hMbits > ENTROPY_TIER2_PROSE_MBITS) maxInt(prevMbits, hMbits)
    else if (hMbits <= ENTROPY_TIER1_CALM_MBITS) (prevMbits + hMbits) / 2
    else (3 * prevMbits + hMbits) / 4

  pure def robustT1ObsUs(prevUs: int, rawUs: int, obsCount: int): int = {
    val p = maxInt(500, prevUs)
    val w = maxInt(500, rawUs)
    if (obsCount <= 0) w
    else if (w > 3 * p) p
    else {
      val lo = maxInt(500, (p * 65) / 100)
      val hi = (p * 150) / 100
      minInt(hi, maxInt(lo, w))
    }
  }

  pure def nextT1UsEwma(prevUs: int, rawUs: int, obsCount: int): int = {
    val p = maxInt(500, prevUs)
    val w = maxInt(500, rawUs)
    if (obsCount <= 0) w
    else if (w > 3 * p) p
    else {
      val cw = robustT1ObsUs(p, w, obsCount)
      if (obsCount == 1) (p + cw) / 2
      else (4 * p + cw) / 5
    }
  }

  // Mutable closed-loop wave state
  var liveHValid: bool
  var liveHMbits: int
  var t1UsEwma: int
  var t1ObsCount: int
  var lastWavePolls: int
  var lastSpikeFalsePrefetch: bool
  var lastInvalidFalsePrefetch: bool
  var lastT1JumpExcessive: bool
  var lastCalmRecoveryMissed: bool
  var waveCount: int

  action init = all {
    liveHValid' = false,
    liveHMbits' = 0,
    t1UsEwma' = 16500,
    t1ObsCount' = 0,
    lastWavePolls' = 0,
    lastSpikeFalsePrefetch' = false,
    lastInvalidFalsePrefetch' = false,
    lastT1JumpExcessive' = false,
    lastCalmRecoveryMissed' = false,
    waveCount' = 0,
  }

  // Speculative or direct-B1 wave with zero-lag pre-commit silicon entropy sync
  action stepPreCommitSyncedWave = {
    nondet isB1 = oneOf(Set(false, true))
    nondet preempted = oneOf(Set(false, true))
    nondet sampleValid = oneOf(Set(false, true))
    nondet hMbits = oneOf(Set(100, 300, 800, 1500, 2400, 3800, 5500))
    nondet tau2Milli = oneOf(Set(1300, 1400, 1500, 1650))
    nondet rawT1Us = oneOf(Set(12000, 16500, 22000, 38000, 48000, 65000))
    val pre = preCommitSyncDispatch(true, true)
    val post = postWavePollRequired(pre)
    val polls = (if (pre) 1 else 0) + (if (post) 1 else 0)
    val nextH = siliconEntropyEwmaNextMbits(liveHValid, sampleValid, liveHMbits, hMbits)
    val pfLaunch = prefetchLaunchAdmissible(preempted, true, nextH, tau2Milli)
    val nextT1 = if (isB1) nextT1UsEwma(t1UsEwma, rawT1Us, t1ObsCount) else t1UsEwma
    val nextObs = if (isB1) t1ObsCount + 1 else t1ObsCount
    val spikeFalsePf = sampleValid and (hMbits > ENTROPY_TIER2_PROSE_MBITS) and pfLaunch
    val invalidFalsePf = (not(sampleValid)) and pfLaunch
    val calmMissed = (not(preempted)) and sampleValid and (nextH <= 1750) and (not(pfLaunch))
    val t1Excessive =
      isB1 and (t1ObsCount >= 2) and (t1UsEwma >= 1000) and
      ((nextT1 > (t1UsEwma * 110) / 100) or (nextT1 < (t1UsEwma * 92) / 100))
    all {
      liveHValid' = true,
      liveHMbits' = nextH,
      t1UsEwma' = nextT1,
      t1ObsCount' = nextObs,
      lastWavePolls' = polls,
      lastSpikeFalsePrefetch' = spikeFalsePf,
      lastInvalidFalsePrefetch' = invalidFalsePf,
      lastT1JumpExcessive' = t1Excessive,
      lastCalmRecoveryMissed' = calmMissed,
      waveCount' = waveCount + 1,
    }
  }

  // Fallback wave where pre-commit sync did not execute (e.g., r0-cst/cegar/no-callback)
  action stepFallbackPostWavePoll = {
    nondet sampleValid = oneOf(Set(false, true))
    nondet hMbits = oneOf(Set(200, 900, 1800, 4200))
    val pre = preCommitSyncDispatch(false, true)
    val post = postWavePollRequired(pre)
    val polls = (if (pre) 1 else 0) + (if (post) 1 else 0)
    val nextH = siliconEntropyEwmaNextMbits(liveHValid, sampleValid, liveHMbits, hMbits)
    all {
      liveHValid' = true,
      liveHMbits' = nextH,
      t1UsEwma' = t1UsEwma,
      t1ObsCount' = t1ObsCount,
      lastWavePolls' = polls,
      lastSpikeFalsePrefetch' = false,
      lastInvalidFalsePrefetch' = false,
      lastT1JumpExcessive' = false,
      lastCalmRecoveryMissed' = false,
      waveCount' = waveCount + 1,
    }
  }

  action step = any {
    stepPreCommitSyncedWave,
    stepFallbackPostWavePoll,
  }

  // Safety & Liveness Invariants
  val invExactlyOncePoll: bool =
    (waveCount == 0) or (lastWavePolls == 1)

  val invZeroSpikeFalsePrefetch: bool =
    not(lastSpikeFalsePrefetch)

  val invZeroInvalidFalsePrefetch: bool =
    not(lastInvalidFalsePrefetch)

  val invCalmRecoveryImmediatePrefetch: bool =
    not(lastCalmRecoveryMissed)

  val invRobustT1BoundedShift: bool =
    (t1UsEwma >= 500) and (not(lastT1JumpExcessive))

  val invTwoWaveCalmRecovery: bool =
    (not(liveHValid)) or (liveHMbits > 6000) or
    (siliconEntropyEwmaNextMbits(
       true, true,
       siliconEntropyEwmaNextMbits(true, true, liveHMbits, 300),
       300) <= 1725)

  val allInvariants: bool = all {
    invExactlyOncePoll,
    invZeroSpikeFalsePrefetch,
    invZeroInvalidFalsePrefetch,
    invCalmRecoveryImmediatePrefetch,
    invRobustT1BoundedShift,
    invTwoWaveCalmRecovery,
  }
}
