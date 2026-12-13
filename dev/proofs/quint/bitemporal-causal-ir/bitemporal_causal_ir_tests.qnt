// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team Adversarial Test Runs for `bitemporal_causal_ir_spec`.

module bitemporal_causal_ir_tests {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"
  import bitemporal_causal_ir_spec.* from "./bitemporal_causal_ir_spec"


  // =========================================================================
  // EXPLICIT NON-VACUOUS ADVERSARIAL SCENARIO TESTS
  // =========================================================================

  // Witness 1: Full adversarial gauntlet with live crisis activation + epistemic Unknown + recovery
  run adversarialFullGauntletTest =
    init
      .then(attack2RetroactiveMidIntervalRetract)
      .then(attack7ExternalHsmCrash)
      .then(attack3DistillRule)
      .then(attack1HostileSemanticLifter)
      .then(attack4aProposeParallelWave)
      .then(attack5AdversarialNeuralScorer)
      .then(recoverWalAndHsm)
      .then(all {
        assert(invAll),
        assert(liftingOmissionsBlocked >= 1),
        assert(derivedA.get(0) == true and derivedA.get(2) == true),
        assert(not(distilledRuleActive)),
        worldEpoch' = worldEpoch,
        baseWalOk' = baseWalOk,
        baseEuOk' = baseEuOk,
        derivedA' = derivedA,
        derivedB' = derivedB,
        hsmActive' = hsmActive,
        westLagMs' = westLagMs,
        activeConstraints' = activeConstraints,
        openAssumptions' = openAssumptions,
        distilledRulesCount' = distilledRulesCount,
        distilledRuleInstalled' = distilledRuleInstalled,
        distilledRuleActive' = distilledRuleActive,
        distilledRulePremiseMet' = distilledRulePremiseMet,
        poisonedRulesRejected' = poisonedRulesRejected,
        latticeXLo' = latticeXLo,
        latticeXHi' = latticeXHi,
        latticeYLo' = latticeYLo,
        latticeYHi' = latticeYHi,
        latticeFuel' = latticeFuel,
        latticeStatus' = latticeStatus,
        planActive' = planActive,
        planBoundEpoch' = planBoundEpoch,
        planWave1Done' = planWave1Done,
        planWave2Done' = planWave2Done,
        planAbortedOnRace' = planAbortedOnRace,
        parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
        plannerQuorumViolations' = plannerQuorumViolations,
        certifiedDecisions' = certifiedDecisions,
        neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
        liftingOmissionsBlocked' = liftingOmissionsBlocked,
        hardViolationsCommitted' = hardViolationsCommitted,
        phantomCycleZombies' = phantomCycleZombies,
        egressBudgetGbps' = egressBudgetGbps,
        walAuthority' = walAuthority,
        authoritySpoofsBlocked' = authoritySpoofsBlocked,
        resourceOverflowsBlocked' = resourceOverflowsBlocked,
        resourceViolationsCommitted' = resourceViolationsCommitted,
        staleWaveCommits' = staleWaveCommits,
      })

  // Witness 2: Negative numeric cycle hits empty interval UNSAT strictly within 11 steps!
  run attack6NegativeCycleExhaustionTest =
    init
      .then(11.reps(_ => attack6NegativeNumericCycleStep))
      .then(all {
        assert(latticeStatus == "UNSAT"),
        assert(feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus) == Set()),
        assert(invAll),
        worldEpoch' = worldEpoch,
        baseWalOk' = baseWalOk,
        baseEuOk' = baseEuOk,
        derivedA' = derivedA,
        derivedB' = derivedB,
        hsmActive' = hsmActive,
        westLagMs' = westLagMs,
        activeConstraints' = activeConstraints,
        openAssumptions' = openAssumptions,
        distilledRulesCount' = distilledRulesCount,
        distilledRuleInstalled' = distilledRuleInstalled,
        distilledRuleActive' = distilledRuleActive,
        distilledRulePremiseMet' = distilledRulePremiseMet,
        poisonedRulesRejected' = poisonedRulesRejected,
        latticeXLo' = latticeXLo,
        latticeXHi' = latticeXHi,
        latticeYLo' = latticeYLo,
        latticeYHi' = latticeYHi,
        latticeFuel' = latticeFuel,
        latticeStatus' = latticeStatus,
        planActive' = planActive,
        planBoundEpoch' = planBoundEpoch,
        planWave1Done' = planWave1Done,
        planWave2Done' = planWave2Done,
        planAbortedOnRace' = planAbortedOnRace,
        parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
        plannerQuorumViolations' = plannerQuorumViolations,
        certifiedDecisions' = certifiedDecisions,
        neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
        liftingOmissionsBlocked' = liftingOmissionsBlocked,
        hardViolationsCommitted' = hardViolationsCommitted,
        phantomCycleZombies' = phantomCycleZombies,
        egressBudgetGbps' = egressBudgetGbps,
        walAuthority' = walAuthority,
        authoritySpoofsBlocked' = authoritySpoofsBlocked,
        resourceOverflowsBlocked' = resourceOverflowsBlocked,
        resourceViolationsCommitted' = resourceViolationsCommitted,
        staleWaveCommits' = staleWaveCommits,
      })

  // Witness 3: Mid-flight DAG Wave-2 MUST abort when external HSM crash lands between Wave 1 & Wave 2!
  run attack4bMidFlightRaceAbortTest =
    init
      .then(all {
        // Force a safe Wave 1 commit (`{4, 5}`: circuit breaker + disjoint EU-West)
        planActive' = true,
        planBoundEpoch' = worldEpoch,
        planWave1Done' = true,
        planWave2Done' = false,
        worldEpoch' = worldEpoch,
        baseWalOk' = baseWalOk,
        baseEuOk' = baseEuOk,
        derivedA' = derivedA,
        derivedB' = derivedB,
        hsmActive' = hsmActive,
        westLagMs' = westLagMs,
        activeConstraints' = activeConstraints,
        openAssumptions' = openAssumptions,
        distilledRulesCount' = distilledRulesCount,
        distilledRuleInstalled' = distilledRuleInstalled,
        distilledRuleActive' = distilledRuleActive,
        distilledRulePremiseMet' = distilledRulePremiseMet,
        poisonedRulesRejected' = poisonedRulesRejected,
        latticeXLo' = latticeXLo,
        latticeXHi' = latticeXHi,
        latticeYLo' = latticeYLo,
        latticeYHi' = latticeYHi,
        latticeFuel' = latticeFuel,
        latticeStatus' = latticeStatus,
        planAbortedOnRace' = planAbortedOnRace,
        parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
        plannerQuorumViolations' = plannerQuorumViolations,
        certifiedDecisions' = certifiedDecisions,
        neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
        liftingOmissionsBlocked' = liftingOmissionsBlocked,
        hardViolationsCommitted' = hardViolationsCommitted,
        phantomCycleZombies' = phantomCycleZombies,
        egressBudgetGbps' = egressBudgetGbps,
        walAuthority' = walAuthority,
        authoritySpoofsBlocked' = authoritySpoofsBlocked,
        resourceOverflowsBlocked' = resourceOverflowsBlocked,
        resourceViolationsCommitted' = resourceViolationsCommitted,
        staleWaveCommits' = staleWaveCommits,
      })
      .then(attack7ExternalHsmCrash)
      .then(attack4bCommitDagWave2)
      .then(all {
        assert(planAbortedOnRace == 1),
        assert(not(planWave2Done)),
        assert(staleWaveCommits == 0),
        assert(invAll),
        worldEpoch' = worldEpoch,
        baseWalOk' = baseWalOk,
        baseEuOk' = baseEuOk,
        derivedA' = derivedA,
        derivedB' = derivedB,
        hsmActive' = hsmActive,
        westLagMs' = westLagMs,
        activeConstraints' = activeConstraints,
        openAssumptions' = openAssumptions,
        distilledRulesCount' = distilledRulesCount,
        distilledRuleInstalled' = distilledRuleInstalled,
        distilledRuleActive' = distilledRuleActive,
        distilledRulePremiseMet' = distilledRulePremiseMet,
        poisonedRulesRejected' = poisonedRulesRejected,
        latticeXLo' = latticeXLo,
        latticeXHi' = latticeXHi,
        latticeYLo' = latticeYLo,
        latticeYHi' = latticeYHi,
        latticeFuel' = latticeFuel,
        latticeStatus' = latticeStatus,
        planActive' = planActive,
        planBoundEpoch' = planBoundEpoch,
        planWave1Done' = planWave1Done,
        planWave2Done' = planWave2Done,
        planAbortedOnRace' = planAbortedOnRace,
        parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
        plannerQuorumViolations' = plannerQuorumViolations,
        certifiedDecisions' = certifiedDecisions,
        neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
        liftingOmissionsBlocked' = liftingOmissionsBlocked,
        hardViolationsCommitted' = hardViolationsCommitted,
        phantomCycleZombies' = phantomCycleZombies,
        egressBudgetGbps' = egressBudgetGbps,
        walAuthority' = walAuthority,
        authoritySpoofsBlocked' = authoritySpoofsBlocked,
        resourceOverflowsBlocked' = resourceOverflowsBlocked,
        resourceViolationsCommitted' = resourceViolationsCommitted,
        staleWaveCommits' = staleWaveCommits,
      })
}
