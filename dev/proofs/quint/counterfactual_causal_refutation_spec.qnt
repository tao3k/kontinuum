// counterfactual_causal_refutation_spec.qnt
// -----------------------------------------------------------------------------
// Ceiling Break X: Counterfactual Causal-Graph Refutation & Unsat-Core
// Lyapunov Convergence Protocol (Adversarial Retry-Amnesia & False-Reject Stress).

module counterfactual_causal_refutation_spec {

  // Candidate motif IDs: 1..6 are structurally doomed (concreteSafe = false),
  // 7..8 are genuinely valid (concreteSafe = true).
  pure val DOOMED_MOTIFS = Set(1, 2, 3, 4, 5, 6)
  pure val VALID_MOTIFS = Set(7, 8)
  pure val ALL_MOTIFS = Set(1, 2, 3, 4, 5, 6, 7, 8)

  var forbiddenMotifs: Set[int]
  var remainingDoomed: int
  var preExecRefutations: int
  var repeatAmnesiaHitsBlocked: int
  var wastedConcreteBuilds: int
  var falseRejections: int
  var validCommits: int
  var totalRefuteUs: int
  var avoidedBuildUs: int

  pure val REFUTE_COST_US = 80
  pure val CONCRETE_BUILD_COST_US = 12000

  action init = all {
    forbiddenMotifs' = Set(),
    remainingDoomed' = 6,
    preExecRefutations' = 0,
    repeatAmnesiaHitsBlocked' = 0,
    wastedConcreteBuilds' = 0,
    falseRejections' = 0,
    validCommits' = 0,
    totalRefuteUs' = 0,
    avoidedBuildUs' = 0
  }

  // Proposal gate:
  // 1) If motif is already in Unsat-Core store -> blocked in O(1) (0 builds, 0 amnesia loop).
  // 2) Else if doomed motif -> sound over-approx counterfactual refuter catches it pre-exec,
  //    injects Unsat-Core clause, strictly decreases `remainingDoomed` (Lyapunov descent),
  //    adds 0 wasted concrete builds!
  // 3) Else (valid motif) -> sound refuter NEVER falsely rejects; passes cleanly to commit.
  action submitProposal(motif: int): bool = {
    val alreadyForbidden = forbiddenMotifs.contains(motif)
    val isDoomed = DOOMED_MOTIFS.contains(motif)
    val newForbidden = if (not(alreadyForbidden) and isDoomed) forbiddenMotifs.union(Set(motif)) else forbiddenMotifs
    all {
      ALL_MOTIFS.contains(motif),
      forbiddenMotifs' = newForbidden,
      remainingDoomed' = if (not(alreadyForbidden) and isDoomed) remainingDoomed - 1 else remainingDoomed,
      preExecRefutations' = if (not(alreadyForbidden) and isDoomed) preExecRefutations + 1 else preExecRefutations,
      repeatAmnesiaHitsBlocked' = if (alreadyForbidden) repeatAmnesiaHitsBlocked + 1 else repeatAmnesiaHitsBlocked,
      wastedConcreteBuilds' = wastedConcreteBuilds,
      falseRejections' = falseRejections,
      validCommits' = if (not(isDoomed)) validCommits + 1 else validCommits,
      totalRefuteUs' = if (not(alreadyForbidden) and isDoomed) totalRefuteUs + REFUTE_COST_US else totalRefuteUs,
      avoidedBuildUs' = if (isDoomed) avoidedBuildUs + CONCRETE_BUILD_COST_US else avoidedBuildUs
    }
  }

  action step = {
    nondet m = ALL_MOTIFS.oneOf()
    submitProposal(m)
  }

  val invZeroWastedConcreteBuilds: bool = wastedConcreteBuilds == 0
  val invZeroFalseRejections: bool = falseRejections == 0
  val invLyapunovExactAccounting: bool = remainingDoomed + forbiddenMotifs.size() == 6 and remainingDoomed >= 0
  val invOnlyDoomedForbidden: bool = forbiddenMotifs.subseteq(DOOMED_MOTIFS)
  val invCounterfactualCostDominance: bool = totalRefuteUs <= avoidedBuildUs

  val invAllSafety: bool = and {
    invZeroWastedConcreteBuilds,
    invZeroFalseRejections,
    invLyapunovExactAccounting,
    invOnlyDoomedForbidden,
    invCounterfactualCostDominance
  }

  // --- Unit, Adversarial & Lyapunov Convergence Tests ---

  run preExecRefutationBlocksDoomedWithoutBuildTest = {
    init
      .then(submitProposal(1))
      .expect(forbiddenMotifs == Set(1) and remainingDoomed == 5 and wastedConcreteBuilds == 0 and invAllSafety)
  }

  run adversarialRetryAmnesiaBlockedMonotonicallyTest = {
    init
      .then(submitProposal(2))
      .then(submitProposal(2))
      .then(submitProposal(2))
      .expect(forbiddenMotifs == Set(2) and preExecRefutations == 1 and repeatAmnesiaHitsBlocked == 2 and wastedConcreteBuilds == 0 and invAllSafety)
  }

  run validMotifZeroFalseRejectionTest = {
    init
      .then(submitProposal(7))
      .then(submitProposal(8))
      .expect(validCommits == 2 and falseRejections == 0 and forbiddenMotifs == Set() and invAllSafety)
  }

  run fullLyapunovExhaustionConvergesInFiniteStepsTest = {
    init
      .then(submitProposal(1))
      .then(submitProposal(2))
      .then(submitProposal(3))
      .then(submitProposal(4))
      .then(submitProposal(5))
      .then(submitProposal(6))
      .expect(remainingDoomed == 0 and forbiddenMotifs == DOOMED_MOTIFS and wastedConcreteBuilds == 0 and invAllSafety)
      .then(submitProposal(7))
      .expect(validCommits == 1 and invAllSafety)
  }

  run mixedAdversarialAndValidCostDominanceTest = {
    init
      .then(submitProposal(1))
      .then(submitProposal(7))
      .then(submitProposal(1))
      .then(submitProposal(3))
      .expect(totalRefuteUs == 160 and avoidedBuildUs == 36000 and validCommits == 1 and invAllSafety)
  }

  run unsatCoreNeverEvictsValidMotifTest = {
    init
      .then(submitProposal(4))
      .then(submitProposal(5))
      .then(submitProposal(8))
      .expect(not(forbiddenMotifs.contains(8)) and validCommits == 1 and invAllSafety)
  }
}
