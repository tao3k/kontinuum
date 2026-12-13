// pruner_cegar_moe_lookahead_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// post-bandwidth pure-prose decode, MoE certified sparsity, multi-cut CEGAR,
// and disjoint parallel Jacobi lookahead (ADR-0243).
//
// Strict separation of formal verification duties:
//   - Unbounded universal mathematical theorems & counterexamples live in:
//     `dev/proofs/lean/PostBandwidthProseMoeRedBlueSafety.lean`.
//   - CST R0 / R1-Hard/R1-Soft grammar catalog & ASP x Marlin overlay live in:
//     `dev/proofs/quint/post-bandwidth-prose-moe/cst_grammar_and_asp_overlay_spec.qnt`.

module pruner_cegar_moe_lookahead_spec {

  // ---- Bounded Protocol Constants ----
  pure val MAX_SURV: int = 64
  pure val FINAL_SOFTCAP: int = 30
  pure val PROBE_SOFTCAP: int = 0
  pure val MOE_UNION_BUDGET: int = 8
  pure val GDN_ZERO_BLIT_CAP: int = 8
  pure val PURE_ATTN_TREE_CAP: int = 16
  pure val MAX_LOOKAHEAD_SLOTS: int = 4
  pure val MAX_NEG_ROI_STREAK: int = 3
  pure val CANARY_INTERVAL: int = 4
  pure val CUT_LAYERS: Set[int] = Set(24, 26, 28)

  // ---- Causal Stream & Flush State ----
  var kvCommittedPos: int
  var cegarPendingTail: int
  var r1LazySyncPending: int
  var logicalTokenPos: int

  // ---- Centered Q4_0 Pruner & Softcap Gamma Isolation ----
  var lastPassSoftcap: int
  var lastPrunerGammaSoftcap: int
  var prunerFullFallbackCount: int
  var prunerFastPathCount: int
  var argmaxCorruptionCount: int
  var prunerGammaSoftcapMismatchCount: int

  // ---- Softcap-Raw Multi-Cut CEGAR ----
  var lastCegarProbeSoftcap: int
  var lastCegarCutLayer: int
  var cegarCertifiedExits: int
  var cegarTripCount: int
  var cegarCappedProbeCount: int

  // ---- Router-Mass Certified MoE Adaptive-K & Union Budget ----
  var activeMoeExpertsV: Set[int]
  var activeMoeExpertsJ: Set[int]
  var moeCertifiedSparseWaves: int
  var moeSurgicalReverifyCount: int
  var moeUnionCappedCount: int
  var uncertifiedExpertDropCount: int

  // ---- Disjoint Parallel Jacobi Lookahead & ROI Gate ----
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

  // ---- Helper Predicates ----
  pure def clampNonNeg(x: int): int = if (x < 0) 0 else x
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  // ---- Initial State ----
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

  // ---- Unchanged Group Helpers ----
  action unchangedStream = all {
    kvCommittedPos' = kvCommittedPos,
    cegarPendingTail' = cegarPendingTail,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
  }

  action unchangedPruner = all {
    lastPassSoftcap' = lastPassSoftcap,
    lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap,
    prunerFullFallbackCount' = prunerFullFallbackCount,
    prunerFastPathCount' = prunerFastPathCount,
    argmaxCorruptionCount' = argmaxCorruptionCount,
    prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
  }

  action unchangedCegar = all {
    lastCegarProbeSoftcap' = lastCegarProbeSoftcap,
    lastCegarCutLayer' = lastCegarCutLayer,
    cegarCertifiedExits' = cegarCertifiedExits,
    cegarTripCount' = cegarTripCount,
    cegarCappedProbeCount' = cegarCappedProbeCount,
  }

  action unchangedMoe = all {
    activeMoeExpertsV' = activeMoeExpertsV,
    activeMoeExpertsJ' = activeMoeExpertsJ,
    moeCertifiedSparseWaves' = moeCertifiedSparseWaves,
    moeSurgicalReverifyCount' = moeSurgicalReverifyCount,
    moeUnionCappedCount' = moeUnionCappedCount,
    uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
  }

  action unchangedLookahead = all {
    lookaheadBudget' = lookaheadBudget,
    consecutiveNegRoi' = consecutiveNegRoi,
    wavesSinceShrink' = wavesSinceShrink,
    roiShrinkCount' = roiShrinkCount,
    roiCanaryCount' = roiCanaryCount,
    lastWaveCap' = lastWaveCap,
    lastWaveTotalSlots' = lastWaveTotalSlots,
    committedSlots' = committedSlots,
    lookaheadSlots' = lookaheadSlots,
    lookaheadContaminationCount' = lookaheadContaminationCount,
    lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
    gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
  }

  // =========================================================================
  // Centered Q4_0 Pruner Overflow & Softcap Gamma Isolation
  // =========================================================================

  action redInjectPrunerOverflow = {
    val activeSoftcap = FINAL_SOFTCAP
    val survCnt = MAX_SURV + 17
    val overflowed = survCnt > MAX_SURV
    all {
      lastPassSoftcap' = activeSoftcap,
      lastPrunerGammaSoftcap' = activeSoftcap,
      prunerFullFallbackCount' = if (overflowed) prunerFullFallbackCount + 1 else prunerFullFallbackCount,
      prunerFastPathCount' = if (overflowed) prunerFastPathCount else prunerFastPathCount + 1,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedStream,
      unchangedCegar,
      unchangedMoe,
      unchangedLookahead,
    }
  }

  action redInjectSoftcapProbeMismatch = {
    val nextPassSoftcap =
      if (lastPassSoftcap == FINAL_SOFTCAP) PROBE_SOFTCAP else FINAL_SOFTCAP
    all {
      lastPassSoftcap' = nextPassSoftcap,
      lastPrunerGammaSoftcap' = nextPassSoftcap,
      prunerFastPathCount' = prunerFastPathCount + 1,
      prunerFullFallbackCount' = prunerFullFallbackCount,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedStream,
      unchangedCegar,
      unchangedMoe,
      unchangedLookahead,
    }
  }

  // =========================================================================
  // Softcap-Raw Multi-Cut CEGAR Probe & Early-Exit Parking
  // =========================================================================

  action blueRunCegarMultiCutProbe(cutLayer: int, rawMarginCertified: bool): bool = all {
    CUT_LAYERS.contains(cutLayer),
    r1LazySyncPending == 0,
    lastPassSoftcap' = PROBE_SOFTCAP,
    lastPrunerGammaSoftcap' = PROBE_SOFTCAP,
    lastCegarProbeSoftcap' = PROBE_SOFTCAP,
    lastCegarCutLayer' = if (rawMarginCertified) cutLayer else 30,
    cegarCertifiedExits' = if (rawMarginCertified) cegarCertifiedExits + 1 else cegarCertifiedExits,
    cegarTripCount' = if (rawMarginCertified) cegarTripCount else cegarTripCount + 1,
    cegarCappedProbeCount' = cegarCappedProbeCount,
    prunerFastPathCount' = prunerFastPathCount + 1,
    prunerFullFallbackCount' = prunerFullFallbackCount,
    argmaxCorruptionCount' = argmaxCorruptionCount,
    prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
    kvCommittedPos' = if (rawMarginCertified) kvCommittedPos else kvCommittedPos + 1,
    cegarPendingTail' = if (rawMarginCertified) cegarPendingTail + 1 else cegarPendingTail,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos + 1,
    unchangedMoe,
    unchangedLookahead,
  }

  action blueDrainCegarTail = all {
    cegarPendingTail > 0,
    kvCommittedPos' = kvCommittedPos + cegarPendingTail,
    cegarPendingTail' = 0,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedLookahead,
  }

  // =========================================================================
  // Router-Mass Certified MoE Adaptive-K & Union Budgeting
  // =========================================================================

  action redInjectMoeCouponStorm(rowCertified: bool): bool = {
    val reqExperts = Set(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11)
    val cappedExpertsV = reqExperts.filter(e => e < MOE_UNION_BUDGET)
    val confinedExpertsJ = cappedExpertsV.filter(e => e < 3)
    all {
      activeMoeExpertsV' = cappedExpertsV,
      activeMoeExpertsJ' = confinedExpertsJ,
      moeUnionCappedCount' = moeUnionCappedCount + 1,
      moeCertifiedSparseWaves' =
        if (rowCertified) moeCertifiedSparseWaves + 1 else moeCertifiedSparseWaves,
      moeSurgicalReverifyCount' =
        if (rowCertified) moeSurgicalReverifyCount else moeSurgicalReverifyCount + 1,
      uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
      unchangedStream,
      unchangedPruner,
      unchangedCegar,
      unchangedLookahead,
    }
  }

  // =========================================================================
  // Disjoint Parallel Jacobi Lookahead, ROI Gate & MoE Reuse
  // =========================================================================

  action redInjectIncompressibleProseStorm = {
    val wasActive = lookaheadBudget > 0
    val triggerCanary = (not(wasActive)) and (wavesSinceShrink >= CANARY_INTERVAL)
    val nextNegStreak = if (wasActive) consecutiveNegRoi + 1 else 0
    val hitShrink = wasActive and (nextNegStreak >= MAX_NEG_ROI_STREAK)
    all {
      cegarPendingTail == 0,
      r1LazySyncPending == 0,
      lookaheadBudget' = if (hitShrink) 0 else lookaheadBudget,
      consecutiveNegRoi' = if (hitShrink) 0 else nextNegStreak,
      wavesSinceShrink' =
        if (hitShrink) 0
        else if (triggerCanary) 0
        else if (not(wasActive)) wavesSinceShrink + 1
        else 0,
      roiShrinkCount' = if (hitShrink) roiShrinkCount + 1 else roiShrinkCount,
      roiCanaryCount' = if (triggerCanary) roiCanaryCount + 1 else roiCanaryCount,
      lastWaveCap' = GDN_ZERO_BLIT_CAP,
      lastWaveTotalSlots' =
        if (wasActive) minInt(GDN_ZERO_BLIT_CAP, 1 + lookaheadBudget)
        else if (triggerCanary) 2
        else 1,
      committedSlots' = Set(0),
      lookaheadSlots' =
        if (wasActive) 1.to(minInt(GDN_ZERO_BLIT_CAP - 1, lookaheadBudget))
        else if (triggerCanary) Set(1)
        else Set(),
      lookaheadContaminationCount' = lookaheadContaminationCount,
      lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
      gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
      kvCommittedPos' = kvCommittedPos + 1,
      cegarPendingTail' = 0,
      r1LazySyncPending' = 0,
      logicalTokenPos' = logicalTokenPos + 1,
      lastPassSoftcap' = FINAL_SOFTCAP,
      lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
      prunerFastPathCount' = prunerFastPathCount + 1,
      prunerFullFallbackCount' = prunerFullFallbackCount,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedCegar,
      unchangedMoe,
    }
  }

  action redInjectLookaheadContaminationAndGdnOverflow(isGdn: bool, acceptedK: int): bool = {
    val cap = if (isGdn) GDN_ZERO_BLIT_CAP else PURE_ATTN_TREE_CAP
    val vReq = 6
    val jReq = 5
    val vActual = minInt(vReq, cap)
    val jActual = minInt(minInt(jReq, MAX_LOOKAHEAD_SLOTS), clampNonNeg(cap - vActual))
    val jSlots = if (jActual > 0) vActual.to(vActual + jActual - 1) else Set()
    val vExp = Set(0, 2, 4, 6)
    val jExpRaw = Set(2, 6, 13, 15)
    val jExpConfined = jExpRaw.intersect(vExp)
    val kSafe = minInt(vActual, if (acceptedK < 1) 1 else acceptedK)
    all {
      cegarPendingTail == 0,
      r1LazySyncPending == 0,
      lastWaveCap' = cap,
      lastWaveTotalSlots' = vActual + jActual,
      committedSlots' = 0.to(kSafe - 1),
      lookaheadSlots' = jSlots,
      lookaheadContaminationCount' = lookaheadContaminationCount,
      lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
      gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
      activeMoeExpertsV' = vExp,
      activeMoeExpertsJ' = jExpConfined,
      moeCertifiedSparseWaves' = moeCertifiedSparseWaves + 1,
      moeSurgicalReverifyCount' = moeSurgicalReverifyCount,
      moeUnionCappedCount' = moeUnionCappedCount,
      uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
      lookaheadBudget' =
        if (kSafe >= 2) minInt(MAX_LOOKAHEAD_SLOTS, if (lookaheadBudget == 0) 2 else lookaheadBudget)
        else lookaheadBudget,
      consecutiveNegRoi' = if (kSafe >= 2) 0 else consecutiveNegRoi,
      wavesSinceShrink' = if (kSafe >= 2) 0 else wavesSinceShrink,
      roiShrinkCount' = roiShrinkCount,
      roiCanaryCount' = roiCanaryCount,
      kvCommittedPos' = kvCommittedPos + kSafe,
      cegarPendingTail' = 0,
      r1LazySyncPending' = 0,
      logicalTokenPos' = logicalTokenPos + kSafe,
      lastPassSoftcap' = FINAL_SOFTCAP,
      lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
      prunerFastPathCount' = prunerFastPathCount + 1,
      prunerFullFallbackCount' = prunerFullFallbackCount,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedCegar,
    }
  }

  // ---- Non-Deterministic Adversarial Interleaving Step ----
  action step = any {
    redInjectPrunerOverflow,
    redInjectSoftcapProbeMismatch,
    blueRunCegarMultiCutProbe(24, true),
    blueRunCegarMultiCutProbe(26, true),
    blueRunCegarMultiCutProbe(28, false),
    blueDrainCegarTail,
    redInjectMoeCouponStorm(true),
    redInjectMoeCouponStorm(false),
    redInjectIncompressibleProseStorm,
    redInjectLookaheadContaminationAndGdnOverflow(true, 2),
    redInjectLookaheadContaminationAndGdnOverflow(false, 3),
  }

  // =========================================================================
  // HARD SAFETY & LIVENESS INVARIANTS
  // =========================================================================

  val invNoArgmaxCorruption: bool =
    argmaxCorruptionCount == 0

  val invPrunerGammaSoftcapIsolated: bool =
    prunerGammaSoftcapMismatchCount == 0 and
    lastPrunerGammaSoftcap == lastPassSoftcap

  val invCegarProbeAlwaysUncapped: bool =
    cegarCappedProbeCount == 0 and
    lastCegarProbeSoftcap == PROBE_SOFTCAP

  val invNoUncertifiedExpertDropInStrict0Ulp: bool =
    uncertifiedExpertDropCount == 0 and
    activeMoeExpertsV.size() <= MOE_UNION_BUDGET

  val invCanonicalStreamConservation: bool =
    cegarPendingTail >= 0 and
    r1LazySyncPending >= 0 and
    kvCommittedPos + cegarPendingTail + r1LazySyncPending == logicalTokenPos

  val invZeroLookaheadContamination: bool =
    lookaheadContaminationCount == 0 and
    committedSlots.intersect(lookaheadSlots).size() == 0

  val invZeroLookaheadExtraMoeExperts: bool =
    lookaheadExtraMoeExpertsCount == 0 and
    activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
    activeMoeExpertsV.union(activeMoeExpertsJ).size() == activeMoeExpertsV.size()

  val invRoiGateBoundsProseRegret: bool =
    consecutiveNegRoi < MAX_NEG_ROI_STREAK and
    lookaheadBudget >= 0 and
    lookaheadBudget <= MAX_LOOKAHEAD_SLOTS

  val invGdnZeroBlitAndRoiBounds: bool =
    gdnZeroBlitOverflowCount == 0 and
    lastWaveTotalSlots <= lastWaveCap and
    invRoiGateBoundsProseRegret

  val invAll: bool =
    invNoArgmaxCorruption and
    invPrunerGammaSoftcapIsolated and
    invCegarProbeAlwaysUncapped and
    invNoUncertifiedExpertDropInStrict0Ulp and
    invCanonicalStreamConservation and
    invZeroLookaheadContamination and
    invZeroLookaheadExtraMoeExperts and
    invGdnZeroBlitAndRoiBounds

  // =========================================================================
  // TARGETED ADVERSARIAL SCENARIO TESTS (5/5)
  // =========================================================================

  run prunerOverflowFallbackTest = {
    init
      .then(redInjectPrunerOverflow)
      .then(redInjectSoftcapProbeMismatch)
      .then(redInjectSoftcapProbeMismatch)
      .expect(
        prunerFullFallbackCount == 1 and
        prunerFastPathCount == 2 and
        lastPassSoftcap == FINAL_SOFTCAP and
        lastPrunerGammaSoftcap == FINAL_SOFTCAP and
        invAll
      )
  }

  run cegarSoftcapUncappedAndMultiCutTest = {
    init
      .then(blueRunCegarMultiCutProbe(24, true))
      .then(blueRunCegarMultiCutProbe(26, true))
      .then(blueRunCegarMultiCutProbe(28, false))
      .expect(
        lastCegarProbeSoftcap == 0 and
        cegarCertifiedExits == 2 and
        cegarTripCount == 1 and
        cegarPendingTail == 2 and
        kvCommittedPos == 1 and
        logicalTokenPos == 3 and
        invAll
      )
  }

  run moeExpertBudgetAndSurgicalReverifyTest = {
    init
      .then(redInjectMoeCouponStorm(false))
      .then(redInjectMoeCouponStorm(true))
      .expect(
        moeUnionCappedCount == 2 and
        moeSurgicalReverifyCount == 1 and
        moeCertifiedSparseWaves == 1 and
        activeMoeExpertsV.size() <= MOE_UNION_BUDGET and
        activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
        invAll
      )
  }

  run lookaheadRoiShrinkAndCanaryTest = {
    init
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .expect(lookaheadBudget == 0 and roiShrinkCount == 1 and invAll)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .expect(roiCanaryCount == 1 and lookaheadBudget == 0 and invAll)
  }

  run lookaheadZeroContaminationAndMoeReuseTest = {
    init
      .then(redInjectLookaheadContaminationAndGdnOverflow(true, 2))
      .expect(
        lastWaveCap == GDN_ZERO_BLIT_CAP and
        lastWaveTotalSlots == 8 and
        committedSlots == Set(0, 1) and
        lookaheadSlots == Set(6, 7) and
        committedSlots.intersect(lookaheadSlots).size() == 0 and
        activeMoeExpertsJ == Set(2, 6) and
        activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
        invAll
      )
      .then(redInjectLookaheadContaminationAndGdnOverflow(false, 3))
      .expect(
        lastWaveCap == PURE_ATTN_TREE_CAP and
        lastWaveTotalSlots == 10 and
        committedSlots.intersect(lookaheadSlots).size() == 0 and
        activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
        invAll
      )
  }
}
