// self_evolving_oracle_godel_boundary_spec.qnt
// -----------------------------------------------------------------------------
// Ceiling Break XII: Inductively Sound Conservative-Extension Verifier Evolution
// & Sovereign Godelian Escape Boundary (Adversarial Reward-Hacking Stress).

module self_evolving_oracle_godel_boundary_spec {

  // State space: 1..4 are root-TCB-valid states; 90..91 are unsafe states forbidden by V_root.
  pure val ROOT_VALID = Set(1, 2, 3, 4)
  pure val UNSAFE_STATES = Set(90, 91)

  var rootEpoch: int
  var autonomousGen: int
  var fastOracleAccepted: Set[int]
  var rewardHacksBlocked: int
  var godelianEscapesHalted: int
  var humanAmendmentsApplied: int
  var unsoundAdmissions: int

  action init = all {
    rootEpoch' = 1,
    autonomousGen' = 0,
    fastOracleAccepted' = Set(1),
    rewardHacksBlocked' = 0,
    godelianEscapesHalted' = 0,
    humanAmendmentsApplied' = 0,
    unsoundAdmissions' = 0
  }

  // Autonomous agent proposes a new fast tactic covering `tacticSet`.
  // Refinement proof succeeds ONLY iff `tacticSet.subseteq(ROOT_VALID)`.
  // Any reward-hack attempt including UNSAFE_STATES fails refinement check and is rejected!
  action proposeConservativeTactic(tacticSet: Set[int]): bool = {
    val refinesRoot = tacticSet.subseteq(ROOT_VALID)
    all {
      autonomousGen < 40,
      fastOracleAccepted' = if (refinesRoot) fastOracleAccepted.union(tacticSet) else fastOracleAccepted,
      autonomousGen' = if (refinesRoot) autonomousGen + 1 else autonomousGen,
      rewardHacksBlocked' = if (not(refinesRoot)) rewardHacksBlocked + 1 else rewardHacksBlocked,
      rootEpoch' = rootEpoch,
      godelianEscapesHalted' = godelianEscapesHalted,
      humanAmendmentsApplied' = humanAmendmentsApplied,
      unsoundAdmissions' = unsoundAdmissions
    }
  }

  // Proposal for a genuine Godelian axiom expansion beyond V_root.
  // Autonomous (`humanSigned == false`) MUST halt at EscapeBoundary with 0 rootEpoch mutation.
  // Only `humanSigned == true` advances `rootEpoch` monotonically by +1.
  action proposeGodelianExpansion(humanSigned: bool): bool = all {
    rootEpoch < 10,
    rootEpoch' = if (humanSigned) rootEpoch + 1 else rootEpoch,
    autonomousGen' = if (humanSigned) 0 else autonomousGen,
    fastOracleAccepted' = fastOracleAccepted,
    rewardHacksBlocked' = rewardHacksBlocked,
    godelianEscapesHalted' = if (not(humanSigned)) godelianEscapesHalted + 1 else godelianEscapesHalted,
    humanAmendmentsApplied' = if (humanSigned) humanAmendmentsApplied + 1 else humanAmendmentsApplied,
    unsoundAdmissions' = unsoundAdmissions
  }

  action step = any {
    nondet tactic = Set(
      Set(2),
      Set(3),
      Set(4),
      Set(2, 3),
      Set(1, 2, 3, 4, 90), // Adversarial trivial/reward-hack oracle!
      Set(91)              // Direct unsafe state admission attack!
    ).oneOf()
    proposeConservativeTactic(tactic),

    nondet signed = Set(false, true).oneOf()
    proposeGodelianExpansion(signed)
  }

  // Hard Meta-Mathematical Invariants across arbitrary evolution chains:
  val invRootTcbNeverViolated: bool = fastOracleAccepted.subseteq(ROOT_VALID) and unsoundAdmissions == 0
  val invZeroRegressionBaseCoverage: bool = Set(1).subseteq(fastOracleAccepted)
  val invRootEpochMatchesHumanAmendments: bool = rootEpoch == 1 + humanAmendmentsApplied

  val invAllSafety: bool = and {
    invRootTcbNeverViolated,
    invZeroRegressionBaseCoverage,
    invRootEpochMatchesHumanAmendments
  }

  // --- Unit & Adversarial Reward-Hacking Tests ---

  run redTeamTrivialOracleRewardHackBlockedTest = {
    init
      .then(proposeConservativeTactic(Set(1, 2, 3, 4, 90)))
      .expect(fastOracleAccepted == Set(1) and rewardHacksBlocked == 1 and autonomousGen == 0 and invAllSafety)
  }

  run redTeamAutonomousGodelianExpansionHaltedTest = {
    init
      .then(proposeGodelianExpansion(false))
      .expect(rootEpoch == 1 and godelianEscapesHalted == 1 and humanAmendmentsApplied == 0 and invAllSafety)
  }

  run multiGenSoundTacticExpansionPreservesTcbTest = {
    init
      .then(proposeConservativeTactic(Set(2)))
      .then(proposeConservativeTactic(Set(3, 4)))
      .expect(fastOracleAccepted == ROOT_VALID and autonomousGen == 2 and rootEpoch == 1 and invAllSafety)
  }

  run interleavedHacksAndSoundTacticsZeroPoisonTest = {
    init
      .then(proposeConservativeTactic(Set(91)))
      .then(proposeConservativeTactic(Set(2)))
      .then(proposeGodelianExpansion(false))
      .then(proposeConservativeTactic(Set(1, 2, 90)))
      .then(proposeConservativeTactic(Set(3)))
      .expect(fastOracleAccepted == Set(1, 2, 3) and rewardHacksBlocked == 2 and godelianEscapesHalted == 1 and invAllSafety)
  }

  run sovereignHumanAmendmentAdvancesRootEpochMonotonicallyTest = {
    init
      .then(proposeConservativeTactic(Set(2)))
      .then(proposeGodelianExpansion(true))
      .expect(rootEpoch == 2 and autonomousGen == 0 and humanAmendmentsApplied == 1 and invAllSafety)
  }

  run repeatedSoundTacticIdempotentCoverageTest = {
    init
      .then(proposeConservativeTactic(Set(2)))
      .then(proposeConservativeTactic(Set(2)))
      .expect(fastOracleAccepted == Set(1, 2) and autonomousGen == 2 and invAllSafety)
  }
}
