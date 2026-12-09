// Ceiling XL: Proto-Ascent-TC Dynamic Prototype DSL, 60-bit Interned Slot-Shape Slab,
// Split-Merkle 4-State Footprint Decay & 4-Gate Meta-Compiler Model
// (`dev/proofs/quint/proto_ascent_tc_dynamic_prototype_spec.qnt`).

module proto_ascent_tc_dynamic_prototype_spec {

  // State machine variables
  var epoch: int
  var internedSlots: int          // 16-bit interned slot-symbol count (grows dynamically)
  var entityMaskPop: int          // slots present in active entity
  var queryMaskPop: int           // slots required by active rule (queryMaskPop <= entityMaskPop when matched)
  var bloomFalseNeg: int          // MUST stay 0

  // Split-Merkle 4-state footprint (`0=SEALED_LIVE, 1=SUSPECT_DRIFT, 2=STALE_REPLAYABLE, 3=DELTA_WITNESS`)
  var evFootprintState: int
  var evActiveRank: int
  var evCredenceBp: int
  var deltaWitnessPinned: bool
  var deltaGradientBp: int

  // Dual-decay Protocol Prototype
  var protoCredenceBp: int
  var protoMinObservedBp: int     // tracks monotonicity across replays & code edits
  var zeroLlmReprobes: int

  // 4-Gate Meta-Compiler & Probationary Rule Registry
  var admittedSensorHeads: int    // MUST stay 0
  var admittedUnstratified: int   // MUST stay 0
  var admittedUnbounded: int      // MUST stay 0
  var admittedRegressions: int    // MUST stay 0

  // Probationary rule lifecycle (`0=none, 1=quarantined, 2=activePersistent, 3=excisedZeroByte`)
  var ruleState: int
  var ruleProposer: int
  var ruleEndorser: int
  var ruleConfirmations: int
  var ruleRefutations: int
  var ruleIdleEpochs: int
  var ruleActiveBytes: int

  action init = all {
    epoch' = 1,
    internedSlots' = 4,
    entityMaskPop' = 4,
    queryMaskPop' = 3,
    bloomFalseNeg' = 0,
    evFootprintState' = 0,
    evActiveRank' = 3,
    evCredenceBp' = 9800,
    deltaWitnessPinned' = false,
    deltaGradientBp' = 2150,
    protoCredenceBp' = 9000,
    protoMinObservedBp' = 9000,
    zeroLlmReprobes' = 0,
    admittedSensorHeads' = 0,
    admittedUnstratified' = 0,
    admittedUnbounded' = 0,
    admittedRegressions' = 0,
    ruleState' = 0,
    ruleProposer' = 0,
    ruleEndorser' = 0,
    ruleConfirmations' = 0,
    ruleRefutations' = 0,
    ruleIdleEpochs' = 0,
    ruleActiveBytes' = 0,
  }

  // Action 1: Dynamic schema evolution — agent appends a new metric slot (e.g., reg_spills)
  action extendDynamicSlot = all {
    internedSlots < 60,
    internedSlots' = internedSlots + 1,
    entityMaskPop' = entityMaskPop + 1,
    bloomFalseNeg' = bloomFalseNeg, // Row polymorphism preserves existing matches: 0 false negs
    epoch' = epoch,
    queryMaskPop' = queryMaskPop,
    evFootprintState' = evFootprintState,
    evActiveRank' = evActiveRank,
    evCredenceBp' = evCredenceBp,
    deltaWitnessPinned' = deltaWitnessPinned,
    deltaGradientBp' = deltaGradientBp,
    protoCredenceBp' = protoCredenceBp,
    protoMinObservedBp' = protoMinObservedBp,
    zeroLlmReprobes' = zeroLlmReprobes,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleState' = ruleState,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleRefutations' = ruleRefutations,
    ruleIdleEpochs' = ruleIdleEpochs,
    ruleActiveBytes' = ruleActiveBytes,
  }

  // Action 2: Orthogonal file edit (keeps SEALED_LIVE, advances epoch, protocol untouched)
  action orthogonalEdit = all {
    epoch < 20,
    epoch' = epoch + 1,
    // State evidence stays SEALED_LIVE if already live
    evFootprintState' = evFootprintState,
    evActiveRank' = evActiveRank,
    evCredenceBp' = evCredenceBp,
    ruleIdleEpochs' = if (ruleState == 1) ruleIdleEpochs + 1 else ruleIdleEpochs,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    deltaWitnessPinned' = deltaWitnessPinned,
    deltaGradientBp' = deltaGradientBp,
    protoCredenceBp' = protoCredenceBp,
    protoMinObservedBp' = protoMinObservedBp,
    zeroLlmReprobes' = zeroLlmReprobes,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleState' = ruleState,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleRefutations' = ruleRefutations,
    ruleActiveBytes' = ruleActiveBytes,
  }

  // Action 3: Implementation body drift (H_spine intact, H_dirty changed -> SUSPECT_DRIFT)
  action bodyDriftEdit = all {
    epoch < 20,
    evFootprintState == 0,
    epoch' = epoch + 1,
    evFootprintState' = 1,
    evActiveRank' = 0,
    evCredenceBp' = if (evCredenceBp > 7499) 7499 else evCredenceBp,
    // Protocol Prototype does NOT decay on code edit!
    protoCredenceBp' = protoCredenceBp,
    protoMinObservedBp' = protoMinObservedBp,
    ruleIdleEpochs' = if (ruleState == 1) ruleIdleEpochs + 1 else ruleIdleEpochs,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    deltaWitnessPinned' = deltaWitnessPinned,
    deltaGradientBp' = deltaGradientBp,
    zeroLlmReprobes' = zeroLlmReprobes,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleState' = ruleState,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleRefutations' = ruleRefutations,
    ruleActiveBytes' = ruleActiveBytes,
  }

  // Action 4: Spine break (H_spine changed -> STALE_REPLAYABLE)
  action spineBreakEdit = all {
    epoch < 20,
    evFootprintState <= 1,
    epoch' = epoch + 1,
    evFootprintState' = 2,
    evActiveRank' = 0,
    evCredenceBp' = 0,
    protoCredenceBp' = protoCredenceBp,
    protoMinObservedBp' = protoMinObservedBp,
    ruleIdleEpochs' = if (ruleState == 1) ruleIdleEpochs + 1 else ruleIdleEpochs,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    deltaWitnessPinned' = deltaWitnessPinned,
    deltaGradientBp' = deltaGradientBp,
    zeroLlmReprobes' = zeroLlmReprobes,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleState' = ruleState,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleRefutations' = ruleRefutations,
    ruleActiveBytes' = ruleActiveBytes,
  }

  // Action 5: Zero-LLM CLI re-probe succeeds (Re-Seal -> SEALED_LIVE, Protocol credence rises)
  action zeroLlmCliReprobePass = all {
    evFootprintState == 1 or evFootprintState == 2,
    evFootprintState' = 0,
    evActiveRank' = 3,
    evCredenceBp' = 9800,
    deltaWitnessPinned' = false,
    deltaGradientBp' = 1200,
    protoCredenceBp' = if (protoCredenceBp + 150 <= 10000) protoCredenceBp + 150 else 10000,
    protoMinObservedBp' = protoMinObservedBp,
    zeroLlmReprobes' = zeroLlmReprobes + 1,
    epoch' = epoch,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleState' = ruleState,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleRefutations' = ruleRefutations,
    ruleIdleEpochs' = ruleIdleEpochs,
    ruleActiveBytes' = ruleActiveBytes,
  }

  // Action 6: Zero-LLM CLI re-probe detects regression -> DELTA_WITNESS culprit pinned!
  action zeroLlmCliReprobeRegression = all {
    evFootprintState == 1 or evFootprintState == 2,
    evFootprintState' = 3,
    evActiveRank' = 0,
    evCredenceBp' = 0,
    deltaWitnessPinned' = true,
    deltaGradientBp' = -10260,
    protoCredenceBp' = if (protoCredenceBp + 100 <= 10000) protoCredenceBp + 100 else 10000,
    protoMinObservedBp' = protoMinObservedBp,
    zeroLlmReprobes' = zeroLlmReprobes + 1,
    epoch' = epoch,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleState' = ruleState,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleRefutations' = ruleRefutations,
    ruleIdleEpochs' = ruleIdleEpochs,
    ruleActiveBytes' = ruleActiveBytes,
  }

  // Action 7: Attempt to admit a dynamic LLM rule through all 4 static meta-compiler gates
  action submitDynamicRule(isSensorHead: bool, isStratified: bool, isBounded: bool, falsePrunings: int): bool = {
    val admitted = (not(isSensorHead)) and isStratified and isBounded and (falsePrunings == 0)
    all {
      ruleState == 0 or ruleState == 3,
      ruleState' = if (admitted) 1 else ruleState,
      ruleProposer' = if (admitted) 1 else ruleProposer,
      ruleEndorser' = if (admitted) 1 else ruleEndorser,
      ruleConfirmations' = if (admitted) 0 else ruleConfirmations,
      ruleRefutations' = if (admitted) 0 else ruleRefutations,
      ruleIdleEpochs' = if (admitted) 0 else ruleIdleEpochs,
      ruleActiveBytes' = if (admitted) 256 else ruleActiveBytes,
      admittedSensorHeads' = if (admitted and isSensorHead) admittedSensorHeads + 1 else admittedSensorHeads,
      admittedUnstratified' = if (admitted and not(isStratified)) admittedUnstratified + 1 else admittedUnstratified,
      admittedUnbounded' = if (admitted and not(isBounded)) admittedUnbounded + 1 else admittedUnbounded,
      admittedRegressions' = if (admitted and falsePrunings > 0) admittedRegressions + 1 else admittedRegressions,
      epoch' = epoch,
      internedSlots' = internedSlots,
      entityMaskPop' = entityMaskPop,
      queryMaskPop' = queryMaskPop,
      bloomFalseNeg' = bloomFalseNeg,
      evFootprintState' = evFootprintState,
      evActiveRank' = evActiveRank,
      evCredenceBp' = evCredenceBp,
      deltaWitnessPinned' = deltaWitnessPinned,
      deltaGradientBp' = deltaGradientBp,
      protoCredenceBp' = protoCredenceBp,
      protoMinObservedBp' = protoMinObservedBp,
      zeroLlmReprobes' = zeroLlmReprobes,
    }
  }

  // Action 8: Independent rank-3 CLI confirms probationary rule -> graduate!
  action confirmAndGraduateRule = all {
    ruleState == 1,
    ruleRefutations == 0,
    ruleEndorser' = 2, // independent CLI harness != proposer (1)
    ruleConfirmations' = ruleConfirmations + 1,
    ruleState' = 2,
    ruleActiveBytes' = 256,
    epoch' = epoch,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    evFootprintState' = evFootprintState,
    evActiveRank' = evActiveRank,
    evCredenceBp' = evCredenceBp,
    deltaWitnessPinned' = deltaWitnessPinned,
    deltaGradientBp' = deltaGradientBp,
    protoCredenceBp' = protoCredenceBp,
    protoMinObservedBp' = protoMinObservedBp,
    zeroLlmReprobes' = zeroLlmReprobes,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleProposer' = ruleProposer,
    ruleRefutations' = ruleRefutations,
    ruleIdleEpochs' = ruleIdleEpochs,
  }

  // Action 9: Rank-3 refutation or idle expiry triggers 0-byte Probationary Rule GC
  action refuteOrExpireRule = all {
    ruleState == 1,
    ruleRefutations' = ruleRefutations + 1,
    ruleState' = 3,
    ruleActiveBytes' = 0,
    epoch' = epoch,
    internedSlots' = internedSlots,
    entityMaskPop' = entityMaskPop,
    queryMaskPop' = queryMaskPop,
    bloomFalseNeg' = bloomFalseNeg,
    evFootprintState' = evFootprintState,
    evActiveRank' = evActiveRank,
    evCredenceBp' = evCredenceBp,
    deltaWitnessPinned' = deltaWitnessPinned,
    deltaGradientBp' = deltaGradientBp,
    protoCredenceBp' = protoCredenceBp,
    protoMinObservedBp' = protoMinObservedBp,
    zeroLlmReprobes' = zeroLlmReprobes,
    admittedSensorHeads' = admittedSensorHeads,
    admittedUnstratified' = admittedUnstratified,
    admittedUnbounded' = admittedUnbounded,
    admittedRegressions' = admittedRegressions,
    ruleProposer' = ruleProposer,
    ruleEndorser' = ruleEndorser,
    ruleConfirmations' = ruleConfirmations,
    ruleIdleEpochs' = ruleIdleEpochs,
  }

  action step = any {
    extendDynamicSlot,
    orthogonalEdit,
    bodyDriftEdit,
    spineBreakEdit,
    zeroLlmCliReprobePass,
    zeroLlmCliReprobeRegression,
    submitDynamicRule(false, true, true, 0),   // valid rule
    submitDynamicRule(true, true, true, 0),    // adversarial sensor/* forgery
    submitDynamicRule(false, false, true, 0),  // adversarial unstratified negation
    submitDynamicRule(false, true, false, 0),  // adversarial missing Lyapunov witness
    submitDynamicRule(false, true, true, 1),   // adversarial Lineage false-pruning rule
    confirmAndGraduateRule,
    refuteOrExpireRule,
  }

  // =========================================================================
  // 12 Safety & Epistemic Invariants (`REQ-PATC-1..7`)
  // =========================================================================
  val invBloomZeroFalseNeg = bloomFalseNeg == 0 and queryMaskPop <= entityMaskPop
  val invFootprintFourState = evFootprintState >= 0 and evFootprintState <= 3
  val invDriftBlocksRank3 = (evFootprintState == 1) implies (evActiveRank == 0 and evCredenceBp <= 7499)
  val invStaleDemotesRank0 = (evFootprintState == 2) implies (evActiveRank == 0 and evCredenceBp == 0)
  val invDeltaWitnessCulprit = (evFootprintState == 3) implies (evActiveRank == 0 and deltaWitnessPinned and deltaGradientBp < 0)
  val invProtocolMonotone = protoCredenceBp >= protoMinObservedBp and protoCredenceBp <= 10000
  val invGate1NoSensorWrite = admittedSensorHeads == 0
  val invGate2StratifiedOnly = admittedUnstratified == 0
  val invGate3LyapunovBounded = admittedUnbounded == 0
  val invGate4ZeroRegression = admittedRegressions == 0
  val invProbationarySeparation = (ruleState == 2) implies (ruleProposer != ruleEndorser and ruleConfirmations >= 1 and ruleRefutations == 0)
  val invExcisedZeroByte = (ruleState == 3) implies (ruleActiveBytes == 0)

  val allInvariants = and {
    invBloomZeroFalseNeg,
    invFootprintFourState,
    invDriftBlocksRank3,
    invStaleDemotesRank0,
    invDeltaWitnessCulprit,
    invProtocolMonotone,
    invGate1NoSensorWrite,
    invGate2StratifiedOnly,
    invGate3LyapunovBounded,
    invGate4ZeroRegression,
    invProbationarySeparation,
    invExcisedZeroByte,
  }

  // Deterministic witness runs
  run testDeltaWitnessAndProbationaryGC = init
    .then(extendDynamicSlot)
    .then(bodyDriftEdit)
    .expect(evFootprintState == 1 and evActiveRank == 0 and protoCredenceBp == 9000)
    .then(zeroLlmCliReprobeRegression)
    .expect(evFootprintState == 3 and deltaWitnessPinned and deltaGradientBp < 0 and protoCredenceBp == 9100)
    .then(submitDynamicRule(true, true, true, 0)) // sensor forgery rejected
    .expect(ruleState == 0 and admittedSensorHeads == 0)
    .then(submitDynamicRule(false, true, true, 0)) // valid rule -> quarantined
    .expect(ruleState == 1 and ruleActiveBytes == 256)
    .then(refuteOrExpireRule) // refuted -> 0-byte GC
    .expect(ruleState == 3 and ruleActiveBytes == 0)

  run testReprobeReSealAndGraduation = init
    .then(spineBreakEdit)
    .expect(evFootprintState == 2 and evActiveRank == 0)
    .then(zeroLlmCliReprobePass)
    .expect(evFootprintState == 0 and evActiveRank == 3 and protoCredenceBp == 9150)
    .then(submitDynamicRule(false, true, true, 0))
    .then(confirmAndGraduateRule)
    .expect(ruleState == 2 and ruleProposer != ruleEndorser and ruleConfirmations == 1)
}
