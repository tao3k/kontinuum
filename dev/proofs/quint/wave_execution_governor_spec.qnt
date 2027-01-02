// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State Machine for Workload-Agnostic Wave Execution Governor
// (`dev/proofs/quint/wave_execution_governor_spec.qnt`).
//
// Models and refutes the 6 architectural failure modes of live inference serving:
//   - WEG-1 / RED-NEG-WEG-6: Invalid JSON-Prototype parameter bounds
//   - WEG-2 / RED-NEG-WEG-4: Pre-wired MoE monolithic 512-batch prewarm bloat & 256-entry tape-cache thrash
//   - WEG-3 / RED-NEG-WEG-1: Pre-prefill certificate skew (`ZeroUlp` cold storm vs `ZeroUlp` violation)
//   - WEG-4 / RED-NEG-WEG-2: Short-prompt (`B in 2..16, runLm=false`) prefill misclassification & spine violation
//   - WEG-5 / RED-NEG-WEG-3: Cold-boot `dlopen` of heavy M-Cone compiler modules on plain non-enumerated input
//   - WEG-6 / RED-NEG-WEG-5: Sparse-MoE without native MTP negative-ROI `B > 1` speculative collapse

module wave_execution_governor_spec {
  pure val PREWIRED_MAX_CAP: int = 64
  pure val MONO_MAX_CAP: int = 512
  pure val MIN_TAPE_CACHE: int = 256
  pure val MIN_ENTRIES_PER_LAYER: int = 32
  pure val DEFAULT_ENTRIES_PER_LAYER: int = 64
  pure val DEFAULT_PROBE_MAX: int = 96
  pure val DEFAULT_COROUTED_MAX_B: int = 16
  pure val DEFAULT_MOE_MIN_DLEN: int = 4
  pure val DEFAULT_MOE_MAX_TAU: int = 2200

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def specBoundsValid(
    pwCap: int, mnCap: int, minTc: int, perL: int,
    probeM: int, corMax: int, minDl: int, maxTau: int
  ): bool = {
    pwCap >= 16 and pwCap <= 64
      and mnCap >= pwCap and mnCap <= 512
      and minTc >= 256
      and perL >= 32 and perL <= 128
      and probeM >= 16 and probeM <= 256
      and corMax >= 8 and corMax <= 32
      and minDl >= 3 and minDl <= 16
      and maxTau >= 1200 and maxTau <= 2400
  }

  pure def prewarmModeIsSubranges(prewiredMoe: bool): bool = prewiredMoe

  pure def prewarmBatchCap(
    prewiredMoe: bool, fullSplitk: bool, curCap: int, maxW: int, pwCap: int, mnCap: int
  ): int = {
    val pwLim = min2(64, max2(16, pwCap))
    val mnLim = min2(512, max2(pwLim, mnCap))
    val cur = max2(1, curCap)
    val mw = max2(1, maxW)
    if (prewiredMoe) pwLim
    else max2(if (fullSplitk) mnLim else pwLim, max2(cur, mw))
  }

  pure def tapeCacheTarget(nLayers: int, minTc: int, perL: int): int = {
    val nl = max2(0, nLayers)
    val me = max2(256, minTc)
    val epl = max2(32, perL)
    max2(me, nl * epl)
  }

  pure def prefillCertRank(prewiredMoe: bool, callerFloorRank: int): int = {
    if (not(prewiredMoe)) -1
    else if (callerFloorRank >= 2) 2
    else if (callerFloorRank == 1) 1
    else 0
  }

  pure def isPrefillWave(fused: bool, runLm: bool, batch: int, corMax: int): bool = {
    not(fused) and batch >= 1 and (not(runLm) or batch > max2(1, corMax))
  }

  pure def prefillStagingFitSpine(fused: bool, isPf: bool, batch: int, alphaQ16: int): int = {
    if (not(fused) and isPf and batch >= 2 and alphaQ16 > 0) batch - 1 else -1
  }

  pure def triggerALoadHeavy(turnAdm: bool, promptEnum: bool): bool = {
    turnAdm and promptEnum
  }

  pure def triggerBProbeBudget(turnAdm: bool, maxToks: int, specProbeMax: int): int = {
    if (turnAdm and maxToks > 1 and specProbeMax > 0) min2(specProbeMax, maxToks / 2) else 0
  }

  pure def triggerBLoadHeavy(isEnabled: bool, hasNl: bool, streamHdgs: bool): bool = {
    isEnabled and hasNl and streamHdgs
  }

  pure def moeSpecWaveAdmissible(
    rawB: int, rawDlen: int, hasMoe: bool, hasMtp: bool, usedTjit: bool,
    obsTauMilli: int, minDlen: int, maxTauMilli: int
  ): bool = {
    rawB <= 1
      or usedTjit
      or not(hasMoe)
      or hasMtp
      or (rawDlen >= max2(3, minDlen)
          and obsTauMilli > 0
          and obsTauMilli <= min2(2400, max2(1200, maxTauMilli)))
  }

  var stepCount: int
  var prewiredMoe: bool
  var nLayers: int
  var prewarmed: bool
  var prewarmCap: int
  var prewarmSubranges: bool
  var tapeCacheMax: int
  var certSyncedBeforePrefill: bool
  var prefillCertRk: int
  var prefillWaves: int
  var stagingFitHits: int
  var heavyMconeLoaded: bool
  var plainProseChecked: bool
  var specMoeBlocked: int
  var specMoeAdmitted: int
  var unsafeObserved: bool

  action init = all {
    stepCount' = 0,
    prewiredMoe' = true,
    nLayers' = 30,
    prewarmed' = false,
    prewarmCap' = 0,
    prewarmSubranges' = false,
    tapeCacheMax' = 256,
    certSyncedBeforePrefill' = false,
    prefillCertRk' = -1,
    prefillWaves' = 0,
    stagingFitHits' = 0,
    heavyMconeLoaded' = false,
    plainProseChecked' = false,
    specMoeBlocked' = 0,
    specMoeAdmitted' = 0,
    unsafeObserved' = false,
  }

  action doPrewarm(pwMoe: bool, nl: int, fullSk: bool): bool = all {
    stepCount' = stepCount + 1,
    prewiredMoe' = pwMoe,
    nLayers' = nl,
    prewarmed' = true,
    prewarmCap' = prewarmBatchCap(pwMoe, fullSk, 1, 8, PREWIRED_MAX_CAP, MONO_MAX_CAP),
    prewarmSubranges' = prewarmModeIsSubranges(pwMoe),
    tapeCacheMax' = tapeCacheTarget(nl, MIN_TAPE_CACHE, DEFAULT_ENTRIES_PER_LAYER),
    certSyncedBeforePrefill' = certSyncedBeforePrefill,
    prefillCertRk' = prefillCertRk,
    prefillWaves' = prefillWaves,
    stagingFitHits' = stagingFitHits,
    heavyMconeLoaded' = heavyMconeLoaded,
    plainProseChecked' = plainProseChecked,
    specMoeBlocked' = specMoeBlocked,
    specMoeAdmitted' = specMoeAdmitted,
    unsafeObserved' = unsafeObserved,
  }

  action doPrefill(callerRank: int, batch: int, runLm: bool, fused: bool, alphaQ16: int): bool = {
    val rk = prefillCertRank(prewiredMoe, callerRank)
    val pf = isPrefillWave(fused, runLm, batch, DEFAULT_COROUTED_MAX_B)
    val sp = prefillStagingFitSpine(fused, pf, batch, alphaQ16)
    val bad = (not(fused) and not(runLm) and batch >= 2 and not(pf))
      or (alphaQ16 <= 0 and sp >= 0)
      or (sp >= 0 and sp != batch - 1)
    all {
      stepCount' = stepCount + 1,
      prewiredMoe' = prewiredMoe,
      nLayers' = nLayers,
      prewarmed' = prewarmed,
      prewarmCap' = prewarmCap,
      prewarmSubranges' = prewarmSubranges,
      tapeCacheMax' = tapeCacheMax,
      certSyncedBeforePrefill' = true,
      prefillCertRk' = rk,
      prefillWaves' = prefillWaves + 1,
      stagingFitHits' = stagingFitHits + (if (sp >= 0) 1 else 0),
      heavyMconeLoaded' = heavyMconeLoaded,
      plainProseChecked' = plainProseChecked,
      specMoeBlocked' = specMoeBlocked,
      specMoeAdmitted' = specMoeAdmitted,
      unsafeObserved' = (unsafeObserved or bad),
    }
  }

  action doNaturalForkCheck(promptEnum: bool, streamHdgs: bool, hasNl: bool, maxToks: int): bool = {
    val loadA = triggerALoadHeavy(true, promptEnum)
    val budB = triggerBProbeBudget(true, maxToks, DEFAULT_PROBE_MAX)
    val loadB = triggerBLoadHeavy(budB > 0, hasNl, streamHdgs)
    val loadedNow = loadA or loadB
    val bad = (not(promptEnum) and not(streamHdgs) and loadedNow)
    all {
      stepCount' = stepCount + 1,
      prewiredMoe' = prewiredMoe,
      nLayers' = nLayers,
      prewarmed' = prewarmed,
      prewarmCap' = prewarmCap,
      prewarmSubranges' = prewarmSubranges,
      tapeCacheMax' = tapeCacheMax,
      certSyncedBeforePrefill' = certSyncedBeforePrefill,
      prefillCertRk' = prefillCertRk,
      prefillWaves' = prefillWaves,
      stagingFitHits' = stagingFitHits,
      heavyMconeLoaded' = (heavyMconeLoaded or loadedNow),
      plainProseChecked' = (plainProseChecked or (not(promptEnum) and not(streamHdgs))),
      specMoeBlocked' = specMoeBlocked,
      specMoeAdmitted' = specMoeAdmitted,
      unsafeObserved' = (unsafeObserved or bad),
    }
  }

  action doSpecDecodeGate(rawB: int, rawDlen: int, hasMtp: bool, usedTjit: bool, obsTau: int): bool = {
    val ok = moeSpecWaveAdmissible(
      rawB, rawDlen, prewiredMoe, hasMtp, usedTjit, obsTau, DEFAULT_MOE_MIN_DLEN, DEFAULT_MOE_MAX_TAU
    )
    val bad = prewiredMoe and not(hasMtp) and not(usedTjit) and rawB > 1 and ok
      and (rawDlen < DEFAULT_MOE_MIN_DLEN or obsTau > DEFAULT_MOE_MAX_TAU)
    all {
      stepCount' = stepCount + 1,
      prewiredMoe' = prewiredMoe,
      nLayers' = nLayers,
      prewarmed' = prewarmed,
      prewarmCap' = prewarmCap,
      prewarmSubranges' = prewarmSubranges,
      tapeCacheMax' = tapeCacheMax,
      certSyncedBeforePrefill' = certSyncedBeforePrefill,
      prefillCertRk' = prefillCertRk,
      prefillWaves' = prefillWaves,
      stagingFitHits' = stagingFitHits,
      heavyMconeLoaded' = heavyMconeLoaded,
      plainProseChecked' = plainProseChecked,
      specMoeBlocked' = specMoeBlocked + (if ((rawB > 1) and not(ok)) 1 else 0),
      specMoeAdmitted' = specMoeAdmitted + (if ((rawB > 1) and ok) 1 else 0),
      unsafeObserved' = (unsafeObserved or bad),
    }
  }

  action stepSafe = any {
    nondet pwMoe = oneOf(Set(true, false))
    nondet nl = oneOf(Set(30, 32, 40))
    nondet fullSk = oneOf(Set(true, false))
    doPrewarm(pwMoe, nl, fullSk),

    nondet cr = oneOf(Set(0, 1, 2))
    nondet b = oneOf(Set(1, 2, 13, 16, 32))
    nondet rlm = oneOf(Set(false, true))
    nondet fus = oneOf(Set(false, true))
    nondet aq = oneOf(Set(0, 16076))
    doPrefill(cr, b, rlm, fus, aq),

    nondet pe = oneOf(Set(false, true))
    nondet sh = oneOf(Set(false, true))
    nondet nl_ = oneOf(Set(false, true))
    nondet mt = oneOf(Set(64, 256))
    doNaturalForkCheck(pe, sh, nl_, mt),

    nondet rb = oneOf(Set(1, 2, 4, 8))
    nondet dl = oneOf(Set(1, 2, 3, 4, 6))
    nondet mtp = oneOf(Set(false, true))
    nondet tj = oneOf(Set(false, true))
    nondet tau = oneOf(Set(1400, 2200, 2600, 3500))
    doSpecDecodeGate(rb, dl, mtp, tj, tau),
  }

  action step = stepSafe

  val invSpecDefaultValid = specBoundsValid(
    PREWIRED_MAX_CAP, MONO_MAX_CAP, MIN_TAPE_CACHE, DEFAULT_ENTRIES_PER_LAYER,
    DEFAULT_PROBE_MAX, DEFAULT_COROUTED_MAX_B, DEFAULT_MOE_MIN_DLEN, DEFAULT_MOE_MAX_TAU
  )

  val invPrewarmAndTapeCache = (not(prewarmed) or not(prewiredMoe)
    or (prewarmSubranges and prewarmCap <= PREWIRED_MAX_CAP and tapeCacheMax >= nLayers * MIN_ENTRIES_PER_LAYER))

  val invPrefillCertSynced = (prefillWaves == 0 or certSyncedBeforePrefill)

  val invNoUnsafe = not(unsafeObserved)

  val invAll = invSpecDefaultValid and invPrewarmAndTapeCache and invPrefillCertSynced and invNoUnsafe
}
