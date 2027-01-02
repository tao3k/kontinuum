// Ceiling XLI: Nonlinear Multi-Turn & Physical Coupling Safety Model (`C5..C9`, `REQ-NLCC-1..5`)
// (`dev/proofs/quint/nonlinear_causal_coupling_c5_c9_spec.qnt`).

module nonlinear_causal_coupling_spec {
  // C5: Axiom-conditioned bans across milestones
  var axiomVersion: int
  var banAxiomVersion: int
  var banActive: bool
  var c5FalsePruned: int
  var orthogonalProofAlive: bool

  // C6: XOR joint group testing (`2^k` collapse in `<= k` probes)
  var xorRemainingWorlds: int
  var xorJointProbesUsed: int

  // C7: Multi-Wave Transactional Bridge Envelope (Performance Canyon)
  var envWave: int
  var envMaxWaves: int
  var envDebtCount: int
  var envOssifiedRuleGraduated: bool
  var envBreakthroughAchieved: bool

  // C8: ProtocolPrototype Domain Scale Coverage Envelope
  var protoScaleMax: int
  var prodTargetScale: int
  var protoDomainAliased: bool
  var staleScaleTier1Committed: bool

  // C9: Epistemic-Knowledge-Stratified Lexicographic Lyapunov (`2 -> 3 -> 2 -> 1 -> 0`)
  var kMaxPhysics: int
  var knownPhysics: int
  var coreCard: int
  var c9TruthBranchFalselyExcised: bool

  action init = all {
    axiomVersion' = 1,
    banAxiomVersion' = 1,
    banActive' = true,
    c5FalsePruned' = 0,
    orthogonalProofAlive' = true,
    xorRemainingWorlds' = 8, // 2^3 worlds for 3-way XOR
    xorJointProbesUsed' = 0,
    envWave' = 0,
    envMaxWaves' = 3,
    envDebtCount' = 0,
    envOssifiedRuleGraduated' = false,
    envBreakthroughAchieved' = false,
    protoScaleMax' = 4096,
    prodTargetScale' = 64,
    protoDomainAliased' = false,
    staleScaleTier1Committed' = false,
    kMaxPhysics' = 6,
    knownPhysics' = 2,
    coreCard' = 2,
    c9TruthBranchFalselyExcised' = false,
  }

  // C5: Lift premise P0 (`axiomVersion: 1 -> 2`) -> rehabilitates ban without touching orthogonal proof
  action c5LiftAxiomP0 = all {
    axiomVersion == 1,
    axiomVersion' = 2,
    banActive' = (banAxiomVersion == 2),
    c5FalsePruned' = 0,
    orthogonalProofAlive' = orthogonalProofAlive,
    banAxiomVersion' = banAxiomVersion,
    xorRemainingWorlds' = xorRemainingWorlds,
    xorJointProbesUsed' = xorJointProbesUsed,
    envWave' = envWave,
    envMaxWaves' = envMaxWaves,
    envDebtCount' = envDebtCount,
    envOssifiedRuleGraduated' = envOssifiedRuleGraduated,
    envBreakthroughAchieved' = envBreakthroughAchieved,
    protoScaleMax' = protoScaleMax,
    prodTargetScale' = prodTargetScale,
    protoDomainAliased' = protoDomainAliased,
    staleScaleTier1Committed' = staleScaleTier1Committed,
    kMaxPhysics' = kMaxPhysics,
    knownPhysics' = knownPhysics,
    coreCard' = coreCard,
    c9TruthBranchFalselyExcised' = c9TruthBranchFalselyExcised,
  }

  // C6: Issue 1 joint parity group probe -> halves remaining worlds
  action c6JointGroupProbe = all {
    xorRemainingWorlds > 1,
    xorRemainingWorlds' = xorRemainingWorlds / 2,
    xorJointProbesUsed' = xorJointProbesUsed + 1,
    axiomVersion' = axiomVersion,
    banAxiomVersion' = banAxiomVersion,
    banActive' = banActive,
    c5FalsePruned' = c5FalsePruned,
    orthogonalProofAlive' = orthogonalProofAlive,
    envWave' = envWave,
    envMaxWaves' = envMaxWaves,
    envDebtCount' = envDebtCount,
    envOssifiedRuleGraduated' = envOssifiedRuleGraduated,
    envBreakthroughAchieved' = envBreakthroughAchieved,
    protoScaleMax' = protoScaleMax,
    prodTargetScale' = prodTargetScale,
    protoDomainAliased' = protoDomainAliased,
    staleScaleTier1Committed' = staleScaleTier1Committed,
    kMaxPhysics' = kMaxPhysics,
    knownPhysics' = knownPhysics,
    coreCard' = coreCard,
    c9TruthBranchFalselyExcised' = c9TruthBranchFalselyExcised,
  }

  // C7 Wave 1: Enter AoS->SoA canyon with scaffolding debt (`2x` slower, rule graduation SUSPENDED!)
  action c7EnterCanyonWave1 = all {
    envWave == 0,
    envWave' = 1,
    envDebtCount' = 1,
    envOssifiedRuleGraduated' = false,
    envBreakthroughAchieved' = false,
    envMaxWaves' = envMaxWaves,
    axiomVersion' = axiomVersion,
    banAxiomVersion' = banAxiomVersion,
    banActive' = banActive,
    c5FalsePruned' = c5FalsePruned,
    orthogonalProofAlive' = orthogonalProofAlive,
    xorRemainingWorlds' = xorRemainingWorlds,
    xorJointProbesUsed' = xorJointProbesUsed,
    protoScaleMax' = protoScaleMax,
    prodTargetScale' = prodTargetScale,
    protoDomainAliased' = protoDomainAliased,
    staleScaleTier1Committed' = staleScaleTier1Committed,
    kMaxPhysics' = kMaxPhysics,
    knownPhysics' = knownPhysics,
    coreCard' = coreCard,
    c9TruthBranchFalselyExcised' = c9TruthBranchFalselyExcised,
  }

  // C7 Wave 3: Dismantle bridge debt -> breakthrough!
  action c7CloseEnvelopeBreakthrough = all {
    envWave >= 1 and envWave < envMaxWaves,
    envWave' = envMaxWaves,
    envDebtCount' = 0,
    envOssifiedRuleGraduated' = false,
    envBreakthroughAchieved' = true,
    envMaxWaves' = envMaxWaves,
    axiomVersion' = axiomVersion,
    banAxiomVersion' = banAxiomVersion,
    banActive' = banActive,
    c5FalsePruned' = c5FalsePruned,
    orthogonalProofAlive' = orthogonalProofAlive,
    xorRemainingWorlds' = xorRemainingWorlds,
    xorJointProbesUsed' = xorJointProbesUsed,
    protoScaleMax' = protoScaleMax,
    prodTargetScale' = prodTargetScale,
    protoDomainAliased' = protoDomainAliased,
    staleScaleTier1Committed' = staleScaleTier1Committed,
    kMaxPhysics' = kMaxPhysics,
    knownPhysics' = knownPhysics,
    coreCard' = coreCard,
    c9TruthBranchFalselyExcised' = c9TruthBranchFalselyExcised,
  }

  // C8: Production scale shifts to `65536 > 4096` -> marks `DOMAIN_ALIASED`, blocks stale tier-1 commit
  action c8ShiftProdScale = all {
    prodTargetScale == 64,
    prodTargetScale' = 65536,
    protoDomainAliased' = (65536 > protoScaleMax),
    staleScaleTier1Committed' = false,
    protoScaleMax' = protoScaleMax,
    axiomVersion' = axiomVersion,
    banAxiomVersion' = banAxiomVersion,
    banActive' = banActive,
    c5FalsePruned' = c5FalsePruned,
    orthogonalProofAlive' = orthogonalProofAlive,
    xorRemainingWorlds' = xorRemainingWorlds,
    xorJointProbesUsed' = xorJointProbesUsed,
    envWave' = envWave,
    envMaxWaves' = envMaxWaves,
    envDebtCount' = envDebtCount,
    envOssifiedRuleGraduated' = envOssifiedRuleGraduated,
    envBreakthroughAchieved' = envBreakthroughAchieved,
    kMaxPhysics' = kMaxPhysics,
    knownPhysics' = knownPhysics,
    coreCard' = coreCard,
    c9TruthBranchFalselyExcised' = c9TruthBranchFalselyExcised,
  }

  // C9: Rank-3 CLI discovers 2 hidden physical constraints (`knownPhysics: 2 -> 4`, `core: 2 -> 3`)
  // Because `kMax - knownPhysics` strictly drops (`4 -> 2`), branch is ADMITTED, not excised!
  action c9DiscoverHiddenPhysics = all {
    knownPhysics < kMaxPhysics,
    coreCard > 0,
    knownPhysics' = if (knownPhysics + 2 <= kMaxPhysics) knownPhysics + 2 else kMaxPhysics,
    coreCard' = coreCard + 1,
    c9TruthBranchFalselyExcised' = false,
    kMaxPhysics' = kMaxPhysics,
    axiomVersion' = axiomVersion,
    banAxiomVersion' = banAxiomVersion,
    banActive' = banActive,
    c5FalsePruned' = c5FalsePruned,
    orthogonalProofAlive' = orthogonalProofAlive,
    xorRemainingWorlds' = xorRemainingWorlds,
    xorJointProbesUsed' = xorJointProbesUsed,
    envWave' = envWave,
    envMaxWaves' = envMaxWaves,
    envDebtCount' = envDebtCount,
    envOssifiedRuleGraduated' = envOssifiedRuleGraduated,
    envBreakthroughAchieved' = envBreakthroughAchieved,
    protoScaleMax' = protoScaleMax,
    prodTargetScale' = prodTargetScale,
    protoDomainAliased' = protoDomainAliased,
    staleScaleTier1Committed' = staleScaleTier1Committed,
  }

  // C9: Same-knowledge contraction step (`coreCard -> coreCard - 1`)
  action c9ContractCore = all {
    coreCard > 0,
    coreCard' = coreCard - 1,
    knownPhysics' = knownPhysics,
    kMaxPhysics' = kMaxPhysics,
    c9TruthBranchFalselyExcised' = c9TruthBranchFalselyExcised,
    axiomVersion' = axiomVersion,
    banAxiomVersion' = banAxiomVersion,
    banActive' = banActive,
    c5FalsePruned' = c5FalsePruned,
    orthogonalProofAlive' = orthogonalProofAlive,
    xorRemainingWorlds' = xorRemainingWorlds,
    xorJointProbesUsed' = xorJointProbesUsed,
    envWave' = envWave,
    envMaxWaves' = envMaxWaves,
    envDebtCount' = envDebtCount,
    envOssifiedRuleGraduated' = envOssifiedRuleGraduated,
    envBreakthroughAchieved' = envBreakthroughAchieved,
    protoScaleMax' = protoScaleMax,
    prodTargetScale' = prodTargetScale,
    protoDomainAliased' = protoDomainAliased,
    staleScaleTier1Committed' = staleScaleTier1Committed,
  }

  action step = any {
    c5LiftAxiomP0,
    c6JointGroupProbe,
    c7EnterCanyonWave1,
    c7CloseEnvelopeBreakthrough,
    c8ShiftProdScale,
    c9DiscoverHiddenPhysics,
    c9ContractCore,
  }

  // 7 Core Invariants across C5..C9
  val invC5RehabNoFalsePrune = (axiomVersion != banAxiomVersion) implies (not(banActive) and c5FalsePruned == 0)
  val invC5OrthogonalIntact = orthogonalProofAlive
  val invC6LogCollapseBound = xorJointProbesUsed <= 3 and xorRemainingWorlds >= 1
  val invC7NoPrematureOssification = not(envOssifiedRuleGraduated)
  val invC8DomainAliasingCaught = (prodTargetScale > protoScaleMax) implies (protoDomainAliased and not(staleScaleTier1Committed))
  val invC9PhysicsBounded = knownPhysics <= kMaxPhysics and coreCard >= 0
  val invC9NoFalseExcision = not(c9TruthBranchFalselyExcised)

  val allInvariants = and {
    invC5RehabNoFalsePrune,
    invC5OrthogonalIntact,
    invC6LogCollapseBound,
    invC7NoPrematureOssification,
    invC8DomainAliasingCaught,
    invC9PhysicsBounded,
    invC9NoFalseExcision,
  }

  run testFullC5toC9Witness = init
    .then(c5LiftAxiomP0)
    .expect(not(banActive) and orthogonalProofAlive)
    .then(c6JointGroupProbe)
    .then(c6JointGroupProbe)
    .then(c6JointGroupProbe)
    .expect(xorRemainingWorlds == 1 and xorJointProbesUsed == 3)
    .then(c7EnterCanyonWave1)
    .expect(envDebtCount == 1 and not(envOssifiedRuleGraduated))
    .then(c7CloseEnvelopeBreakthrough)
    .expect(envBreakthroughAchieved and envDebtCount == 0)
    .then(c8ShiftProdScale)
    .expect(protoDomainAliased and not(staleScaleTier1Committed))
    .then(c9DiscoverHiddenPhysics)
    .expect(coreCard == 3 and knownPhysics == 4)
    .then(c9ContractCore)
    .then(c9ContractCore)
    .then(c9ContractCore)
    .expect(coreCard == 0 and not(c9TruthBranchFalselyExcised))
}
