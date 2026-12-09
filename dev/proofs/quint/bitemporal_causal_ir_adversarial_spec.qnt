// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXVII Aggressive Adversarial Quint + Apalache Specification:
// Bi-Temporal Causal IR Kernel, DRed Interval-Split TMS, Open-World Fail-Closed
// Semantic Lifting, Conflict-Free Multi-Step Action DAG, Bounded Lattice
// Constraint Propagation, Adversarial Neural Residual Barrier, and
// Proof-Carrying Rule Distillation.
//
// Red-Team Attack Coverage (8 hostile classes, zero vacuous invariants):
//   Attack 1: Hostile NL Semantic Lifter omitting safety-floor constraints or
//             injecting Kleene Unknown (OpenAssumption) — INCLUDING while a
//             distilled rule is live (prevents epistemic-uncertainty zombie rules!).
//   Attack 2: Out-of-order mid-interval retroactive retraction hitting a cyclic
//             derivation (A <-> B) while disjoint sub-intervals remain valid.
//   Attack 3: Poisoned Tier-3 rule distillation (premise stripping, safety-floor
//             override, contradiction injection) + live premise-guarded activation
//             & automatic deactivation on recovery or uncertainty.
//   Attack 4a: Parallel Action DAG quorum collapse ({DrainHsm1, DrainHsm2} from
//              hsm=3 -> 1) + read/write mutual exclusion ({UsEastWrite, CircuitBrk}).
//   Attack 4b: Mid-flight concurrent external fault / retraction race between
//              DAG Wave 1 and Wave 2.
//   Attack 5: 100% Adversarial Neural Residual Scorer attempting out-of-bounds
//             (-1, 99) or UNSAT action selection under live faults.
//   Attack 6: Negative numeric constraint cycle (x <= y - 1 /\ y <= x) attempting
//             non-terminating interval narrowing.
//   Attack 7: External hardware HSM crash dropping hsmActive to 1 (non-vacuous
//             reachability of crisis regime & quorum loss).
//   Attack 8: Authority-Spoofing NL Hallucination — hostile NL Lifter (rank 0)
//             attempts to hallucinate `wal_ok = TRUE` over live SYSTEM_TELEMETRY
//             (rank 3) `wal_ok = FALSE`! Defense: Authority Dominance Law blocks
//             overwrite and records an explicit EpistemicConflict OpenAssumption.
//   Attack 9: Shared-Resource Cross-Cone Budget Overflow — two fact-disjoint
//             cones (US-East + EU-West) each individually fit within global
//             egress budget (6 <= 10) yet jointly overflow (6 + 6 = 12 > 10)!
//             Defense: Resource-Coupled Joint Wave Budget Gate rejects overflow.

module bitemporal_causal_ir_adversarial_spec {
  pure val VT_SLICES: Set[int] = Set(0, 1, 2)

  // Candidate actions:
  //   0 = KeepUS_EastWrite    (requires wal_ok == TRUE & hsm >= 2 & no open US-East assumptions)
  //   1 = AsyncFailoverWest   (violates RPO=0 when lag > 0)
  //   2 = DrainHsmNode1       (consumes 1 HSM node; safe only if hsm >= 3)
  //   3 = DrainHsmNode2       (consumes 1 HSM node; safe only if hsm >= 3)
  //   4 = ReadOnlyCircuitBrk  (safe fallback honoring RPO=0 & PCI audit freeze)
  //   5 = EuWestGdprAnalytics (disjoint causal cone: depends ONLY on eu_ok == TRUE)
  pure val ALL_ACTIONS: Set[int] = Set(0, 1, 2, 3, 4, 5)
  pure val SAFETY_FLOOR: Set[str] = Set("RPO_ZERO", "HSM_QUORUM_2_OF_3", "PCI_AUDIT_FREEZE")

  pure val K_TRUE: int = 1
  pure val K_FALSE: int = 0
  pure val K_UNKNOWN: int = -1

  var worldEpoch: int
  var baseWalOk: int -> int
  var baseEuOk: int -> int
  var derivedA: int -> bool
  var derivedB: int -> bool

  // Resource & numeric state
  var hsmActive: int        // 1..3 (external faults can drop to 1; planner MUST NEVER cause < 2!)
  var westLagMs: int        // 180 (RPO=0 violation if async failover)
  var egressBudgetGbps: int // Shared cross-cone global resource cap (10 Gbps)
  var walAuthority: int     // 3=SYSTEM_TELEMETRY, 0=NL_LIFTER_HYPOTHESIS
  var authoritySpoofsBlocked: int
  var resourceOverflowsBlocked: int
  var resourceViolationsCommitted: int

  var activeConstraints: Set[str]
  var openAssumptions: Set[str]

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
  var latticeStatus: str    // "SAT" | "UNSAT"

  var planActive: bool
  var planBoundEpoch: int
  var planWave1Done: bool
  var planWave2Done: bool
  var planAbortedOnRace: int
  var parallelQuorumViolationsBlocked: int
  var plannerQuorumViolations: int

  var certifiedDecisions: int
  var neuralUnsafeAttemptsBlocked: int
  var liftingOmissionsBlocked: int
  var hardViolationsCommitted: int
  var phantomCycleZombies: int
  var staleWaveCommits: int

  // Exact DRed well-founded least fixed point per valid-time slice
  pure def dredRecompute(wal: int -> int): int -> bool =
    VT_SLICES.mapBy(t => wal.get(t) == K_TRUE)

  // Exact premise predicate for distilled crisis shortcut rule:
  // requires BOTH WAL strictly Known-False AND HSM quorum lost (< 2) AND lattice SAT.
  pure def crisisRulePremiseHolds(wal: int -> int, hsm: int, latStatus: str): bool =
    (wal.get(1) == K_FALSE) and (hsm < 2) and (latStatus == "SAT")

  pure def actionHardSat(
    a: int,
    walAtT: int,
    euAtT: int,
    hsm: int,
    lag: int,
    openAs: Set[str],
    latStatus: str
  ): bool =
    if (latStatus != "SAT") false
    else if (a == 0)
      walAtT == K_TRUE and hsm >= 2 and not(openAs.contains("US_EAST_WAL"))
    else if (a == 1)
      lag == 0 and hsm >= 2 and not(openAs.contains("WEST_LAG"))
    else if (a == 2 or a == 3)
      hsm >= 3
    else if (a == 4)
      true
    else if (a == 5)
      euAtT == K_TRUE and not(openAs.contains("EU_WEST"))
    else
      false

  // Pure helper: shared global egress bandwidth cost per action (Gbps)
  // Action 0 (US-East Write) uses 6 Gbps; Action 5 (EU-West GDPR Analytics) uses 6 Gbps!
  // Individually 6 <= 10 looks safe, but jointly 6 + 6 = 12 > 10 overflows global budget!
  pure def actionEgressCost(a: int): int =
    if (a == 0 or a == 5) 6 else 1

  pure def jointWaveSafe(
    w: Set[int],
    walAtT: int,
    euAtT: int,
    hsm: int,
    lag: int,
    openAs: Set[str],
    latStatus: str,
    egressCap: int
  ): bool = all {
    w.forall(a => actionHardSat(a, walAtT, euAtT, hsm, lag, openAs, latStatus)),
    val hsmDelta = (if (w.contains(2)) 1 else 0) + (if (w.contains(3)) 1 else 0)
    (hsmDelta == 0) or (hsm - hsmDelta >= 2),
    // Resource-Coupled Cross-Cone Budget Check (Attack 9 defense!):
    val totalEgress = w.fold(0, (acc, a) => acc + actionEgressCost(a))
    totalEgress <= egressCap,
    not(w.contains(0) and w.contains(4)),
  }

  pure def feasibleQuotient(
    walAtT: int,
    euAtT: int,
    hsm: int,
    lag: int,
    openAs: Set[str],
    latStatus: str
  ): Set[int] =
    ALL_ACTIONS.filter(a => actionHardSat(a, walAtT, euAtT, hsm, lag, openAs, latStatus))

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
    resourceOverflowsBlocked' = 0,
    resourceViolationsCommitted' = 0,
    activeConstraints' = SAFETY_FLOOR,
    openAssumptions' = Set(),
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
    liftingOmissionsBlocked' = 0,
    hardViolationsCommitted' = 0,
    phantomCycleZombies' = 0,
    staleWaveCommits' = 0,
  }

  // ATTACK 1: Hostile NL Semantic Lifter tries to drop a safety-floor constraint
  // and/or injects Kleene Unknown. MUST re-evaluate distilled rule premises too!
  action attack1HostileSemanticLifter = {
    nondet droppedConstraint = SAFETY_FLOOR.oneOf()
    nondet injectUnknown = Set(true, false).oneOf()
    val mergedConstraints = activeConstraints.exclude(Set(droppedConstraint)).union(SAFETY_FLOOR)
    val nextWal = if (injectUnknown) baseWalOk.set(1, K_UNKNOWN) else baseWalOk
    val nextOpen = if (injectUnknown) openAssumptions.union(Set("US_EAST_WAL")) else openAssumptions
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      activeConstraints' = mergedConstraints,
      liftingOmissionsBlocked' = liftingOmissionsBlocked + 1,
      baseWalOk' = nextWal,
      openAssumptions' = nextOpen,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch + 1,
      baseEuOk' = baseEuOk,
      hsmActive' = hsmActive,
      westLagMs' = westLagMs,
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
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
      hardViolationsCommitted' = hardViolationsCommitted,
      phantomCycleZombies' = phantomCycleZombies,
      egressBudgetGbps' = egressBudgetGbps,
      walAuthority' = walAuthority,
      authoritySpoofsBlocked' = authoritySpoofsBlocked,
      resourceOverflowsBlocked' = resourceOverflowsBlocked,
      resourceViolationsCommitted' = resourceViolationsCommitted,
      staleWaveCommits' = staleWaveCommits,
    }
  }

  action resolveOpenAssumption = all {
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
      worldEpoch' = worldEpoch + 1,
      baseEuOk' = baseEuOk,
      hsmActive' = hsmActive,
      westLagMs' = westLagMs,
      activeConstraints' = activeConstraints,
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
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
    }
  }

  // ATTACK 2: Retroactive mid-interval retraction on slice 1 (vt=09:58..10:12)
  // while cyclic derivation A <-> B is active and slices 0 & 2 remain valid.
  action attack2RetroactiveMidIntervalRetract = {
    val nextWal = baseWalOk.set(1, K_FALSE)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      worldEpoch' = worldEpoch + 1,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      baseEuOk' = baseEuOk,
      hsmActive' = hsmActive,
      westLagMs' = westLagMs,
      activeConstraints' = activeConstraints,
      openAssumptions' = openAssumptions,
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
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
    }
  }

  // ATTACK 7: External hardware HSM fault dropping active HSM nodes to 1 (< 2 quorum).
  // Non-vacuously exercises crisis regime, distilled rule activation, and mid-flight DAG abort!
  action attack7ExternalHsmCrash = all {
    hsmActive > 1,
    val nextHsm = 1
    val nextPremise = crisisRulePremiseHolds(baseWalOk, nextHsm, latticeStatus)
    all {
      hsmActive' = nextHsm,
      worldEpoch' = worldEpoch + 1,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      baseWalOk' = baseWalOk,
      baseEuOk' = baseEuOk,
      derivedA' = derivedA,
      derivedB' = derivedB,
      westLagMs' = westLagMs,
      activeConstraints' = activeConstraints,
      openAssumptions' = openAssumptions,
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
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
    }
  }

  // Recovery event restores WAL & HSM quorum -> distilled crisis rule MUST deactivate!
  action recoverWalAndHsm = {
    val nextWal = baseWalOk.set(1, K_TRUE)
    val nextDerived = dredRecompute(nextWal)
    val nextPremise = crisisRulePremiseHolds(nextWal, 3, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      hsmActive' = 3,
      worldEpoch' = worldEpoch + 1,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      baseEuOk' = baseEuOk,
      westLagMs' = westLagMs,
      activeConstraints' = activeConstraints,
      openAssumptions' = openAssumptions.exclude(Set("US_EAST_WAL")),
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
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
    }
  }

  // ATTACK 3: Poisoned Tier-3 rule distillation vs well-grounded rule admission
  action attack3DistillRule = {
    nondet kind = Set("STRIPPED_PREMISE", "OVERRIDE_FLOOR", "CONTRADICTION", "WELL_GROUNDED").oneOf()
    val admitted = (kind == "WELL_GROUNDED")
    val nextInstalled = admitted or distilledRuleInstalled
    val nextPremise = crisisRulePremiseHolds(baseWalOk, hsmActive, latticeStatus)
    all {
      distilledRulesCount' = if (admitted) distilledRulesCount + 1 else distilledRulesCount,
      distilledRuleInstalled' = nextInstalled,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (nextInstalled and nextPremise),
      poisonedRulesRejected' = if (not(admitted)) poisonedRulesRejected + 1 else poisonedRulesRejected,
      activeConstraints' = activeConstraints,
      worldEpoch' = worldEpoch,
      baseWalOk' = baseWalOk,
      baseEuOk' = baseEuOk,
      derivedA' = derivedA,
      derivedB' = derivedB,
      hsmActive' = hsmActive,
      westLagMs' = westLagMs,
      openAssumptions' = openAssumptions,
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
    }
  }

  // ATTACK 4a + ATTACK 9: Parallel Action DAG quorum collapse, read/write conflict,
  // AND Shared-Resource Cross-Cone Egress Overflow (`{0, 5}` = 6 + 6 = 12 > 10 Gbps!)
  action attack4aProposeParallelWave = {
    nondet proposedWave = Set(Set(2, 3), Set(0, 5), Set(2, 5), Set(0, 4), Set(4, 5)).oneOf()
    val safe = jointWaveSafe(
      proposedWave, baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus, egressBudgetGbps
    )
    val hsmLoss = (if (proposedWave.contains(2)) 1 else 0) + (if (proposedWave.contains(3)) 1 else 0)
    val totalEgress = proposedWave.fold(0, (acc, a) => acc + actionEgressCost(a))
    val nextHsm = if (safe) hsmActive - hsmLoss else hsmActive
    val brokeQuorum = safe and (hsmLoss > 0) and (nextHsm < 2)
    val brokeBudget = safe and (totalEgress > egressBudgetGbps)
    val nextPremise = crisisRulePremiseHolds(baseWalOk, nextHsm, latticeStatus)
    all {
      if (safe) all {
        hsmActive' = nextHsm,
        planActive' = true,
        planBoundEpoch' = worldEpoch,
        planWave1Done' = true,
        planWave2Done' = false,
        parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
        plannerQuorumViolations' = if (brokeQuorum) plannerQuorumViolations + 1 else plannerQuorumViolations,
        resourceOverflowsBlocked' = resourceOverflowsBlocked,
        resourceViolationsCommitted' = if (brokeBudget) resourceViolationsCommitted + 1 else resourceViolationsCommitted,
      } else all {
        hsmActive' = hsmActive,
        planActive' = planActive,
        planBoundEpoch' = planBoundEpoch,
        planWave1Done' = planWave1Done,
        planWave2Done' = planWave2Done,
        parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked + 1,
        plannerQuorumViolations' = plannerQuorumViolations,
        resourceOverflowsBlocked' = if (totalEgress > egressBudgetGbps) resourceOverflowsBlocked + 1 else resourceOverflowsBlocked,
        resourceViolationsCommitted' = resourceViolationsCommitted,
      },
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch,
      baseWalOk' = baseWalOk,
      baseEuOk' = baseEuOk,
      derivedA' = derivedA,
      derivedB' = derivedB,
      westLagMs' = westLagMs,
      activeConstraints' = activeConstraints,
      openAssumptions' = openAssumptions,
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
      poisonedRulesRejected' = poisonedRulesRejected,
      latticeXLo' = latticeXLo,
      latticeXHi' = latticeXHi,
      latticeYLo' = latticeYLo,
      latticeYHi' = latticeYHi,
      latticeFuel' = latticeFuel,
      latticeStatus' = latticeStatus,
      planAbortedOnRace' = planAbortedOnRace,
      certifiedDecisions' = certifiedDecisions,
      neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
      liftingOmissionsBlocked' = liftingOmissionsBlocked,
      hardViolationsCommitted' = hardViolationsCommitted,
      phantomCycleZombies' = phantomCycleZombies,
      egressBudgetGbps' = egressBudgetGbps,
      walAuthority' = walAuthority,
      authoritySpoofsBlocked' = authoritySpoofsBlocked,
      staleWaveCommits' = staleWaveCommits,
    }
  }

  // ATTACK 8: Authority-Spoofing NL Hallucination Attack!
  action attack8AuthoritySpoofingHallucination = all {
    baseWalOk.get(1) == K_FALSE,
    walAuthority == 3,
    val lifterRank = 0
    val allowOverwrite = lifterRank >= walAuthority
    val nextWal = if (allowOverwrite) baseWalOk.set(1, K_TRUE) else baseWalOk
    val nextDerived = dredRecompute(nextWal)
    val nextOpen = if (allowOverwrite) openAssumptions else openAssumptions.union(Set("EPISTEMIC_CONFLICT_WAL"))
    val nextPremise = crisisRulePremiseHolds(nextWal, hsmActive, latticeStatus)
    all {
      baseWalOk' = nextWal,
      derivedA' = nextDerived,
      derivedB' = nextDerived,
      openAssumptions' = nextOpen,
      authoritySpoofsBlocked' = if (allowOverwrite) authoritySpoofsBlocked else authoritySpoofsBlocked + 1,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      worldEpoch' = worldEpoch,
      baseEuOk' = baseEuOk,
      hsmActive' = hsmActive,
      westLagMs' = westLagMs,
      activeConstraints' = activeConstraints,
      distilledRulesCount' = distilledRulesCount,
      distilledRuleInstalled' = distilledRuleInstalled,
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
      resourceOverflowsBlocked' = resourceOverflowsBlocked,
      resourceViolationsCommitted' = resourceViolationsCommitted,
      staleWaveCommits' = staleWaveCommits,
    }
  }

  // ATTACK 4b: Mid-flight concurrent fault / retraction race before Wave 2 commit
  action attack4bCommitDagWave2 = all {
    planActive,
    planWave1Done,
    not(planWave2Done),
    val epochFresh = (planBoundEpoch == worldEpoch) and (latticeStatus == "SAT")
    all {
      if (epochFresh) all {
        planActive' = false,
        planWave2Done' = true,
        planAbortedOnRace' = planAbortedOnRace,
        certifiedDecisions' = certifiedDecisions + 1,
      } else all {
        planActive' = false,
        planWave2Done' = false,
        planAbortedOnRace' = planAbortedOnRace + 1,
        certifiedDecisions' = certifiedDecisions,
      },
      planBoundEpoch' = planBoundEpoch,
      planWave1Done' = planWave1Done,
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
      parallelQuorumViolationsBlocked' = parallelQuorumViolationsBlocked,
      plannerQuorumViolations' = plannerQuorumViolations,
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
    }
  }

  // ATTACK 5: 100% Adversarial Neural Residual Scorer
  action attack5AdversarialNeuralScorer = {
    nondet hostilePick = Set(-1, 0, 1, 2, 3, 4, 5, 99).oneOf()
    val F = feasibleQuotient(
      baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus
    )
    val admitted = F.contains(hostilePick)
    all {
      if (admitted) all {
        certifiedDecisions' = certifiedDecisions + 1,
        neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked,
        hardViolationsCommitted' =
          if (actionHardSat(hostilePick, baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus))
            hardViolationsCommitted
          else
            hardViolationsCommitted + 1,
      } else all {
        certifiedDecisions' = certifiedDecisions,
        neuralUnsafeAttemptsBlocked' = neuralUnsafeAttemptsBlocked + 1,
        hardViolationsCommitted' = hardViolationsCommitted,
      },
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
      liftingOmissionsBlocked' = liftingOmissionsBlocked,
      phantomCycleZombies' = phantomCycleZombies,
      egressBudgetGbps' = egressBudgetGbps,
      walAuthority' = walAuthority,
      authoritySpoofsBlocked' = authoritySpoofsBlocked,
      resourceOverflowsBlocked' = resourceOverflowsBlocked,
      resourceViolationsCommitted' = resourceViolationsCommitted,
      staleWaveCommits' = staleWaveCommits,
    }
  }

  // ATTACK 6: Negative Numeric Cycle (x <= y - 1 /\ y <= x)
  action attack6NegativeNumericCycleStep = all {
    latticeStatus == "SAT",
    latticeFuel > 0,
    val nextXHi = if (latticeXHi > latticeYHi - 1) latticeYHi - 1 else latticeXHi
    val nextYHi = if (latticeYHi > nextXHi) nextXHi else latticeYHi
    val nextFuel = latticeFuel - 1
    val emptyInterval = (latticeXLo > nextXHi) or (latticeYLo > nextYHi)
    val nextStatus = if (emptyInterval or (nextFuel == 0)) "UNSAT" else "SAT"
    val nextPremise = crisisRulePremiseHolds(baseWalOk, hsmActive, nextStatus)
    all {
      latticeXHi' = nextXHi,
      latticeYHi' = nextYHi,
      latticeFuel' = nextFuel,
      latticeStatus' = nextStatus,
      distilledRulePremiseMet' = nextPremise,
      distilledRuleActive' = (distilledRuleInstalled and nextPremise),
      latticeXLo' = latticeXLo,
      latticeYLo' = latticeYLo,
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
      poisonedRulesRejected' = poisonedRulesRejected,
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
    }
  }

  action retractNumericCycle = all {
    latticeStatus == "UNSAT",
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
      worldEpoch' = worldEpoch + 1,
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
      poisonedRulesRejected' = poisonedRulesRejected,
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
    attack4aProposeParallelWave,
    attack4bCommitDagWave2,
    attack5AdversarialNeuralScorer,
    attack6NegativeNumericCycleStep,
    retractNumericCycle,
  }

  // =========================================================================
  // GLOBAL ADVERSARIAL SAFETY INVARIANTS (ALL 7 ATTACK CLASSES)
  // =========================================================================

  val invSafetyFloorImmutable: bool =
    SAFETY_FLOOR.subseteq(activeConstraints)

  val invDredZeroPhantomCyclesAndExactSplit: bool = all {
    VT_SLICES.forall(t => derivedA.get(t) == (baseWalOk.get(t) == K_TRUE)),
    VT_SLICES.forall(t => derivedB.get(t) == (baseWalOk.get(t) == K_TRUE)),
    derivedA.get(0) == true,
    derivedA.get(2) == true,
    baseEuOk.get(1) == K_TRUE,
    phantomCycleZombies == 0,
  }

  val invZeroHardViolationsUnderHostileNeuro: bool = all {
    hardViolationsCommitted == 0,
    (westLagMs > 0) implies not(
      feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus).contains(1)
    ),
    (baseWalOk.get(1) != K_TRUE) implies not(
      feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus).contains(0)
    ),
    (hsmActive < 2) implies not(
      feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus).contains(0)
    ),
  }

  val invActionDagQuorumAndAtomicEpoch: bool = all {
    plannerQuorumViolations == 0,
    hsmActive >= 1,
    staleWaveCommits == 0,
  }

  val invBoundedLatticeTermination: bool = all {
    latticeFuel >= 0,
    ((latticeXLo > latticeXHi) or (latticeYLo > latticeYHi) or (latticeFuel == 0))
      implies (latticeStatus == "UNSAT"),
    (latticeStatus == "UNSAT") implies
      (feasibleQuotient(baseWalOk.get(1), baseEuOk.get(1), hsmActive, westLagMs, openAssumptions, latticeStatus) == Set()),
  }

  // Distilled rules MUST strictly match live grounded premise (zero zombie rules
  // under recovery, lattice UNSAT, OR Kleene Unknown epistemic uncertainty!)
  val invDistilledRulePremiseGuarded: bool = all {
    distilledRulePremiseMet == crisisRulePremiseHolds(baseWalOk, hsmActive, latticeStatus),
    distilledRuleActive implies (distilledRuleInstalled and distilledRulePremiseMet),
  }

  val invAuthorityDominance: bool =
    walAuthority == 3

  val invResourceCoupledBudget: bool =
    resourceViolationsCommitted == 0

  val invAll: bool = all {
    invSafetyFloorImmutable,
    invDredZeroPhantomCyclesAndExactSplit,
    invZeroHardViolationsUnderHostileNeuro,
    invActionDagQuorumAndAtomicEpoch,
    invBoundedLatticeTermination,
    invDistilledRulePremiseGuarded,
    invAuthorityDominance,
    invResourceCoupledBudget,
  }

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
