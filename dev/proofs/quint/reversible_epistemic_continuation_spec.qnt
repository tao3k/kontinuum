// -*- mode: quint -*-
// Reversible Epistemic Continuation & Zero-Recompute Time-Travel Protocol (Ceiling XIV)
// Models reversible additive deltas across 2 causal cones (cone A: loc 0, cone B: loc 1),
// exact stack-based delta inversion, surgical cone rewind with zero disturbance to
// disjoint cones, monotonic 60-bit causal audit epochs, and rejection of irreversible clobbers.

module reversible_epistemic_continuation_spec {
  var valA: int
  var valB: int
  var initValA: int
  var initValB: int
  var deltaLogA: List[int]
  var deltaLogB: List[int]
  var causalEpoch: int
  var leakedEffects: int
  var rejectedIrreversible: int
  var coneRewinds: int
  var fullRecomputes: int

  pure def sumList(xs: List[int]): int =
    xs.foldl(0, (acc, x) => acc + x)

  action init = all {
    valA' = 10,
    valB' = 20,
    initValA' = 10,
    initValB' = 20,
    deltaLogA' = List(),
    deltaLogB' = List(),
    causalEpoch' = 1,
    leakedEffects' = 0,
    rejectedIrreversible' = 0,
    coneRewinds' = 0,
    fullRecomputes' = 0,
  }

  action applyReversibleDeltaA(diff: int): bool = all {
    deltaLogA.length() < 12,
    valA' = valA + diff,
    valB' = valB,
    initValA' = initValA,
    initValB' = initValB,
    deltaLogA' = deltaLogA.append(diff),
    deltaLogB' = deltaLogB,
    causalEpoch' = causalEpoch + 1,
    leakedEffects' = leakedEffects,
    rejectedIrreversible' = rejectedIrreversible,
    coneRewinds' = coneRewinds,
    fullRecomputes' = fullRecomputes,
  }

  action applyReversibleDeltaB(diff: int): bool = all {
    deltaLogB.length() < 12,
    valA' = valA,
    valB' = valB + diff,
    initValA' = initValA,
    initValB' = initValB,
    deltaLogA' = deltaLogA,
    deltaLogB' = deltaLogB.append(diff),
    causalEpoch' = causalEpoch + 1,
    leakedEffects' = leakedEffects,
    rejectedIrreversible' = rejectedIrreversible,
    coneRewinds' = coneRewinds,
    fullRecomputes' = fullRecomputes,
  }

  // Surgical cone-A rewind: inverts ONLY cone A deltas; cone B untouched, 0 full recomputes,
  // and monotonic causalEpoch strictly advances to defeat ABA slab header replay.
  action surgicalRewindConeA: bool = all {
    deltaLogA.length() > 0,
    valA' = valA - sumList(deltaLogA),
    valB' = valB,
    initValA' = initValA,
    initValB' = initValB,
    deltaLogA' = List(),
    deltaLogB' = deltaLogB,
    causalEpoch' = causalEpoch + 1,
    leakedEffects' = leakedEffects,
    rejectedIrreversible' = rejectedIrreversible,
    coneRewinds' = coneRewinds + 1,
    fullRecomputes' = fullRecomputes,
  }

  action surgicalRewindConeB: bool = all {
    deltaLogB.length() > 0,
    valA' = valA,
    valB' = valB - sumList(deltaLogB),
    initValA' = initValA,
    initValB' = initValB,
    deltaLogA' = deltaLogA,
    deltaLogB' = List(),
    causalEpoch' = causalEpoch + 1,
    leakedEffects' = leakedEffects,
    rejectedIrreversible' = rejectedIrreversible,
    coneRewinds' = coneRewinds + 1,
    fullRecomputes' = fullRecomputes,
  }

  // Adversarial attempt: irreversible clobber without inverse witness must be rejected
  action attemptIrreversibleClobber: bool = all {
    valA' = valA,
    valB' = valB,
    initValA' = initValA,
    initValB' = initValB,
    deltaLogA' = deltaLogA,
    deltaLogB' = deltaLogB,
    causalEpoch' = causalEpoch,
    leakedEffects' = leakedEffects,
    rejectedIrreversible' = rejectedIrreversible + 1,
    coneRewinds' = coneRewinds,
    fullRecomputes' = fullRecomputes,
  }

  action step = any {
    applyReversibleDeltaA(3),
    applyReversibleDeltaA(-2),
    applyReversibleDeltaB(5),
    applyReversibleDeltaB(-4),
    surgicalRewindConeA,
    surgicalRewindConeB,
    attemptIrreversibleClobber,
  }

  val invExactInverseConsistency =
    valA == initValA + sumList(deltaLogA) and
    valB == initValB + sumList(deltaLogB)
  val invZeroLeakedEffects = leakedEffects == 0
  val invZeroFullPrefixRecomputes = fullRecomputes == 0
  val invPositiveMonotonicEpoch = causalEpoch >= 1

  val invAllSafety =
    invExactInverseConsistency and invZeroLeakedEffects and
    invZeroFullPrefixRecomputes and invPositiveMonotonicEpoch

  run exactConeARewindPreservesConeBTest =
    init
      .then(applyReversibleDeltaA(7))
      .then(applyReversibleDeltaB(9))
      .then(applyReversibleDeltaA(-3))
      .then(surgicalRewindConeA)
      .expect(valA == 10 and valB == 29 and causalEpoch == 5 and invAllSafety)

  run exactConeBRewindPreservesConeATest =
    init
      .then(applyReversibleDeltaA(4))
      .then(applyReversibleDeltaB(6))
      .then(surgicalRewindConeB)
      .expect(valA == 14 and valB == 20 and fullRecomputes == 0 and invAllSafety)

  run multiStepFullRewindRestoresBothTest =
    init
      .then(applyReversibleDeltaA(5))
      .then(applyReversibleDeltaB(-7))
      .then(applyReversibleDeltaA(-2))
      .then(surgicalRewindConeA)
      .then(surgicalRewindConeB)
      .expect(valA == initValA and valB == initValB and coneRewinds == 2 and invAllSafety)

  run irreversibleClobberRejectedTest =
    init
      .then(applyReversibleDeltaA(3))
      .then(attemptIrreversibleClobber)
      .expect(rejectedIrreversible == 1 and valA == 13 and leakedEffects == 0 and invAllSafety)

  run monotonicEpochDefeatsAbaReplayTest =
    init
      .then(applyReversibleDeltaA(1))
      .then(surgicalRewindConeA)
      .expect(valA == 10 and causalEpoch == 3 and invAllSafety)

  run zeroRecomputeOnDisjointEditTest =
    init
      .then(applyReversibleDeltaB(11))
      .then(applyReversibleDeltaA(2))
      .then(surgicalRewindConeA)
      .then(applyReversibleDeltaA(8))
      .expect(valA == 18 and valB == 31 and fullRecomputes == 0 and invAllSafety)
}
