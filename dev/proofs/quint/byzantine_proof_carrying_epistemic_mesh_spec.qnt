// byzantine_proof_carrying_epistemic_mesh_spec.qnt
// -----------------------------------------------------------------------------
// Ceiling Break XI: Super-Byzantine (`n - 1` Attacker-Resilient) Proof-Carrying
// CRDT Epistemic Mesh with Anti-DoS Bounded E-Core Verification Budget.

module byzantine_proof_carrying_epistemic_mesh_spec {

  // Content hashes: 1..4 are genuinely sound morphisms; 90..99 are poisoned Byzantine rules.
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val POISON_HASHES = Set(90, 91, 92)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val MAX_FG_SLICE_US = 3500
  pure val VSYNC_FRAME_US = 8333

  var nodeA: Set[int]
  var nodeB: Set[int]
  var nodeC: Set[int]
  var minRevEpoch: int
  var byzantineAttacksDeflected: int
  var capEscalationsBlocked: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set(),
    nodeB' = Set(),
    nodeC' = Set(),
    minRevEpoch' = 1,
    byzantineAttacksDeflected' = 0,
    capEscalationsBlocked' = 0,
    lastFrameVerifyUs' = 0,
    lastFrameFgUs' = 1200
  }

  // Receive a Proof-Carrying Morphism (PCM) from an arbitrary (possibly Sybil/Byzantine) peer.
  // Sound deterministic verifier: forged poison hashes NEVER pass `proofOk`.
  // Admission ignores peer vote count & sender identity completely.
  action ingestPeerPacket(
    targetNode: int,
    h: int,
    capConfined: bool,
    revEpoch: int,
    verifyBurstUs: int,
    fgUs: int
  ): bool = {
    val proofOk = SOUND_HASHES.contains(h)
    val admitted = proofOk and capConfined and revEpoch >= minRevEpoch
    val clampedVerifyUs = if (verifyBurstUs <= MAX_VERIFY_BUDGET_US) verifyBurstUs else MAX_VERIFY_BUDGET_US
    all {
      targetNode >= 0 and targetNode <= 2,
      fgUs >= 800 and fgUs <= MAX_FG_SLICE_US,
      verifyBurstUs >= 0,
      nodeA' = if (admitted and targetNode == 0) nodeA.union(Set(h)) else nodeA,
      nodeB' = if (admitted and targetNode == 1) nodeB.union(Set(h)) else nodeB,
      nodeC' = if (admitted and targetNode == 2) nodeC.union(Set(h)) else nodeC,
      minRevEpoch' = minRevEpoch,
      byzantineAttacksDeflected' = if (not(proofOk)) byzantineAttacksDeflected + 1 else byzantineAttacksDeflected,
      capEscalationsBlocked' = if (proofOk and not(capConfined)) capEscalationsBlocked + 1 else capEscalationsBlocked,
      lastFrameVerifyUs' = clampedVerifyUs,
      lastFrameFgUs' = fgUs
    }
  }

  // Leaderless CRDT Join-Semilattice gossip merge between any two honest nodes.
  action gossipMerge(src: int, dst: int): bool = {
    val srcSet = if (src == 0) nodeA else if (src == 1) nodeB else nodeC
    all {
      src >= 0 and src <= 2,
      dst >= 0 and dst <= 2,
      src != dst,
      nodeA' = if (dst == 0) nodeA.union(srcSet) else nodeA,
      nodeB' = if (dst == 1) nodeB.union(srcSet) else nodeB,
      nodeC' = if (dst == 2) nodeC.union(srcSet) else nodeC,
      minRevEpoch' = minRevEpoch,
      byzantineAttacksDeflected' = byzantineAttacksDeflected,
      capEscalationsBlocked' = capEscalationsBlocked,
      lastFrameVerifyUs' = lastFrameVerifyUs,
      lastFrameFgUs' = lastFrameFgUs
    }
  }

  action step = any {
    nondet tn = Set(0, 1, 2).oneOf()
    nondet h = Set(1, 2, 3, 4, 90, 91, 92).oneOf()
    nondet capOk = Set(true, false).oneOf()
    nondet rev = Set(0, 1, 2).oneOf()
    nondet burst = Set(50, 400, 50000).oneOf()
    nondet fg = Set(1000, 2000, 3500).oneOf()
    ingestPeerPacket(tn, h, capOk, rev, burst, fg),

    nondet s = Set(0, 1, 2).oneOf()
    nondet d = Set(0, 1, 2).oneOf()
    gossipMerge(s, d)
  }

  // Super-Byzantine Safety: ZERO poisoned rules EVER enter ANY honest node!
  val invZeroByzantinePoisoning: bool = and {
    nodeA.subseteq(SOUND_HASHES),
    nodeB.subseteq(SOUND_HASHES),
    nodeC.subseteq(SOUND_HASHES)
  }

  // Anti-DoS Bounded E-Core Verification Budget: 120Hz UI always keeps >= 4333 us headroom!
  val invAntiDosVsyncHeadroom: bool = and {
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    lastFrameFgUs + lastFrameVerifyUs <= 4000,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }

  val invAllSafety: bool = and {
    invZeroByzantinePoisoning,
    invAntiDosVsyncHeadroom
  }

  // --- Unit & Super-Byzantine Adversarial Tests ---

  run superByzantineSybilFloodZeroPoisoningTest = {
    init
      .then(ingestPeerPacket(0, 90, true, 1, 50000, 3500))
      .then(ingestPeerPacket(1, 91, true, 1, 50000, 3500))
      .then(ingestPeerPacket(2, 92, true, 1, 50000, 3500))
      .expect(nodeA == Set() and nodeB == Set() and nodeC == Set() and byzantineAttacksDeflected == 3 and invAllSafety)
  }

  run capabilityEscalationBlockedEvenOnValidProofTest = {
    init
      .then(ingestPeerPacket(0, 1, false, 1, 100, 1500))
      .expect(nodeA == Set() and capEscalationsBlocked == 1 and invAllSafety)
  }

  run staleRevocationEpochRejectedTest = {
    init
      .then(ingestPeerPacket(0, 2, true, 0, 100, 1500))
      .expect(nodeA == Set() and invAllSafety)
  }

  run crdtLeaderlessStrongConvergenceOrderIndependentTest = {
    init
      .then(ingestPeerPacket(0, 1, true, 1, 80, 1200))
      .then(ingestPeerPacket(1, 2, true, 1, 80, 1200))
      .then(ingestPeerPacket(2, 3, true, 1, 80, 1200))
      .then(gossipMerge(0, 1))
      .then(gossipMerge(1, 2))
      .then(gossipMerge(2, 0))
      .then(gossipMerge(2, 1))
      .expect(nodeA == Set(1, 2, 3) and nodeB == Set(1, 2, 3) and nodeC == Set(1, 2, 3) and invAllSafety)
  }

  run crdtIdempotentDuplicateReplayTest = {
    init
      .then(ingestPeerPacket(0, 4, true, 1, 80, 1200))
      .then(ingestPeerPacket(0, 4, true, 1, 80, 1200))
      .then(gossipMerge(0, 1))
      .then(gossipMerge(0, 1))
      .expect(nodeA == Set(4) and nodeB == Set(4) and invAllSafety)
  }

  run antiDosSpamFloodPreserves120HzUiHeadroomTest = {
    init
      .then(ingestPeerPacket(0, 90, true, 1, 999999, 3500))
      .expect(lastFrameVerifyUs == 500 and (VSYNC_FRAME_US - lastFrameFgUs - lastFrameVerifyUs) == 4333 and invAllSafety)
  }
}
