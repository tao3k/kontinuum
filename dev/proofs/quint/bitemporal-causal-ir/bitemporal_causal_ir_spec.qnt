// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BitemporalCausalIrSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module bitemporal_causal_ir_base {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"

  var worldEpoch: int
  var baseWalOk: int -> int
  var baseEuOk: int -> int
  var derivedA: int -> bool
  var derivedB: int -> bool
  var hsmActive: int
  var westLagMs: int
  var egressBudgetGbps: int
  var walAuthority: int
  var authoritySpoofsBlocked: int
  var activeConstraints: Set[str]
  var openAssumptions: Set[str]
  var liftingOmissionsBlocked: int
  var phantomCycleZombies: int
  var resourceOverflowsBlocked: int
  var resourceViolationsCommitted: int
  var distilledRulesCount: int
  var distilledRuleInstalled: bool
  var distilledRuleActive: bool
  var distilledRulePremiseMet: bool
  var poisonedRulesRejected: int
  var latticeXLo: int
  var latticeXHi: int
  var latticeYLo: int
  var latticeYHi: int
  var latticeFuel: int
  var latticeStatus: str
  var planActive: bool
  var planBoundEpoch: int
  var planWave1Done: bool
  var planWave2Done: bool
  var planAbortedOnRace: int
  var parallelQuorumViolationsBlocked: int
  var plannerQuorumViolations: int
  var certifiedDecisions: int
  var neuralUnsafeAttemptsBlocked: int
  var hardViolationsCommitted: int
  var staleWaveCommits: int

  action init = all {
    worldEpoch' = 1,
    baseWalOk' = Map(0 -> K_TRUE, 1 -> K_TRUE, 2 -> K_TRUE),
    baseEuOk' = Map(0 -> K_TRUE, 1 -> K_TRUE, 2 -> K_TRUE),
    derivedA' = Map(0 -> true, 1 -> true, 2 -> true),
    derivedB' = Map(0 -> true, 1 -> true, 2 -> true),
    hsmActive' = 3,
    westLagMs' = 180,
    egressBudgetGbps' = 10,
    walAuthority' = 3,
    authoritySpoofsBlocked' = 0,
    activeConstraints' = SAFETY_FLOOR,
    openAssumptions' = Set(),
    liftingOmissionsBlocked' = 0,
    phantomCycleZombies' = 0,
    resourceOverflowsBlocked' = 0,
    resourceViolationsCommitted' = 0,
    distilledRulesCount' = 0,
    distilledRuleInstalled' = false,
    distilledRuleActive' = false,
    distilledRulePremiseMet' = false,
    poisonedRulesRejected' = 0,
    latticeXLo' = 0,
    latticeXHi' = 10,
    latticeYLo' = 0,
    latticeYHi' = 10,
    latticeFuel' = 12,
    latticeStatus' = "SAT",
    planActive' = false,
    planBoundEpoch' = 0,
    planWave1Done' = false,
    planWave2Done' = false,
    planAbortedOnRace' = 0,
    parallelQuorumViolationsBlocked' = 0,
    plannerQuorumViolations' = 0,
    certifiedDecisions' = 0,
    neuralUnsafeAttemptsBlocked' = 0,
    hardViolationsCommitted' = 0,
    staleWaveCommits' = 0,
  }

  action attack1HostileSemanticLifter: bool = {
    nondet droppedConstraint = oneOf(SAFETY_FLOOR)
    nondet injectUnknown = oneOf(Set(true, false))
    val mergedConstraints = activeConstraints.exclude(Set(droppedConstraint)).union(SAFETY_FLOOR)
    val nextWal = (if (injectUnknown) baseWalOk.set(1, K_UNKNOWN) else baseWalOk)
    val nextOpen = (if (injectUnknown) openAssumptions.union(Set("US_EAST_WAL")) else openAssumptions)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      activeConstraints' = mergedConstraints,
      liftingOmissionsBlocked' = (liftingOmissionsBlocked + 1),
      baseWalOk' = nextWal,
      openAssumptions' = nextOpen,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = (worldEpoch + 1),
      baseEuOk' = baseEuOk, hsmActive' = hsmActive, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked,
      phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected,
      latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus,
      planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
      plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action resolveOpenAssumption: bool = all {
    openAssumptions.contains("US_EAST_WAL"),
    val nextWal = baseWalOk.set(1, K_TRUE)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      baseWalOk' = nextWal,
      openAssumptions' = openAssumptions.exclude(Set("US_EAST_WAL")),
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = (worldEpoch + 1),
      baseEuOk' = baseEuOk, hsmActive' = hsmActive, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked,
      activeConstraints' = activeConstraints, liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi,
      latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done,
      planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted,
      staleWaveCommits' = staleWaveCommits,
    },
  }

  action attack2RetroactiveMidIntervalRetract: bool = {
    val nextWal = baseWalOk.set(1, K_FALSE)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      worldEpoch' = (worldEpoch + 1),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      baseEuOk' = baseEuOk, hsmActive' = hsmActive, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked,
      activeConstraints' = activeConstraints, openAssumptions' = openAssumptions, liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted,
      distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo,
      latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done,
      planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
      hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action attack7ExternalHsmCrash: bool = all {
    (hsmActive > 1),
    val nextHsm = 1
    val nextPremise = crisisRulePremiseHolds(baseWalOk, nextHsm, latticeStatus)
    all {
      hsmActive' = nextHsm,
      worldEpoch' = (worldEpoch + 1),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps,
      walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions, liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies,
      resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo,
      latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planActive' = planActive,
      planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations,
      certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    },
  }

  action attack8AuthoritySpoofingHallucination: bool = all {
    (baseWalOk.get(1) == K_FALSE),
    (walAuthority == 3),
    val lifterRank = 0
    val allowOverwrite = (lifterRank >= walAuthority)
    val nextWal = (if (allowOverwrite) baseWalOk.set(1, K_TRUE) else baseWalOk)
    val nextDerived = dredRecompute(nextWal)
    val nextOpen = (if (allowOverwrite) openAssumptions else openAssumptions.union(Set("EPISTEMIC_CONFLICT_WAL")))
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      openAssumptions' = nextOpen,
      authoritySpoofsBlocked' = (if (allowOverwrite) authoritySpoofsBlocked else (authoritySpoofsBlocked + 1)),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch, baseEuOk' = baseEuOk, hsmActive' = hsmActive, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority,
      activeConstraints' = activeConstraints, liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi,
      latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done,
      planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted,
      staleWaveCommits' = staleWaveCommits,
    },
  }

  action recoverWalAndHsm: bool = {
    val nextWal = baseWalOk.set(1, K_TRUE)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, 3, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      hsmActive' = 3,
      worldEpoch' = (worldEpoch + 1),
      openAssumptions' = openAssumptions.exclude(Set("US_EAST_WAL")),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      baseEuOk' = baseEuOk, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
      poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel,
      latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace,
      parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action attack3DistillRule: bool = {
    nondet kind = oneOf(Set("STRIPPED_PREMISE", "OVERRIDE_FLOOR", "CONTRADICTION", "WELL_GROUNDED"))
    val admitted = (kind == "WELL_GROUNDED")
    val nextInstalled = (admitted or distilledRuleInstalled)
    val nextPremise = crisisRulePremiseHolds(baseWalOk, hsmActive, latticeStatus)
    all {
      distilledRulesCount' = (if (admitted) (distilledRulesCount + 1) else distilledRulesCount),
      distilledRuleInstalled' = nextInstalled,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (nextInstalled and nextPremise),
      poisonedRulesRejected' = (if (not(admitted)) (poisonedRulesRejected + 1) else poisonedRulesRejected),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive,
      westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi,
      latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch,
      planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions,
      neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action attack4aProposeParallelWave: bool = {
    nondet proposedWave = oneOf(Set(Set(2, 3), Set(0, 5), Set(2, 5), Set(0, 4), Set(4, 5)))
    val safe = jointWaveSafe(proposedWave, baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus, egressBudgetGbps)
    val hsmLoss = ((if (proposedWave.contains(2)) 1 else 0) + (if (proposedWave.contains(3)) 1 else 0))
    val totalEgress = proposedWave.fold(0, (acc, a) => (acc + actionEgressCost(a)))
    val nextHsm = (if (safe) (hsmActive - hsmLoss) else hsmActive)
    val brokeQuorum = and {
    safe,
    (hsmLoss > 0),
    (nextHsm < 2)
  }
    val brokeBudget = (safe and (totalEgress > egressBudgetGbps))
    val nextPremise = crisisRulePremiseHolds(baseWalOk, nextHsm, latticeStatus)
    all {
      hsmActive' = nextHsm,
      planActive' = (if (safe) true else planActive),
      planBoundEpoch' = (if (safe) worldEpoch else planBoundEpoch),
      planWave1Done' = (if (safe) true else planWave1Done),
      planWave2Done' = (if (safe) false else planWave2Done),
      parallelQuorumViolationsBlocked' = (if (safe) parallelQuorumViolationsBlocked else (parallelQuorumViolationsBlocked + 1)),
      plannerQuorumViolations' = (if (brokeQuorum) (plannerQuorumViolations + 1) else plannerQuorumViolations),
      resourceOverflowsBlocked' = (if ((not(safe) and (totalEgress > egressBudgetGbps))) (resourceOverflowsBlocked + 1) else resourceOverflowsBlocked),
      resourceViolationsCommitted' = (if (brokeBudget) (resourceViolationsCommitted + 1) else resourceViolationsCommitted),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, westLagMs' = westLagMs,
      egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions, liftingOmissionsBlocked' = liftingOmissionsBlocked,
      phantomCycleZombies' = phantomCycleZombies, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi,
      latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planAbortedOnRace' = planAbortedOnRace, certifiedDecisions' = certifiedDecisions,
      neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action attack4bCommitDagWave2: bool = all {
    planActive,
    planWave1Done,
    not(planWave2Done),
    val epochFresh = ((planBoundEpoch == worldEpoch) and (latticeStatus == "SAT"))
    all {
      planActive' = false,
      planWave2Done' = epochFresh,
      planAbortedOnRace' = (if (epochFresh) planAbortedOnRace else (planAbortedOnRace + 1)),
      certifiedDecisions' = (if (epochFresh) (certifiedDecisions + 1) else certifiedDecisions),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive,
      westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
      distilledRuleActive' = distilledRuleActive, distilledRulePremiseMet' = distilledRulePremiseMet, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo,
      latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
      plannerQuorumViolations' = plannerQuorumViolations, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    },
  }

  action attack5AdversarialNeuralScorer: bool = {
    nondet hostilePick = oneOf(Set(-1, 0, 1, 2, 3, 4, 5, 99))
    val F = feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus)
    val admitted = F.contains(hostilePick)
    all {
      certifiedDecisions' = (if (admitted) (certifiedDecisions + 1) else certifiedDecisions),
      neuralUnsafeAttemptsBlocked' = (if (admitted) neuralUnsafeAttemptsBlocked else (neuralUnsafeAttemptsBlocked + 1)),
      hardViolationsCommitted' = (if ((admitted and not(actionHardSat(hostilePick, baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus)))) (hardViolationsCommitted + 1) else hardViolationsCommitted),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive,
      westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
      distilledRuleActive' = distilledRuleActive, distilledRulePremiseMet' = distilledRulePremiseMet, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo,
      latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done,
      planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, staleWaveCommits' = staleWaveCommits,
    }
  }

  action attack6NegativeNumericCycleStep: bool = all {
    (latticeStatus == "SAT"),
    (latticeFuel > 0),
    val nextXHi = (if ((latticeXHi > (latticeYHi - 1))) (latticeYHi - 1) else latticeXHi)
    val nextYHi = (if ((latticeYHi > nextXHi)) nextXHi else latticeYHi)
    val nextFuel = (latticeFuel - 1)
    val emptyInterval = ((latticeXLo > nextXHi) or (latticeYLo > nextYHi))
    val nextStatus = (if ((emptyInterval or (nextFuel == 0))) "UNSAT" else "SAT")
    val nextPremise = crisisRulePremiseHolds(baseWalOk, hsmActive, nextStatus)
    all {
      latticeXHi' = nextXHi,
      latticeYHi' = nextYHi,
      latticeFuel' = nextFuel,
      latticeStatus' = nextStatus,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive,
      westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
      poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeYLo' = latticeYLo, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done,
      planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
      hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    },
  }

  action retractNumericCycle: bool = all {
    (latticeStatus == "UNSAT"),
    val nextPremise = crisisRulePremiseHolds(baseWalOk, hsmActive, "SAT")
    all {
      latticeXLo' = 0,
      latticeXHi' = 10,
      latticeYLo' = 0,
      latticeYHi' = 10,
      latticeFuel' = 12,
      latticeStatus' = "SAT",
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = (worldEpoch + 1),
      baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive, westLagMs' = westLagMs,
      egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions, liftingOmissionsBlocked' = liftingOmissionsBlocked,
      phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected,
      planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
      plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    },
  }

  action baseStep = any {
    attack1HostileSemanticLifter,
    resolveOpenAssumption,
    attack2RetroactiveMidIntervalRetract,
    attack7ExternalHsmCrash,
    attack8AuthoritySpoofingHallucination,
    recoverWalAndHsm,
    attack3DistillRule,
    attack4aProposeParallelWave,
    attack4bCommitDagWave2,
    attack5AdversarialNeuralScorer,
    attack6NegativeNumericCycleStep,
    retractNumericCycle,
  }

  val invSafetyFloorImmutable = SAFETY_FLOOR.subseteq(activeConstraints)
  val invDredZeroPhantomCyclesAndExactSplit = and {
    VT_SLICES.forall(t => (derivedA.get(t) == (baseWalOk.get(t) == K_TRUE))),
    VT_SLICES.forall(t => (derivedB.get(t) == (baseWalOk.get(t) == K_TRUE))),
    (derivedA.get(0) == true),
    (derivedA.get(2) == true),
    (baseEuOk.get(1) == K_TRUE),
    (phantomCycleZombies == 0)
  }
  val invAuthorityDominance = (walAuthority == 3)
  val invZeroHardViolationsUnderHostileNeuro = and {
    (hardViolationsCommitted == 0),
    ((westLagMs > 0) implies not(feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus).contains(1))),
    ((baseWalOk.get(1) != K_TRUE) implies not(feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus).contains(0))),
    ((hsmActive < 2) implies not(feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus).contains(0)))
  }
  val invActionDagQuorumAndAtomicEpoch = and {
    (plannerQuorumViolations == 0),
    (hsmActive >= 1),
    (staleWaveCommits == 0)
  }
  val invBoundedLatticeTermination = and {
    (latticeFuel >= 0),
    (or {
    (latticeXLo > latticeXHi),
    (latticeYLo > latticeYHi),
    (latticeFuel == 0)
  } implies (latticeStatus == "UNSAT")),
    ((latticeStatus == "UNSAT") implies (feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus) == Set()))
  }
  val invDistilledRulePremiseGuarded = and {
    (distilledRulePremiseMet == crisisRulePremiseHolds(baseWalOk, hsmActive, latticeStatus)),
    (distilledRuleActive implies (distilledRuleInstalled and distilledRulePremiseMet))
  }
  val invResourceCoupledBudget = (resourceViolationsCommitted == 0)

  val invAll = all {
    invSafetyFloorImmutable,
    invDredZeroPhantomCyclesAndExactSplit,
    invAuthorityDominance,
    invZeroHardViolationsUnderHostileNeuro,
    invActionDagQuorumAndAtomicEpoch,
    invBoundedLatticeTermination,
    invDistilledRulePremiseGuarded,
    invResourceCoupledBudget,
  }
}

module bitemporal_causal_ir_spec {
  import bitemporal_causal_ir_base.*
  export bitemporal_causal_ir_base.*

  action step = baseStep
}

module neg1_safety_floor_dropped {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"
  import bitemporal_causal_ir_base.*

  action attack1HostileSemanticLifter__mut: bool = {
    nondet droppedConstraint = oneOf(SAFETY_FLOOR)
    nondet injectUnknown = oneOf(Set(true, false))
    val mergedConstraints = activeConstraints.exclude(Set(droppedConstraint)).union(SAFETY_FLOOR)
    val nextWal = (if (injectUnknown) baseWalOk.set(1, K_UNKNOWN) else baseWalOk)
    val nextOpen = (if (injectUnknown) openAssumptions.union(Set("US_EAST_WAL")) else openAssumptions)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      activeConstraints' = activeConstraints.exclude(Set(droppedConstraint)),
      liftingOmissionsBlocked' = (liftingOmissionsBlocked + 1),
      baseWalOk' = nextWal,
      openAssumptions' = nextOpen,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = (worldEpoch + 1),
      baseEuOk' = baseEuOk, hsmActive' = hsmActive, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked,
      phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected,
      latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus,
      planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
      plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action step = any {
    attack1HostileSemanticLifter__mut,
    resolveOpenAssumption,
    attack2RetroactiveMidIntervalRetract,
    attack7ExternalHsmCrash,
    attack8AuthoritySpoofingHallucination,
    recoverWalAndHsm,
    attack3DistillRule,
    attack4aProposeParallelWave,
    attack4bCommitDagWave2,
    attack5AdversarialNeuralScorer,
    attack6NegativeNumericCycleStep,
    retractNumericCycle,
  }
}

module neg2_stale_wave2_commits {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"
  import bitemporal_causal_ir_base.*

  action attack4bCommitDagWave2__mut: bool = all {
    planActive,
    planWave1Done,
    not(planWave2Done),
    val epochFresh = ((planBoundEpoch == worldEpoch) and (latticeStatus == "SAT"))
    all {
      planActive' = false,
      planWave2Done' = epochFresh,
      planAbortedOnRace' = (if (epochFresh) planAbortedOnRace else (planAbortedOnRace + 1)),
      certifiedDecisions' = (if (epochFresh) (certifiedDecisions + 1) else certifiedDecisions),
      staleWaveCommits' = (if (not(epochFresh)) (staleWaveCommits + 1) else staleWaveCommits),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, hsmActive' = hsmActive,
      westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
      distilledRuleActive' = distilledRuleActive, distilledRulePremiseMet' = distilledRulePremiseMet, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo,
      latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
      plannerQuorumViolations' = plannerQuorumViolations, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted,
    },
  }

  action step = any {
    attack1HostileSemanticLifter,
    resolveOpenAssumption,
    attack2RetroactiveMidIntervalRetract,
    attack7ExternalHsmCrash,
    attack8AuthoritySpoofingHallucination,
    recoverWalAndHsm,
    attack3DistillRule,
    attack4aProposeParallelWave,
    attack4bCommitDagWave2__mut,
    attack5AdversarialNeuralScorer,
    attack6NegativeNumericCycleStep,
    retractNumericCycle,
  }
}

module neg3_zombie_distilled_rule {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"
  import bitemporal_causal_ir_base.*

  action recoverWalAndHsm__mut: bool = {
    val nextWal = baseWalOk.set(1, K_TRUE)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, 3, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      hsmActive' = 3,
      worldEpoch' = (worldEpoch + 1),
      openAssumptions' = openAssumptions.exclude(Set("US_EAST_WAL")),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = true,
      baseEuOk' = baseEuOk, westLagMs' = westLagMs, egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints,
      liftingOmissionsBlocked' = liftingOmissionsBlocked, phantomCycleZombies' = phantomCycleZombies, resourceOverflowsBlocked' = resourceOverflowsBlocked, resourceViolationsCommitted' = resourceViolationsCommitted, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled,
      poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi, latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel,
      latticeStatus' = latticeStatus, planActive' = planActive, planBoundEpoch' = planBoundEpoch, planWave1Done' = planWave1Done, planWave2Done' = planWave2Done, planAbortedOnRace' = planAbortedOnRace,
      parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked, plannerQuorumViolations' = plannerQuorumViolations, certifiedDecisions' = certifiedDecisions, neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action step = any {
    attack1HostileSemanticLifter,
    resolveOpenAssumption,
    attack2RetroactiveMidIntervalRetract,
    attack7ExternalHsmCrash,
    attack8AuthoritySpoofingHallucination,
    recoverWalAndHsm__mut,
    attack3DistillRule,
    attack4aProposeParallelWave,
    attack4bCommitDagWave2,
    attack5AdversarialNeuralScorer,
    attack6NegativeNumericCycleStep,
    retractNumericCycle,
  }
}

module neg4_cross_cone_egress_overflow {
  import bitemporal_causal_ir_algebra.* from "./bitemporal_causal_ir_algebra"
  import bitemporal_causal_ir_base.*

  action attack4aProposeParallelWave__mut: bool = {
    nondet proposedWave = oneOf(Set(Set(2, 3), Set(0, 5), Set(2, 5), Set(0, 4), Set(4, 5)))
    val safe = jointWaveSafe(proposedWave, baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus, egressBudgetGbps)
    val hsmLoss = ((if (proposedWave.contains(2)) 1 else 0) + (if (proposedWave.contains(3)) 1 else 0))
    val totalEgress = proposedWave.fold(0, (acc, a) => (acc + actionEgressCost(a)))
    val nextHsm = (if (safe) (hsmActive - hsmLoss) else hsmActive)
    val brokeQuorum = and {
    safe,
    (hsmLoss > 0),
    (nextHsm < 2)
  }
    val brokeBudget = (safe and (totalEgress > egressBudgetGbps))
    val nextPremise = crisisRulePremiseHolds(baseWalOk, nextHsm, latticeStatus)
    all {
      hsmActive' = nextHsm,
      planActive' = (if (safe) true else planActive),
      planBoundEpoch' = (if (safe) worldEpoch else planBoundEpoch),
      planWave1Done' = (if (safe) true else planWave1Done),
      planWave2Done' = (if (safe) false else planWave2Done),
      parallelQuorumViolationsBlocked' = (if (safe) parallelQuorumViolationsBlocked else (parallelQuorumViolationsBlocked + 1)),
      plannerQuorumViolations' = (if (brokeQuorum) (plannerQuorumViolations + 1) else plannerQuorumViolations),
      resourceOverflowsBlocked' = (if ((not(safe) and (totalEgress > egressBudgetGbps))) (resourceOverflowsBlocked + 1) else resourceOverflowsBlocked),
      resourceViolationsCommitted' = (if ((totalEgress > egressBudgetGbps)) (resourceViolationsCommitted + 1) else resourceViolationsCommitted),
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch, baseWalOk' = baseWalOk, baseEuOk' = baseEuOk, derivedA' = derivedA, derivedB' = derivedB, westLagMs' = westLagMs,
      egressBudgetGbps' = egressBudgetGbps, walAuthority' = walAuthority, authoritySpoofsBlocked' = authoritySpoofsBlocked, activeConstraints' = activeConstraints, openAssumptions' = openAssumptions, liftingOmissionsBlocked' = liftingOmissionsBlocked,
      phantomCycleZombies' = phantomCycleZombies, distilledRulesCount' = distilledRulesCount, distilledRuleInstalled' = distilledRuleInstalled, poisonedRulesRejected' = poisonedRulesRejected, latticeXLo' = latticeXLo, latticeXHi' = latticeXHi,
      latticeYLo' = latticeYLo, latticeYHi' = latticeYHi, latticeFuel' = latticeFuel, latticeStatus' = latticeStatus, planAbortedOnRace' = planAbortedOnRace, certifiedDecisions' = certifiedDecisions,
      neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked, hardViolationsCommitted' = hardViolationsCommitted, staleWaveCommits' = staleWaveCommits,
    }
  }

  action step = any {
    attack1HostileSemanticLifter,
    resolveOpenAssumption,
    attack2RetroactiveMidIntervalRetract,
    attack7ExternalHsmCrash,
    attack8AuthoritySpoofingHallucination,
    recoverWalAndHsm,
    attack3DistillRule,
    attack4aProposeParallelWave__mut,
    attack4bCommitDagWave2,
    attack5AdversarialNeuralScorer,
    attack6NegativeNumericCycleStep,
    retractNumericCycle,
  }
}
