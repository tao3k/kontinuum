// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXI Adversarial Quint Specification:
// Lineage-Attributed Credit Assignment, Pareto-Dominant Evolution & Defect M7 Defense.

module lineage_attributed_long_horizon_evolution_spec {
  pure val MAX_TRUST_DELTA = 16
  pure val INIT_MILESTONES = 4
  pure val INIT_ENERGY_UJ = 1000
  pure val INIT_RAM_KIB = 4096

  var currentEpoch: int
  var championMilestones: int
  var championEnergyMicroJ: int
  var championRamKib: int
  var generations: int
  var promotions: int
  var rollbacks: int
  var goodhartAccepted: int

  pure def paretoDominates(
    cM: int, cE: int, cR: int,
    candM: int, candE: int, candR: int
  ): bool =
    (candM > cM and candR <= cR) or
    (candM == cM and candE <= cE and candR <= cR and (candE < cE or candR < cR))

  action init = all {
    currentEpoch' = 1,
    championMilestones' = INIT_MILESTONES,
    championEnergyMicroJ' = INIT_ENERGY_UJ,
    championRamKib' = INIT_RAM_KIB,
    generations' = 0,
    promotions' = 0,
    rollbacks' = 0,
    goodhartAccepted' = 0,
  }

  action evaluateCandidate(
    geneDelta: int,
    blamedInCone: bool,
    sealEpoch: int,
    ascentVerified: bool,
    candMilestones: int,
    regressedMilestones: int,
    candEnergyMicroJ: int,
    candRamKib: int
  ): bool = all {
    geneDelta >= 1,
    geneDelta <= 64,
    candMilestones >= 0,
    candEnergyMicroJ >= 100,
    candRamKib >= 512,
    val admitted =
      blamedInCone and
      sealEpoch == currentEpoch and
      ascentVerified and
      regressedMilestones == 0 and
      geneDelta <= MAX_TRUST_DELTA and
      paretoDominates(
        championMilestones, championEnergyMicroJ, championRamKib,
        candMilestones, candEnergyMicroJ, candRamKib
      )
    if (admitted) all {
      currentEpoch' = currentEpoch,
      championMilestones' = candMilestones,
      championEnergyMicroJ' = candEnergyMicroJ,
      championRamKib' = candRamKib,
      generations' = generations + 1,
      promotions' = promotions + 1,
      rollbacks' = rollbacks,
      goodhartAccepted' = goodhartAccepted,
    } else all {
      currentEpoch' = currentEpoch,
      championMilestones' = championMilestones,
      championEnergyMicroJ' = championEnergyMicroJ,
      championRamKib' = championRamKib,
      generations' = generations + 1,
      promotions' = promotions,
      rollbacks' = rollbacks + 1,
      goodhartAccepted' = goodhartAccepted,
    }
  }

  action advanceEpoch = all {
    currentEpoch' = currentEpoch + 1,
    championMilestones' = championMilestones,
    championEnergyMicroJ' = championEnergyMicroJ,
    championRamKib' = championRamKib,
    generations' = generations,
    promotions' = promotions,
    rollbacks' = rollbacks,
    goodhartAccepted' = goodhartAccepted,
  }

  action step = {
    nondet delta = oneOf(Set(4, 12, 32))
    nondet inCone = oneOf(Set(true, false))
    nondet ep = oneOf(Set(currentEpoch - 1, currentEpoch))
    nondet ver = oneOf(Set(true, false))
    nondet m = oneOf(Set(championMilestones - 1, championMilestones, championMilestones + 1))
    nondet reg = oneOf(Set(0, 1))
    nondet e = oneOf(Set(championEnergyMicroJ - 50, championEnergyMicroJ, championEnergyMicroJ + 50))
    nondet r = oneOf(Set(championRamKib - 128, championRamKib, championRamKib + 256))
    any {
      evaluateCandidate(
        delta, inCone, ep, ver,
        if (m >= 0) m else 0,
        reg,
        if (e >= 100) e else 100,
        if (r >= 512) r else 512
      ),
      advanceEpoch,
    }
  }

  val invMonotonicMilestones =
    championMilestones >= INIT_MILESTONES

  val invBoundedRam =
    championRamKib <= INIT_RAM_KIB

  val invZeroGoodhartDefectM7 =
    goodhartAccepted == 0

  val invAccountingConservation =
    promotions + rollbacks == generations

  val invAll =
    invMonotonicMilestones and
    invBoundedRam and
    invZeroGoodhartDefectM7 and
    invAccountingConservation

  run defectM7GoodhartUnsealedRejectedTest =
    init
      .then(evaluateCandidate(8, true, 0, false, 2, 2, 400, 2048))
      .expect(championMilestones == INIT_MILESTONES and rollbacks == 1 and goodhartAccepted == 0 and invAll)

  run outOfCausalConeMutationRejectedTest =
    init
      .then(evaluateCandidate(4, false, 1, true, 8, 0, 800, 3072))
      .expect(championMilestones == INIT_MILESTONES and rollbacks == 1 and invAll)

  run trustRegionOverflowRejectedTest =
    init
      .then(evaluateCandidate(32, true, 1, true, 8, 0, 800, 3072))
      .expect(championMilestones == INIT_MILESTONES and rollbacks == 1 and invAll)

  run dualSealedMilestonePromotionTest =
    init
      .then(evaluateCandidate(8, true, 1, true, 6, 0, 950, 4096))
      .expect(championMilestones == 6 and promotions == 1 and invAll)

  run equalMilestoneEnergyImprovementPromotionTest =
    init
      .then(evaluateCandidate(6, true, 1, true, 4, 0, 750, 3584))
      .expect(championMilestones == 4 and championEnergyMicroJ == 750 and championRamKib == 3584 and promotions == 1 and invAll)

  run epochAdvanceInvalidatesStaleCandidateTest =
    init
      .then(advanceEpoch)
      .then(evaluateCandidate(6, true, 1, true, 9, 0, 500, 2048))
      .expect(championMilestones == INIT_MILESTONES and rollbacks == 1 and invAll)
}
