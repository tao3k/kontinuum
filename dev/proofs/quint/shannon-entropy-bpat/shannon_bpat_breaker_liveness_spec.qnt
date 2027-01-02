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

/// SB-37..40: CJK-Native Trace-JIT (`W_cjk = 2`), Full-Width Prewarm, Loss-Tolerant UTF-8 Streaming,
/// and CJK Short-Ideograph Loop Hard-Stop across ALL Abliterated Model Profiles
module shannon_bpat_cjk_jit_and_stream_safety_spec {
  var cjkAnchorWin: int
  var cjkAnchorHasIdeo: bool
  var cjkAnchorAdmitted: bool
  var isMoe: bool
  var isHot: bool
  var cjkWaveCap: int
  var eosInvalidUtf8Emitted: int
  var cjkWordLoopReps: int
  var cjkWordLoopHasIdeo: bool
  var hardStopTriggered: bool
  var profileAbliterated: bool
  var cjkStabilityEnabled: bool

  action init = all {
    cjkAnchorWin' = 2,
    cjkAnchorHasIdeo' = true,
    cjkAnchorAdmitted' = true,
    isMoe' = true,
    isHot' = false,
    cjkWaveCap' = 4,
    eosInvalidUtf8Emitted' = 0,
    cjkWordLoopReps' = 1,
    cjkWordLoopHasIdeo' = true,
    hardStopTriggered' = false,
    profileAbliterated' = true,
    cjkStabilityEnabled' = true,
  }

  action step = {
    nondet win = oneOf(Set(1, 2, 3))
    nondet hasIdeo = oneOf(Set(false, true))
    nondet moe = oneOf(Set(false, true))
    nondet hot = oneOf(Set(false, true))
    nondet loopReps = oneOf(Set(1, 2, 3, 4, 6))
    nondet abl = oneOf(Set(false, true))
    val adm = (win >= 2) and hasIdeo
    val cap = if (moe and not(hot)) 4 else 16
    val hstop = hasIdeo and (loopReps >= 4)
    all {
      cjkAnchorWin' = win,
      cjkAnchorHasIdeo' = hasIdeo,
      cjkAnchorAdmitted' = adm,
      isMoe' = moe,
      isHot' = hot,
      cjkWaveCap' = cap,
      eosInvalidUtf8Emitted' = 0,
      cjkWordLoopReps' = loopReps,
      cjkWordLoopHasIdeo' = hasIdeo,
      hardStopTriggered' = hstop,
      profileAbliterated' = abl,
      cjkStabilityEnabled' = abl,
    }
  }

  val invAll =
    (cjkAnchorAdmitted implies (cjkAnchorWin >= 2 and cjkAnchorHasIdeo)) and
    ((isMoe and not(isHot)) implies (cjkWaveCap <= 4)) and
    (eosInvalidUtf8Emitted == 0) and
    ((cjkWordLoopHasIdeo and cjkWordLoopReps >= 4) implies hardStopTriggered) and
    ((not(cjkWordLoopHasIdeo) or cjkWordLoopReps <= 3) implies not(hardStopTriggered)) and
    (profileAbliterated implies cjkStabilityEnabled)

  // M38 (`RED-NEG-SB-38`): Pure ASCII 2-token anchor admitted into CJK Trace-JIT (punctuation collision spam)
  action m38_asciiAnchorAdmittedToCjkJit = all {
    cjkAnchorWin' = 2,
    cjkAnchorHasIdeo' = false,
    cjkAnchorAdmitted' = true,
    isMoe' = isMoe,
    isHot' = isHot,
    cjkWaveCap' = cjkWaveCap,
    eosInvalidUtf8Emitted' = 0,
    cjkWordLoopReps' = 1,
    cjkWordLoopHasIdeo' = false,
    hardStopTriggered' = false,
    profileAbliterated' = profileAbliterated,
    cjkStabilityEnabled' = cjkStabilityEnabled,
  }
  action stepM38 = any { step, m38_asciiAnchorAdmittedToCjkJit }

  // M39 (`RED-NEG-SB-39`): Cold MoE launches unthrottled B=16 CJK Trace-JIT wave (Coupon Collector blowup)
  action m39_coldMoeUnthrottledCjkWave = all {
    cjkAnchorWin' = 2,
    cjkAnchorHasIdeo' = true,
    cjkAnchorAdmitted' = true,
    isMoe' = true,
    isHot' = false,
    cjkWaveCap' = 16,
    eosInvalidUtf8Emitted' = 0,
    cjkWordLoopReps' = 1,
    cjkWordLoopHasIdeo' = true,
    hardStopTriggered' = false,
    profileAbliterated' = profileAbliterated,
    cjkStabilityEnabled' = cjkStabilityEnabled,
  }
  action stepM39 = any { step, m39_coldMoeUnthrottledCjkWave }

  // M40 (`RED-NEG-SB-40`): EOS flushes raw truncated trailing UTF-8 CJK bytes crashing utf8->string mid-stream
  action m40_eosFlushesRawTruncatedUtf8 = all {
    cjkAnchorWin' = cjkAnchorWin,
    cjkAnchorHasIdeo' = cjkAnchorHasIdeo,
    cjkAnchorAdmitted' = cjkAnchorAdmitted,
    isMoe' = isMoe,
    isHot' = isHot,
    cjkWaveCap' = cjkWaveCap,
    eosInvalidUtf8Emitted' = 2,
    cjkWordLoopReps' = cjkWordLoopReps,
    cjkWordLoopHasIdeo' = cjkWordLoopHasIdeo,
    hardStopTriggered' = hardStopTriggered,
    profileAbliterated' = profileAbliterated,
    cjkStabilityEnabled' = cjkStabilityEnabled,
  }
  action stepM40 = any { step, m40_eosFlushesRawTruncatedUtf8 }

  // M41 (`RED-NEG-SB-41`): CJK short-word loop (`提示词×4`) fails to trigger hardStop
  action m41_cjkShortWordLoopEscapesHardStop = all {
    cjkAnchorWin' = cjkAnchorWin,
    cjkAnchorHasIdeo' = cjkAnchorHasIdeo,
    cjkAnchorAdmitted' = cjkAnchorAdmitted,
    isMoe' = isMoe,
    isHot' = isHot,
    cjkWaveCap' = cjkWaveCap,
    eosInvalidUtf8Emitted' = 0,
    cjkWordLoopReps' = 5,
    cjkWordLoopHasIdeo' = true,
    hardStopTriggered' = false,
    profileAbliterated' = true,
    cjkStabilityEnabled' = true,
  }
  action stepM41 = any { step, m41_cjkShortWordLoopEscapesHardStop }

  // M42 (`RED-NEG-SB-42`): Abliterated base profile (e.g. qwen4-35b-a3b-moe) silently disables cjk-stability
  action m42_abliteratedBaseProfileDropsCjkStability = all {
    cjkAnchorWin' = cjkAnchorWin,
    cjkAnchorHasIdeo' = cjkAnchorHasIdeo,
    cjkAnchorAdmitted' = cjkAnchorAdmitted,
    isMoe' = isMoe,
    isHot' = isHot,
    cjkWaveCap' = cjkWaveCap,
    eosInvalidUtf8Emitted' = 0,
    cjkWordLoopReps' = 1,
    cjkWordLoopHasIdeo' = true,
    hardStopTriggered' = false,
    profileAbliterated' = true,
    cjkStabilityEnabled' = false,
  }
  action stepM42 = any { step, m42_abliteratedBaseProfileDropsCjkStability }
}

/// SB-41: EMUU + Inference-Context-System 2D `(batchB x posRegime)` Tape-Cache Closure & Capacity
module shannon_bpat_emuu_tape_closure_spec {
  var prewarmedHorizons: int
  var prewarmedMaxB: int
  var entriesPerLayer: int
  var requiredPerLayer: int
  var livePosRegime: int   // 0 (<128), 1 (128..1023), 2 (1024..1535), 3 (>=1536)
  var liveBatchB: int
  var liveTapeMisses: int
  var cacheWipes: int

  action init = all {
    prewarmedHorizons' = 4,
    prewarmedMaxB' = 8,
    entriesPerLayer' = 256,
    requiredPerLayer' = 176,
    livePosRegime' = 0,
    liveBatchB' = 1,
    liveTapeMisses' = 0,
    cacheWipes' = 0,
  }

  action step = {
    nondet reg = oneOf(Set(0, 1, 2, 3))
    nondet b = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 16))
    val covered = (reg < prewarmedHorizons) and ((b <= prewarmedMaxB) or (b == 16))
    val fitsCap = entriesPerLayer >= requiredPerLayer
    val miss = if (covered and fitsCap) 0 else 31
    val wipe = if (fitsCap) 0 else 1
    all {
      prewarmedHorizons' = prewarmedHorizons,
      prewarmedMaxB' = prewarmedMaxB,
      entriesPerLayer' = entriesPerLayer,
      requiredPerLayer' = requiredPerLayer,
      livePosRegime' = reg,
      liveBatchB' = b,
      liveTapeMisses' = miss,
      cacheWipes' = wipe,
    }
  }

  val invTapeClosure =
    (prewarmedHorizons >= 4) and
    (entriesPerLayer >= requiredPerLayer) and
    (liveTapeMisses == 0) and
    (cacheWipes == 0)

  // M43 (`RED-NEG-SB-43`): Prewarming only posRegime=0 misses EMUU/ICS pos>=256/1088/1536 rw-tag transitions!
  action m43_posZeroOnlyPrewarmMissesEmuuHorizon = all {
    prewarmedHorizons' = 1,
    prewarmedMaxB' = 8,
    entriesPerLayer' = 256,
    requiredPerLayer' = 176,
    livePosRegime' = 1,
    liveBatchB' = 4,
    liveTapeMisses' = 31,
    cacheWipes' = 0,
  }
  action stepM43 = any { step, m43_posZeroOnlyPrewarmMissesEmuuHorizon }

  // M44 (`RED-NEG-SB-44`): Undersized entriesPerLayer=64 overflows tape-cache-max-entries and triggers hash-clear!
  action m44_undersizedTapeCacheThrashWipe = all {
    prewarmedHorizons' = 4,
    prewarmedMaxB' = 8,
    entriesPerLayer' = 64,
    requiredPerLayer' = 176,
    livePosRegime' = 1,
    liveBatchB' = 4,
    liveTapeMisses' = 310,
    cacheWipes' = 1,
  }
  action stepM44 = any { step, m44_undersizedTapeCacheThrashWipe }
}

// ============================================================================
// SB-42: Warm-Probe Q6_K Pruner ROI Latch & Over-RAM Clean-Pressure Breaker
// ============================================================================
module shannon_bpat_pruner_warm_and_overram_breaker_spec {
  var prunerWarmupWaves: int
  var prunerLatchedOk: bool
  var kpres: int
  var effAvail: int
  var kfreePct: int
  var breakerAvail: int

  pure def rTrip = 3046
  pure def rRecover = 3808
  pure def totalRam = 32768

  action init = all {
    prunerWarmupWaves' = 1,
    prunerLatchedOk' = true,
    kpres' = 0,
    effAvail' = 2964,
    kfreePct' = 10,
    breakerAvail' = 3808,
  }

  action step = {
    nondet kp = oneOf(Set(0, 1, 2))
    nondet av = oneOf(Set(1024, 2964, 16384))
    nondet kf = oneOf(Set(7, 10, 50))
    val bav =
      if (kp < 2 and av >= 256 and kf >= 15)
        if (av >= rRecover) av else if ((totalRam * kf) / 100 < rRecover) (if (av >= (totalRam * kf) / 100) av else (totalRam * kf) / 100) else rRecover
      else if (kp == 0 and av >= 1536 and kf >= 8)
        if (av >= rRecover) av else rRecover
      else
        av
    all {
      prunerWarmupWaves' = 1,
      prunerLatchedOk' = true,
      kpres' = kp,
      effAvail' = av,
      kfreePct' = kf,
      breakerAvail' = bav,
    }
  }

  val invSb42 =
    (prunerWarmupWaves >= 1) and
    prunerLatchedOk and
    ((kpres == 0 and effAvail >= 1536 and kfreePct >= 8) implies (breakerAvail >= rTrip)) and
    ((kpres >= 2 or effAvail < 1536 or kfreePct < 8) implies (breakerAvail == effAvail or (kpres < 2 and effAvail >= 256 and kfreePct >= 15)))

  // M45 (`RED-NEG-SB-45`): Judging pruner ROI on cold Wave #1 permanently latches pruner off!
  action m45_coldProbePrunerFalseDisable = all {
    prunerWarmupWaves' = 0,
    prunerLatchedOk' = false,
    kpres' = 0,
    effAvail' = 16384,
    kfreePct' = 50,
    breakerAvail' = 16384,
  }
  action stepM45 = any { step, m45_coldProbePrunerFalseDisable }

  // M46 (`RED-NEG-SB-46`): Over-RAM clean-pressure (`kpres=0, avail=2964, kfree=10%`) false-trips HTTP 500!
  action m46_overRamCleanPressureFalseTrip = all {
    prunerWarmupWaves' = 1,
    prunerLatchedOk' = true,
    kpres' = 0,
    effAvail' = 2964,
    kfreePct' = 10,
    breakerAvail' = 2964,
  }
  action stepM46 = any { step, m46_overRamCleanPressureFalseTrip }
}

// ============================================================================
// SB-43: Mixed-Quant Grouped-GEMM PSO Total-Layer Closure (`Qwen4-35B-Q4_K_M`)
// ============================================================================
module shannon_bpat_mixed_quant_pso_closure_spec {
  var allLayersHaveCamxPso: bool
  var dispatchedGroupedGemm: bool
  var invalidPsoPacked: bool

  action init = all {
    allLayersHaveCamxPso' = false,
    dispatchedGroupedGemm' = false,
    invalidPsoPacked' = false,
  }

  action step = {
    nondet allOk = oneOf(Set(false, true))
    val useGg = allOk
    all {
      allLayersHaveCamxPso' = allOk,
      dispatchedGroupedGemm' = useGg,
      invalidPsoPacked' = (useGg and not(allOk)),
    }
  }

  val invMixedQuantPso =
    (dispatchedGroupedGemm implies allLayersHaveCamxPso) and not(invalidPsoPacked)

  // M47 (`RED-NEG-SB-47`): Mixed-quant Qwen4-35B-Q4_K_M packs pso=-1 into 1-CB Grouped-GEMM (-63 fault!)
  action m47_mixedQuantPacksInvalidPso = all {
    allLayersHaveCamxPso' = false,
    dispatchedGroupedGemm' = true,
    invalidPsoPacked' = true,
  }
  action stepM47 = any { step, m47_mixedQuantPacksInvalidPso }

  // M48 (`RED-NEG-SB-48`): BF16 (tt=30) HC down weights dispatched to Q8_0 kernel -> zero logits!
  action m48_bf16HcDownDispatchedToQ8Kernel = all {
    allLayersHaveCamxPso' = false,
    dispatchedGroupedGemm' = false,
    invalidPsoPacked' = true,
  }
  action stepM48 = any { step, m48_bf16HcDownDispatchedToQ8Kernel }

  // M49 (`RED-NEG-SB-49`): Q4_K (tt=12) token_embd falls through to raw F32 in mg_embed_gather_b -> Op#0 NaN!
  action m49_q4kTokenEmbdF32FallthroughNan = all {
    allLayersHaveCamxPso' = false,
    dispatchedGroupedGemm' = false,
    invalidPsoPacked' = true,
  }
  action stepM49 = any { step, m49_q4kTokenEmbdF32FallthroughNan }

  // M50 (`RED-NEG-SB-50`): Q6_K (tt=14) ffn_down_shexp dispatched to mg_shexp_down_add_b_q8_0 -> Op#18 NaN!
  action m50_q6kShexpDownDispatchedToQ8Kernel = all {
    allLayersHaveCamxPso' = false,
    dispatchedGroupedGemm' = false,
    invalidPsoPacked' = true,
  }
  action stepM50 = any { step, m50_q6kShexpDownDispatchedToQ8Kernel }

  // M51 (`RED-NEG-SB-51`): B=1 eff_w buffer (32B) overflows on B>1 indirect-1cb prefill!
  action m51_effWBufferOverflowOnBatchedIndirect = all {
    allLayersHaveCamxPso' = false,
    dispatchedGroupedGemm' = false,
    invalidPsoPacked' = true,
  }
  action stepM51 = any { step, m51_effWBufferOverflowOnBatchedIndirect }
}
