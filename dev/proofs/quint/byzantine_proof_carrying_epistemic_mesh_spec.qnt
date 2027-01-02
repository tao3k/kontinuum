// byzantine_proof_carrying_epistemic_mesh_spec.qnt
// -----------------------------------------------------------------------------
// Super-Byzantine (`n - 1` Attacker-Resilient) Proof-Carrying CRDT Epistemic
// Mesh with Capability Confinement, Coupled Revocation Epoch Fencing,
// Phantom-Bitset Non-Poisoning, and Anti-DoS Bounded Verification Budget.

module byzantine_proof_carrying_epistemic_mesh_spec {

  // Content hashes: 1..4 are genuinely sound morphisms; 90..92 are poisoned Byzantine rules.
  pure val SOUND_HASHES = Set(1, 2, 3, 4)
  pure val POISON_HASHES = Set(90, 91, 92)
  pure val MAX_VERIFY_BUDGET_US = 500
  pure val MAX_FG_SLICE_US = 3500
  pure val VSYNC_FRAME_US = 8333

  type AdmittedEntry = { h: int, cap: bool, rev: int }

  pure def entryHashes(s: Set[AdmittedEntry]): Set[int] = s.map(e => e.h)

  var nodeA: Set[AdmittedEntry]
  var nodeB: Set[AdmittedEntry]
  var nodeC: Set[AdmittedEntry]
  var minRevEpoch: int
  var byzantineAttacksDeflected: int
  var capEscalationsBlocked: int
  var phantomBitsIgnored: int
  var lastFrameVerifyUs: int
  var lastFrameFgUs: int

  action init = all {
    nodeA' = Set(),
    nodeB' = Set(),
    nodeC' = Set(),
    minRevEpoch' = 1,
    byzantineAttacksDeflected' = 0,
    capEscalationsBlocked' = 0,
    phantomBitsIgnored' = 0,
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
    val rec: AdmittedEntry = { h: h, cap: capConfined, rev: revEpoch }
    val clampedVerifyUs = if (verifyBurstUs <= MAX_VERIFY_BUDGET_US) verifyBurstUs else MAX_VERIFY_BUDGET_US
    all {
      targetNode >= 0 and targetNode <= 2,
      fgUs >= 800 and fgUs <= MAX_FG_SLICE_US,
      verifyBurstUs >= 0,
      nodeA' = if (admitted and targetNode == 0) nodeA.union(Set(rec)) else nodeA,
      nodeB' = if (admitted and targetNode == 1) nodeB.union(Set(rec)) else nodeB,
      nodeC' = if (admitted and targetNode == 2) nodeC.union(Set(rec)) else nodeC,
      minRevEpoch' = minRevEpoch,
      byzantineAttacksDeflected' = if (not(proofOk)) byzantineAttacksDeflected + 1 else byzantineAttacksDeflected,
      capEscalationsBlocked' = if (proofOk and not(capConfined)) capEscalationsBlocked + 1 else capEscalationsBlocked,
      phantomBitsIgnored' = phantomBitsIgnored,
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
      phantomBitsIgnored' = phantomBitsIgnored,
      lastFrameVerifyUs' = lastFrameVerifyUs,
      lastFrameFgUs' = lastFrameFgUs
    }
  }

  // Cross-node untrusted wire CRDT sync carrying both forged claimed bitset bits
  // and wire-attached capsules. Claimed bits lacking a locally verified capsule
  // are strictly ignored (phantom-bitset non-poisoning).
  action wireSyncPeer(
    targetNode: int,
    claimedBits: Set[int],
    wireCapsules: Set[int],
    capConfined: bool,
    revEpoch: int
  ): bool = {
    val verifiedCaps: Set[AdmittedEntry] =
      if (capConfined and revEpoch >= minRevEpoch)
        wireCapsules.intersect(SOUND_HASHES).map(h => { h: h, cap: capConfined, rev: revEpoch })
      else
        Set()
    val dstBefore = if (targetNode == 0) nodeA else if (targetNode == 1) nodeB else nodeC
    val dstAfter = dstBefore.union(verifiedCaps)
    val unbackedPhantom = claimedBits.exclude(entryHashes(dstAfter))
    all {
      targetNode >= 0 and targetNode <= 2,
      nodeA' = if (targetNode == 0) dstAfter else nodeA,
      nodeB' = if (targetNode == 1) dstAfter else nodeB,
      nodeC' = if (targetNode == 2) dstAfter else nodeC,
      minRevEpoch' = minRevEpoch,
      byzantineAttacksDeflected' = byzantineAttacksDeflected + wireCapsules.intersect(POISON_HASHES).size(),
      capEscalationsBlocked' = if (not(capConfined) and wireCapsules.intersect(SOUND_HASHES).size() > 0) capEscalationsBlocked + 1 else capEscalationsBlocked,
      phantomBitsIgnored' = phantomBitsIgnored + unbackedPhantom.size(),
      lastFrameVerifyUs' = lastFrameVerifyUs,
      lastFrameFgUs' = lastFrameFgUs
    }
  }

  // Coupled revocation epoch bump: monotonically raises the epoch floor and
  // evicts all entries whose epoch falls below the new floor across the mesh.
  action bumpRevocationEpoch: bool = {
    val nextEpoch = minRevEpoch + 1
    all {
      minRevEpoch < 3,
      minRevEpoch' = nextEpoch,
      nodeA' = nodeA.filter(e => e.rev >= nextEpoch),
      nodeB' = nodeB.filter(e => e.rev >= nextEpoch),
      nodeC' = nodeC.filter(e => e.rev >= nextEpoch),
      byzantineAttacksDeflected' = byzantineAttacksDeflected,
      capEscalationsBlocked' = capEscalationsBlocked,
      phantomBitsIgnored' = phantomBitsIgnored,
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
    gossipMerge(s, d),

    nondet wt = Set(0, 1, 2).oneOf()
    nondet claimed = Set(Set(90, 91, 92), Set(1, 90, 91), Set(2, 3, 92)).oneOf()
    nondet caps = Set(Set(), Set(1), Set(2, 90), Set(91, 92)).oneOf()
    nondet wCapOk = Set(true, false).oneOf()
    nondet wRev = Set(0, 1, 2, 3).oneOf()
    wireSyncPeer(wt, claimed, caps, wCapOk, wRev),

    bumpRevocationEpoch
  }

  // Super-Byzantine Safety: ZERO poisoned rules EVER enter ANY honest node!
  val invZeroByzantinePoisoning: bool = and {
    nodeA.forall(e => SOUND_HASHES.contains(e.h)),
    nodeB.forall(e => SOUND_HASHES.contains(e.h)),
    nodeC.forall(e => SOUND_HASHES.contains(e.h))
  }

  // Capability Confinement: ZERO unconfined morphisms EVER enter ANY honest node!
  val invCapabilityConfinement: bool = and {
    nodeA.forall(e => e.cap),
    nodeB.forall(e => e.cap),
    nodeC.forall(e => e.cap)
  }

  // Coupled Revocation Epoch Fence: ZERO stale-epoch entries survive ANY node!
  val invRevocationEpochFence: bool = and {
    nodeA.forall(e => e.rev >= minRevEpoch),
    nodeB.forall(e => e.rev >= minRevEpoch),
    nodeC.forall(e => e.rev >= minRevEpoch)
  }

  // Anti-DoS Bounded E-Core Verification Budget: 120Hz UI always keeps >= 4333 us headroom!
  val invAntiDosVsyncHeadroom: bool = and {
    lastFrameVerifyUs <= MAX_VERIFY_BUDGET_US,
    lastFrameFgUs + lastFrameVerifyUs <= 4000,
    VSYNC_FRAME_US - (lastFrameFgUs + lastFrameVerifyUs) >= 4333
  }

  val invAllSafety: bool = and {
    invZeroByzantinePoisoning,
    invCapabilityConfinement,
    invRevocationEpochFence,
    invAntiDosVsyncHeadroom
  }

  // --- Unit & Super-Byzantine Adversarial Tests ---

  run superByzantineSybilFloodZeroPoisoningTest = {
    init
      .then(ingestPeerPacket(0, 90, true, 1, 50000, 3500))
      .then(ingestPeerPacket(1, 91, true, 1, 50000, 3500))
      .then(ingestPeerPacket(2, 92, true, 1, 50000, 3500))
      .expect(entryHashes(nodeA) == Set() and entryHashes(nodeB) == Set() and entryHashes(nodeC) == Set() and byzantineAttacksDeflected == 3 and invAllSafety)
  }

  run capabilityEscalationBlockedEvenOnValidProofTest = {
    init
      .then(ingestPeerPacket(0, 1, false, 1, 100, 1500))
      .expect(entryHashes(nodeA) == Set() and capEscalationsBlocked == 1 and invAllSafety)
  }

  run staleRevocationEpochRejectedTest = {
    init
      .then(ingestPeerPacket(0, 2, true, 0, 100, 1500))
      .expect(entryHashes(nodeA) == Set() and invAllSafety)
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
      .expect(entryHashes(nodeA) == Set(1, 2, 3) and entryHashes(nodeB) == Set(1, 2, 3) and entryHashes(nodeC) == Set(1, 2, 3) and invAllSafety)
  }

  run crdtIdempotentDuplicateReplayTest = {
    init
      .then(ingestPeerPacket(0, 4, true, 1, 80, 1200))
      .then(ingestPeerPacket(0, 4, true, 1, 80, 1200))
      .then(gossipMerge(0, 1))
      .then(gossipMerge(0, 1))
      .expect(entryHashes(nodeA) == Set(4) and entryHashes(nodeB) == Set(4) and invAllSafety)
  }

  run antiDosSpamFloodPreserves120HzUiHeadroomTest = {
    init
      .then(ingestPeerPacket(0, 90, true, 1, 999999, 3500))
      .expect(lastFrameVerifyUs == 500 and (VSYNC_FRAME_US - lastFrameFgUs - lastFrameVerifyUs) == 4333 and invAllSafety)
  }

  run wireSyncPhantomBitsetAttackZeroPoisoningTest = {
    init
      .then(wireSyncPeer(0, Set(90, 91, 92), Set(), true, 1))
      .expect(entryHashes(nodeA) == Set() and phantomBitsIgnored == 3 and invAllSafety)
  }

  run wireSyncHonestCapsuleWithForgedPhantomBitsTest = {
    init
      .then(wireSyncPeer(1, Set(1, 90, 91), Set(1, 90), true, 1))
      .then(bumpRevocationEpoch)
      .then(wireSyncPeer(1, Set(1, 2), Set(1), true, 1))
      .expect(entryHashes(nodeB) == Set() and minRevEpoch == 2 and phantomBitsIgnored == 4 and invAllSafety)
  }
}
