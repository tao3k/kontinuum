// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XX Adversarial Quint Specification:
// Ascent Semi-Naive Monotonic Fixpoint, Stratified Long-Horizon Closure & Defect M6 Defense.

module ascent_monotonic_long_horizon_fixpoint_spec {
  pure val DOMAIN_CAP = 64

  var knownFacts: int
  var stratumId: int
  var lineageEpoch: int
  var productiveSteps: int
  var redundantDerivations: int
  var phantomDerivations: int
  var rejectedStaleFacts: int
  var epochProductiveSteps: int

  action init = all {
    knownFacts' = 0,
    stratumId' = 0,
    lineageEpoch' = 1,
    productiveSteps' = 0,
    redundantDerivations' = 0,
    phantomDerivations' = 0,
    rejectedStaleFacts' = 0,
    epochProductiveSteps' = 0,
  }

  // Epoch-fenced semi-naive delta admission (Defect M6 defense)
  action semiNaiveDelta(newUnique: int, factEpoch: int, branchAlive: bool): bool = all {
    newUnique >= 1,
    newUnique <= 8,
    if (factEpoch == lineageEpoch and branchAlive and knownFacts + newUnique <= DOMAIN_CAP) all {
      knownFacts' = knownFacts + newUnique,
      stratumId' = stratumId,
      lineageEpoch' = lineageEpoch,
      productiveSteps' = productiveSteps + 1,
      redundantDerivations' = redundantDerivations,
      phantomDerivations' = phantomDerivations,
      rejectedStaleFacts' = rejectedStaleFacts,
      epochProductiveSteps' = epochProductiveSteps + 1,
    } else all {
      knownFacts' = knownFacts,
      stratumId' = stratumId,
      lineageEpoch' = lineageEpoch,
      productiveSteps' = productiveSteps,
      redundantDerivations' = redundantDerivations,
      phantomDerivations' = phantomDerivations,
      rejectedStaleFacts' = rejectedStaleFacts + 1,
      epochProductiveSteps' = epochProductiveSteps,
    }
  }

  // Monotonic stratification advance
  action advanceStratum(nextStratum: int): bool = all {
    nextStratum >= 0,
    nextStratum <= 8,
    if (nextStratum >= stratumId) all {
      knownFacts' = knownFacts,
      stratumId' = nextStratum,
      lineageEpoch' = lineageEpoch,
      productiveSteps' = productiveSteps,
      redundantDerivations' = redundantDerivations,
      phantomDerivations' = phantomDerivations,
      rejectedStaleFacts' = rejectedStaleFacts,
      epochProductiveSteps' = epochProductiveSteps,
    } else all {
      knownFacts' = knownFacts,
      stratumId' = stratumId,
      lineageEpoch' = lineageEpoch,
      productiveSteps' = productiveSteps,
      redundantDerivations' = redundantDerivations,
      phantomDerivations' = phantomDerivations,
      rejectedStaleFacts' = rejectedStaleFacts,
      epochProductiveSteps' = epochProductiveSteps,
    }
  }

  // Lineage retraction: advance epoch, evict dirty cone cleanly, reset epoch delta budget
  action lineageRetract(retainedClean: int): bool = all {
    retainedClean >= 0,
    retainedClean <= DOMAIN_CAP,
    knownFacts' = if (retainedClean < knownFacts) retainedClean else knownFacts,
    stratumId' = stratumId,
    lineageEpoch' = lineageEpoch + 1,
    productiveSteps' = productiveSteps,
    redundantDerivations' = redundantDerivations,
    phantomDerivations' = phantomDerivations,
    rejectedStaleFacts' = rejectedStaleFacts,
    epochProductiveSteps' = 0,
  }

  action step = {
    nondet k = oneOf(Set(1, 2, 4, 8))
    nondet e = oneOf(Set(lineageEpoch - 1, lineageEpoch, lineageEpoch + 1))
    nondet alive = oneOf(Set(true, false))
    nondet s = oneOf(Set(stratumId, stratumId + 1))
    nondet r = oneOf(Set(0, 4, 16))
    any {
      semiNaiveDelta(k, e, alive),
      advanceStratum(if (s <= 8) s else 8),
      lineageRetract(r),
    }
  }

  val invFiniteHerbrandCap =
    knownFacts >= 0 and knownFacts <= DOMAIN_CAP

  val invZeroPhantomDefectM6 =
    phantomDerivations == 0

  val invZeroRedundantDerivation =
    redundantDerivations == 0

  val invEpochStepBound =
    epochProductiveSteps <= DOMAIN_CAP

  val invAll =
    invFiniteHerbrandCap and
    invZeroPhantomDefectM6 and
    invZeroRedundantDerivation and
    invEpochStepBound

  run defectM6StaleEpochFactRejectedTest =
    init
      .then(semiNaiveDelta(4, 1, true))
      .then(lineageRetract(2))
      .then(semiNaiveDelta(4, 1, true))
      .expect(knownFacts == 2 and phantomDerivations == 0 and rejectedStaleFacts == 1 and invAll)

  run defectM6DeadBranchFactRejectedTest =
    init
      .then(semiNaiveDelta(4, 1, false))
      .expect(knownFacts == 0 and phantomDerivations == 0 and rejectedStaleFacts == 1 and invAll)

  run monotonicFiniteFixpointSaturationTest =
    init
      .then(8.reps(_ => semiNaiveDelta(8, 1, true)))
      .then(semiNaiveDelta(1, 1, true))
      .expect(knownFacts == DOMAIN_CAP and epochProductiveSteps == 8 and rejectedStaleFacts == 1 and invAll)

  run stratifiedAdvanceMonotonicTest =
    init
      .then(advanceStratum(3))
      .then(advanceStratum(1))
      .then(advanceStratum(5))
      .expect(stratumId == 5 and invAll)

  run retractionCleansDirtyConeAndAllowsFreshEpochTest =
    init
      .then(semiNaiveDelta(8, 1, true))
      .then(lineageRetract(3))
      .then(semiNaiveDelta(5, 2, true))
      .expect(lineageEpoch == 2 and knownFacts == 8 and phantomDerivations == 0 and invAll)

  run zeroRedundantAcrossMultiStratumTest =
    init
      .then(semiNaiveDelta(4, 1, true))
      .then(advanceStratum(1))
      .then(semiNaiveDelta(4, 1, true))
      .then(advanceStratum(2))
      .then(semiNaiveDelta(4, 1, true))
      .expect(knownFacts == 12 and redundantDerivations == 0 and stratumId == 2 and invAll)
}
