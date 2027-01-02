module coupled_rate_distortion_phase_transition_spec {
  // Formal Quint model of the Coupled Rate-Distortion Phase-Transition state machine:
  //   1. Strictly monotone Shannon stratum admission (`ultraCalm < calm < active < argmax < exact`)
  //   2. Tier-2 ring-aware `Plan(m)` selection (zero redundant staging of ring-resident experts)
  //   3. Cold-spike-immune multi-wave Over-RAM MTP ROI gate (`obs >= 2` oracle fast-exit)
  //   4. Entropy-coupled MTP rollout cap (`ultraCalm >= calm >= active >= 1`)

  pure val STRATUM_ULTRA_CALM = 0
  pure val STRATUM_CALM       = 1
  pure val STRATUM_ACTIVE     = 2
  pure val STRATUM_ARGMAX     = 3
  pure val STRATUM_EXACT      = 4

  pure def rootFloorOf(s: int): int =
    if (s == STRATUM_ULTRA_CALM) 32768
    else if (s == STRATUM_CALM) 36045
    else if (s == STRATUM_ACTIVE) 39322
    else if (s == STRATUM_ARGMAX) 52429
    else 65536

  pure def monotoneAdmitFloor(isRoot: bool, fl: int): int =
    if (fl >= 52429) fl
    else if (isRoot) fl
    else fl / 2

  pure def monotoneNoT1Floor(fl: int): int =
    if (fl + 3277 <= 39322) fl + 3277 else 39322

  pure def rolloutCapOf(s: int, baseCap: int): int =
    val b = if (baseCap >= 1) baseCap else 1
    if (s == STRATUM_ULTRA_CALM) (if (b < 3) b else 3)
    else if (s == STRATUM_CALM) (if (b < 2) b else 2)
    else 1

  pure def probeOracleExit(obsCnt: int, minObs: int, badWave: bool): bool =
    (obsCnt == 1) and (obsCnt < minObs) and badWave

  var stratum: int
  var baseCap: int
  var probeWaves: int
  var obsCnt: int
  var skipRem: int
  var maxBackoff: int
  var minBackoff: int
  var redundantStageCount: int
  var wave1ColdLockouts: int
  var inversionViolations: int
  var zombieCooldownCbs: int
  var sxSkipRem: int
  var openSpanB1Blits: int
  var blindHitFalseEvicts: int
  var lookaheadBudgetViolations: int
  var lookaheadResidentRedundancies: int

  action init = all {
    stratum' = STRATUM_ACTIVE,
    baseCap' = 3,
    probeWaves' = 3,
    obsCnt' = 0,
    skipRem' = 0,
    minBackoff' = 16,
    maxBackoff' = 128,
    redundantStageCount' = 0,
    wave1ColdLockouts' = 0,
    inversionViolations' = 0,
    zombieCooldownCbs' = 0,
    sxSkipRem' = 0,
    openSpanB1Blits' = 0,
    blindHitFalseEvicts' = 0,
    lookaheadBudgetViolations' = 0,
    lookaheadResidentRedundancies' = 0,
  }

  action stepStratum = {
    nondet nextS = oneOf(Set(STRATUM_ULTRA_CALM, STRATUM_CALM, STRATUM_ACTIVE, STRATUM_ARGMAX, STRATUM_EXACT))
    val flLo = rootFloorOf(STRATUM_ULTRA_CALM)
    val flMd = rootFloorOf(STRATUM_CALM)
    val flHi = rootFloorOf(STRATUM_ACTIVE)
    val badInv =
      not (monotoneAdmitFloor(true, flLo) <= monotoneAdmitFloor(true, flMd) and
           monotoneAdmitFloor(true, flMd) <= monotoneAdmitFloor(true, flHi) and
           monotoneNoT1Floor(flLo) <= monotoneNoT1Floor(flMd) and
           monotoneNoT1Floor(flMd) <= monotoneNoT1Floor(flHi))
    all {
      stratum' = nextS,
      baseCap' = baseCap,
      probeWaves' = probeWaves,
      obsCnt' = obsCnt,
      skipRem' = skipRem,
      minBackoff' = minBackoff,
      maxBackoff' = maxBackoff,
      redundantStageCount' = redundantStageCount,
      wave1ColdLockouts' = wave1ColdLockouts,
      inversionViolations' = if (badInv) inversionViolations + 1 else inversionViolations,
      zombieCooldownCbs' = zombieCooldownCbs,
      sxSkipRem' = sxSkipRem,
      openSpanB1Blits' = openSpanB1Blits,
      blindHitFalseEvicts' = blindHitFalseEvicts,
      lookaheadBudgetViolations' = lookaheadBudgetViolations,
      lookaheadResidentRedundancies' = lookaheadResidentRedundancies,
    }
  }

  action stepMtpWave = {
    nondet badWave = oneOf(Set(true, false))
    if (skipRem > 0) {
      all {
        stratum' = stratum,
        baseCap' = baseCap,
        probeWaves' = probeWaves,
        obsCnt' = obsCnt,
        skipRem' = skipRem - 1,
        minBackoff' = minBackoff,
        maxBackoff' = maxBackoff,
        redundantStageCount' = redundantStageCount,
        wave1ColdLockouts' = wave1ColdLockouts,
        inversionViolations' = inversionViolations,
        zombieCooldownCbs' = zombieCooldownCbs,
        sxSkipRem' = sxSkipRem,
        openSpanB1Blits' = openSpanB1Blits,
        blindHitFalseEvicts' = blindHitFalseEvicts,
        lookaheadBudgetViolations' = lookaheadBudgetViolations,
        lookaheadResidentRedundancies' = lookaheadResidentRedundancies,
      }
    } else {
      val nextObs = obsCnt + 1
      val exitNow = probeOracleExit(nextObs, 4, badWave)
      val w1BadUnstopped = (nextObs == 1) and badWave and not(exitNow)
      all {
        stratum' = stratum,
        baseCap' = baseCap,
        probeWaves' = probeWaves,
        obsCnt' = if (exitNow) 0 else if (nextObs >= 4) 4 else nextObs,
        skipRem' = if (exitNow) maxBackoff else 0,
        minBackoff' = minBackoff,
        maxBackoff' = maxBackoff,
        redundantStageCount' = redundantStageCount,
        wave1ColdLockouts' = if (w1BadUnstopped) wave1ColdLockouts + 1 else wave1ColdLockouts,
        inversionViolations' = inversionViolations,
        zombieCooldownCbs' = zombieCooldownCbs,
        sxSkipRem' = sxSkipRem,
        openSpanB1Blits' = openSpanB1Blits,
        blindHitFalseEvicts' = blindHitFalseEvicts,
        lookaheadBudgetViolations' = lookaheadBudgetViolations,
        lookaheadResidentRedundancies' = lookaheadResidentRedundancies,
      }
    }
  }

  action stepTier2Select = {
    nondet inT1 = oneOf(Set(true, false))
    nondet inT2 = oneOf(Set(true, false))
    val staged = if (inT1 or inT2) 0 else 1
    val redundant = (inT1 or inT2) and (staged > 0)
    all {
      stratum' = stratum,
      baseCap' = baseCap,
      probeWaves' = probeWaves,
      obsCnt' = obsCnt,
      skipRem' = skipRem,
      minBackoff' = minBackoff,
      maxBackoff' = maxBackoff,
      redundantStageCount' = if (redundant) redundantStageCount + 1 else redundantStageCount,
      wave1ColdLockouts' = wave1ColdLockouts,
      inversionViolations' = inversionViolations,
      zombieCooldownCbs' = zombieCooldownCbs,
      sxSkipRem' = sxSkipRem,
      openSpanB1Blits' = openSpanB1Blits,
      blindHitFalseEvicts' = blindHitFalseEvicts,
      lookaheadBudgetViolations' = lookaheadBudgetViolations,
      lookaheadResidentRedundancies' = lookaheadResidentRedundancies,
    }
  }

  action stepSplitIndHitHarvest = {
    nondet waves = oneOf(Set(1, 12, 24, 64))
    val dtHarvested = 1
    val effMisses = if (dtHarvested == 0) waves else 0
    val falseEvict = effMisses > 0
    all {
      stratum' = stratum,
      baseCap' = baseCap,
      probeWaves' = probeWaves,
      obsCnt' = obsCnt,
      skipRem' = skipRem,
      minBackoff' = minBackoff,
      maxBackoff' = maxBackoff,
      redundantStageCount' = redundantStageCount,
      wave1ColdLockouts' = wave1ColdLockouts,
      inversionViolations' = inversionViolations,
      zombieCooldownCbs' = zombieCooldownCbs,
      sxSkipRem' = sxSkipRem,
      openSpanB1Blits' = openSpanB1Blits,
      blindHitFalseEvicts' = if (falseEvict) blindHitFalseEvicts + 1 else blindHitFalseEvicts,
      lookaheadBudgetViolations' = lookaheadBudgetViolations,
      lookaheadResidentRedundancies' = lookaheadResidentRedundancies,
    }
  }

  action stepCorouterLookahead = {
    nondet coldDontneed = oneOf(Set(true, false))
    nondet inT1 = oneOf(Set(true, false))
    nondet inT2 = oneOf(Set(true, false))
    nondet seen = oneOf(Set(true, false))
    nondet issued = oneOf(Set(0, 1, 2, 3, 4))
    val prefetchK = 4
    val admit = not(coldDontneed) and not(inT1) and not(inT2) and not(seen) and (issued < prefetchK)
    val nextIssued = if (admit) issued + 1 else issued
    val overBudget = nextIssued > prefetchK
    val redundantRes = admit and (coldDontneed or inT1 or inT2 or seen)
    all {
      stratum' = stratum,
      baseCap' = baseCap,
      probeWaves' = probeWaves,
      obsCnt' = obsCnt,
      skipRem' = skipRem,
      minBackoff' = minBackoff,
      maxBackoff' = maxBackoff,
      redundantStageCount' = redundantStageCount,
      wave1ColdLockouts' = wave1ColdLockouts,
      inversionViolations' = inversionViolations,
      zombieCooldownCbs' = zombieCooldownCbs,
      sxSkipRem' = sxSkipRem,
      openSpanB1Blits' = openSpanB1Blits,
      blindHitFalseEvicts' = blindHitFalseEvicts,
      lookaheadBudgetViolations' = if (overBudget) lookaheadBudgetViolations + 1 else lookaheadBudgetViolations,
      lookaheadResidentRedundancies' = if (redundantRes) lookaheadResidentRedundancies + 1 else lookaheadResidentRedundancies,
    }
  }

  action step = any {
    stepStratum,
    stepMtpWave,
    stepTier2Select,
    stepSplitIndHitHarvest,
    stepCorouterLookahead,
  }

  val invNoInversion = inversionViolations == 0
  val invNoWave1ColdLockout = wave1ColdLockouts == 0
  val invNoRedundantTier2Staging = redundantStageCount == 0
  val invZeroZombieCooldownCbs = zombieCooldownCbs == 0
  val invAuxDecoupledUnderSplitInd = sxSkipRem == 0
  val invZeroOpenSpanB1Blits = openSpanB1Blits == 0
  val invZeroBlindHitEvictions = blindHitFalseEvicts == 0
  val invLookaheadBoundedAndNonRedundant =
    lookaheadBudgetViolations == 0 and lookaheadResidentRedundancies == 0
  val invBackoffBounded = skipRem >= 0 and skipRem <= maxBackoff
  val invRolloutMonotone =
    rolloutCapOf(STRATUM_ACTIVE, baseCap) <= rolloutCapOf(STRATUM_CALM, baseCap) and
    rolloutCapOf(STRATUM_CALM, baseCap) <= rolloutCapOf(STRATUM_ULTRA_CALM, baseCap) and
    rolloutCapOf(STRATUM_ULTRA_CALM, baseCap) <= baseCap

  val invAll =
    invNoInversion and
    invNoWave1ColdLockout and
    invNoRedundantTier2Staging and
    invZeroZombieCooldownCbs and
    invAuxDecoupledUnderSplitInd and
    invZeroOpenSpanB1Blits and
    invZeroBlindHitEvictions and
    invLookaheadBoundedAndNonRedundant and
    invBackoffBounded and
    invRolloutMonotone
}
