// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PrunerCegarMoeLookaheadSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module pruner_cegar_moe_lookahead_base {
  pure val MAX_SURV = 64
  pure val FINAL_SOFTCAP = 30
  pure val PROBE_SOFTCAP = 0
  pure val MOE_UNION_BUDGET = 8
  pure val GDN_ZERO_BLIT_CAP = 8
  pure val PURE_ATTN_TREE_CAP = 16
  pure val MAX_LOOKAHEAD_SLOTS = 4
  pure val MAX_NEG_ROI_STREAK = 3
  pure val CANARY_INTERVAL = 4
  pure val CUT_LAYERS = Set(24, 26, 28)

  var kvCommittedPos: int
  var cegarPendingTail: int
  var r1LazySyncPending: int
  var logicalTokenPos: int
  var lastPassSoftcap: int
  var lastPrunerGammaSoftcap: int
  var prunerFullFallbackCount: int
  var prunerFastPathCount: int
  var argmaxCorruptionCount: int
  var prunerGammaSoftcapMismatchCount: int
  var lastCegarProbeSoftcap: int
  var lastCegarCutLayer: int
  var cegarCertifiedExits: int
  var cegarTripCount: int
  var cegarCappedProbeCount: int
  var activeMoeExpertsV: Set[int]
  var activeMoeExpertsJ: Set[int]
  var moeCertifiedSparseWaves: int
  var moeSurgicalReverifyCount: int
  var moeUnionCappedCount: int
  var uncertifiedExpertDropCount: int
  var lookaheadBudget: int
  var consecutiveNegRoi: int
  var wavesSinceShrink: int
  var roiShrinkCount: int
  var roiCanaryCount: int
  var lastWaveCap: int
  var lastWaveTotalSlots: int
  var committedSlots: Set[int]
  var lookaheadSlots: Set[int]
  var lookaheadContaminationCount: int
  var lookaheadExtraMoeExpertsCount: int
  var gdnZeroBlitOverflowCount: int

  pure def clampNonNeg(x: int): int =
    (if ((x < 0)) 0 else x)

  pure def minInt(a: int, b: int): int =
    (if ((a <= b)) a else b)

  action init = all {
    kvCommittedPos' = 0,
    cegarPendingTail' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = 0,
    lastPassSoftcap' = FINAL_SOFTCAP,
    lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
    prunerFullFallbackCount' = 0,
    prunerFastPathCount' = 0,
    argmaxCorruptionCount' = 0,
    prunerGammaSoftcapMismatchCount' = 0,
    lastCegarProbeSoftcap' = PROBE_SOFTCAP,
    lastCegarCutLayer' = 30,
    cegarCertifiedExits' = 0,
    cegarTripCount' = 0,
    cegarCappedProbeCount' = 0,
    activeMoeExpertsV' = Set(),
    activeMoeExpertsJ' = Set(),
    moeCertifiedSparseWaves' = 0,
    moeSurgicalReverifyCount' = 0,
    moeUnionCappedCount' = 0,
    uncertifiedExpertDropCount' = 0,
    lookaheadBudget' = 2,
    consecutiveNegRoi' = 0,
    wavesSinceShrink' = 0,
    roiShrinkCount' = 0,
    roiCanaryCount' = 0,
    lastWaveCap' = GDN_ZERO_BLIT_CAP,
    lastWaveTotalSlots' = 0,
    committedSlots' = Set(),
    lookaheadSlots' = Set(),
    lookaheadContaminationCount' = 0,
    lookaheadExtraMoeExpertsCount' = 0,
    gdnZeroBlitOverflowCount' = 0,
  }

  action redInjectPrunerOverflow: bool = {
    val activeSoftcap = FINAL_SOFTCAP
    val survCnt = (MAX_SURV + 17)
    val overflowed = (survCnt > MAX_SURV)
    all {
      lastPassSoftcap' = activeSoftcap,
      lastPrunerGammaSoftcap' = activeSoftcap,
      prunerFullFallbackCount' = (if (overflowed) (prunerFullFallbackCount + 1) else prunerFullFallbackCount),
      prunerFastPathCount' = (if (overflowed) prunerFastPathCount else (prunerFastPathCount + 1)),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap, lastCegarCutLayer' = lastCegarCutLayer,
      cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount, activeMoeExpertsV' = activeMoeExpertsV,
      activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves, moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount,
      uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget, consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink,
      roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount, lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots,
      committedSlots' = committedSlots, lookaheadSlots' = lookaheadSlots, lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
      gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
    }
  }

  action redInjectSoftcapProbeMismatch: bool = {
    val nextPassSoftcap = (if ((lastPassSoftcap == FINAL_SOFTCAP)) PROBE_SOFTCAP else FINAL_SOFTCAP)
    all {
      lastPassSoftcap' = nextPassSoftcap,
      lastPrunerGammaSoftcap' = nextPassSoftcap,
      prunerFastPathCount' = (prunerFastPathCount + 1),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      prunerFullFallbackCount' = prunerFullFallbackCount, argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap,
      lastCegarCutLayer' = lastCegarCutLayer, cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount,
      activeMoeExpertsV' = activeMoeExpertsV, activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves, moeSurgicalReverifyCount' = moeSurgicalReverifyCount,
      moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget, consecutiveNegRoi' = consecutiveNegRoi,
      wavesSinceShrink' = wavesSinceShrink, roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount, lastWaveCap' = lastWaveCap,
      lastWaveTotalSlots' = lastWaveTotalSlots, committedSlots' = committedSlots, lookaheadSlots' = lookaheadSlots, lookaheadContaminationCount' = lookaheadContaminationCount,
      lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
    }
  }

  action blueRunCegarMultiCutProbe(cutLayer: int, rawMarginCertified: bool): bool = all {
    CUT_LAYERS.contains(cutLayer),
    (r1LazySyncPending == 0),
    lastPassSoftcap' = PROBE_SOFTCAP,
    lastPrunerGammaSoftcap' = PROBE_SOFTCAP,
    lastCegarProbeSoftcap' = PROBE_SOFTCAP,
    lastCegarCutLayer' = (if (rawMarginCertified) cutLayer else 30),
    cegarCertifiedExits' = (if (rawMarginCertified) (cegarCertifiedExits + 1) else cegarCertifiedExits),
    cegarTripCount' = (if (rawMarginCertified) cegarTripCount else (cegarTripCount + 1)),
    prunerFastPathCount' = (prunerFastPathCount + 1),
    kvCommittedPos' = (if (rawMarginCertified) kvCommittedPos else (kvCommittedPos + 1)),
    cegarPendingTail' = (if (rawMarginCertified) (cegarPendingTail + 1) else cegarPendingTail),
    logicalTokenPos' = (logicalTokenPos + 1),
    r1LazySyncPending' = r1LazySyncPending, prunerFullFallbackCount' = prunerFullFallbackCount, argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
    cegarCappedProbeCount' = cegarCappedProbeCount, activeMoeExpertsV' = activeMoeExpertsV, activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves,
    moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget,
    consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink, roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount,
    lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots, committedSlots' = committedSlots, lookaheadSlots' = lookaheadSlots,
    lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
  }

  action blueDrainCegarTail: bool = all {
    (cegarPendingTail > 0),
    kvCommittedPos' = (kvCommittedPos + cegarPendingTail),
    cegarPendingTail' = 0,
    r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, lastPassSoftcap' = lastPassSoftcap, lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap,
    prunerFullFallbackCount' = prunerFullFallbackCount, prunerFastPathCount' = prunerFastPathCount, argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
    lastCegarProbeSoftcap' = lastCegarProbeSoftcap, lastCegarCutLayer' = lastCegarCutLayer, cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount,
    cegarCappedProbeCount' = cegarCappedProbeCount, activeMoeExpertsV' = activeMoeExpertsV, activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves,
    moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget,
    consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink, roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount,
    lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots, committedSlots' = committedSlots, lookaheadSlots' = lookaheadSlots,
    lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
  }

  action redInjectMoeCouponStorm(rowCertified: bool): bool = {
    val reqExperts = Set(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11)
    val cappedExpertsV = reqExperts.filter(e => (e < MOE_UNION_BUDGET))
    val confinedExpertsJ = cappedExpertsV.filter(e => (e < 3))
    all {
      activeMoeExpertsV' = cappedExpertsV,
      activeMoeExpertsJ' = confinedExpertsJ,
      moeUnionCappedCount' = (moeUnionCappedCount + 1),
      moeCertifiedSparseWaves' = (if (rowCertified) (moeCertifiedSparseWaves + 1) else moeCertifiedSparseWaves),
      moeSurgicalReverifyCount' = (if (rowCertified) moeSurgicalReverifyCount else (moeSurgicalReverifyCount + 1)),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      lastPassSoftcap' = lastPassSoftcap, lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap, prunerFullFallbackCount' = prunerFullFallbackCount, prunerFastPathCount' = prunerFastPathCount,
      argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap, lastCegarCutLayer' = lastCegarCutLayer,
      cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
      lookaheadBudget' = lookaheadBudget, consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink, roiShrinkCount' = roiShrinkCount,
      roiCanaryCount' = roiCanaryCount, lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots, committedSlots' = committedSlots,
      lookaheadSlots' = lookaheadSlots, lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
    }
  }

  action redInjectIncompressibleProseStorm: bool = {
    val wasActive = (lookaheadBudget > 0)
    val triggerCanary = (not(wasActive) and (wavesSinceShrink >= CANARY_INTERVAL))
    val nextNegStreak = (if (wasActive) (consecutiveNegRoi + 1) else 0)
    val hitShrink = (wasActive and (nextNegStreak >= MAX_NEG_ROI_STREAK))
    all {
      (cegarPendingTail == 0),
      (r1LazySyncPending == 0),
      lookaheadBudget' = (if (hitShrink) 0 else lookaheadBudget),
      consecutiveNegRoi' = (if (hitShrink) 0 else nextNegStreak),
      wavesSinceShrink' = (if (hitShrink) 0 else (if (triggerCanary) 0 else (if (not(wasActive)) (wavesSinceShrink + 1) else 0))),
      roiShrinkCount' = (if (hitShrink) (roiShrinkCount + 1) else roiShrinkCount),
      roiCanaryCount' = (if (triggerCanary) (roiCanaryCount + 1) else roiCanaryCount),
      lastWaveCap' = GDN_ZERO_BLIT_CAP,
      lastWaveTotalSlots' = (if (wasActive) minInt(GDN_ZERO_BLIT_CAP, (1 + lookaheadBudget)) else (if (triggerCanary) 2 else 1)),
      committedSlots' = Set(0),
      lookaheadSlots' = (if (wasActive) 1.to(minInt((GDN_ZERO_BLIT_CAP - 1), lookaheadBudget)) else (if (triggerCanary) Set(1) else Set())),
      kvCommittedPos' = (kvCommittedPos + 1),
      cegarPendingTail' = 0,
      r1LazySyncPending' = 0,
      logicalTokenPos' = (logicalTokenPos + 1),
      lastPassSoftcap' = FINAL_SOFTCAP,
      lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
      prunerFastPathCount' = (prunerFastPathCount + 1),
      prunerFullFallbackCount' = prunerFullFallbackCount, argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap,
      lastCegarCutLayer' = lastCegarCutLayer, cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount,
      activeMoeExpertsV' = activeMoeExpertsV, activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves, moeSurgicalReverifyCount' = moeSurgicalReverifyCount,
      moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
      gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
    }
  }

  action redInjectLookaheadContaminationAndGdnOverflow(isGdn: bool, acceptedK: int): bool = {
    val cap = (if (isGdn) GDN_ZERO_BLIT_CAP else PURE_ATTN_TREE_CAP)
    val vReq = 6
    val jReq = 5
    val vActual = minInt(vReq, cap)
    val jActual = minInt(minInt(jReq, MAX_LOOKAHEAD_SLOTS), clampNonNeg((cap - vActual)))
    val jSlots = (if ((jActual > 0)) vActual.to(((vActual + jActual) - 1)) else Set())
    val vExp = Set(0, 2, 4, 6)
    val jExpRaw = Set(2, 6, 13, 15)
    val jExpConfined = jExpRaw.intersect(vExp)
    val kSafe = minInt(vActual, (if ((acceptedK < 1)) 1 else acceptedK))
    all {
      (cegarPendingTail == 0),
      (r1LazySyncPending == 0),
      lastWaveCap' = cap,
      lastWaveTotalSlots' = (vActual + jActual),
      committedSlots' = 0.to((kSafe - 1)),
      lookaheadSlots' = jSlots,
      activeMoeExpertsV' = vExp,
      activeMoeExpertsJ' = jExpConfined,
      moeCertifiedSparseWaves' = (moeCertifiedSparseWaves + 1),
      lookaheadBudget' = (if ((kSafe >= 2)) minInt(MAX_LOOKAHEAD_SLOTS, (if ((lookaheadBudget == 0)) 2 else lookaheadBudget)) else lookaheadBudget),
      consecutiveNegRoi' = (if ((kSafe >= 2)) 0 else consecutiveNegRoi),
      wavesSinceShrink' = (if ((kSafe >= 2)) 0 else wavesSinceShrink),
      kvCommittedPos' = (kvCommittedPos + kSafe),
      cegarPendingTail' = 0,
      r1LazySyncPending' = 0,
      logicalTokenPos' = (logicalTokenPos + kSafe),
      lastPassSoftcap' = FINAL_SOFTCAP,
      lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
      prunerFastPathCount' = (prunerFastPathCount + 1),
      prunerFullFallbackCount' = prunerFullFallbackCount, argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap,
      lastCegarCutLayer' = lastCegarCutLayer, cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount,
      moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, roiShrinkCount' = roiShrinkCount,
      roiCanaryCount' = roiCanaryCount, lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
    }
  }

  action baseStep = any {
    redInjectPrunerOverflow,
    redInjectSoftcapProbeMismatch,
    blueDrainCegarTail,
    redInjectIncompressibleProseStorm,
    blueRunCegarMultiCutProbe(24, true),
    blueRunCegarMultiCutProbe(26, true),
    blueRunCegarMultiCutProbe(28, false),
    redInjectMoeCouponStorm(true),
    redInjectMoeCouponStorm(false),
    redInjectLookaheadContaminationAndGdnOverflow(true, 2),
    redInjectLookaheadContaminationAndGdnOverflow(false, 3),
  }

  val invNoArgmaxCorruption = (argmaxCorruptionCount == 0)
  val invPrunerGammaSoftcapIsolated = ((prunerGammaSoftcapMismatchCount == 0) and (lastPrunerGammaSoftcap == lastPassSoftcap))
  val invCegarProbeAlwaysUncapped = ((cegarCappedProbeCount == 0) and (lastCegarProbeSoftcap == PROBE_SOFTCAP))
  val invCanonicalStreamConservation = and {
    (cegarPendingTail >= 0),
    (r1LazySyncPending >= 0),
    (((kvCommittedPos + cegarPendingTail) + r1LazySyncPending) == logicalTokenPos)
  }
  val invNoUncertifiedExpertDropInStrict0Ulp = ((uncertifiedExpertDropCount == 0) and (activeMoeExpertsV.size() <= MOE_UNION_BUDGET))
  val invZeroLookaheadContamination = ((lookaheadContaminationCount == 0) and (committedSlots.intersect(lookaheadSlots).size() == 0))
  val invZeroLookaheadExtraMoeExperts = and {
    (lookaheadExtraMoeExpertsCount == 0),
    activeMoeExpertsJ.subseteq(activeMoeExpertsV),
    (activeMoeExpertsV.union(activeMoeExpertsJ).size() == activeMoeExpertsV.size())
  }
  val invRoiGateBoundsProseRegret = and {
    (consecutiveNegRoi < MAX_NEG_ROI_STREAK),
    (lookaheadBudget >= 0),
    (lookaheadBudget <= MAX_LOOKAHEAD_SLOTS)
  }
  val invGdnZeroBlitAndRoiBounds = and {
    (gdnZeroBlitOverflowCount == 0),
    (lastWaveTotalSlots <= lastWaveCap),
    invRoiGateBoundsProseRegret
  }

  val invAll = all {
    invNoArgmaxCorruption,
    invPrunerGammaSoftcapIsolated,
    invCegarProbeAlwaysUncapped,
    invCanonicalStreamConservation,
    invNoUncertifiedExpertDropInStrict0Ulp,
    invZeroLookaheadContamination,
    invZeroLookaheadExtraMoeExperts,
    invRoiGateBoundsProseRegret,
    invGdnZeroBlitAndRoiBounds,
  }
}

module pruner_cegar_moe_lookahead_spec {
  import pruner_cegar_moe_lookahead_base.*

  action step = baseStep

  run prunerOverflowFallbackTest =
    init
      .then(redInjectPrunerOverflow)
      .then(redInjectSoftcapProbeMismatch)
      .then(redInjectSoftcapProbeMismatch)
      .expect(and {
    (prunerFullFallbackCount == 1),
    (prunerFastPathCount == 2),
    (lastPassSoftcap == FINAL_SOFTCAP),
    (lastPrunerGammaSoftcap == FINAL_SOFTCAP),
    invAll
  })

  run cegarSoftcapUncappedAndMultiCutTest =
    init
      .then(blueRunCegarMultiCutProbe(24, true))
      .then(blueRunCegarMultiCutProbe(26, true))
      .then(blueRunCegarMultiCutProbe(28, false))
      .expect(and {
    (lastCegarProbeSoftcap == 0),
    (cegarCertifiedExits == 2),
    (cegarTripCount == 1),
    (cegarPendingTail == 2),
    (kvCommittedPos == 1),
    (logicalTokenPos == 3),
    invAll
  })

  run moeExpertBudgetAndSurgicalReverifyTest =
    init
      .then(redInjectMoeCouponStorm(false))
      .then(redInjectMoeCouponStorm(true))
      .expect(and {
    (moeUnionCappedCount == 2),
    (moeSurgicalReverifyCount == 1),
    (moeCertifiedSparseWaves == 1),
    (activeMoeExpertsV.size() <= MOE_UNION_BUDGET),
    activeMoeExpertsJ.subseteq(activeMoeExpertsV),
    invAll
  })

  run lookaheadRoiShrinkAndCanaryTest =
    init
      .then(3.reps(_ => redInjectIncompressibleProseStorm))
      .expect(and {
    (lookaheadBudget == 0),
    (roiShrinkCount == 1),
    invAll
  })
      .then(5.reps(_ => redInjectIncompressibleProseStorm))
      .expect(and {
    (roiCanaryCount == 1),
    (lookaheadBudget == 0),
    invAll
  })

  run lookaheadZeroContaminationAndMoeReuseTest =
    init
      .then(redInjectLookaheadContaminationAndGdnOverflow(true, 2))
      .expect(and {
    (lastWaveCap == GDN_ZERO_BLIT_CAP),
    (lastWaveTotalSlots == 8),
    (committedSlots == Set(0, 1)),
    (lookaheadSlots == Set(6, 7)),
    (committedSlots.intersect(lookaheadSlots).size() == 0),
    (activeMoeExpertsJ == Set(2, 6)),
    activeMoeExpertsJ.subseteq(activeMoeExpertsV),
    invAll
  })
      .then(redInjectLookaheadContaminationAndGdnOverflow(false, 3))
      .expect(and {
    (lastWaveCap == PURE_ATTN_TREE_CAP),
    (lastWaveTotalSlots == 10),
    (committedSlots.intersect(lookaheadSlots).size() == 0),
    activeMoeExpertsJ.subseteq(activeMoeExpertsV),
    invAll
  })
}

module neg1_pruner_softcap_gamma_desync {
  import pruner_cegar_moe_lookahead_base.*

  action redInjectSoftcapProbeMismatch__mut: bool = {
    val nextPassSoftcap = (if ((lastPassSoftcap == FINAL_SOFTCAP)) PROBE_SOFTCAP else FINAL_SOFTCAP)
    all {
      lastPassSoftcap' = nextPassSoftcap,
      prunerFastPathCount' = (prunerFastPathCount + 1),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap, prunerFullFallbackCount' = prunerFullFallbackCount, argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      lastCegarProbeSoftcap' = lastCegarProbeSoftcap, lastCegarCutLayer' = lastCegarCutLayer, cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount,
      cegarCappedProbeCount' = cegarCappedProbeCount, activeMoeExpertsV' = activeMoeExpertsV, activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves,
      moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget,
      consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink, roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount,
      lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots, committedSlots' = committedSlots, lookaheadSlots' = lookaheadSlots,
      lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
    }
  }

  action step = any {
    redInjectPrunerOverflow,
    redInjectSoftcapProbeMismatch__mut,
    blueDrainCegarTail,
    redInjectIncompressibleProseStorm,
    blueRunCegarMultiCutProbe(24, true),
    blueRunCegarMultiCutProbe(26, true),
    blueRunCegarMultiCutProbe(28, false),
    redInjectMoeCouponStorm(true),
    redInjectMoeCouponStorm(false),
    redInjectLookaheadContaminationAndGdnOverflow(true, 2),
    redInjectLookaheadContaminationAndGdnOverflow(false, 3),
  }
}

module neg2_lookahead_extra_moe_experts {
  import pruner_cegar_moe_lookahead_base.*

  action buggyUnconfinedLookaheadExperts: bool = all {
    activeMoeExpertsV' = Set(0, 2),
    activeMoeExpertsJ' = Set(2, 13),
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    lastPassSoftcap' = lastPassSoftcap, lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap, prunerFullFallbackCount' = prunerFullFallbackCount, prunerFastPathCount' = prunerFastPathCount,
    argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap, lastCegarCutLayer' = lastCegarCutLayer,
    cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount, moeCertifiedSparseWaves' = moeCertifiedSparseWaves,
    moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount, uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget,
    consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink, roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount,
    lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots, committedSlots' = committedSlots, lookaheadSlots' = lookaheadSlots,
    lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
  }

  action step = any {
    baseStep,
    buggyUnconfinedLookaheadExperts,
  }
}

module neg3_lookahead_slot_contamination {
  import pruner_cegar_moe_lookahead_base.*

  action buggyOverlapCommittedAndLookahead: bool = all {
    committedSlots' = Set(0, 1),
    lookaheadSlots' = Set(1, 2),
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    lastPassSoftcap' = lastPassSoftcap, lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap, prunerFullFallbackCount' = prunerFullFallbackCount, prunerFastPathCount' = prunerFastPathCount,
    argmaxCorruptionCount' = argmaxCorruptionCount, prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount, lastCegarProbeSoftcap' = lastCegarProbeSoftcap, lastCegarCutLayer' = lastCegarCutLayer,
    cegarCertifiedExits' = cegarCertifiedExits, cegarTripCount' = cegarTripCount, cegarCappedProbeCount' = cegarCappedProbeCount, activeMoeExpertsV' = activeMoeExpertsV,
    activeMoeExpertsJ' = activeMoeExpertsJ, moeCertifiedSparseWaves' = moeCertifiedSparseWaves, moeSurgicalReverifyCount' = moeSurgicalReverifyCount, moeUnionCappedCount' = moeUnionCappedCount,
    uncertifiedExpertDropCount' = uncertifiedExpertDropCount, lookaheadBudget' = lookaheadBudget, consecutiveNegRoi' = consecutiveNegRoi, wavesSinceShrink' = wavesSinceShrink,
    roiShrinkCount' = roiShrinkCount, roiCanaryCount' = roiCanaryCount, lastWaveCap' = lastWaveCap, lastWaveTotalSlots' = lastWaveTotalSlots,
    lookaheadContaminationCount' = lookaheadContaminationCount, lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount, gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
  }

  action step = any {
    baseStep,
    buggyOverlapCommittedAndLookahead,
  }
}
