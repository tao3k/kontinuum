// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Temporal Specification & Adversarial Refutation Model for
// Decoupled Guard-vs-Speculation, Zero-Poisoning DFlash Admission,
// Closed-Loop BpatWaveSolver Verify-Cap Control, and Kernel-to-HTTP Parity.

module decoupled_guard_speculation_parity_spec {

  // ---- Pure Policy Functions (1-to-1 with Scheme + Lean 4) ----

  pure def hardEscapeActive(forceTokActive: bool, banTtl: int, eosBarrier: bool): bool =
    forceTokActive or (banTtl > 0) or eosBarrier

  pure def pureB1FastPathAdmissible(vN: int, hardEsc: bool, lookaheadInactive: bool, canaryDue: bool): bool =
    (vN == 1) and (not(hardEsc)) and lookaheadInactive and (not(canaryDue))

  pure def lmHeadPrunerEligible(hardEsc: bool, hasPruner: bool, tot: int): bool =
    (not(hardEsc)) and hasPruner and (tot == 1)

  pure def draftProposalAdmissible(drafterReady: bool, hardEsc: bool): bool =
    drafterReady and (not(hardEsc))

  pure def decoupledVerifyWidth(vN: int, seqCap: int, hardEsc: bool): int =
    if (hardEsc) 1
    else if (vN <= 1) 1
    else if (vN < seqCap) vN
    else seqCap

  pure def rightCensoredEmpPMilli(nAcc: int, lastPropN: int, prevEmpP: int): int =
    if (lastPropN <= 1) prevEmpP
    else
      val accDrafts = nAcc - 1
      val propDrafts = lastPropN - 1
      if (accDrafts >= propDrafts) 1000
      else (accDrafts * 1000) / (accDrafts + 1)

  pure def updateEmpPEwmaMilli(prevEmpP: int, nAcc: int, lastPropN: int): int =
    if (lastPropN <= 1) prevEmpP
    else (3 * prevEmpP + rightCensoredEmpPMilli(nAcc, lastPropN, prevEmpP)) / 4

  pure def bpatClosedLoopVerifyCap(hwCap: int, kStar: int, waves: int, obsDegraded: bool): int =
    val effHw = if (hwCap < 1) 1 else hwCap
    if (obsDegraded or waves < 4 or kStar <= 0) effHw
    else
      val floorK = if (kStar < 2) 2 else kStar
      if (floorK < effHw) floorK else effHw

  pure def unifiedPrunerAdmitted(roiState: int, roiOk: bool): bool =
    (roiState == 1) or (roiState == 2) or (roiState >= 3 and roiOk)

  pure def dflashRealizedEffUs(admitted: bool, draftUs: int, verifyUs: int, t1Us: int, nAcc: int): int =
    if (admitted) (draftUs + verifyUs) / (if (nAcc < 1) 1 else nAcc)
    else draftUs + t1Us

  pure def dflashRoiShouldCooldown(obsCnt: int, ewmaEffUs: int, t1Us: int): bool =
    (obsCnt >= 4) and (t1Us > 0) and (ewmaEffUs * 100 > t1Us * 103)

  // ---- Mutable Runtime State ----

  var inThinkPhase: bool
  var postCloseBanNonEmpty: bool
  var softBanNonEmpty: bool
  var eosBarrierActive: bool
  var forceTokActive: bool
  var banTtl: int
  var empPMilli: int
  var wastedDraftWaves: int
  var empPPoisonEvents: int
  var bannedTokenLeaks: int
  var prunerKilledOnCleanAnswer: int
  var fastPathKilledOnCleanAnswer: int
  var multiTokenWavesCommitted: int
  var bpatWaves: int
  var bpatKStar: int
  var bpatObsDegraded: bool
  var lastVerifyCap: int
  var warmGpuSubmits: int
  var turn1ColdPsoMisses: int
  var promptEncodeCount: int
  var prunerBypassOnSlowModel: int
  var dflashBlockedWasteIgnored: int
  var telemetryCapBytes: int
  var steps: int

  val HW_CAP = 8

  action init = all {
    inThinkPhase' = true,
    postCloseBanNonEmpty' = false,
    softBanNonEmpty' = false,
    eosBarrierActive' = false,
    forceTokActive' = false,
    banTtl' = 0,
    empPMilli' = 720,
    wastedDraftWaves' = 0,
    empPPoisonEvents' = 0,
    bannedTokenLeaks' = 0,
    prunerKilledOnCleanAnswer' = 0,
    fastPathKilledOnCleanAnswer' = 0,
    multiTokenWavesCommitted' = 0,
    bpatWaves' = 0,
    bpatKStar' = 6,
    bpatObsDegraded' = false,
    lastVerifyCap' = HW_CAP,
    warmGpuSubmits' = 0,
    turn1ColdPsoMisses' = 0,
    promptEncodeCount' = 1,
    prunerBypassOnSlowModel' = 0,
    dflashBlockedWasteIgnored' = 0,
    telemetryCapBytes' = 8192,
    steps' = 0,
  }

  // Transition 1: Close thinking phase -> arm postCloseBanNonEmpty + temporary eosBarrier
  action closeThinkPhase = all {
    inThinkPhase,
    inThinkPhase' = false,
    postCloseBanNonEmpty' = true,
    eosBarrierActive' = true,
    softBanNonEmpty' = softBanNonEmpty,
    forceTokActive' = forceTokActive,
    banTtl' = banTtl,
    empPMilli' = empPMilli,
    wastedDraftWaves' = wastedDraftWaves,
    empPPoisonEvents' = empPPoisonEvents,
    bannedTokenLeaks' = bannedTokenLeaks,
    prunerKilledOnCleanAnswer' = prunerKilledOnCleanAnswer,
    fastPathKilledOnCleanAnswer' = fastPathKilledOnCleanAnswer,
    multiTokenWavesCommitted' = multiTokenWavesCommitted,
    bpatWaves' = bpatWaves,
    bpatKStar' = bpatKStar,
    bpatObsDegraded' = bpatObsDegraded,
    lastVerifyCap' = lastVerifyCap,
    warmGpuSubmits' = warmGpuSubmits,
    turn1ColdPsoMisses' = turn1ColdPsoMisses,
    promptEncodeCount' = promptEncodeCount,
    prunerBypassOnSlowModel' = prunerBypassOnSlowModel,
    dflashBlockedWasteIgnored' = dflashBlockedWasteIgnored,
    telemetryCapBytes' = telemetryCapBytes,
    steps' = steps + 1,
  }

  // Transition 2: Disarm temporary empty-answer EOS barrier after >= 8 non-ws answer tokens
  action disarmEosBarrier = all {
    not(inThinkPhase),
    eosBarrierActive,
    eosBarrierActive' = false,
    inThinkPhase' = inThinkPhase,
    postCloseBanNonEmpty' = postCloseBanNonEmpty,
    softBanNonEmpty' = softBanNonEmpty,
    forceTokActive' = forceTokActive,
    banTtl' = banTtl,
    empPMilli' = empPMilli,
    wastedDraftWaves' = wastedDraftWaves,
    empPPoisonEvents' = empPPoisonEvents,
    bannedTokenLeaks' = bannedTokenLeaks,
    prunerKilledOnCleanAnswer' = prunerKilledOnCleanAnswer,
    fastPathKilledOnCleanAnswer' = fastPathKilledOnCleanAnswer,
    multiTokenWavesCommitted' = multiTokenWavesCommitted,
    bpatWaves' = bpatWaves,
    bpatKStar' = bpatKStar,
    bpatObsDegraded' = bpatObsDegraded,
    lastVerifyCap' = lastVerifyCap,
    warmGpuSubmits' = warmGpuSubmits,
    turn1ColdPsoMisses' = turn1ColdPsoMisses,
    promptEncodeCount' = promptEncodeCount,
    prunerBypassOnSlowModel' = prunerBypassOnSlowModel,
    dflashBlockedWasteIgnored' = dflashBlockedWasteIgnored,
    telemetryCapBytes' = telemetryCapBytes,
    steps' = steps + 1,
  }

  // Transition 3: Arm/clear proactive soft-ban or hard escape
  action armSoftBan = all {
    softBanNonEmpty' = true,
    inThinkPhase' = inThinkPhase,
    postCloseBanNonEmpty' = postCloseBanNonEmpty,
    eosBarrierActive' = eosBarrierActive,
    forceTokActive' = forceTokActive,
    banTtl' = banTtl,
    empPMilli' = empPMilli,
    wastedDraftWaves' = wastedDraftWaves,
    empPPoisonEvents' = empPPoisonEvents,
    bannedTokenLeaks' = bannedTokenLeaks,
    prunerKilledOnCleanAnswer' = prunerKilledOnCleanAnswer,
    fastPathKilledOnCleanAnswer' = fastPathKilledOnCleanAnswer,
    multiTokenWavesCommitted' = multiTokenWavesCommitted,
    bpatWaves' = bpatWaves,
    bpatKStar' = bpatKStar,
    bpatObsDegraded' = bpatObsDegraded,
    lastVerifyCap' = lastVerifyCap,
    warmGpuSubmits' = warmGpuSubmits,
    turn1ColdPsoMisses' = turn1ColdPsoMisses,
    promptEncodeCount' = promptEncodeCount,
    prunerBypassOnSlowModel' = prunerBypassOnSlowModel,
    dflashBlockedWasteIgnored' = dflashBlockedWasteIgnored,
    telemetryCapBytes' = telemetryCapBytes,
    steps' = steps + 1,
  }

  action armHardEscape = all {
    banTtl' = 2,
    inThinkPhase' = inThinkPhase,
    postCloseBanNonEmpty' = postCloseBanNonEmpty,
    softBanNonEmpty' = softBanNonEmpty,
    eosBarrierActive' = eosBarrierActive,
    forceTokActive' = forceTokActive,
    empPMilli' = empPMilli,
    wastedDraftWaves' = wastedDraftWaves,
    empPPoisonEvents' = empPPoisonEvents,
    bannedTokenLeaks' = bannedTokenLeaks,
    prunerKilledOnCleanAnswer' = prunerKilledOnCleanAnswer,
    fastPathKilledOnCleanAnswer' = fastPathKilledOnCleanAnswer,
    multiTokenWavesCommitted' = multiTokenWavesCommitted,
    bpatWaves' = bpatWaves,
    bpatKStar' = bpatKStar,
    bpatObsDegraded' = bpatObsDegraded,
    lastVerifyCap' = lastVerifyCap,
    warmGpuSubmits' = warmGpuSubmits,
    turn1ColdPsoMisses' = turn1ColdPsoMisses,
    promptEncodeCount' = promptEncodeCount,
    prunerBypassOnSlowModel' = prunerBypassOnSlowModel,
    dflashBlockedWasteIgnored' = dflashBlockedWasteIgnored,
    telemetryCapBytes' = telemetryCapBytes,
    steps' = steps + 1,
  }

  // Transition 4: Execute a decode wave under decoupled guard-vs-speculation policy
  action runDecodeWave = {
    nondet rawProposed = oneOf(Set(1, 4, 6, 8))
    nondet earliestBan = oneOf(Set(0, 2, 99)) // 99 = no banned token in wave
    nondet newKStar = oneOf(Set(0, 1, 4, 6, 12))
    nondet degNow = oneOf(Set(false, true))

    val hardEsc = hardEscapeActive(forceTokActive, banTtl, eosBarrierActive)
    val vCap = bpatClosedLoopVerifyCap(HW_CAP, bpatKStar, bpatWaves, bpatObsDegraded)
    val canDraft = draftProposalAdmissible(rawProposed > 1, hardEsc)
    val effProp = if (canDraft) (if (rawProposed < vCap) rawProposed else vCap) else 1
    val vWidth = decoupledVerifyWidth(effProp, vCap, hardEsc)
    val rawAcc = if (vWidth <= 1) 1 else (if (vWidth >= 4) 4 else vWidth)

    // Post-prediction guard truncation on multi-token waves (0 leaked banned tokens)
    val hasPassiveGuard = softBanNonEmpty or postCloseBanNonEmpty
    val effAcc =
      if (not(hasPassiveGuard) or earliestBan >= rawAcc) rawAcc
      else if (earliestBan == 0) 1 // row-0 damped safely
      else earliestBan             // truncated strictly before earliestBan

    // Check fast-path & pruner preservation on clean Answer B=1 waves
    // (evaluated against true hard-escape primitives so coupling postCloseBan into hardEsc is caught!)
    val trueHardEsc = forceTokActive or (banTtl > 0) or eosBarrierActive
    val cleanAnswerB1 = (not(inThinkPhase)) and (not(trueHardEsc)) and (effProp == 1)
    val b1FastOk = pureB1FastPathAdmissible(effProp, hardEsc, true, false)
    val prunerOk = lmHeadPrunerEligible(hardEsc, true, vWidth)

    // Verify zero banned-token leak on multi-token waves with active passive guard
    val leakedBanned = hasPassiveGuard and (earliestBan > 0) and (earliestBan < effAcc)

    // DFlash emp_p update ONLY when a genuine proposal was verified (effProp > 1 and vWidth == effProp)
    val recordedProp = if (canDraft) effProp else 0
    val nextEmpP = updateEmpPEwmaMilli(empPMilli, rawAcc, recordedProp)
    val poisoned = (recordedProp > 1) and (vWidth < recordedProp)
    val wasted = hardEsc and canDraft

    // Verify unified pruner ROI gate & blocked-wave DFlash cost accounting
    val slowPrunerUsed = unifiedPrunerAdmitted(3, false)
    val blockedEffUs = dflashRealizedEffUs(false, 7000, 26000, 26000, 1)
    val blockedHidden = blockedEffUs <= 26000

    val nextTtl = if (banTtl > 0) banTtl - 1 else 0
    all {
      empPMilli' = nextEmpP,
      wastedDraftWaves' = if (wasted) wastedDraftWaves + 1 else wastedDraftWaves,
      empPPoisonEvents' = if (poisoned) empPPoisonEvents + 1 else empPPoisonEvents,
      bannedTokenLeaks' = if (leakedBanned) bannedTokenLeaks + 1 else bannedTokenLeaks,
      prunerKilledOnCleanAnswer' = if (cleanAnswerB1 and not(prunerOk)) prunerKilledOnCleanAnswer + 1 else prunerKilledOnCleanAnswer,
      fastPathKilledOnCleanAnswer' = if (cleanAnswerB1 and not(b1FastOk)) fastPathKilledOnCleanAnswer + 1 else fastPathKilledOnCleanAnswer,
      multiTokenWavesCommitted' = if (effAcc >= 2) multiTokenWavesCommitted + 1 else multiTokenWavesCommitted,
      bpatWaves' = bpatWaves + 1,
      bpatKStar' = newKStar,
      bpatObsDegraded' = degNow,
      lastVerifyCap' = vCap,
      softBanNonEmpty' = false, // single-wave soft-ban cleared after wave
      banTtl' = nextTtl,
      forceTokActive' = false,
      inThinkPhase' = inThinkPhase,
      postCloseBanNonEmpty' = postCloseBanNonEmpty,
      eosBarrierActive' = eosBarrierActive,
      warmGpuSubmits' = warmGpuSubmits,
      turn1ColdPsoMisses' = turn1ColdPsoMisses,
      promptEncodeCount' = promptEncodeCount,
      prunerBypassOnSlowModel' = if (slowPrunerUsed) prunerBypassOnSlowModel + 1 else prunerBypassOnSlowModel,
      dflashBlockedWasteIgnored' = if (blockedHidden) dflashBlockedWasteIgnored + 1 else dflashBlockedWasteIgnored,
      telemetryCapBytes' = telemetryCapBytes,
      steps' = steps + 1,
    }
  }

  action step = any {
    closeThinkPhase,
    disarmEosBarrier,
    armSoftBan,
    armHardEscape,
    runDecodeWave,
  }

  // ---- Safety & Parity Invariants ----

  val invNoWastedDraftOnHardEscape = wastedDraftWaves == 0
  val invNoEmpPPoisoning = empPPoisonEvents == 0
  val invZeroBannedTokenLeaks = bannedTokenLeaks == 0
  val invPrunerPreservedOnCleanAnswer = prunerKilledOnCleanAnswer == 0
  val invFastPathPreservedOnCleanAnswer = fastPathKilledOnCleanAnswer == 0
  val invBpatVerifyCapSafe = lastVerifyCap >= 2 and lastVerifyCap <= HW_CAP
  val invEmpPBounded = empPMilli >= 0 and empPMilli <= 1000
  val invWarmZeroGpuSubmitAndPsoClosed = warmGpuSubmits == 0 and turn1ColdPsoMisses == 0
  val invSinglePromptTokenize = promptEncodeCount == 1
  val invPrunerRoiUnified = prunerBypassOnSlowModel == 0
  val invDflashBlockedWasteAccounted = dflashBlockedWasteIgnored == 0
  val invTelemetryCapAdmitsDflash = telemetryCapBytes >= 8192

  val invAllSafe = all {
    invNoWastedDraftOnHardEscape,
    invNoEmpPPoisoning,
    invZeroBannedTokenLeaks,
    invPrunerPreservedOnCleanAnswer,
    invFastPathPreservedOnCleanAnswer,
    invBpatVerifyCapSafe,
    invEmpPBounded,
    invWarmZeroGpuSubmitAndPsoClosed,
    invSinglePromptTokenize,
    invPrunerRoiUnified,
    invDflashBlockedWasteAccounted,
    invTelemetryCapAdmitsDflash,
  }
}
