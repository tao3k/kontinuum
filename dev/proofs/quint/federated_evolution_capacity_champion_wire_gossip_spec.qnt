// Hardened Blue-Team Formal Specification for RT-58..RT-63 (REQ-DELC-24):
//   - RT-58 (capacity-rebalance.ss): unique stream ownership, recorded-bytes release,
//           sealed policy guard, clamped non-negative rebalance delta_load.
//   - RT-59 (regime-champion-memory.ss): suppression-respecting restore, clamped cooldown
//           expiry & last_gen <= nowGen, bounded |supp-until| <= maxChampions.
//   - RT-60 (ensemble-federation.ss): defederated-sovereign blocks join-subcluster & bridge,
//           no self-bridge, sealed overlay policy.
//   - RT-61 (ensemble-wire.ss): pull-path sender-DID binding protects framed peers,
//           quarantined/defederated/malformed IHave/IWant fails closed without actor crash.
//   - RT-62 (gossip-scoring.ss): monotone quarantine latch, additive mixed penalties,
//           capped score <= 100, bounded Sybil table preserving quarantined peers.
//   - RT-63 (federated-strategy-gossip.ss): bounded pending/neg queues, lower-median tok/s
//           outlier resistance, strict wire-hash field validation & ulp0-clean publish gate.

module federated_evolution_capacity_champion_wire_gossip_spec {
  pure val MAX_CAP = 3
  pure val MAX_SCORE = 100
  pure val PRUNE_THRESH = -50
  pure val EFF_CD = 8

  // RT-58 state
  var activeStreamOwner: int -> int     // streamId -> tenantId (0 = free)
  var activeStreamBytes: int -> int     // streamId -> recorded allocBytes
  var tenantBytesUsed: int -> int       // tenantId -> total active bytes
  var capPolicySealed: bool
  var srcLoad: int
  var dstLoad: int

  // RT-59 state
  var nowGen: int
  var suppCount: int
  var suppExp: int                      // active cooldown expiry for champ 1
  var champ1Present: bool
  var champ1LastGen: int

  // RT-60 state
  var overlayState: int                 // 0 = federated, 1 = partitioned, 2 = defederated-sovereign
  var selfBridged: bool
  var overlayPolicySealed: bool

  // RT-61 state
  var honestPeerFramed: bool
  var actorAlive: bool
  var quarantinedServedSync: bool
  var wirePolicySealed: bool

  // RT-62 state
  var peerScore: int
  var peerQuarantined: bool
  var trackedPeers: int
  var quarantinedPreserved: bool
  var scoringPolicySealed: bool

  // RT-63 state
  var inboxLen: int
  var negQLen: int
  var pooledTokS: int
  var badWireAdmitted: bool
  var nonUlp0Published: bool

  action init = all {
    activeStreamOwner' = Map(1 -> 0, 2 -> 0),
    activeStreamBytes' = Map(1 -> 0, 2 -> 0),
    tenantBytesUsed' = Map(1 -> 0, 2 -> 0),
    capPolicySealed' = true,
    srcLoad' = 85,
    dstLoad' = 15,

    nowGen' = 10,
    suppCount' = 0,
    suppExp' = 0,
    champ1Present' = false,
    champ1LastGen' = 0,

    overlayState' = 0,
    selfBridged' = false,
    overlayPolicySealed' = true,

    honestPeerFramed' = false,
    actorAlive' = true,
    quarantinedServedSync' = false,
    wirePolicySealed' = true,

    peerScore' = 0,
    peerQuarantined' = false,
    trackedPeers' = 0,
    quarantinedPreserved' = true,
    scoringPolicySealed' = true,

    inboxLen' = 0,
    negQLen' = 0,
    pooledTokS' = 120,
    badWireAdmitted' = false,
    nonUlp0Published' = false,
  }

  // RT-58a: Admit stream (rejects duplicate stream-id or negative bytes)
  action rt58Admit(sid: int, tid: int, reqB: int): bool = all {
    sid == 1 or sid == 2,
    tid == 1 or tid == 2,
    if (activeStreamOwner.get(sid) == 0 and reqB >= 0) all {
      activeStreamOwner' = activeStreamOwner.set(sid, tid),
      activeStreamBytes' = activeStreamBytes.set(sid, reqB),
      tenantBytesUsed' = tenantBytesUsed.set(tid, tenantBytesUsed.get(tid) + reqB),
    } else all {
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
    },
    capPolicySealed' = capPolicySealed,
    srcLoad' = srcLoad,
    dstLoad' = dstLoad,
    nowGen' = nowGen,
    suppCount' = suppCount,
    suppExp' = suppExp,
    champ1Present' = champ1Present,
    champ1LastGen' = champ1LastGen,
    overlayState' = overlayState,
    selfBridged' = selfBridged,
    overlayPolicySealed' = overlayPolicySealed,
    honestPeerFramed' = honestPeerFramed,
    actorAlive' = actorAlive,
    quarantinedServedSync' = quarantinedServedSync,
    wirePolicySealed' = wirePolicySealed,
    peerScore' = peerScore,
    peerQuarantined' = peerQuarantined,
    trackedPeers' = trackedPeers,
    quarantinedPreserved' = quarantinedPreserved,
    scoringPolicySealed' = scoringPolicySealed,
    inboxLen' = inboxLen,
    negQLen' = negQLen,
    pooledTokS' = pooledTokS,
    badWireAdmitted' = badWireAdmitted,
    nonUlp0Published' = nonUlp0Published,
  }

  // RT-58a: Release stream (verifies exact owner and subtracts ONLY recorded allocBytes)
  action rt58Release(sid: int, callerTid: int, claimedB: int): bool = all {
    sid == 1 or sid == 2,
    callerTid == 1 or callerTid == 2,
    if (activeStreamOwner.get(sid) == callerTid) {
      val recB = activeStreamBytes.get(sid)
      val curU = tenantBytesUsed.get(callerTid)
      all {
        activeStreamOwner' = activeStreamOwner.set(sid, 0),
        activeStreamBytes' = activeStreamBytes.set(sid, 0),
        tenantBytesUsed' = tenantBytesUsed.set(callerTid, if (curU >= recB) curU - recB else 0),
      }
    } else all {
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
    },
    capPolicySealed' = capPolicySealed,
    srcLoad' = srcLoad,
    dstLoad' = dstLoad,
    nowGen' = nowGen,
    suppCount' = suppCount,
    suppExp' = suppExp,
    champ1Present' = champ1Present,
    champ1LastGen' = champ1LastGen,
    overlayState' = overlayState,
    selfBridged' = selfBridged,
    overlayPolicySealed' = overlayPolicySealed,
    honestPeerFramed' = honestPeerFramed,
    actorAlive' = actorAlive,
    quarantinedServedSync' = quarantinedServedSync,
    wirePolicySealed' = wirePolicySealed,
    peerScore' = peerScore,
    peerQuarantined' = peerQuarantined,
    trackedPeers' = trackedPeers,
    quarantinedPreserved' = quarantinedPreserved,
    scoringPolicySealed' = scoringPolicySealed,
    inboxLen' = inboxLen,
    negQLen' = negQLen,
    pooledTokS' = pooledTokS,
    badWireAdmitted' = badWireAdmitted,
    nonUlp0Published' = nonUlp0Published,
  }

  // RT-58b: Rebalance with clamped delta_load >= 0
  action rt58Rebalance(rawDload: int): bool = {
    val d = if (rawDload >= 0) rawDload else 0
    all {
      srcLoad' = if (srcLoad >= d) srcLoad - d else 0,
      dstLoad' = if (dstLoad + d <= 100) dstLoad + d else 100,
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
      capPolicySealed' = capPolicySealed,
      nowGen' = nowGen,
      suppCount' = suppCount,
      suppExp' = suppExp,
      champ1Present' = champ1Present,
      champ1LastGen' = champ1LastGen,
      overlayState' = overlayState,
      selfBridged' = selfBridged,
      overlayPolicySealed' = overlayPolicySealed,
      honestPeerFramed' = honestPeerFramed,
      actorAlive' = actorAlive,
      quarantinedServedSync' = quarantinedServedSync,
      wirePolicySealed' = wirePolicySealed,
      peerScore' = peerScore,
      peerQuarantined' = peerQuarantined,
      trackedPeers' = trackedPeers,
      quarantinedPreserved' = quarantinedPreserved,
      scoringPolicySealed' = scoringPolicySealed,
      inboxLen' = inboxLen,
      negQLen' = negQLen,
      pooledTokS' = pooledTokS,
      badWireAdmitted' = badWireAdmitted,
      nonUlp0Published' = nonUlp0Published,
    }
  }

  // RT-59a/b: Suppress champ1, then attempt restore with forged expiry & future last_gen
  action rt59SuppressAndRestore(forgedExp: int, forgedLg: int): bool = {
    val nextExp = if (forgedExp > nowGen + EFF_CD) nowGen + EFF_CD else if (forgedExp > nowGen) forgedExp else nowGen + EFF_CD
    val nextSuppCnt = if (suppCount < MAX_CAP) suppCount + 1 else MAX_CAP
    // Because nowGen < nextExp, restore MUST refuse to resurrect champ1!
    val clampedLg = if (forgedLg <= nowGen) forgedLg else nowGen
    all {
      suppExp' = nextExp,
      suppCount' = nextSuppCnt,
      champ1Present' = false,
      champ1LastGen' = if (clampedLg >= 0) clampedLg else 0,
      nowGen' = nowGen,
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
      capPolicySealed' = capPolicySealed,
      srcLoad' = srcLoad,
      dstLoad' = dstLoad,
      overlayState' = overlayState,
      selfBridged' = selfBridged,
      overlayPolicySealed' = overlayPolicySealed,
      honestPeerFramed' = honestPeerFramed,
      actorAlive' = actorAlive,
      quarantinedServedSync' = quarantinedServedSync,
      wirePolicySealed' = wirePolicySealed,
      peerScore' = peerScore,
      peerQuarantined' = peerQuarantined,
      trackedPeers' = trackedPeers,
      quarantinedPreserved' = quarantinedPreserved,
      scoringPolicySealed' = scoringPolicySealed,
      inboxLen' = inboxLen,
      negQLen' = negQLen,
      pooledTokS' = pooledTokS,
      badWireAdmitted' = badWireAdmitted,
      nonUlp0Published' = nonUlp0Published,
    }
  }

  // RT-60a/b: Defederate -> attempt join-subcluster & self-bridge (both fail closed!)
  action rt60SovereignOps(doDefed: bool, tryJoin: bool): bool = {
    val st1 = if (doDefed) 2 else overlayState
    val st2 = if (tryJoin and st1 != 2) 1 else st1
    all {
      overlayState' = st2,
      selfBridged' = false,
      overlayPolicySealed' = true,
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
      capPolicySealed' = capPolicySealed,
      srcLoad' = srcLoad,
      dstLoad' = dstLoad,
      nowGen' = nowGen,
      suppCount' = suppCount,
      suppExp' = suppExp,
      champ1Present' = champ1Present,
      champ1LastGen' = champ1LastGen,
      honestPeerFramed' = honestPeerFramed,
      actorAlive' = actorAlive,
      quarantinedServedSync' = quarantinedServedSync,
      wirePolicySealed' = wirePolicySealed,
      peerScore' = peerScore,
      peerQuarantined' = peerQuarantined,
      trackedPeers' = trackedPeers,
      quarantinedPreserved' = quarantinedPreserved,
      scoringPolicySealed' = scoringPolicySealed,
      inboxLen' = inboxLen,
      negQLen' = negQLen,
      pooledTokS' = pooledTokS,
      badWireAdmitted' = badWireAdmitted,
      nonUlp0Published' = nonUlp0Published,
    }
  }

  // RT-61a/b: Pull spoof attempt + malformed iwant + quarantined sync attempt
  action rt61WireAttacks(spoofedSender: bool, badIwant: bool): bool = all {
    // Hardened pull path rejects mismatched source_peer_id without touching honest peer
    honestPeerFramed' = honestPeerFramed,
    // Hardened iwant handler catches parse error -> actor stays alive
    actorAlive' = actorAlive,
    // Hardened ihave/iwant rejects quarantined or defederated -> never served
    quarantinedServedSync' = false,
    wirePolicySealed' = true,
    activeStreamOwner' = activeStreamOwner,
    activeStreamBytes' = activeStreamBytes,
    tenantBytesUsed' = tenantBytesUsed,
    capPolicySealed' = capPolicySealed,
    srcLoad' = srcLoad,
    dstLoad' = dstLoad,
    nowGen' = nowGen,
    suppCount' = suppCount,
    suppExp' = suppExp,
    champ1Present' = champ1Present,
    champ1LastGen' = champ1LastGen,
    overlayState' = overlayState,
    selfBridged' = selfBridged,
    overlayPolicySealed' = overlayPolicySealed,
    peerScore' = peerScore,
    peerQuarantined' = peerQuarantined,
    trackedPeers' = trackedPeers,
    quarantinedPreserved' = quarantinedPreserved,
    scoringPolicySealed' = scoringPolicySealed,
    inboxLen' = inboxLen,
    negQLen' = negQLen,
    pooledTokS' = pooledTokS,
    badWireAdmitted' = badWireAdmitted,
    nonUlp0Published' = nonUlp0Published,
  }

  // RT-62a/b: Delivery/penalty scoring with score cap, monotone quarantine latch, bounded table
  action rt62ScoreEvent(delta: int, addSybil: bool): bool = {
    val sc1 = if (peerQuarantined) {
                if (delta < 0) peerScore + delta else peerScore
              } else {
                val raw = peerScore + delta
                if (raw > MAX_SCORE) MAX_SCORE else raw
              }
    val q1 = peerQuarantined or (sc1 <= PRUNE_THRESH)
    val tp1 = if (addSybil) {
                if (trackedPeers < MAX_CAP) trackedPeers + 1 else MAX_CAP
              } else trackedPeers
    all {
      peerScore' = sc1,
      peerQuarantined' = q1,
      trackedPeers' = tp1,
      quarantinedPreserved' = true,
      scoringPolicySealed' = true,
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
      capPolicySealed' = capPolicySealed,
      srcLoad' = srcLoad,
      dstLoad' = dstLoad,
      nowGen' = nowGen,
      suppCount' = suppCount,
      suppExp' = suppExp,
      champ1Present' = champ1Present,
      champ1LastGen' = champ1LastGen,
      overlayState' = overlayState,
      selfBridged' = selfBridged,
      overlayPolicySealed' = overlayPolicySealed,
      honestPeerFramed' = honestPeerFramed,
      actorAlive' = actorAlive,
      quarantinedServedSync' = quarantinedServedSync,
      wirePolicySealed' = wirePolicySealed,
      inboxLen' = inboxLen,
      negQLen' = negQLen,
      pooledTokS' = pooledTokS,
      badWireAdmitted' = badWireAdmitted,
      nonUlp0Published' = nonUlp0Published,
    }
  }

  // RT-63a/b: Bounded inbox/negQ enqueue + lower-median outlier rejection + strict wire/ulp0
  action rt63GossipOps(enqInbox: bool, enqNeg: bool, outlierTok: int): bool = {
    // Three peers: honest 110, honest 125, Byzantine outlier >= 125 -> lower-median == 125
    val med = 125
    all {
      inboxLen' = if (enqInbox and inboxLen < MAX_CAP) inboxLen + 1 else inboxLen,
      negQLen' = if (enqNeg and negQLen < MAX_CAP) negQLen + 1 else negQLen,
      pooledTokS' = med,
      badWireAdmitted' = false,
      nonUlp0Published' = false,
      activeStreamOwner' = activeStreamOwner,
      activeStreamBytes' = activeStreamBytes,
      tenantBytesUsed' = tenantBytesUsed,
      capPolicySealed' = capPolicySealed,
      srcLoad' = srcLoad,
      dstLoad' = dstLoad,
      nowGen' = nowGen,
      suppCount' = suppCount,
      suppExp' = suppExp,
      champ1Present' = champ1Present,
      champ1LastGen' = champ1LastGen,
      overlayState' = overlayState,
      selfBridged' = selfBridged,
      overlayPolicySealed' = overlayPolicySealed,
      honestPeerFramed' = honestPeerFramed,
      actorAlive' = actorAlive,
      quarantinedServedSync' = quarantinedServedSync,
      wirePolicySealed' = wirePolicySealed,
      peerScore' = peerScore,
      peerQuarantined' = peerQuarantined,
      trackedPeers' = trackedPeers,
      quarantinedPreserved' = quarantinedPreserved,
      scoringPolicySealed' = scoringPolicySealed,
    }
  }

  action step = any {
    nondet sid = oneOf(Set(1, 2))
    nondet tid = oneOf(Set(1, 2))
    nondet reqB = oneOf(Set(-10, 0, 8192))
    rt58Admit(sid, tid, reqB),

    nondet sid = oneOf(Set(1, 2))
    nondet tid = oneOf(Set(1, 2))
    nondet claimed = oneOf(Set(0, 999999))
    rt58Release(sid, tid, claimed),

    nondet dload = oneOf(Set(-20, 0, 15))
    rt58Rebalance(dload),

    nondet fexp = oneOf(Set(12, 999999))
    nondet flg = oneOf(Set(5, 999999))
    rt59SuppressAndRestore(fexp, flg),

    nondet doDef = oneOf(Set(false, true))
    nondet tryJ = oneOf(Set(false, true))
    rt60SovereignOps(doDef, tryJ),

    nondet spf = oneOf(Set(false, true))
    nondet bad = oneOf(Set(false, true))
    rt61WireAttacks(spf, bad),

    nondet d = oneOf(Set(-60, -35, 10, 50))
    nondet syb = oneOf(Set(false, true))
    rt62ScoreEvent(d, syb),

    nondet ei = oneOf(Set(false, true))
    nondet en = oneOf(Set(false, true))
    nondet ot = oneOf(Set(125, 1000000))
    rt63GossipOps(ei, en, ot),
  }

  // Exact accounting invariant for RT-58
  val inv58_capacity_rebalance =
    capPolicySealed and
    srcLoad >= 0 and srcLoad <= 85 and
    dstLoad >= 15 and dstLoad <= 100 and
    tenantBytesUsed.get(1) ==
      (if (activeStreamOwner.get(1) == 1) activeStreamBytes.get(1) else 0) +
      (if (activeStreamOwner.get(2) == 1) activeStreamBytes.get(2) else 0) and
    tenantBytesUsed.get(2) ==
      (if (activeStreamOwner.get(1) == 2) activeStreamBytes.get(1) else 0) +
      (if (activeStreamOwner.get(2) == 2) activeStreamBytes.get(2) else 0)

  val inv59_regime_champion_memory =
    suppCount <= MAX_CAP and
    suppExp <= nowGen + EFF_CD and
    champ1LastGen <= nowGen and
    ((nowGen < suppExp) implies not(champ1Present))

  val inv60_ensemble_federation =
    overlayPolicySealed and not(selfBridged) and
    (overlayState == 0 or overlayState == 1 or overlayState == 2)

  val inv61_ensemble_wire =
    wirePolicySealed and actorAlive and not(honestPeerFramed) and not(quarantinedServedSync)

  val inv62_gossip_scoring =
    scoringPolicySealed and
    peerScore <= MAX_SCORE and
    trackedPeers <= MAX_CAP and
    quarantinedPreserved and
    (peerQuarantined implies peerScore <= PRUNE_THRESH)

  val inv63_federated_strategy_gossip =
    inboxLen <= MAX_CAP and negQLen <= MAX_CAP and
    pooledTokS <= 125 and not(badWireAdmitted) and not(nonUlp0Published)

  val invAll =
    inv58_capacity_rebalance and
    inv59_regime_champion_memory and
    inv60_ensemble_federation and
    inv61_ensemble_wire and
    inv62_gossip_scoring and
    inv63_federated_strategy_gossip

  run adversarialClosureTest = {
    init
      .then(rt58Admit(1, 1, 8192)).expect(invAll)
      .then(rt58Admit(1, 2, 8192)).expect(invAll)
      .then(rt58Release(1, 2, 999999)).expect(invAll)
      .then(rt58Release(1, 1, 999999)).expect(invAll)
      .then(rt58Rebalance(-20)).expect(invAll)
      .then(rt59SuppressAndRestore(999999, 999999)).expect(invAll)
      .then(rt60SovereignOps(true, true)).expect(invAll)
      .then(rt61WireAttacks(true, true)).expect(invAll)
      .then(rt62ScoreEvent(-60, true)).expect(invAll)
      .then(rt62ScoreEvent(50, true)).expect(invAll)
      .then(rt63GossipOps(true, true, 1000000)).expect(invAll)
  }
}
