// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Residency Circuit-Breaker Live-Turn Self-Healing & Headroom Liveness (`SB-31`).
// Bound 1-to-1 with:
//   - `dev/proofs/lean/ShannonEntropyBpat/ShannonBpatWarmAndExactMoeSafety.lean` (`SB-31a..c`)
//   - `runtime/residency/features/idwr-mesh/full-rt-rpc.ss` (`%frt-refresh-open-breaker-locked!`)
//   - `runtime/residency/features/residency-guard/adaptive-circuit-breaker.ss`
//   - `runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy.ss`
//   - `dev/proofs/attacks/shannon-bpat-decode-optimality-attack.json` (`RED-NEG-SB-28..30`)

module shannon_bpat_breaker_liveness_spec {

  pure val TOTAL_RAM     = 32768
  pure val R_TRIP        = 3046
  pure val R_RECOVER     = 4569
  pure val R_WARN        = 6092
  pure val BASE_COOLDOWN = 500
  pure val SWAP_TRIP     = 64

  // State: 0 = closed, 1 = degraded, 2 = half-open, 3 = open
  var breakerState: int
  var rawEffAvail: int
  var effProjectedAvail: int
  var kfreePct: int
  var kpres: int
  var rawSwapout: int
  var effSwapout: int
  var refreshedBeforeDeny: bool
  var lastCooldownMs: int
  var turnAdmitted: bool
  var denyDetailLen: int

  pure def projectResidentAvail(effAv: int, kfree: int, kp: int): int =
    if (kp < 2 and effAv >= 256 and kfree >= 15) {
      val kAv = (TOTAL_RAM * kfree) / 100
      val lifted = if (kAv < R_RECOVER) kAv else R_RECOVER
      if (effAv >= lifted) effAv else lifted
    } else effAv

  pure def filterLiveSwap(rawSw: int, kp: int, av: int): int =
    if (kp < 2 and av >= R_RECOVER and rawSw < 8) 0 else rawSw

  action init = all {
    breakerState' = 0,
    rawEffAvail' = 16384,
    effProjectedAvail' = 16384,
    kfreePct' = 50,
    kpres' = 0,
    rawSwapout' = 0,
    effSwapout' = 0,
    refreshedBeforeDeny' = true,
    lastCooldownMs' = BASE_COOLDOWN,
    turnAdmitted' = true,
    denyDetailLen' = 0,
  }

  // Healthy or pressured host telemetry turn arrival with pre-turn open-breaker refresh
  action stepTurn = {
    nondet av0 = oneOf(Set(128, 600, 1800, 4600, 16384))
    nondet kf  = oneOf(Set(10, 20, 40, 60))
    nondet kp  = oneOf(Set(0, 1, 2))
    nondet sw  = oneOf(Set(0, 3, 64))
    nondet cooled = oneOf(Set(false, true))
    val wasOpen = (breakerState == 3)
    val projAv = projectResidentAvail(av0, kf, kp)
    val effSw  = filterLiveSwap(sw, kp, projAv)
    val tripsNow = (kp >= 2) or (projAv < R_TRIP) or (effSw >= SWAP_TRIP)
    val nextSt =
      if (tripsNow) 3
      else if (wasOpen and cooled and projAv >= R_RECOVER and effSw == 0) 2
      else if (wasOpen) 3
      else if (projAv < R_WARN) 1
      else 0
    val nextCool = if (wasOpen and tripsNow) BASE_COOLDOWN else BASE_COOLDOWN
    val admit = (nextSt != 3)
    all {
      breakerState' = nextSt,
      rawEffAvail' = av0,
      effProjectedAvail' = projAv,
      kfreePct' = kf,
      kpres' = kp,
      rawSwapout' = sw,
      effSwapout' = effSw,
      refreshedBeforeDeny' = true,
      lastCooldownMs' = nextCool,
      turnAdmitted' = admit,
      denyDetailLen' = if (admit) 0 else 64,
    }
  }

  action step = stepTurn

  // SB-31a: Pre-turn gate always refreshes when open and never ratchets open-polling cooldown past BASE_COOLDOWN
  val invPreTurnRefreshAndNoRatchet =
    refreshedBeforeDeny and (lastCooldownMs <= BASE_COOLDOWN)

  // SB-31b: Non-clamping resident headroom projection & strict fail-closed on critical/low-RAM/low-kfree
  val invNonClampingResidentAvail =
    (effProjectedAvail >= rawEffAvail) and
    ((kpres >= 2 or rawEffAvail < 256 or kfreePct < 15) implies (effProjectedAvail == rawEffAvail)) and
    ((rawEffAvail >= R_WARN and kpres == 0 and rawSwapout == 0) implies (effProjectedAvail >= R_WARN))

  // SB-31c: Genuine kernel-critical or swap-thrash always fails closed (`open`, denied) with non-empty diagnostic
  val invFailClosedAndDiagnostic =
    ((kpres >= 2 or rawSwapout >= SWAP_TRIP) implies (breakerState == 3 and not(turnAdmitted))) and
    (turnAdmitted or (denyDetailLen > 0))

  val invAll =
    invPreTurnRefreshAndNoRatchet and invNonClampingResidentAvail and invFailClosedAndDiagnostic

  // =========================================================================
  // Adversarial Negative Mutants (`RED-NEG-SB-28..30` — MUST fail `invAll`)
  // =========================================================================

  // M28 (`RED-NEG-SB-28`): CB-ATOM-1 skips pre-turn refresh while breaker is open (permanent HTTP 500 wedge)
  action m28_skipPreTurnOpenRefresh = all {
    breakerState' = 3,
    rawEffAvail' = 16384,
    effProjectedAvail' = 16384,
    kfreePct' = 60,
    kpres' = 0,
    rawSwapout' = 0,
    effSwapout' = 0,
    refreshedBeforeDeny' = false,
    lastCooldownMs' = 16000,
    turnAdmitted' = false,
    denyDetailLen' = 64,
  }
  action stepM28 = any { step, m28_skipPreTurnOpenRefresh }

  // M29 (`RED-NEG-SB-29`): Inverted `min(R_RECOVER, max(effAvail, kAvail))` clamps idle 16384 MiB down to 4569 MiB
  action m29_invertedAvailClampDegradesIdle = all {
    breakerState' = 1,
    rawEffAvail' = 16384,
    effProjectedAvail' = R_RECOVER,
    kfreePct' = 50,
    kpres' = 0,
    rawSwapout' = 0,
    effSwapout' = 0,
    refreshedBeforeDeny' = true,
    lastCooldownMs' = BASE_COOLDOWN,
    turnAdmitted' = true,
    denyDetailLen' = 0,
  }
  action stepM29 = any { step, m29_invertedAvailClampDegradesIdle }

  // M30 (`RED-NEG-SB-30`): Opaque denial hides root cause (`denyDetailLen == 0`) or fails open on `kpres == 2`
  action m30_opaqueDenialOrFailOpen = all {
    breakerState' = 3,
    rawEffAvail' = 1769,
    effProjectedAvail' = 1769,
    kfreePct' = 50,
    kpres' = 2,
    rawSwapout' = 0,
    effSwapout' = 0,
    refreshedBeforeDeny' = true,
    lastCooldownMs' = BASE_COOLDOWN,
    turnAdmitted' = false,
    denyDetailLen' = 0,
  }
  action stepM30 = any { step, m30_opaqueDenialOrFailOpen }
}

module shannon_bpat_cjk_and_abliterated_spec {
  var cjk1FullScan: bool
  var qCjk1: int
  var empPmilli: int
  var calScaleMilli: int
  var adaptiveCooldown: int
  var ckptUncensored: bool
  var profileAbliterated: bool
  var tailCap: int
  var longMaxP: int

  action init = all {
    cjk1FullScan' = true,
    qCjk1' = 7000,
    empPmilli' = 720,
    calScaleMilli' = 1000,
    adaptiveCooldown' = 8,
    ckptUncensored' = true,
    profileAbliterated' = true,
    tailCap' = 256,
    longMaxP' = 96,
  }

  action step = {
    nondet ep  = oneOf(Set(350, 500, 650, 850))
    nondet unc = oneOf(Set(false, true))
    val cal = if (ep >= 650) 1000 else (ep * 1000) / 650
    val cd  = if (ep < 550) 20 else 8
    all {
      cjk1FullScan' = true,
      qCjk1' = 7000,
      empPmilli' = ep,
      calScaleMilli' = cal,
      adaptiveCooldown' = cd,
      ckptUncensored' = unc,
      profileAbliterated' = unc,
      tailCap' = 256,
      longMaxP' = 96,
    }
  }

  val invCjkShortlist = cjk1FullScan and (qCjk1 > 0)
  val invDflashCal =
    ((empPmilli >= 650) implies (calScaleMilli == 1000 and adaptiveCooldown == 8)) and
    ((empPmilli < 550) implies (calScaleMilli < 1000 and adaptiveCooldown >= 20))
  val invAbliteratedGuard =
    (ckptUncensored implies profileAbliterated) and (longMaxP >= 64) and (tailCap >= 2 * longMaxP)
  val invAll = invCjkShortlist and invDflashCal and invAbliteratedGuard

  // M31 (`RED-NEG-SB-31`): Early-exit shortlist scan drops all 237,000+ single-char CJK ideographs
  action m31_earlyExitDropsCjk1 = all {
    cjk1FullScan' = false, qCjk1' = 0,
    empPmilli' = empPmilli, calScaleMilli' = calScaleMilli, adaptiveCooldown' = adaptiveCooldown,
    ckptUncensored' = ckptUncensored, profileAbliterated' = profileAbliterated,
    tailCap' = tailCap, longMaxP' = longMaxP,
  }
  action stepM31 = any { step, m31_earlyExitDropsCjk1 }

  // M32 (`RED-NEG-SB-32`): Uncensored 26B resolves abliterated=false, leaving DynamicalStability OFF
  action m32_uncensoredProfileMissingAbliterated = all {
    cjk1FullScan' = cjk1FullScan, qCjk1' = qCjk1,
    empPmilli' = empPmilli, calScaleMilli' = calScaleMilli, adaptiveCooldown' = adaptiveCooldown,
    ckptUncensored' = true, profileAbliterated' = false,
    tailCap' = tailCap, longMaxP' = longMaxP,
  }
  action stepM32 = any { step, m32_uncensoredProfileMissingAbliterated }

  // M33 (`RED-NEG-SB-33`): Short maxPeriod=8 / tailCap=64 misses all sentence-level abliterated loops
  action m33_shortPeriodMissesSentenceLoop = all {
    cjk1FullScan' = cjk1FullScan, qCjk1' = qCjk1,
    empPmilli' = empPmilli, calScaleMilli' = calScaleMilli, adaptiveCooldown' = adaptiveCooldown,
    ckptUncensored' = ckptUncensored, profileAbliterated' = profileAbliterated,
    tailCap' = 64, longMaxP' = 8,
  }
  action stepM33 = any { step, m33_shortPeriodMissesSentenceLoop }
}

/// SB-34..35: Shared `Std.Cjk` + `Runtime.DynamicalStability` CJK Feature + Model-Agnostic Uncensored POO Profiles
module shannon_bpat_cjk_stability_profiles_spec {
  var modelFamily: int           // 0 = Gemma4-26B-Uncensored, 1 = Qwen4-35B-Uncensored, 2 = Generic-Uncensored, 3 = Standard-Base
  var abliterated: bool
  var stabilityActive: bool
  var cjkFeatureActive: bool
  var tailWin: int
  var cjkClauseMaxP: int
  var cjkClauseMinSpan: int
  var longMaxP: int
  var cjkDensityPct: int
  var clauseBreaks: int
  var cjkClauseLoopCaught: bool

  action init = all {
    modelFamily' = 0,
    abliterated' = true,
    stabilityActive' = true,
    cjkFeatureActive' = true,
    tailWin' = 256,
    cjkClauseMaxP' = 48,
    cjkClauseMinSpan' = 16,
    longMaxP' = 96,
    cjkDensityPct' = 60,
    clauseBreaks' = 2,
    cjkClauseLoopCaught' = true,
  }

  action step = {
    nondet fam = oneOf(Set(0, 1, 2, 3))
    nondet dens = oneOf(Set(10, 60))
    nondet brks = oneOf(Set(1, 2))
    val ab = fam != 3
    val stOn = ab
    val cjkOn = stOn
    val caught = cjkOn and (dens >= 25) and (brks >= 2)
    all {
      modelFamily' = fam,
      abliterated' = ab,
      stabilityActive' = stOn,
      cjkFeatureActive' = cjkOn,
      tailWin' = 256,
      cjkClauseMaxP' = 48,
      cjkClauseMinSpan' = 16,
      longMaxP' = 96,
      cjkDensityPct' = dens,
      clauseBreaks' = brks,
      cjkClauseLoopCaught' = caught,
    }
  }

  val invModelAgnosticUncensored =
    (abliterated implies (stabilityActive and cjkFeatureActive)) and
    ((not(abliterated)) implies (not(stabilityActive) and not(cjkFeatureActive)))

  val invCjkPolicyAdmissible =
    (tailWin >= 32 and tailWin <= 512) and
    (tailWin >= 2 * longMaxP) and
    (cjkClauseMaxP <= longMaxP) and
    (cjkClauseMinSpan >= 12)

  val invCjkClauseBand =
    ((abliterated and cjkDensityPct >= 25 and clauseBreaks >= 2) implies cjkClauseLoopCaught)

  val invAll = invModelAgnosticUncensored and invCjkPolicyAdmissible and invCjkClauseBand

  // M34 (`RED-NEG-SB-34`): Hardcoding stability only for 26B leaves Qwen4-35B-Uncensored unprotected
  action m34_hardcoded26bSkipsQwen35b = all {
    modelFamily' = 1,
    abliterated' = true,
    stabilityActive' = false,
    cjkFeatureActive' = false,
    tailWin' = 256,
    cjkClauseMaxP' = 48,
    cjkClauseMinSpan' = 16,
    longMaxP' = 96,
    cjkDensityPct' = 60,
    clauseBreaks' = 2,
    cjkClauseLoopCaught' = false,
  }
  action stepM34 = any { step, m34_hardcoded26bSkipsQwen35b }

  // M35 (`RED-NEG-SB-35`): Disabling CJK feature misses 16-token CJK clause loop under dense CJK output
  action m35_missingCjkFeatureMissesClauseLoop = all {
    modelFamily' = 0,
    abliterated' = true,
    stabilityActive' = true,
    cjkFeatureActive' = false,
    tailWin' = 256,
    cjkClauseMaxP' = 48,
    cjkClauseMinSpan' = 16,
    longMaxP' = 96,
    cjkDensityPct' = 60,
    clauseBreaks' = 2,
    cjkClauseLoopCaught' = false,
  }
  action stepM35 = any { step, m35_missingCjkFeatureMissesClauseLoop }

  // M36 (`RED-NEG-SB-36`): Inadmissible CJK policy (`cjkClauseMinSpan = 6 < 12` or `tailWin < 2 * longMaxP`)
  action m36_inadmissibleCjkPolicyAdmitted = all {
    modelFamily' = modelFamily,
    abliterated' = abliterated,
    stabilityActive' = stabilityActive,
    cjkFeatureActive' = cjkFeatureActive,
    tailWin' = 128,
    cjkClauseMaxP' = 48,
    cjkClauseMinSpan' = 6,
    longMaxP' = 96,
    cjkDensityPct' = cjkDensityPct,
    clauseBreaks' = clauseBreaks,
    cjkClauseLoopCaught' = cjkClauseLoopCaught,
  }
  action stepM36 = any { step, m36_inadmissibleCjkPolicyAdmitted }
}

/// SB-36: DFlash Single-Canary Exponential Backoff & Entropy-Blocked EWMA Decay
module shannon_bpat_dflash_canary_backoff_spec {
  var consecBlocks: int
  var cooldownRem: int
  var empPmilli: int
  var probesPerCycle: int

  action init = all {
    consecBlocks' = 0,
    cooldownRem' = 0,
    empPmilli' = 720,
    probesPerCycle' = 1,
  }

  action step = {
    nondet blocked = oneOf(Set(false, true))
    val nc = if (blocked) (consecBlocks + 1) else 0
    val cd = if (not(blocked)) 0
             else if (nc < 3) 0
             else if (nc == 3) 8
             else if (nc == 4) 16
             else 32
    val ep = if (blocked) ((7 * empPmilli + 3 * 350) / 10) else 720
    val ppc = if (blocked and nc >= 4) 1 else 1
    all {
      consecBlocks' = nc,
      cooldownRem' = cd,
      empPmilli' = ep,
      probesPerCycle' = ppc,
    }
  }

  val invCanaryBackoff =
    (cooldownRem <= 32) and
    ((consecBlocks >= 4) implies (cooldownRem >= 16 and probesPerCycle == 1 and empPmilli < 720))

  // M37 (`RED-NEG-SB-37`): Resetting consecBlocks=0 burns 3 blocked probes per 8-wave cycle and freezes empP=720
  action m37_threeProbeStormAndFrozenEwma = all {
    consecBlocks' = 4,
    cooldownRem' = 8,
    empPmilli' = 720,
    probesPerCycle' = 3,
  }
  action stepM37 = any { step, m37_threeProbeStormAndFrozenEwma }
}
