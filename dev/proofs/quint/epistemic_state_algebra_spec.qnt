// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint adversarial model for Epistemic State Algebra:
//   - Two-bit conditional superposition monotonicity and rewind fencing
//   - PosBool JTMS bounded epsilon-drift demand repair (`driftAccBp <= tauSafeBp`)
//   - Associative right-affine GDN operator monoid with epoch fencing
//   - Strict sub-eight-percent AST Def-Use selective bridge refresh gate
//   - Exact-once atomic shutdown freezing all mutations

module epistemic_state_algebra_spec {
  pure val STATE_ABSENT: int = 0
  pure val STATE_CONDITIONAL: int = 1
  pure val STATE_REFUTED: int = 2
  pure val STATE_PROVED: int = 3
  pure val TAU_SAFE_BP: int = 500
  pure val MAX_LANES: int = 8

  var closed: bool
  var repairEpoch: int
  var driftAccBp: int
  var laneState: int -> int
  var opScaleM: int -> int
  var opShiftD: int -> int
  var opEpoch: int -> int
  var opValid: int -> bool

  // Safety violation counters (MUST remain 0 across all traces)
  var illegalFlipViolations: int
  var driftCeilingViolations: int
  var staleComposeViolations: int
  var bridgeBudgetViolations: int
  var postCloseMutationViolations: int
  var assocViolations: int

  // Operational counters
  var monotonicBlocks: int
  var repairsTriggered: int
  var affineCompositions: int
  var staleOpBlocks: int
  var bridgeHits: int
  var bridgeBlocks: int
  var avoidedTokensTotal: int

  pure def superpositionAdmissible(cur: int, nxt: int): bool =
    if (cur == STATE_ABSENT)
      (nxt == STATE_CONDITIONAL or nxt == STATE_REFUTED or nxt == STATE_PROVED or nxt == STATE_ABSENT)
    else if (cur == STATE_CONDITIONAL)
      (nxt == STATE_CONDITIONAL or nxt == STATE_REFUTED or nxt == STATE_PROVED)
    else
      cur == nxt

  pure def applyAffine(s: int, m: int, d: int): int = s * m + d
  pure def composeScale(scaleA: int, scaleB: int): int = scaleA * scaleB
  pure def composeShift(shiftA: int, scaleB: int, shiftB: int): int = shiftA * scaleB + shiftB

  action init = all {
    closed' = false,
    repairEpoch' = 1,
    driftAccBp' = 0,
    laneState' = 0.to(MAX_LANES - 1).mapBy(_ => STATE_ABSENT),
    opScaleM' = 0.to(3).mapBy(_ => 1),
    opShiftD' = 0.to(3).mapBy(_ => 0),
    opEpoch' = 0.to(3).mapBy(_ => 1),
    opValid' = 0.to(3).mapBy(_ => true),
    illegalFlipViolations' = 0,
    driftCeilingViolations' = 0,
    staleComposeViolations' = 0,
    bridgeBudgetViolations' = 0,
    postCloseMutationViolations' = 0,
    assocViolations' = 0,
    monotonicBlocks' = 0,
    repairsTriggered' = 0,
    affineCompositions' = 0,
    staleOpBlocks' = 0,
    bridgeHits' = 0,
    bridgeBlocks' = 0,
    avoidedTokensTotal' = 0
  }

  action stepSuperpose(lane: int, nxt: int): bool =
    if (closed) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks + 1,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    } else if (superpositionAdmissible(laneState.get(lane), nxt)) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState.set(lane, nxt),
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' =
        if ((laneState.get(lane) == STATE_REFUTED and nxt == STATE_PROVED) or
            (laneState.get(lane) == STATE_PROVED and nxt == STATE_REFUTED))
          illegalFlipViolations + 1
        else illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    } else all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks + 1,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    }

  action stepDriftUpdate(deltaBp: int): bool =
    if (closed) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    } else {
      val cand = driftAccBp + deltaBp
      val triggered = cand > TAU_SAFE_BP
      val nextDrift = if (triggered) 0 else cand
      all {
        closed' = closed,
        repairEpoch' = if (triggered) repairEpoch + 1 else repairEpoch,
        driftAccBp' = nextDrift,
        laneState' = laneState,
        opScaleM' = opScaleM,
        opShiftD' = opShiftD,
        opEpoch' = opEpoch,
        opValid' = opValid,
        illegalFlipViolations' = illegalFlipViolations,
        driftCeilingViolations' = if (nextDrift > TAU_SAFE_BP) driftCeilingViolations + 1 else driftCeilingViolations,
        staleComposeViolations' = staleComposeViolations,
        bridgeBudgetViolations' = bridgeBudgetViolations,
        postCloseMutationViolations' = postCloseMutationViolations,
        assocViolations' = assocViolations,
        monotonicBlocks' = monotonicBlocks,
        repairsTriggered' = if (triggered) repairsTriggered + 1 else repairsTriggered,
        affineCompositions' = affineCompositions,
        staleOpBlocks' = staleOpBlocks,
        bridgeHits' = bridgeHits,
        bridgeBlocks' = bridgeBlocks,
        avoidedTokensTotal' = avoidedTokensTotal
      }
    }

  action stepRegisterAffine(slot: int, m: int, d: int): bool =
    if (closed) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks + 1,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    } else all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM.set(slot, m),
      opShiftD' = opShiftD.set(slot, d),
      opEpoch' = opEpoch.set(slot, repairEpoch),
      opValid' = opValid.set(slot, true),
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    }

  action stepComposeAffine(slotA: int, slotB: int, dstSlot: int, seedState: int): bool =
    if (closed or not(opValid.get(slotA)) or not(opValid.get(slotB)) or
        opEpoch.get(slotA) != repairEpoch or opEpoch.get(slotB) != repairEpoch) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks + 1,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    } else {
      val scaleA = opScaleM.get(slotA)
      val shiftA = opShiftD.get(slotA)
      val scaleB = opScaleM.get(slotB)
      val shiftB = opShiftD.get(slotB)
      val mc = composeScale(scaleA, scaleB)
      val dc = composeShift(shiftA, scaleB, shiftB)
      val lhs = applyAffine(applyAffine(seedState, scaleA, shiftA), scaleB, shiftB)
      val rhs = applyAffine(seedState, mc, dc)
      all {
        closed' = closed,
        repairEpoch' = repairEpoch,
        driftAccBp' = driftAccBp,
        laneState' = laneState,
        opScaleM' = opScaleM.set(dstSlot, mc),
        opShiftD' = opShiftD.set(dstSlot, dc),
        opEpoch' = opEpoch.set(dstSlot, repairEpoch),
        opValid' = opValid.set(dstSlot, true),
        illegalFlipViolations' = illegalFlipViolations,
        driftCeilingViolations' = driftCeilingViolations,
        staleComposeViolations' =
          if (opEpoch.get(slotA) != repairEpoch or opEpoch.get(slotB) != repairEpoch)
            staleComposeViolations + 1 else staleComposeViolations,
        bridgeBudgetViolations' = bridgeBudgetViolations,
        postCloseMutationViolations' = postCloseMutationViolations,
        assocViolations' = if (lhs != rhs) assocViolations + 1 else assocViolations,
        monotonicBlocks' = monotonicBlocks,
        repairsTriggered' = repairsTriggered,
        affineCompositions' = affineCompositions + 1,
        staleOpBlocks' = staleOpBlocks,
        bridgeHits' = bridgeHits,
        bridgeBlocks' = bridgeBlocks,
        avoidedTokensTotal' = avoidedTokensTotal
      }
    }

  action stepCertifyBridge(totalTok: int, bridgeTok: int): bool =
    if (closed or totalTok <= 0 or bridgeTok < 0 or bridgeTok * 100 >= totalTok * 8) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks + 1,
      avoidedTokensTotal' = avoidedTokensTotal
    } else all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' =
        if (bridgeTok * 100 >= totalTok * 8 or totalTok <= bridgeTok)
          bridgeBudgetViolations + 1 else bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits + 1,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal + (totalTok - bridgeTok)
    }

  action stepRewindEpoch =
    if (closed) all {
      closed' = closed,
      repairEpoch' = repairEpoch,
      driftAccBp' = driftAccBp,
      laneState' = laneState,
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    } else all {
      closed' = closed,
      repairEpoch' = repairEpoch + 1,
      driftAccBp' = 0,
      laneState' = 0.to(MAX_LANES - 1).mapBy(_ => STATE_ABSENT),
      opScaleM' = opScaleM,
      opShiftD' = opShiftD,
      opEpoch' = opEpoch,
      opValid' = opValid,
      illegalFlipViolations' = illegalFlipViolations,
      driftCeilingViolations' = driftCeilingViolations,
      staleComposeViolations' = staleComposeViolations,
      bridgeBudgetViolations' = bridgeBudgetViolations,
      postCloseMutationViolations' = postCloseMutationViolations,
      assocViolations' = assocViolations,
      monotonicBlocks' = monotonicBlocks,
      repairsTriggered' = repairsTriggered,
      affineCompositions' = affineCompositions,
      staleOpBlocks' = staleOpBlocks,
      bridgeHits' = bridgeHits,
      bridgeBlocks' = bridgeBlocks,
      avoidedTokensTotal' = avoidedTokensTotal
    }

  action stepClose = all {
    closed' = true,
    repairEpoch' = repairEpoch,
    driftAccBp' = driftAccBp,
    laneState' = laneState,
    opScaleM' = opScaleM,
    opShiftD' = opShiftD,
    opEpoch' = opEpoch,
    opValid' = opValid,
    illegalFlipViolations' = illegalFlipViolations,
    driftCeilingViolations' = driftCeilingViolations,
    staleComposeViolations' = staleComposeViolations,
    bridgeBudgetViolations' = bridgeBudgetViolations,
    postCloseMutationViolations' = postCloseMutationViolations,
    assocViolations' = assocViolations,
    monotonicBlocks' = monotonicBlocks,
    repairsTriggered' = repairsTriggered,
    affineCompositions' = affineCompositions,
    staleOpBlocks' = staleOpBlocks,
    bridgeHits' = bridgeHits,
    bridgeBlocks' = bridgeBlocks,
    avoidedTokensTotal' = avoidedTokensTotal
  }

  action step = any {
    nondet lane = 0.to(MAX_LANES - 1).oneOf()
    nondet nxt = Set(STATE_ABSENT, STATE_CONDITIONAL, STATE_REFUTED, STATE_PROVED).oneOf()
    stepSuperpose(lane, nxt),

    nondet dBp = Set(25, 120, 260, 450, 600).oneOf()
    stepDriftUpdate(dBp),

    nondet slot = 0.to(3).oneOf()
    nondet m = Set(-2, 1, 2, 3).oneOf()
    nondet d = Set(-5, 0, 1, 5, 7).oneOf()
    stepRegisterAffine(slot, m, d),

    nondet sA = 0.to(3).oneOf()
    nondet sB = 0.to(3).oneOf()
    nondet dst = 0.to(3).oneOf()
    nondet seed = Set(-3, 0, 4, 11).oneOf()
    stepComposeAffine(sA, sB, dst, seed),

    nondet totalTok = Set(100, 1000, 4096).oneOf()
    nondet bridgeTok = Set(4, 7, 8, 50, 80, 320, 400).oneOf()
    stepCertifyBridge(totalTok, bridgeTok),

    stepRewindEpoch,
    stepClose
  }

  val invAll: bool = all {
    repairEpoch >= 1,
    driftAccBp >= 0,
    driftAccBp <= TAU_SAFE_BP,
    illegalFlipViolations == 0,
    driftCeilingViolations == 0,
    staleComposeViolations == 0,
    bridgeBudgetViolations == 0,
    postCloseMutationViolations == 0,
    assocViolations == 0,
    avoidedTokensTotal >= 0
  }

  run adversarialSuperpositionAndStaleFenceTest = {
    init
      .then(stepSuperpose(0, STATE_CONDITIONAL))
      .then(stepSuperpose(0, STATE_REFUTED))
      .then(stepSuperpose(0, STATE_PROVED))
      .then(stepRegisterAffine(0, 2, 1))
      .then(stepRegisterAffine(1, 3, 5))
      .then(stepComposeAffine(0, 1, 2, 7))
      .then(stepDriftUpdate(350))
      .then(stepDriftUpdate(250))
      .then(stepComposeAffine(0, 1, 3, 7))
      .then(stepCertifyBridge(1000, 70))
      .then(stepCertifyBridge(1000, 80))
      .then(stepClose)
      .then(stepComposeAffine(0, 1, 2, 7))
      .expect(all {
        invAll,
        laneState.get(0) == STATE_REFUTED,
        monotonicBlocks == 1,
        repairsTriggered == 1,
        repairEpoch == 2,
        driftAccBp == 0,
        affineCompositions == 1,
        staleOpBlocks == 2,
        bridgeHits == 1,
        bridgeBlocks == 1,
        avoidedTokensTotal == 930
      })
  }

  run surgicalRewindAllowsFreshSuperpositionTest = {
    init
      .then(stepSuperpose(2, STATE_PROVED))
      .then(stepSuperpose(2, STATE_REFUTED))
      .then(stepRewindEpoch)
      .then(stepSuperpose(2, STATE_REFUTED))
      .expect(all {
        invAll,
        monotonicBlocks == 1,
        repairEpoch == 2,
        laneState.get(2) == STATE_REFUTED
      })
  }
}
