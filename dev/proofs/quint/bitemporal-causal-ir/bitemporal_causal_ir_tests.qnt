// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BitemporalCausalIrSpec.lean`
// via `LeanPoo.Quint` (`.extension` SSOT auto-framed adversarial tests).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module bitemporal_causal_ir_tests {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"
  import bitemporal_causal_ir_spec.* from "./bitemporal_causal_ir_spec"

  action forceSafeWave1Commit: bool = all {
    planActive' = true,
    planBoundEpoch' = worldEpoch,
    planWave1Done' = true,
    planWave2Done' = false,
    worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive,
    westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions,
    liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
    distilledRuleActive' = distilledRuleActive, distilledRulePremiseMet' = distilledRulePremiseMet, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo,
    latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations,
    certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
  }

  run adversarialFullGauntletTest =
    init
      .then(attack2RetroactiveMidIntervalRetract)
      .then(attack7ExternalHsmCrash)
      .then(attack3DistillRule)
      .then(attack1HostileSemanticLifter)
      .then(attack4aProposeParallelWave)
      .then(attack5AdversarialNeuralScorer)
      .then(recoverWalAndHsm)
      .expect(and {
    invAll,
    (liftingOmissionsBlocked >= 1),
    (derivedA.get(0) == true),
    (derivedA.get(2) == true),
    not(distilledRuleActive)
  })

  run attack6NegativeCycleExhaustionTest =
    init
      .then(11.reps(_ => attack6NegativeNumericCycleStep))
      .expect(and {
    (latticeStatus == "UNSAT"),
    (feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus) == Set()),
    invAll
  })

  run attack4bMidFlightRaceAbortTest =
    init
      .then(forceSafeWave1Commit)
      .then(attack7ExternalHsmCrash)
      .then(attack4bCommitDagWave2)
      .expect(and {
    (planAbortedOnRace == 1),
    not(planWave2Done),
    (staleWaveCommits == 0),
    invAll
  })
}
