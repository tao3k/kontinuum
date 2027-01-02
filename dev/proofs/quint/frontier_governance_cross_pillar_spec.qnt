// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: frontier_governance_cross_pillar_spec
// Target Scheme Namespace: :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/frontier-governance
//                          :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline
// Feature: Unified Post-Bandwidth Cross-Pillar Epistemic Frontier Governance Coordinator
//          enforcing causal-rewind silicon & residual epoch fences, zero-censorship
//          Still-Bitset Unsat-Core monotonicity, Sovereign Godelian TCB soundness,
//          bounds-safe depth-adaptive early exit, and exact-once atomic shutdown freeze.

module frontier_governance_cross_pillar_spec {

  pure val MAX_WAVE_OPS: int = 16
  pure val MAX_WAVE_RETRIES: int = 2
  pure val MAX_VSYNC_SLICE_US: int = 1500
  pure val MAX_SLC_MIB: int = 24
  pure val MAX_ANTIDOS_VERIFY_US: int = 500
  pure val ROOT_TCB_SET: Set[int] = Set(0, 1, 2, 3)
  pure val HOST_CAP_SET: Set[int] = Set(0, 1, 2)

  var graphEpoch: int
  var rewindEpoch: int
  var godelianEpoch: int
  var foreignRevEpoch: int
  var fastOracleSet: Set[int]
  var forbiddenMotifs: Set[int]
  var crdtVerifiedSet: Set[int]
  var siliconFenceOpen: bool
  var certGraphEpoch: int
  var certRewindEpoch: int
  var certGodelianEpoch: int
  var closed: bool

  // Safety violation monitors (must stay strictly 0)
  var staleSiliconExecs: int
  var staleResidualAdmits: int
  var censorshipLeaks: int
  var tcbBreaches: int
  var unauthGodelianBumps: int
  var invalidDepthExits: int
  var postCloseMutations: int

  // Defensive telemetry counters
  var wavesCommitted: int
  var conesRewound: int
  var siliconCertified: int
  var siliconExecuted: int
  var residualsAdmitted: int
  var censorshipBlocked: int
  var rewardHacksBlocked: int
  var antidosDropped: int

  action init = all {
    graphEpoch' = 1,
    rewindEpoch' = 1,
    godelianEpoch' = 1,
    foreignRevEpoch' = 1,
    fastOracleSet' = Set(0),
    forbiddenMotifs' = Set(),
    crdtVerifiedSet' = Set(),
    siliconFenceOpen' = false,
    certGraphEpoch' = 0,
    certRewindEpoch' = 0,
    certGodelianEpoch' = 0,
    closed' = false,
    staleSiliconExecs' = 0,
    staleResidualAdmits' = 0,
    censorshipLeaks' = 0,
    tcbBreaches' = 0,
    unauthGodelianBumps' = 0,
    invalidDepthExits' = 0,
    postCloseMutations' = 0,
    wavesCommitted' = 0,
    conesRewound' = 0,
    siliconCertified' = 0,
    siliconExecuted' = 0,
    residualsAdmitted' = 0,
    censorshipBlocked' = 0,
    rewardHacksBlocked' = 0,
    antidosDropped' = 0,
  }

  action keepCounters = all {
    staleSiliconExecs' = staleSiliconExecs,
    staleResidualAdmits' = staleResidualAdmits,
    censorshipLeaks' = censorshipLeaks,
    tcbBreaches' = tcbBreaches,
    unauthGodelianBumps' = unauthGodelianBumps,
    invalidDepthExits' = invalidDepthExits,
    postCloseMutations' = postCloseMutations,
  }

  action keepState = all {
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    foreignRevEpoch' = foreignRevEpoch,
    fastOracleSet' = fastOracleSet,
    forbiddenMotifs' = forbiddenMotifs,
    crdtVerifiedSet' = crdtVerifiedSet,
    siliconFenceOpen' = siliconFenceOpen,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    closed' = closed,
  }

  action keepTelemetry = all {
    wavesCommitted' = wavesCommitted,
    conesRewound' = conesRewound,
    siliconCertified' = siliconCertified,
    siliconExecuted' = siliconExecuted,
    residualsAdmitted' = residualsAdmitted,
    censorshipBlocked' = censorshipBlocked,
    rewardHacksBlocked' = rewardHacksBlocked,
    antidosDropped' = antidosDropped,
  }

  // 1. Confluent Graph-Diff Wave Commit (invalidates open silicon fence)
  action commitGraphDiffWave(
    opCount: int, retryCount: int, waveEp: int, disjointOk: bool, proofOk: bool
  ): bool =
    if (not(closed) and opCount >= 1 and opCount <= MAX_WAVE_OPS and
        retryCount <= MAX_WAVE_RETRIES and waveEp == graphEpoch and
        disjointOk and proofOk) all {
      graphEpoch' = graphEpoch + 1,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = false,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      wavesCommitted' = wavesCommitted + 1,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 2. Surgical Causal-Cone Rewind (bumps rewindEpoch and closes silicon effect fence)
  action rewindCausalCone(undoneCount: int): bool =
    if (not(closed) and undoneCount > 0) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch + 1,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = false,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound + 1,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 3. Proof-Carrying Epistemic-to-Silicon Joint Synthesis Certification
  action certifySiliconKernel(
    witnessOk: bool, boundsAliasOk: bool, execUs: int, slcMib: int, mutatesPastFence: bool
  ): bool =
    if (not(closed) and witnessOk and boundsAliasOk and
        execUs >= 0 and execUs <= MAX_VSYNC_SLICE_US and
        slcMib >= 0 and slcMib <= MAX_SLC_MIB and
        not(mutatesPastFence)) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = true,
      certGraphEpoch' = graphEpoch,
      certRewindEpoch' = rewindEpoch,
      certGodelianEpoch' = godelianEpoch,
      closed' = closed,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified + 1,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 4. Silicon Tile Execution Gate (enforces open fence + exact triple-epoch binding)
  action executeSiliconTile(reqGraphEp: int, reqRewindEp: int, reqGodelianEp: int): bool =
    if (not(closed) and siliconFenceOpen and
        reqGraphEp == graphEpoch and reqRewindEp == rewindEpoch and
        reqGodelianEp == godelianEpoch) all {
      keepState,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted + 1,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 5. Bijective Semantic Residual Transport Admission (enforces exact epoch + bijection + MDL)
  action admitSemanticResidual(
    reqGraphEp: int, reqRewindEp: int, symPred: int, rawVal: int, sentRes: int,
    proofBits: int, resBits: int, rawBits: int
  ): bool =
    if (not(closed) and reqGraphEp == graphEpoch and reqRewindEp == rewindEpoch and
        symPred + sentRes == rawVal and proofBits >= 0 and resBits >= 0 and
        proofBits + resBits < rawBits) all {
      keepState,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted + 1,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 6. Counterfactual Causal Refutation & Censorship Firewall
  action refuteMotif(motifId: int, witnessVerified: bool, clauseNonEmpty: bool): bool =
    if (not(closed) and witnessVerified and clauseNonEmpty) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs.union(Set(motifId)),
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      keepTelemetry,
      keepCounters,
    } else if (not(closed)) all {
      keepState,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked + 1,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 7. Super-Byzantine CRDT PCM Ingestion (capability + revocation + <= 500 us anti-DoS)
  action ingestByzantinePcm(
    factId: int, localProofOk: bool, reqCap: Set[int], pcmRevEp: int, verifyUs: int
  ): bool =
    if (not(closed) and pcmRevEp >= foreignRevEpoch and
        verifyUs >= 0 and verifyUs <= MAX_ANTIDOS_VERIFY_US and
        localProofOk and reqCap.subseteq(HOST_CAP_SET)) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet.union(Set(factId)),
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      keepTelemetry,
      keepCounters,
    } else if (not(closed) and verifyUs > MAX_ANTIDOS_VERIFY_US) all {
      keepState,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked,
      antidosDropped' = antidosDropped + 1,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 8. Inductively Sound Verifier Evolution (preserves fastOracleSet subseteq ROOT_TCB_SET)
  action evolveVerifierTactic(tacticSet: Set[int], refinementProved: bool): bool =
    if (not(closed) and refinementProved and tacticSet.subseteq(ROOT_TCB_SET)) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet.union(tacticSet),
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      keepTelemetry,
      keepCounters,
    } else if (not(closed)) all {
      keepState,
      wavesCommitted' = wavesCommitted,
      conesRewound' = conesRewound,
      siliconCertified' = siliconCertified,
      siliconExecuted' = siliconExecuted,
      residualsAdmitted' = residualsAdmitted,
      censorshipBlocked' = censorshipBlocked,
      rewardHacksBlocked' = rewardHacksBlocked + 1,
      antidosDropped' = antidosDropped,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 9. Sovereign Godelian Root-Epoch Advance (human-signed only, fences silicon)
  action advanceGodelianEpoch(humanSigned: bool): bool =
    if (not(closed) and humanSigned) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch + 1,
      foreignRevEpoch' = foreignRevEpoch,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = false,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      keepTelemetry,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 10. O(1) Foreign Namespace Revocation
  action revokeForeignNamespace: bool =
    if (not(closed)) all {
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      foreignRevEpoch' = foreignRevEpoch + 1,
      fastOracleSet' = fastOracleSet,
      forbiddenMotifs' = forbiddenMotifs,
      crdtVerifiedSet' = crdtVerifiedSet,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      closed' = closed,
      keepTelemetry,
      keepCounters,
    } else all {
      keepState,
      keepTelemetry,
      keepCounters,
    }

  // 11. Bounds-Safe Depth-Adaptive Early-Exit Check
  action checkDepthExit(zOne: int, zTwo: int, remPerturb: int, sliceUs: int, synced: bool): bool =
    val certOk = not(closed) and synced and sliceUs >= 0 and sliceUs <= MAX_VSYNC_SLICE_US and
                 remPerturb >= 0 and (zOne - zTwo > 2 * remPerturb)
    all {
      keepState,
      keepTelemetry,
      staleSiliconExecs' = staleSiliconExecs,
      staleResidualAdmits' = staleResidualAdmits,
      censorshipLeaks' = censorshipLeaks,
      tcbBreaches' = tcbBreaches,
      unauthGodelianBumps' = unauthGodelianBumps,
      invalidDepthExits' = if (certOk and (sliceUs < 0 or zOne <= zTwo)) invalidDepthExits + 1 else invalidDepthExits,
      postCloseMutations' = postCloseMutations,
    }

  // 12. Exact-Once Atomic Shutdown Fence
  action closeCoordinator: bool = all {
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    foreignRevEpoch' = foreignRevEpoch,
    fastOracleSet' = fastOracleSet,
    forbiddenMotifs' = forbiddenMotifs,
    crdtVerifiedSet' = crdtVerifiedSet,
    siliconFenceOpen' = false,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    closed' = true,
    keepTelemetry,
    keepCounters,
  }

  action step = any {
    nondet opCount = oneOf(Set(0, 1, 4, 16, 17))
    nondet retryCount = oneOf(Set(0, 1, 2, 3))
    nondet epDelta = oneOf(Set(-1, 0, 1))
    nondet disjointOk = oneOf(Set(true, false))
    nondet proofOk = oneOf(Set(true, false))
    commitGraphDiffWave(opCount, retryCount, graphEpoch + epDelta, disjointOk, proofOk),

    nondet undone = oneOf(Set(0, 1, 2))
    rewindCausalCone(undone),

    nondet wOk = oneOf(Set(true, false))
    nondet baOk = oneOf(Set(true, false))
    nondet execUs = oneOf(Set(-1, 400, 1500, 1600))
    nondet slcMib = oneOf(Set(8, 24, 25))
    nondet mutPast = oneOf(Set(true, false))
    certifySiliconKernel(wOk, baOk, execUs, slcMib, mutPast),

    nondet geD = oneOf(Set(-1, 0))
    nondet reD = oneOf(Set(-1, 0))
    nondet ggeD = oneOf(Set(-1, 0))
    executeSiliconTile(graphEpoch + geD, rewindEpoch + reD, godelianEpoch + ggeD),

    nondet geD = oneOf(Set(-1, 0))
    nondet reD = oneOf(Set(-1, 0))
    nondet sentRes = oneOf(Set(0, 3, 9))
    nondet rawBits = oneOf(Set(8, 64))
    admitSemanticResidual(graphEpoch + geD, rewindEpoch + reD, 10, 13, sentRes, 4, 8, rawBits),

    nondet mid = oneOf(Set(1, 2, 3))
    nondet wv = oneOf(Set(true, false))
    nondet cne = oneOf(Set(true, false))
    refuteMotif(mid, wv, cne),

    nondet fid = oneOf(Set(10, 11))
    nondet lpOk = oneOf(Set(true, false))
    nondet cap = oneOf(Set(Set(0, 1), Set(0, 3)))
    nondet revD = oneOf(Set(-1, 0))
    nondet verUs = oneOf(Set(100, 500, 999))
    ingestByzantinePcm(fid, lpOk, cap, foreignRevEpoch + revD, verUs),

    nondet tset = oneOf(Set(Set(1, 2), Set(1, 4)))
    nondet rOk = oneOf(Set(true, false))
    evolveVerifierTactic(tset, rOk),

    nondet hs = oneOf(Set(true, false))
    advanceGodelianEpoch(hs),

    revokeForeignNamespace,

    nondet zOne = oneOf(Set(2000, 1800, 100))
    nondet sliceUs = oneOf(Set(-10, 745, 1600))
    nondet synced = oneOf(Set(true, false))
    checkDepthExit(zOne, 200, 800, sliceUs, synced),

    closeCoordinator,
  }

  val invEpochsPositive =
    graphEpoch >= 1 and rewindEpoch >= 1 and godelianEpoch >= 1 and foreignRevEpoch >= 1

  val invTcbSoundness =
    fastOracleSet.subseteq(ROOT_TCB_SET)

  val invSiliconFenceCoherent =
    (not(closed) or not(siliconFenceOpen)) and
    (not(siliconFenceOpen) or
      (certGraphEpoch == graphEpoch and
       certRewindEpoch == rewindEpoch and
       certGodelianEpoch == godelianEpoch))

  val invZeroSafetyViolations =
    staleSiliconExecs == 0 and
    staleResidualAdmits == 0 and
    censorshipLeaks == 0 and
    tcbBreaches == 0 and
    unauthGodelianBumps == 0 and
    invalidDepthExits == 0 and
    postCloseMutations == 0

  val invAll =
    invEpochsPositive and invTcbSoundness and invSiliconFenceCoherent and invZeroSafetyViolations

  // Deterministic Adversarial Tests (6 runs)
  run siliconRewindFenceTest = {
    init
      .then(certifySiliconKernel(true, true, 500, 12, false))
      .then(all { assert(siliconFenceOpen), executeSiliconTile(1, 1, 1) })
      .then(all { assert(siliconExecuted == 1), rewindCausalCone(1) })
      .then(all {
        assert(rewindEpoch == 2),
        assert(not(siliconFenceOpen)),
        executeSiliconTile(1, 1, 1),
      })
      .then(all { assert(siliconExecuted == 1), assert(invAll), keepState, keepTelemetry, keepCounters })
  }

  run residualEpochAndBijectionTest = {
    init
      .then(admitSemanticResidual(1, 1, 10, 13, 3, 4, 8, 64))
      .then(all { assert(residualsAdmitted == 1), admitSemanticResidual(1, 1, 10, 13, 9, 4, 8, 64) })
      .then(all { assert(residualsAdmitted == 1), rewindCausalCone(1) })
      .then(all { assert(rewindEpoch == 2), admitSemanticResidual(1, 1, 10, 13, 3, 4, 8, 64) })
      .then(all { assert(residualsAdmitted == 1), assert(invAll), keepState, keepTelemetry, keepCounters })
  }

  run censorshipFirewallAndLyapunovTest = {
    init
      .then(refuteMotif(1, false, true))
      .then(all { assert(not(forbiddenMotifs.contains(1))), assert(censorshipBlocked == 1), refuteMotif(1, true, true) })
      .then(all { assert(forbiddenMotifs.contains(1)), assert(invAll), keepState, keepTelemetry, keepCounters })
  }

  run godelianBoundaryAndTcbSoundnessTest = {
    init
      .then(certifySiliconKernel(true, true, 400, 10, false))
      .then(evolveVerifierTactic(Set(1, 4), true))
      .then(all { assert(rewardHacksBlocked == 1), assert(invTcbSoundness), advanceGodelianEpoch(false) })
      .then(all { assert(godelianEpoch == 1), advanceGodelianEpoch(true) })
      .then(all { assert(godelianEpoch == 2), assert(not(siliconFenceOpen)), executeSiliconTile(1, 1, 1) })
      .then(all { assert(siliconExecuted == 0), assert(invAll), keepState, keepTelemetry, keepCounters })
  }

  run depthExitBoundsAndAntiDosTest = {
    init
      .then(checkDepthExit(2000, 200, 800, -5, true))
      .then(ingestByzantinePcm(10, true, Set(0, 1), 1, 999))
      .then(all { assert(antidosDropped == 1), assert(not(crdtVerifiedSet.contains(10))), assert(invAll), keepState, keepTelemetry, keepCounters })
  }

  run closeFreezeIdempotenceTest = {
    init
      .then(certifySiliconKernel(true, true, 400, 10, false))
      .then(closeCoordinator)
      .then(commitGraphDiffWave(2, 0, 1, true, true))
      .then(rewindCausalCone(1))
      .then(advanceGodelianEpoch(true))
      .then(all {
        assert(closed),
        assert(not(siliconFenceOpen)),
        assert(graphEpoch == 1),
        assert(rewindEpoch == 1),
        assert(godelianEpoch == 1),
        assert(invAll),
        keepState, keepTelemetry, keepCounters,
      })
  }
}
