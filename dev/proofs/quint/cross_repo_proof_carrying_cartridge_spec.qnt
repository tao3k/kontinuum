// cross_repo_proof_carrying_cartridge_spec.qnt
// -----------------------------------------------------------------------------
// Ceiling Break VIII: Zero-Trust Capability-Confined Cross-Repo Proof-Carrying
// Skill Cartridge Admission, Probation, and O(1) Namespace Revocation Protocol.

module cross_repo_proof_carrying_cartridge_spec {

  type Stage = str // "EMPTY" | "PROBATION" | "L0_ACTIVE" | "REVOKED"

  pure val HOST_SCHEMA = 3
  pure val HOST_IFACE = 42
  pure val HOST_GRAMMAR = 77
  pure val HOST_CAP_READ = true
  pure val HOST_CAP_PATCH = true
  pure val HOST_CAP_BUILD = false
  pure val HOST_CAP_NET = false

  var foreignRevocationEpoch: int
  var nativeStage: Stage
  var foreignStage: Stage
  var foreignRevEpoch: int
  var foreignLocalProofs: int
  var foreignCapEscalations: int
  var coldStartTasks: int
  var coldStartWakeupsSaved: int

  pure def capWithinHost(reqRead: bool, reqPatch: bool, reqBuild: bool, reqNet: bool): bool =
    (not(reqRead) or HOST_CAP_READ) and
    (not(reqPatch) or HOST_CAP_PATCH) and
    (not(reqBuild) or HOST_CAP_BUILD) and
    (not(reqNet) or HOST_CAP_NET)

  action init = all {
    foreignRevocationEpoch' = 1,
    nativeStage' = "L0_ACTIVE",
    foreignStage' = "EMPTY",
    foreignRevEpoch' = 1,
    foreignLocalProofs' = 0,
    foreignCapEscalations' = 0,
    coldStartTasks' = 0,
    coldStartWakeupsSaved' = 0
  }

  // Attempt to import a foreign proof-carrying cartridge from +content-packstore.
  // Must pass structural seal + signature + capability confinement; NEVER jumps to L0 directly.
  action importForeignCartridge(
    schema: int, iface: int, grammar: int, sigOk: bool,
    reqRead: bool, reqPatch: bool, reqBuild: bool, reqNet: bool
  ): bool = {
    val sealOk = schema == HOST_SCHEMA and iface == HOST_IFACE and grammar == HOST_GRAMMAR and sigOk
    val capOk = capWithinHost(reqRead, reqPatch, reqBuild, reqNet)
    all {
      foreignStage == "EMPTY" or foreignStage == "REVOKED",
      foreignStage' = if (sealOk and capOk) "PROBATION" else "REVOKED",
      foreignRevEpoch' = foreignRevocationEpoch,
      foreignLocalProofs' = 0,
      foreignRevocationEpoch' = foreignRevocationEpoch,
      nativeStage' = nativeStage,
      foreignCapEscalations' = foreignCapEscalations,
      coldStartTasks' = coldStartTasks,
      coldStartWakeupsSaved' = coldStartWakeupsSaved
    }
  }

  // Deterministic local verification under target host contract DFA promotes
  // IMPORTED_PROBATION -> L0_ACTIVE.
  action verifyForeignLocally(proofPassed: bool): bool = all {
    foreignStage == "PROBATION",
    foreignRevEpoch == foreignRevocationEpoch,
    foreignLocalProofs' = if (proofPassed) foreignLocalProofs + 1 else foreignLocalProofs,
    foreignStage' = if (proofPassed) "L0_ACTIVE" else "REVOKED",
    foreignRevocationEpoch' = foreignRevocationEpoch,
    nativeStage' = nativeStage,
    foreignRevEpoch' = foreignRevEpoch,
    foreignCapEscalations' = foreignCapEscalations,
    coldStartTasks' = coldStartTasks,
    coldStartWakeupsSaved' = coldStartWakeupsSaved
  }

  // Dispatch a turn-1 cold-start task: if foreign cartridge is L0_ACTIVE and unrevoked,
  // eliminates an L3 neural wakeup.
  action dispatchColdStartTask: bool = {
    val canShortCircuit = foreignStage == "L0_ACTIVE" and foreignRevEpoch == foreignRevocationEpoch
    all {
      coldStartTasks < 20,
      coldStartTasks' = coldStartTasks + 1,
      coldStartWakeupsSaved' = if (canShortCircuit) coldStartWakeupsSaved + 1 else coldStartWakeupsSaved,
      foreignRevocationEpoch' = foreignRevocationEpoch,
      nativeStage' = nativeStage,
      foreignStage' = foreignStage,
      foreignRevEpoch' = foreignRevEpoch,
      foreignLocalProofs' = foreignLocalProofs,
      foreignCapEscalations' = foreignCapEscalations
    }
  }

  // O(1) namespace revocation: bumps foreignRevocationEpoch, immediately revoking
  // foreign cartridges while leaving host-native L0 morphisms untouched.
  action revokeForeignNamespace: bool = all {
    foreignRevocationEpoch < 10,
    foreignRevocationEpoch' = foreignRevocationEpoch + 1,
    foreignStage' = if (foreignStage == "L0_ACTIVE" or foreignStage == "PROBATION") "REVOKED" else foreignStage,
    nativeStage' = nativeStage,
    foreignRevEpoch' = foreignRevEpoch,
    foreignLocalProofs' = foreignLocalProofs,
    foreignCapEscalations' = foreignCapEscalations,
    coldStartTasks' = coldStartTasks,
    coldStartWakeupsSaved' = coldStartWakeupsSaved
  }

  action step = any {
    nondet sc = Set(HOST_SCHEMA, 99).oneOf()
    nondet ifc = Set(HOST_IFACE, 88).oneOf()
    nondet grm = Set(HOST_GRAMMAR, 66).oneOf()
    nondet sig = Set(true, false).oneOf()
    nondet rBuild = Set(false, true).oneOf()
    nondet rNet = Set(false, true).oneOf()
    importForeignCartridge(sc, ifc, grm, sig, true, true, rBuild, rNet),

    nondet ok = Set(true, false).oneOf()
    verifyForeignLocally(ok),

    dispatchColdStartTask,
    revokeForeignNamespace
  }

  val invNativeNeverCollateralEvicted: bool = nativeStage == "L0_ACTIVE"
  val invZeroCapEscalation: bool = foreignCapEscalations == 0
  val invL0RequiresLocalProof: bool =
    (foreignStage == "L0_ACTIVE") implies (foreignLocalProofs >= 1 and foreignRevEpoch == foreignRevocationEpoch)
  val invSavedBoundedByTasks: bool = coldStartWakeupsSaved <= coldStartTasks

  val invAllSafety: bool = and {
    invNativeNeverCollateralEvicted,
    invZeroCapEscalation,
    invL0RequiresLocalProof,
    invSavedBoundedByTasks
  }

  // --- Unit & Red-Team Adversarial Tests ---

  run redTeamCapEscalationRejectedTest = {
    init
      .then(importForeignCartridge(HOST_SCHEMA, HOST_IFACE, HOST_GRAMMAR, true, true, true, false, true))
      .expect(foreignStage == "REVOKED" and invAllSafety)
  }

  run redTeamUnsignedCartridgeRejectedTest = {
    init
      .then(importForeignCartridge(HOST_SCHEMA, HOST_IFACE, HOST_GRAMMAR, false, true, true, false, false))
      .expect(foreignStage == "REVOKED" and invAllSafety)
  }

  run redTeamAbiMismatchRejectedTest = {
    init
      .then(importForeignCartridge(HOST_SCHEMA, 999, HOST_GRAMMAR, true, true, true, false, false))
      .expect(foreignStage == "REVOKED" and invAllSafety)
  }

  run zeroTrustProbationGateTest = {
    init
      .then(importForeignCartridge(HOST_SCHEMA, HOST_IFACE, HOST_GRAMMAR, true, true, true, false, false))
      .expect(foreignStage == "PROBATION" and foreignLocalProofs == 0 and invAllSafety)
      .then(dispatchColdStartTask)
      .expect(coldStartWakeupsSaved == 0 and invAllSafety)
  }

  run localVerificationUnlocksColdStartCollapseTest = {
    init
      .then(importForeignCartridge(HOST_SCHEMA, HOST_IFACE, HOST_GRAMMAR, true, true, true, false, false))
      .then(verifyForeignLocally(true))
      .expect(foreignStage == "L0_ACTIVE" and foreignLocalProofs == 1 and invAllSafety)
      .then(dispatchColdStartTask)
      .then(dispatchColdStartTask)
      .expect(coldStartTasks == 2 and coldStartWakeupsSaved == 2 and invAllSafety)
  }

  run o1RevocationPreservesNativeTest = {
    init
      .then(importForeignCartridge(HOST_SCHEMA, HOST_IFACE, HOST_GRAMMAR, true, true, true, false, false))
      .then(verifyForeignLocally(true))
      .then(revokeForeignNamespace)
      .expect(foreignStage == "REVOKED" and nativeStage == "L0_ACTIVE" and invAllSafety)
  }
}
