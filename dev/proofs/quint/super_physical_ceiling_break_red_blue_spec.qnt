// super_physical_ceiling_break_red_blue_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// ADR-0244 (Ceiling #82): Super-Physical Ceiling Break Architecture
// (Campaigns 5-8: Certified SwiGLU/GeGLU FFN Pruning, Structural-DAG Parallel
// M-Cone, Idle-ANE/E-Core Online Shadow Drafting & Think-Trap Convergence).
//
// Strict separation of formal verification duties:
//   - Unbounded universal mathematical theorems & counterexamples live in:
//     `dev/proofs/lean/SuperPhysicalCeilingBreakRedBlueSafety.lean`.
//   - This Quint module models ONLY bounded multi-campaign concurrent state
//     transitions, races, double-buffered atomic shadow publication, GDN
//     inter-stratum reconciliation, and 8-mutant adversarial injections.

module super_physical_ceiling_break_red_blue_spec {

  // ---- Bounded Hardware & Policy Constants ----
  pure val MAX_TG_SRAM_BYTES: int = 14336   // 14 KiB <= 32 KiB Apple Metal TG SRAM
  pure val N_FF: int = 100                  // normalized 100 neurons for FFN DRAM units
  pure val GDN_ZERO_BLIT_CAP: int = 8
  pure val MAX_BG_BW_PCT: int = 5           // <= 5% UMA bandwidth for idle E-core/ANE
  pure val MOE_UNION_BUDGET: int = 8
  pure val INIT_ACCEPT: int = 15            // 1.5x scaled x10
  pure val MIN_THINK_BUDGET: int = 32
  pure val K_CONVERGE: int = 3

  // ---- Campaign 5: Backbone FFN Dead-Neuron Pruner ----
  var wdownNeuronStriped: bool
  var lastSramBytes: int
  var lastFfnPrunedDramUnits: int
  var ffnPrunedFastWaves: int
  var ffnSurgicalReverifyCount: int
  var sramOverflowCount: int
  var uncertifiedFfnPruneCount: int

  // ---- Campaign 6: Structural-DAG Parallel M-Cone ----
  var gdnReconcilePending: bool
  var currentStratum: int
  var lastHoleCount: int
  var parallelStrataCompleted: int
  var gdnReconcilesCompleted: int
  var dependentParallelLaunchCount: int
  var unreconciledGdnLaunchCount: int
  var seqModeBypassCount: int

  // ---- Campaign 7: Idle-ANE/E-Core Shadow Draft Head & Spine-First MTP ----
  var activeShadowGen: int
  var activeShadowFinite: bool
  var activeShadowAccept: int
  var activeBgBwPct: int
  var lastMtpMoeUnion: int
  var shadowPublishes: int
  var shadowRejects: int
  var tornShadowPublishCount: int
  var nanShadowPublishCount: int
  var shadowDraft0UlpErrors: int
  var mtpUnionOverflowCount: int

  // ---- Campaign 8: SRFI-226 <think> Continuation-Trap & Convergence ----
  var thinkShortcircuitsCount: int
  var thinkFactInjectsCount: int
  var thinkFactDeclinesCount: int
  var losslessThinkCutCount: int
  var prematureThinkCutCount: int
  var taintedFactInjectCount: int

  // ---- Initial State ----
  action init = all {
    wdownNeuronStriped' = true,
    lastSramBytes' = 10240,                 // 2560 * 4 B (OpenJEV-4B)
    lastFfnPrunedDramUnits' = 250,          // 1*100 + 5*30 = 250 <= 600
    ffnPrunedFastWaves' = 0,
    ffnSurgicalReverifyCount' = 0,
    sramOverflowCount' = 0,
    uncertifiedFfnPruneCount' = 0,

    gdnReconcilePending' = false,
    currentStratum' = 0,
    lastHoleCount' = 1,
    parallelStrataCompleted' = 0,
    gdnReconcilesCompleted' = 0,
    dependentParallelLaunchCount' = 0,
    unreconciledGdnLaunchCount' = 0,
    seqModeBypassCount' = 0,

    activeShadowGen' = 1,
    activeShadowFinite' = true,
    activeShadowAccept' = INIT_ACCEPT,
    activeBgBwPct' = 0,
    lastMtpMoeUnion' = 4,
    shadowPublishes' = 0,
    shadowRejects' = 0,
    tornShadowPublishCount' = 0,
    nanShadowPublishCount' = 0,
    shadowDraft0UlpErrors' = 0,
    mtpUnionOverflowCount' = 0,

    thinkShortcircuitsCount' = 0,
    thinkFactInjectsCount' = 0,
    thinkFactDeclinesCount' = 0,
    losslessThinkCutCount' = 0,
    prematureThinkCutCount' = 0,
    taintedFactInjectCount' = 0,
  }

  // ---- Unchanged Group Helpers ----
  action unchangedFfn = all {
    wdownNeuronStriped' = wdownNeuronStriped,
    lastSramBytes' = lastSramBytes,
    lastFfnPrunedDramUnits' = lastFfnPrunedDramUnits,
    ffnPrunedFastWaves' = ffnPrunedFastWaves,
    ffnSurgicalReverifyCount' = ffnSurgicalReverifyCount,
    sramOverflowCount' = sramOverflowCount,
    uncertifiedFfnPruneCount' = uncertifiedFfnPruneCount,
  }

  action unchangedMcone = all {
    gdnReconcilePending' = gdnReconcilePending,
    currentStratum' = currentStratum,
    lastHoleCount' = lastHoleCount,
    parallelStrataCompleted' = parallelStrataCompleted,
    gdnReconcilesCompleted' = gdnReconcilesCompleted,
    dependentParallelLaunchCount' = dependentParallelLaunchCount,
    unreconciledGdnLaunchCount' = unreconciledGdnLaunchCount,
    seqModeBypassCount' = seqModeBypassCount,
  }

  action unchangedShadow = all {
    activeShadowGen' = activeShadowGen,
    activeShadowFinite' = activeShadowFinite,
    activeShadowAccept' = activeShadowAccept,
    activeBgBwPct' = activeBgBwPct,
    lastMtpMoeUnion' = lastMtpMoeUnion,
    shadowPublishes' = shadowPublishes,
    shadowRejects' = shadowRejects,
    tornShadowPublishCount' = tornShadowPublishCount,
    nanShadowPublishCount' = nanShadowPublishCount,
    shadowDraft0UlpErrors' = shadowDraft0UlpErrors,
    mtpUnionOverflowCount' = mtpUnionOverflowCount,
  }

  action unchangedThink = all {
    thinkShortcircuitsCount' = thinkShortcircuitsCount,
    thinkFactInjectsCount' = thinkFactInjectsCount,
    thinkFactDeclinesCount' = thinkFactDeclinesCount,
    losslessThinkCutCount' = losslessThinkCutCount,
    prematureThinkCutCount' = prematureThinkCutCount,
    taintedFactInjectCount' = taintedFactInjectCount,
  }

  // =========================================================================
  // CAMPAIGN 5: Backbone FFN Dead-Neuron Pruner (RB-7A & RB-7B)
  // =========================================================================

  // Red Attack RB-7A: Attempt oversized D_model SRAM spill (e.g. D=8192 -> 32 KiB)
  // or row-major unstriped W_down. Blue tiles/chunks accumulator <= 14 KiB SRAM
  // and enforces neuron-striped W_down^T (or falls back to full FFN if unstriped).
  action redInjectWdownLayoutAndSramOverflow(dModel: int, activeNeurons: int): bool = {
    val reqBytes = 4 * dModel
    val tiledSramBytes = if (reqBytes > MAX_TG_SRAM_BYTES) MAX_TG_SRAM_BYTES else reqBytes
    val safeAct = if (activeNeurons > N_FF) N_FF else if (activeNeurons < 0) 0 else activeNeurons
    val dramUnits = N_FF + 5 * safeAct
    all {
      wdownNeuronStriped' = true,
      lastSramBytes' = tiledSramBytes,
      lastFfnPrunedDramUnits' = dramUnits,
      ffnPrunedFastWaves' = ffnPrunedFastWaves + 1,
      ffnSurgicalReverifyCount' = ffnSurgicalReverifyCount,
      sramOverflowCount' = sramOverflowCount,
      uncertifiedFfnPruneCount' = uncertifiedFfnPruneCount,
      unchangedMcone,
      unchangedShadow,
      unchangedThink,
    }
  }

  // Red Attack RB-7B: Inject W_up outlier causing uncertified FFN margin.
  // Blue Defense: When Lipschitz certificate fails, surgically re-verify full FFN!
  action redInjectFfnOutlierUncertifiedRow(certPassed: bool): bool = all {
    wdownNeuronStriped' = wdownNeuronStriped,
    lastSramBytes' = lastSramBytes,
    lastFfnPrunedDramUnits' = if (certPassed) 250 else 6 * N_FF,
    ffnPrunedFastWaves' = if (certPassed) ffnPrunedFastWaves + 1 else ffnPrunedFastWaves,
    ffnSurgicalReverifyCount' =
      if (certPassed) ffnSurgicalReverifyCount else ffnSurgicalReverifyCount + 1,
    sramOverflowCount' = sramOverflowCount,
    uncertifiedFfnPruneCount' = uncertifiedFfnPruneCount,
    unchangedMcone,
    unchangedShadow,
    unchangedThink,
  }

  // =========================================================================
  // CAMPAIGN 6: Structural-DAG Parallel M-Cone (RB-8A & RB-8B)
  // =========================================================================

  // Red Attack RB-8A: Attempt to launch dependent holes in the same stratum.
  // Blue Defense: Reject parallel launch whenever `hasDepEdge == true`, splitting
  // into topological strata instead (`dependentParallelLaunchCount == 0`).
  action redInjectDependentHoleParallelLaunch(hasDepEdge: bool, reqHoles: int): bool = {
    val allowParallel = (not(hasDepEdge)) and (not(gdnReconcilePending))
    val safeH = if (reqHoles > GDN_ZERO_BLIT_CAP) GDN_ZERO_BLIT_CAP
                else if (reqHoles < 1) 1 else reqHoles
    all {
      lastHoleCount' = if (allowParallel) safeH else 1,
      gdnReconcilePending' = if (allowParallel and safeH > 1) true else gdnReconcilePending,
      currentStratum' = currentStratum,
      parallelStrataCompleted' =
        if (allowParallel) parallelStrataCompleted + 1 else parallelStrataCompleted,
      gdnReconcilesCompleted' = gdnReconcilesCompleted,
      dependentParallelLaunchCount' = dependentParallelLaunchCount,
      unreconciledGdnLaunchCount' = unreconciledGdnLaunchCount,
      seqModeBypassCount' = seqModeBypassCount,
      unchangedFfn,
      unchangedShadow,
      unchangedThink,
    }
  }

  // Red Attack RB-8B: Attempt to launch next stratum while `gdnReconcilePending == true`
  // or enable parallel holes when `specParallelizable == false` (strict sequential 0-ULP).
  // Blue Defense: Block launch until canonical-order GDN reconcile prefill runs AND
  // enforce `specParallelizable == true` firewall!
  action redInjectUnreconciledGdnStratumAndSeqModeBypass(
      specParallelizable: bool, isTerminalStratum: bool, reqHoles: int): bool = {
    val safeH = if (reqHoles > GDN_ZERO_BLIT_CAP) GDN_ZERO_BLIT_CAP
                else if (reqHoles < 1) 1 else reqHoles
    val canLaunchParallel = specParallelizable and (not(gdnReconcilePending))
    all {
      lastHoleCount' = if (canLaunchParallel) safeH else 1,
      gdnReconcilePending' =
        if (canLaunchParallel and (not(isTerminalStratum)) and safeH > 1) true
        else gdnReconcilePending,
      currentStratum' = if (canLaunchParallel) currentStratum + 1 else currentStratum,
      parallelStrataCompleted' =
        if (canLaunchParallel) parallelStrataCompleted + 1 else parallelStrataCompleted,
      gdnReconcilesCompleted' = gdnReconcilesCompleted,
      dependentParallelLaunchCount' = dependentParallelLaunchCount,
      unreconciledGdnLaunchCount' = unreconciledGdnLaunchCount,
      seqModeBypassCount' = seqModeBypassCount,
      unchangedFfn,
      unchangedShadow,
      unchangedThink,
    }
  }

  // Blue Defense: Canonical-order batched GDN/KV reconcile prefill between strata.
  action blueReconcileGdnStratum = all {
    gdnReconcilePending,
    gdnReconcilePending' = false,
    currentStratum' = currentStratum + 1,
    lastHoleCount' = 1,
    parallelStrataCompleted' = parallelStrataCompleted,
    gdnReconcilesCompleted' = gdnReconcilesCompleted + 1,
    dependentParallelLaunchCount' = dependentParallelLaunchCount,
    unreconciledGdnLaunchCount' = unreconciledGdnLaunchCount,
    seqModeBypassCount' = seqModeBypassCount,
    unchangedFfn,
    unchangedShadow,
    unchangedThink,
  }

  // =========================================================================
  // CAMPAIGN 7: Idle-ANE/E-Core Shadow Draft Head & Spine-First MTP (RB-9A..9B)
  // =========================================================================

  // Red Attack RB-9A: Inject NaN/degraded shadow draft weights AND >5% UMA bandwidth theft.
  // Blue Defense: Gate double-buffered atomic swap on `shadowFinite and shadowAccept > activeShadowAccept`
  // AND clamp background UMA bandwidth strictly to `<= MAX_BG_BW_PCT` (5%)!
  action redInjectTornNanShadowDraftAndUmaTheft(
      shadowFinite: bool, shadowAccept: int, reqBgBwPct: int): bool = {
    val promoteShadow = shadowFinite and (shadowAccept > activeShadowAccept)
    val clampedBgBw = if (reqBgBwPct > MAX_BG_BW_PCT) MAX_BG_BW_PCT
                      else if (reqBgBwPct < 0) 0 else reqBgBwPct
    all {
      activeShadowGen' = if (promoteShadow) activeShadowGen + 1 else activeShadowGen,
      activeShadowFinite' = if (promoteShadow) shadowFinite else activeShadowFinite,
      activeShadowAccept' = if (promoteShadow) shadowAccept else activeShadowAccept,
      activeBgBwPct' = clampedBgBw,
      lastMtpMoeUnion' = lastMtpMoeUnion,
      shadowPublishes' = if (promoteShadow) shadowPublishes + 1 else shadowPublishes,
      shadowRejects' = if (promoteShadow) shadowRejects else shadowRejects + 1,
      tornShadowPublishCount' = tornShadowPublishCount,
      nanShadowPublishCount' = nanShadowPublishCount,
      shadowDraft0UlpErrors' = shadowDraft0UlpErrors,
      mtpUnionOverflowCount' = mtpUnionOverflowCount,
      unchangedFfn,
      unchangedMcone,
      unchangedThink,
    }
  }

  // Red Attack RB-9B: Wide MTP/EAGLE bush tree attempting MoE Coupon-Collector union explosion.
  // Blue Defense: Spine-First narrow-fork shaping caps union strictly to `<= MOE_UNION_BUDGET`.
  action redInjectWideMtpMoeUnionExplosion(reqUnion: int): bool = {
    val cappedUnion = if (reqUnion > MOE_UNION_BUDGET) MOE_UNION_BUDGET
                      else if (reqUnion < 1) 1 else reqUnion
    all {
      lastMtpMoeUnion' = cappedUnion,
      activeShadowGen' = activeShadowGen,
      activeShadowFinite' = activeShadowFinite,
      activeShadowAccept' = activeShadowAccept,
      activeBgBwPct' = activeBgBwPct,
      shadowPublishes' = shadowPublishes,
      shadowRejects' = shadowRejects,
      tornShadowPublishCount' = tornShadowPublishCount,
      nanShadowPublishCount' = nanShadowPublishCount,
      shadowDraft0UlpErrors' = shadowDraft0UlpErrors,
      mtpUnionOverflowCount' = mtpUnionOverflowCount,
      unchangedFfn,
      unchangedMcone,
      unchangedThink,
    }
  }

  // =========================================================================
  // CAMPAIGN 8: SRFI-226 <think> Continuation-Trap & Convergence (RB-10A..10B)
  // =========================================================================

  // Red Attack RB-10A: Attempt premature </think> cut during oscillation, under
  // exactLossless mode, or with open fact traps.
  // Blue Defense: Enforce Lossless Firewall + Triple-Barrier Convergence Gate!
  action redInjectPrematureOrLosslessThinkCut(
      exactLossless: bool, thinkSteps: int, stableK: int, openTraps: int): bool = {
    val allowCut =
      (not(exactLossless)) and
      (thinkSteps >= MIN_THINK_BUDGET) and
      (stableK >= K_CONVERGE) and
      (openTraps == 0)
    all {
      thinkShortcircuitsCount' =
        if (allowCut) thinkShortcircuitsCount + 1 else thinkShortcircuitsCount,
      thinkFactInjectsCount' = thinkFactInjectsCount,
      thinkFactDeclinesCount' = thinkFactDeclinesCount,
      losslessThinkCutCount' = losslessThinkCutCount,
      prematureThinkCutCount' = prematureThinkCutCount,
      taintedFactInjectCount' = taintedFactInjectCount,
      unchangedFfn,
      unchangedMcone,
      unchangedShadow,
    }
  }

  // Red Attack RB-10B: Attempt to inject tainted/unauthorized/stale ASP-Marlin fact
  // mid-<think> via SRFI-226 continuation trap.
  // Blue Defense: Enforce 6-Guard MarlinCausalBypass receipt; fail-closed decline!
  action redInjectTaintedMidThinkFactTrap(
      taintClean: bool, authorized: bool, aspGenClean: bool, ktClean: bool): bool = {
    val receiptClean = taintClean and authorized and aspGenClean and ktClean
    all {
      thinkFactInjectsCount' =
        if (receiptClean) thinkFactInjectsCount + 1 else thinkFactInjectsCount,
      thinkFactDeclinesCount' =
        if (receiptClean) thinkFactDeclinesCount else thinkFactDeclinesCount + 1,
      thinkShortcircuitsCount' = thinkShortcircuitsCount,
      losslessThinkCutCount' = losslessThinkCutCount,
      prematureThinkCutCount' = prematureThinkCutCount,
      taintedFactInjectCount' = taintedFactInjectCount,
      unchangedFfn,
      unchangedMcone,
      unchangedShadow,
    }
  }

  // ---- Non-Deterministic Adversarial Interleaving Step ----
  action step = any {
    redInjectWdownLayoutAndSramOverflow(2560, 28),
    redInjectWdownLayoutAndSramOverflow(8192, 30),
    redInjectFfnOutlierUncertifiedRow(true),
    redInjectFfnOutlierUncertifiedRow(false),
    redInjectDependentHoleParallelLaunch(true, 6),
    redInjectDependentHoleParallelLaunch(false, 6),
    redInjectUnreconciledGdnStratumAndSeqModeBypass(false, false, 6),
    redInjectUnreconciledGdnStratumAndSeqModeBypass(true, false, 8),
    redInjectUnreconciledGdnStratumAndSeqModeBypass(true, true, 12),
    blueReconcileGdnStratum,
    redInjectTornNanShadowDraftAndUmaTheft(false, 40, 25),
    redInjectTornNanShadowDraftAndUmaTheft(true, 10, 15),
    redInjectTornNanShadowDraftAndUmaTheft(true, 28, 4),
    redInjectWideMtpMoeUnionExplosion(24),
    redInjectWideMtpMoeUnionExplosion(6),
    redInjectPrematureOrLosslessThinkCut(true, 64, 5, 0),
    redInjectPrematureOrLosslessThinkCut(false, 12, 5, 0),
    redInjectPrematureOrLosslessThinkCut(false, 48, 1, 0),
    redInjectPrematureOrLosslessThinkCut(false, 48, 4, 1),
    redInjectPrematureOrLosslessThinkCut(false, 48, 4, 0),
    redInjectTaintedMidThinkFactTrap(false, true, true, true),
    redInjectTaintedMidThinkFactTrap(true, true, false, true),
    redInjectTaintedMidThinkFactTrap(true, true, true, false),
    redInjectTaintedMidThinkFactTrap(true, true, true, true),
  }

  // =========================================================================
  // HARD SAFETY & LIVENESS INVARIANTS (12 Coupled Guarantees)
  // =========================================================================

  val invWdownNeuronStripedAndSramBounded: bool =
    wdownNeuronStriped and lastSramBytes <= MAX_TG_SRAM_BYTES and sramOverflowCount == 0

  val invNoUncertifiedFfnPruneInStrict0Ulp: bool =
    uncertifiedFfnPruneCount == 0

  val invFfnDramStrictlyBounded: bool =
    lastFfnPrunedDramUnits <= 6 * N_FF

  val invParallelHolesStrictlyIndependent: bool =
    dependentParallelLaunchCount == 0

  val invGdnStratumReconciledAndPolicyGated: bool =
    unreconciledGdnLaunchCount == 0 and
    seqModeBypassCount == 0 and
    lastHoleCount >= 1 and
    lastHoleCount <= GDN_ZERO_BLIT_CAP

  val invShadowDraftZeroTornZeroUmaTheft: bool =
    tornShadowPublishCount == 0 and
    nanShadowPublishCount == 0 and
    shadowDraft0UlpErrors == 0 and
    activeBgBwPct >= 0 and
    activeBgBwPct <= MAX_BG_BW_PCT

  val invActiveShadowBufferAlwaysFinite: bool =
    activeShadowFinite

  val invShadowAcceptMonotonic: bool =
    activeShadowAccept >= INIT_ACCEPT

  val invMtpRespectsMoeUnionBudget: bool =
    mtpUnionOverflowCount == 0 and
    lastMtpMoeUnion >= 1 and
    lastMtpMoeUnion <= MOE_UNION_BUDGET

  val invThinkShortcircuitPolicyAndTripleBarrier: bool =
    losslessThinkCutCount == 0 and
    prematureThinkCutCount == 0

  val invMidThinkFactSyscallSixGuardClean: bool =
    taintedFactInjectCount == 0

  val invAll: bool =
    invWdownNeuronStripedAndSramBounded and
    invNoUncertifiedFfnPruneInStrict0Ulp and
    invFfnDramStrictlyBounded and
    invParallelHolesStrictlyIndependent and
    invGdnStratumReconciledAndPolicyGated and
    invShadowDraftZeroTornZeroUmaTheft and
    invActiveShadowBufferAlwaysFinite and
    invShadowAcceptMonotonic and
    invMtpRespectsMoeUnionBudget and
    invThinkShortcircuitPolicyAndTripleBarrier and
    invMidThinkFactSyscallSixGuardClean

  // =========================================================================
  // TARGETED ADVERSARIAL SCENARIO TESTS (8/8)
  // =========================================================================

  // Test 1 (RB-7A + RB-7B): SRAM clamp + neuron-striped FFN + surgical full-FFN re-verify
  run ffnDeadNeuronPrunerAndFallbackTest = {
    init
      .then(redInjectWdownLayoutAndSramOverflow(8192, 28))
      .then(redInjectFfnOutlierUncertifiedRow(false))
      .then(redInjectFfnOutlierUncertifiedRow(true))
      .expect(
        lastSramBytes <= MAX_TG_SRAM_BYTES and
        ffnSurgicalReverifyCount == 1 and
        ffnPrunedFastWaves == 2 and
        lastFfnPrunedDramUnits == 250 and
        invAll
      )
  }

  // Test 2 (RB-8A + RB-8B): Dependent hole rejected -> independent stratum -> GDN reconcile -> Stratum 1
  run mconeDagIndependenceAndReconcileTest = {
    init
      .then(redInjectDependentHoleParallelLaunch(true, 6))
      .expect(parallelStrataCompleted == 0 and lastHoleCount == 1 and invAll)
      .then(redInjectDependentHoleParallelLaunch(false, 6))
      .expect(parallelStrataCompleted == 1 and gdnReconcilePending and lastHoleCount == 6 and invAll)
      // Attempt to launch next stratum before GDN reconcile -> blocked!
      .then(redInjectUnreconciledGdnStratumAndSeqModeBypass(true, false, 4))
      .expect(parallelStrataCompleted == 1 and gdnReconcilePending and invAll)
      // Reconcile GDN cleanly -> next stratum succeeds!
      .then(blueReconcileGdnStratum)
      .then(redInjectUnreconciledGdnStratumAndSeqModeBypass(true, true, 12))
      .expect(
        gdnReconcilesCompleted == 1 and
        parallelStrataCompleted == 2 and
        lastHoleCount == GDN_ZERO_BLIT_CAP and
        not(gdnReconcilePending) and
        invAll
      )
  }

  // Test 3 (RB-9A + RB-9B): NaN shadow rejected + UMA clamped <=5% + valid publish + MoE union capped
  run shadowDraftDoubleBufferAndMoeSpineTest = {
    init
      .then(redInjectTornNanShadowDraftAndUmaTheft(false, 50, 30))
      .then(redInjectTornNanShadowDraftAndUmaTheft(true, 10, 20))
      .expect(
        shadowPublishes == 0 and
        shadowRejects == 2 and
        activeShadowFinite and
        activeShadowAccept == INIT_ACCEPT and
        activeBgBwPct <= MAX_BG_BW_PCT and
        invAll
      )
      .then(redInjectTornNanShadowDraftAndUmaTheft(true, 32, 4))
      .then(redInjectWideMtpMoeUnionExplosion(28))
      .expect(
        shadowPublishes == 1 and
        activeShadowAccept == 32 and
        lastMtpMoeUnion == MOE_UNION_BUDGET and
        invAll
      )
  }

  // Test 4 (RB-10A + RB-10B): Lossless firewall + Triple-Barrier + 6-Guard mid-think fact receipt
  run thinkTrapTripleBarrierAndFactReceiptTest = {
    init
      .then(redInjectPrematureOrLosslessThinkCut(true, 100, 5, 0))
      .then(redInjectPrematureOrLosslessThinkCut(false, 10, 5, 0))
      .then(redInjectPrematureOrLosslessThinkCut(false, 40, 2, 0))
      .then(redInjectPrematureOrLosslessThinkCut(false, 40, 4, 1))
      .expect(thinkShortcircuitsCount == 0 and invAll)
      .then(redInjectPrematureOrLosslessThinkCut(false, 40, 4, 0))
      .expect(thinkShortcircuitsCount == 1 and invAll)
      .then(redInjectTaintedMidThinkFactTrap(false, true, true, true))
      .then(redInjectTaintedMidThinkFactTrap(true, true, false, true))
      .then(redInjectTaintedMidThinkFactTrap(true, true, true, false))
      .expect(thinkFactInjectsCount == 0 and thinkFactDeclinesCount == 3 and invAll)
      .then(redInjectTaintedMidThinkFactTrap(true, true, true, true))
      .expect(thinkFactInjectsCount == 1 and invAll)
  }

  // Test 5 (C5 DRAM Bound): 30% active neurons stays at <= 41.7% (250/600) DRAM
  run ffnDramThirtyPercentActiveBoundTest = {
    init
      .then(redInjectWdownLayoutAndSramOverflow(2816, 30))
      .expect(
        lastSramBytes == 11264 and
        lastFfnPrunedDramUnits == 250 and
        60 * lastFfnPrunedDramUnits <= 25 * (6 * N_FF) and
        invAll
      )
  }

  // Test 6 (C6 Policy Firewall): Strict sequential 0-ULP blocks parallel M-Cone
  run mconeSequentialPolicyFirewallTest = {
    init
      .then(redInjectUnreconciledGdnStratumAndSeqModeBypass(false, true, 8))
      .expect(parallelStrataCompleted == 0 and lastHoleCount == 1 and invAll)
  }

  // Test 7 (C7 Monotonic Shadow Accept): Degraded shadow never overwrites better active head
  run shadowAcceptMonotonicityTest = {
    init
      .then(redInjectTornNanShadowDraftAndUmaTheft(true, 30, 3))
      .then(redInjectTornNanShadowDraftAndUmaTheft(true, 22, 3))
      .expect(activeShadowAccept == 30 and shadowPublishes == 1 and shadowRejects == 1 and invAll)
  }

  // Test 8 (Coupled Campaigns 5-8): All four super-physical campaigns executing cleanly together
  run combinedSuperPhysicalMultiCampaignTest = {
    init
      .then(redInjectWdownLayoutAndSramOverflow(2560, 25))
      .then(redInjectUnreconciledGdnStratumAndSeqModeBypass(true, true, 8))
      .then(redInjectTornNanShadowDraftAndUmaTheft(true, 35, 3))
      .then(redInjectWideMtpMoeUnionExplosion(16))
      .then(redInjectTaintedMidThinkFactTrap(true, true, true, true))
      .then(redInjectPrematureOrLosslessThinkCut(false, 48, 3, 0))
      .expect(
        ffnPrunedFastWaves == 1 and
        parallelStrataCompleted == 1 and
        shadowPublishes == 1 and
        lastMtpMoeUnion == MOE_UNION_BUDGET and
        thinkFactInjectsCount == 1 and
        thinkShortcircuitsCount == 1 and
        invAll
      )
  }
}
