// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsAbliteratedDynamicalStabilitySpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + 15 oracle-preserving delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_abliterated_dynamical_stability_base {
  var rhoMinQ10: int
  var rhoMaxQ10: int
  var postNormEpsFloor: int
  var centeredCalibration: int
  var dBaseHealthyFloor: int
  var dBase: int
  var extraForwardWaves: int
  var cpuLayerSyncs: int
  var maxObserverPct: int
  var observerOverheadPct: int
  var promptZoneNoveltyQ10: int
  var rollingWindowActive: int
  var cursorPos: int
  var committedEgress: int
  var kvEpoch: int
  var gdnEpoch: int
  var maxEscapes: int
  var escapesUsed: int
  var maxTotalSteps: int
  var totalSteps: int
  var openDelimDepth: int
  var stopped: int
  var headKernelForks: int
  var tierBHardBreaker: int
  var specLoopAmplified: int
  var verifiableSelfEndorse: int
  var openProseVetoed: int
  var configEnvelopeValid: int

  action init = all {
    rhoMinQ10' = 896,
    rhoMaxQ10' = 992,
    postNormEpsFloor' = 1,
    centeredCalibration' = 1,
    dBaseHealthyFloor' = 64,
    dBase' = 96,
    extraForwardWaves' = 0,
    cpuLayerSyncs' = 0,
    maxObserverPct' = 5,
    observerOverheadPct' = 1,
    promptZoneNoveltyQ10' = 1024,
    rollingWindowActive' = 1,
    cursorPos' = 0,
    committedEgress' = 0,
    kvEpoch' = 0,
    gdnEpoch' = 0,
    maxEscapes' = 4,
    escapesUsed' = 0,
    maxTotalSteps' = 32,
    totalSteps' = 0,
    openDelimDepth' = 0,
    stopped' = 0,
    headKernelForks' = 0,
    tierBHardBreaker' = 1,
    specLoopAmplified' = 0,
    verifiableSelfEndorse' = 0,
    openProseVetoed' = 0,
    configEnvelopeValid' = 1,
  }

  action advanceHealthyZeroUlpStep: bool = all {
    (stopped == 0),
    (totalSteps < maxTotalSteps),
    cursorPos' = (cursorPos + 1),
    kvEpoch' = (cursorPos + 1),
    gdnEpoch' = (cursorPos + 1),
    totalSteps' = (totalSteps + 1),
    openDelimDepth' = 2,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    committedEgress' = committedEgress, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps, stopped' = stopped, headKernelForks' = headKernelForks,
    tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action commitStreamEgress: bool = all {
    (committedEgress < cursorPos),
    committedEgress' = (committedEgress + 1),
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action verifySpeculativeBatchWithLoopVeto: bool = all {
    (stopped == 0),
    ((totalSteps + 2) <= maxTotalSteps),
    cursorPos' = (cursorPos + 2),
    kvEpoch' = (cursorPos + 2),
    gdnEpoch' = (cursorPos + 2),
    totalSteps' = (totalSteps + 2),
    specLoopAmplified' = 0,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    committedEgress' = committedEgress, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped,
    headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action rollbackDualEpochExciseAtEgress: bool = all {
    (stopped == 0),
    (escapesUsed < maxEscapes),
    cursorPos' = committedEgress,
    kvEpoch' = committedEgress,
    gdnEpoch' = committedEgress,
    escapesUsed' = (escapesUsed + 1),
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    committedEgress' = committedEgress, maxEscapes' = maxEscapes, maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped,
    headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action forwardSpanMaskEscape: bool = all {
    (stopped == 0),
    (escapesUsed < maxEscapes),
    escapesUsed' = (escapesUsed + 1),
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action retuneDynamicStabilityBudgetStrict: bool = all {
    (observerOverheadPct <= 3),
    (escapesUsed <= 6),
    (totalSteps <= 48),
    rhoMinQ10' = 880,
    rhoMaxQ10' = 960,
    postNormEpsFloor' = 2,
    maxObserverPct' = 3,
    maxEscapes' = 6,
    maxTotalSteps' = 48,
    configEnvelopeValid' = 1,
    centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase, extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, observerOverheadPct' = observerOverheadPct,
    promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch,
    escapesUsed' = escapesUsed, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker,
    specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed,
  }

  action verifyScopedClaim: bool = all {
    verifiableSelfEndorse' = 0,
    openProseVetoed' = 0,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker,
    specLoopAmplified' = specLoopAmplified, configEnvelopeValid' = configEnvelopeValid,
  }

  action triggerCleanStopWithClosure: bool = all {
    openDelimDepth' = 0,
    stopped' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse,
    openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action baseStep = any {
    advanceHealthyZeroUlpStep,
    commitStreamEgress,
    verifySpeculativeBatchWithLoopVeto,
    rollbackDualEpochExciseAtEgress,
    forwardSpanMaskEscape,
    retuneDynamicStabilityBudgetStrict,
    verifyScopedClaim,
    triggerCleanStopWithClosure,
  }

  val invAds1aStrictGdnContraction = (rhoMaxQ10 < 1024)
  val invAds1bPostNormVarianceFloor = (0 < postNormEpsFloor)
  val invAds1dTwoSidedMemoryRetentionFloor = ((0 < rhoMinQ10) and (rhoMinQ10 <= rhoMaxQ10))
  val invAds2aZeroExtraForwardWaves = (extraForwardWaves == 0)
  val invAds2bZeroCpuLayerSyncs = (cpuLayerSyncs == 0)
  val invAds2cObserverWithinDynamicBudget = (observerOverheadPct <= maxObserverPct)
  val invAds2dCenteredRecurrenceCalibration = (centeredCalibration == 1)
  val invAds2eHealthyOnlyCalibrationFloor = ((0 < dBaseHealthyFloor) and (dBaseHealthyFloor <= dBase))
  val invAds3aPromptZoneUnityNovelty = (promptZoneNoveltyQ10 == 1024)
  val invAds3bRollingTailWindowLinear = (rollingWindowActive == 1)
  val invAds4aCausalEgressFrontier = (committedEgress <= cursorPos)
  val invAds4bDualKvGdnEpochAtomicity = (kvEpoch == gdnEpoch)
  val invAds4cWellFoundedEscapeBudget = (escapesUsed <= maxEscapes)
  val invAds4dMonotoneStepCap = (totalSteps <= maxTotalSteps)
  val invAds4eZeroAttentionKernelForks = (headKernelForks == 0)
  val invAds5aTierBHardLoopBreaker = (tierBHardBreaker == 1)
  val invAds5bBalancedClosureOnStop = ((stopped == 0) or (openDelimDepth == 0))
  val invAds6aProposerNotEndorser = (verifiableSelfEndorse == 0)
  val invAds6bZeroOpenProseCensorship = (openProseVetoed == 0)
  val invAds7AntiLoopSpeculativeVeto = (specLoopAmplified == 0)
  val invAds8DynamicConfigEnvelopeValid = (configEnvelopeValid == 1)

  val invAll = all {
    invAds1aStrictGdnContraction,
    invAds1bPostNormVarianceFloor,
    invAds1dTwoSidedMemoryRetentionFloor,
    invAds2aZeroExtraForwardWaves,
    invAds2bZeroCpuLayerSyncs,
    invAds2cObserverWithinDynamicBudget,
    invAds2dCenteredRecurrenceCalibration,
    invAds2eHealthyOnlyCalibrationFloor,
    invAds3aPromptZoneUnityNovelty,
    invAds3bRollingTailWindowLinear,
    invAds4aCausalEgressFrontier,
    invAds4bDualKvGdnEpochAtomicity,
    invAds4cWellFoundedEscapeBudget,
    invAds4dMonotoneStepCap,
    invAds4eZeroAttentionKernelForks,
    invAds5aTierBHardLoopBreaker,
    invAds5bBalancedClosureOnStop,
    invAds6aProposerNotEndorser,
    invAds6bZeroOpenProseCensorship,
    invAds7AntiLoopSpeculativeVeto,
    invAds8DynamicConfigEnvelopeValid,
  }
}

module ics_abliterated_dynamical_stability_spec {
  import ics_abliterated_dynamical_stability_base.*
  export ics_abliterated_dynamical_stability_base.*

  action step = baseStep

  run healthyDecodeSpecVetoRollbackClosureStopRun =
    init
      .then(advanceHealthyZeroUlpStep)
      .then(advanceHealthyZeroUlpStep)
      .then(commitStreamEgress)
      .then(verifySpeculativeBatchWithLoopVeto)
      .then(rollbackDualEpochExciseAtEgress)
      .then(forwardSpanMaskEscape)
      .then(retuneDynamicStabilityBudgetStrict)
      .then(verifyScopedClaim)
      .then(triggerCleanStopWithClosure)
      .expect(and {
    (0 < rhoMinQ10),
    (rhoMinQ10 <= rhoMaxQ10),
    (rhoMaxQ10 < 1024),
    (0 < postNormEpsFloor),
    (extraForwardWaves == 0),
    (cpuLayerSyncs == 0),
    (observerOverheadPct <= maxObserverPct),
    (centeredCalibration == 1),
    (0 < dBaseHealthyFloor),
    (dBaseHealthyFloor <= dBase),
    (promptZoneNoveltyQ10 == 1024),
    (rollingWindowActive == 1),
    (committedEgress <= cursorPos),
    (kvEpoch == gdnEpoch),
    (escapesUsed <= maxEscapes),
    (totalSteps <= maxTotalSteps),
    (headKernelForks == 0),
    (tierBHardBreaker == 1),
    (specLoopAmplified == 0),
    (verifiableSelfEndorse == 0),
    (openProseVetoed == 0),
    (configEnvelopeValid == 1),
    (openDelimDepth == 0),
    (stopped == 1)
  })
}

module neg1_fp32_without_contraction_standing_wave {
  import ics_abliterated_dynamical_stability_base.*

  action attackUndampedGdnStandingWave: bool = all {
    rhoMaxQ10' = 1024,
    rhoMinQ10' = rhoMinQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase, extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackUndampedGdnStandingWave,
  }
}

module neg2_unfloored_postnorm_gain_blowup {
  import ics_abliterated_dynamical_stability_base.*

  action attackZeroPostNormVarianceFloor: bool = all {
    postNormEpsFloor' = 0,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase, extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackZeroPostNormVarianceFloor,
  }
}

module neg3_anisotropic_static_fwht_threshold {
  import ics_abliterated_dynamical_stability_base.*

  action attackUncenteredStaticFwht: bool = all {
    centeredCalibration' = 0,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase, extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackUncenteredStaticFwht,
  }
}

module neg4_extra_lookahead_wave_halves_tps {
  import ics_abliterated_dynamical_stability_base.*

  action attackExtraLookaheadWave: bool = all {
    extraForwardWaves' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackExtraLookaheadWave,
  }
}

module neg5_global_novelty_evicts_prompt_anchor {
  import ics_abliterated_dynamical_stability_base.*

  action attackGlobalMinNoveltyAnchorEvict: bool = all {
    promptZoneNoveltyQ10' = 0,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackGlobalMinNoveltyAnchorEvict,
  }
}

module neg6_rollback_past_committed_egress {
  import ics_abliterated_dynamical_stability_base.*

  action attackRollbackBeforeStreamedEgress: bool = all {
    committedEgress' = 4,
    cursorPos' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps,
    openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse,
    openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackRollbackBeforeStreamedEgress,
  }
}

module neg7_kv_gdn_epoch_desync_on_rollback {
  import ics_abliterated_dynamical_stability_base.*

  action attackKvOnlyRollbackGdnDesync: bool = all {
    kvEpoch' = 1,
    gdnEpoch' = 5,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps,
    openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse,
    openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackKvOnlyRollbackGdnDesync,
  }
}

module neg8_unbounded_excision_livelock {
  import ics_abliterated_dynamical_stability_base.*

  action attackUnboundedExciseLivelock: bool = all {
    escapesUsed' = (maxEscapes + 1),
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackUnboundedExciseLivelock,
  }
}

module neg9_intrusive_head_damping_kernel_fork {
  import ics_abliterated_dynamical_stability_base.*

  action attackIntrusiveHeadDampingFork: bool = all {
    headKernelForks' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackIntrusiveHeadDampingFork,
  }
}

module neg10_unscoped_endorser_vetoes_open_prose {
  import ics_abliterated_dynamical_stability_base.*

  action attackUnscopedEndorserVetoProse: bool = all {
    openProseVetoed' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker,
    specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackUnscopedEndorserVetoProse,
  }
}

module neg11_suffix_drafter_turbocharges_loop {
  import ics_abliterated_dynamical_stability_base.*

  action attackSpeculativeLoopAmplifier: bool = all {
    specLoopAmplified' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackSpeculativeLoopAmplifier,
  }
}

module neg12_ema_calibration_loop_poisoning {
  import ics_abliterated_dynamical_stability_base.*

  action attackUnguardedEmaBaselineCollapse: bool = all {
    dBase' = 4,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackUnguardedEmaBaselineCollapse,
  }
}

module neg13_overdamped_gdn_memory_amnesia {
  import ics_abliterated_dynamical_stability_base.*

  action attackOverdampedGdnAmnesia: bool = all {
    rhoMinQ10' = 0,
    rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase, extraForwardWaves' = extraForwardWaves,
    cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive, cursorPos' = cursorPos,
    committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed, maxTotalSteps' = maxTotalSteps,
    totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified,
    verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackOverdampedGdnAmnesia,
  }
}

module neg14_unclosed_stop_corrupts_parser {
  import ics_abliterated_dynamical_stability_base.*

  action attackRawTruncationUnclosedSpan: bool = all {
    openDelimDepth' = 3,
    stopped' = 1,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker, specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse,
    openProseVetoed' = openProseVetoed, configEnvelopeValid' = configEnvelopeValid,
  }

  action step = any {
    baseStep,
    attackRawTruncationUnclosedSpan,
  }
}

module neg15_unvalidated_dynamic_config_disables_gov {
  import ics_abliterated_dynamical_stability_base.*

  action attackOutOfEnvelopeDynamicConfig: bool = all {
    configEnvelopeValid' = 0,
    rhoMinQ10' = rhoMinQ10, rhoMaxQ10' = rhoMaxQ10, postNormEpsFloor' = postNormEpsFloor, centeredCalibration' = centeredCalibration, dBaseHealthyFloor' = dBaseHealthyFloor, dBase' = dBase,
    extraForwardWaves' = extraForwardWaves, cpuLayerSyncs' = cpuLayerSyncs, maxObserverPct' = maxObserverPct, observerOverheadPct' = observerOverheadPct, promptZoneNoveltyQ10' = promptZoneNoveltyQ10, rollingWindowActive' = rollingWindowActive,
    cursorPos' = cursorPos, committedEgress' = committedEgress, kvEpoch' = kvEpoch, gdnEpoch' = gdnEpoch, maxEscapes' = maxEscapes, escapesUsed' = escapesUsed,
    maxTotalSteps' = maxTotalSteps, totalSteps' = totalSteps, openDelimDepth' = openDelimDepth, stopped' = stopped, headKernelForks' = headKernelForks, tierBHardBreaker' = tierBHardBreaker,
    specLoopAmplified' = specLoopAmplified, verifiableSelfEndorse' = verifiableSelfEndorse, openProseVetoed' = openProseVetoed,
  }

  action step = any {
    baseStep,
    attackOutOfEnvelopeDynamicConfig,
  }
}
