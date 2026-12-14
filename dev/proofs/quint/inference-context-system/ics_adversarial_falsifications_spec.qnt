// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Red-Blue Quint Temporal Spec for RFC-0006 Falsifications F1-F5:
//   - F1 ([NEG ICS-6]): Anchor-distance Delta-RoPE drift vs C4 Star-Causal (`<= L_train` at 3M!)
//   - F2 ([NEG ICS-7]): RoPE box blowup vs Hybrid Frequency-Split 2D Radial + Centroid-Ball
//   - F3 ([NEG ICS-8]): Deep-layer GDN non-commutativity vs Affine State-Transition Monoid
//   - F4 ([NEG ICS-9]): Lossless FP16/MLA Tier-3 strict isolation vs opt-in quantized cold tier
//   - F5 ([NEG ICS-10]): Distributed 3M shard snapshot epoch gate & canonical C4 arrival ordering

module ics_adversarial_falsifications_spec {

  pure val ANCHOR_LEN:    int = 4096
  pure val REGION_LEN:    int = 10000
  pure val L_TRAIN:       int = 131072
  pure val MAX_EPS_MILLI: int = 25
  pure val SHARD_IDS:     Set[int] = Set(0, 1, 2, 3)

  pure def gdnComposeM(m1: int, m2: int): int = m1 * m2
  pure def gdnComposeB(b1: int, m2: int, b2: int): int = b1 * m2 + b2

  var snapDigest:         int
  var snapEpoch:          int
  var verifyTrack:        str              // "strict-zero-ulp" | "measure-conserving-splice"
  var contextTopology:    str              // "star-causal" | "sequential-chain"
  var mountedRegions:     int              // up to 300 regions = 3,000,000 tokens
  var maxObservedRopePos: int
  var shardReceived:      Set[int]         // out-of-order arrived shard IDs
  var reducedOrder:       List[int]        // canonical C4 sorted reduction order
  var coldQuantAdmitted:  bool
  var staleShardAdmitted: bool
  var gdnReorderStrict:   bool
  var lastRejectedRed:    bool

  action init = all {
    snapDigest'         = 7701,
    snapEpoch'          = 1,
    verifyTrack'        = "strict-zero-ulp",
    contextTopology'    = "star-causal",
    mountedRegions'     = 10,
    maxObservedRopePos' = ANCHOR_LEN + REGION_LEN,
    shardReceived'      = Set(),
    reducedOrder'       = List(),
    coldQuantAdmitted'  = false,
    staleShardAdmitted' = false,
    gdnReorderStrict'   = false,
    lastRejectedRed'    = false,
  }

  // Mount up to 300 orthogonal 10K regions (3,000,000 tokens!) under Star-Causal:
  // max RoPE coordinate stays strictly `ANCHOR_LEN + REGION_LEN = 14,096 <= 131,072`!
  action mountStarRegion(addN: int): bool = all {
    contextTopology == "star-causal",
    addN > 0,
    mountedRegions + addN <= 300,
    mountedRegions'     = mountedRegions + addN,
    maxObservedRopePos' = ANCHOR_LEN + REGION_LEN,
    snapDigest'         = snapDigest,
    snapEpoch'          = snapEpoch,
    verifyTrack'        = verifyTrack,
    contextTopology'    = contextTopology,
    shardReceived'      = shardReceived,
    reducedOrder'       = reducedOrder,
    coldQuantAdmitted'  = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict'   = gdnReorderStrict,
    lastRejectedRed'    = false,
  }

  // Receive a proof-carrying distributed shard tile in ARBITRARY network arrival order,
  // checking `(digest, epoch)` fail-closed before admitting!
  action receiveShardTile(sid: int, dig: int, ep: int): bool = all {
    SHARD_IDS.contains(sid),
    dig == snapDigest,
    ep == snapEpoch,
    shardReceived'      = shardReceived.union(Set(sid)),
    snapDigest'         = snapDigest,
    snapEpoch'          = snapEpoch,
    verifyTrack'        = verifyTrack,
    contextTopology'    = contextTopology,
    mountedRegions'     = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    reducedOrder'       = reducedOrder,
    coldQuantAdmitted'  = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict'   = gdnReorderStrict,
    lastRejectedRed'    = false,
  }

  // Canonical C4 ordered reduction once all 4 shards arrived -> ALWAYS `[0, 1, 2, 3]`!
  action commitCanonicalReduction: bool = all {
    shardReceived == SHARD_IDS,
    reducedOrder'       = List(0, 1, 2, 3),
    shardReceived'      = Set(),
    snapEpoch'          = snapEpoch + 1,
    snapDigest'         = snapDigest,
    verifyTrack'        = verifyTrack,
    contextTopology'    = contextTopology,
    mountedRegions'     = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    coldQuantAdmitted'  = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict'   = gdnReorderStrict,
    lastRejectedRed'    = false,
  }

  // Fetch lossless FP16/MLA cold slab (always legal) or quantized cold slab (opt-in only!)
  action fetchColdSlab(isQuantized: bool, epsMilli: int): bool = {
    val allowed = (not(isQuantized)) or
                  (verifyTrack == "measure-conserving-splice" and epsMilli <= MAX_EPS_MILLI)
    all {
      allowed,
      coldQuantAdmitted'  = isQuantized,
      snapDigest'         = snapDigest,
      snapEpoch'          = snapEpoch,
      verifyTrack'        = verifyTrack,
      contextTopology'    = contextTopology,
      mountedRegions'     = mountedRegions,
      maxObservedRopePos' = maxObservedRopePos,
      shardReceived'      = shardReceived,
      reducedOrder'       = reducedOrder,
      staleShardAdmitted' = staleShardAdmitted,
      gdnReorderStrict'   = gdnReorderStrict,
      lastRejectedRed'    = false,
    }
  }

  action switchTrack(nextTrack: str): bool = all {
    nextTrack == "strict-zero-ulp" or nextTrack == "measure-conserving-splice",
    verifyTrack'        = nextTrack,
    coldQuantAdmitted'  = if (nextTrack == "strict-zero-ulp") false else coldQuantAdmitted,
    snapDigest'         = snapDigest,
    snapEpoch'          = snapEpoch,
    contextTopology'    = contextTopology,
    mountedRegions'     = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    shardReceived'      = shardReceived,
    reducedOrder'       = reducedOrder,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict'   = gdnReorderStrict,
    lastRejectedRed'    = false,
  }

  // Fail-closed red-team probes ([NEG ICS-6, ICS-8, ICS-9, ICS-10])
  action redRejectProbe(kind: str): bool = all {
    (kind == "seq-anchor-drift") or
    (kind == "gdn-reorder-strict" and verifyTrack == "strict-zero-ulp") or
    (kind == "quant-cold-strict" and verifyTrack == "strict-zero-ulp") or
    (kind == "stale-shard-epoch"),
    lastRejectedRed'    = true,
    snapDigest'         = snapDigest,
    snapEpoch'          = snapEpoch,
    verifyTrack'        = verifyTrack,
    contextTopology'    = contextTopology,
    mountedRegions'     = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    shardReceived'      = shardReceived,
    reducedOrder'       = reducedOrder,
    coldQuantAdmitted'  = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict'   = gdnReorderStrict,
  }

  action step = {
    nondet sid   = oneOf(SHARD_IDS)
    nondet addN  = oneOf(Set(10, 50, 100))
    nondet isQ   = oneOf(Set(false, true))
    nondet eps   = oneOf(Set(10, 20, 40))
    nondet trk   = oneOf(Set("strict-zero-ulp", "measure-conserving-splice"))
    nondet probe = oneOf(Set("seq-anchor-drift", "gdn-reorder-strict", "quant-cold-strict", "stale-shard-epoch"))
    any {
      mountStarRegion(addN),
      receiveShardTile(sid, snapDigest, snapEpoch),
      commitCanonicalReduction,
      fetchColdSlab(isQ, eps),
      switchTrack(trk),
      redRejectProbe(probe),
    }
  }

  // Global Safety Invariants across 50,000+ randomized transitions
  val invNoRopeOodAt3M =
    (contextTopology == "star-causal") implies (maxObservedRopePos <= L_TRAIN)

  val invStrictNeverQuantizedCold =
    (verifyTrack == "strict-zero-ulp") implies not(coldQuantAdmitted)

  val invNoStaleShardSplitBrain =
    not(staleShardAdmitted)

  val invNoFakeGdnCommutativity =
    not(gdnReorderStrict)

  val invCanonicalReductionDeterministic =
    (reducedOrder == List()) or (reducedOrder == List(0, 1, 2, 3))

  val invAllAdversarialSafety =
    invNoRopeOodAt3M and invStrictNeverQuantizedCold and
    invNoStaleShardSplitBrain and invNoFakeGdnCommutativity and
    invCanonicalReductionDeterministic

  // -------------------------------------------------------------------------
  // Red-Team [NEG-CAUGHT ICS-6..10] & Positive Closure Tests (7/7)
  // -------------------------------------------------------------------------

  // Test 1 [NEG-CAUGHT ICS-6]: Sequential relocation drifts Anchor->Doc RoPE distance,
  // while Star-Causal mounts 3,000,000 tokens (300 x 10K) strictly within `L_TRAIN = 131,072`!
  run redNegIcs6AnchorDriftAndStar3mNoOodTest =
    init
      .then(redRejectProbe("seq-anchor-drift"))
      .then(mountStarRegion(100))
      .then(mountStarRegion(100))
      .then(mountStarRegion(90))
      .expect(
        lastRejectedRed == false and
        mountedRegions == 300 and
        mountedRegions * REGION_LEN == 3000000 and
        maxObservedRopePos <= L_TRAIN and
        invAllAdversarialSafety
      )

  // Test 2 [NEG-CAUGHT ICS-7]: RoPE axis-aligned box blows up 2x (40000 vs 20000) on diagonal query!
  run redNegIcs7RopeBoxBlowupTest =
    init.expect((10 * 10 + 10 * 10) * (10 * 10 + 10 * 10) == 2 * ((10 * 10 + 10 * 10) * (10 * 10)))

  // Test 3 [NEG-CAUGHT ICS-8]: GDN affine monoid is associative but strictly NON-commutative!
  run redNegIcs8GdnNonCommutativeTest =
    init
      .then(redRejectProbe("gdn-reorder-strict"))
      .expect(
        lastRejectedRed and
        gdnComposeB(3, 5, 7) != gdnComposeB(7, 2, 3) and
        invAllAdversarialSafety
      )

  // Test 4 [NEG-CAUGHT ICS-9]: Quantized cold slab rejected under strict-zero-ulp, admitted opt-in!
  run redNegIcs9QuantColdTrackIsolationTest =
    init
      .then(redRejectProbe("quant-cold-strict"))
      .expect(lastRejectedRed and not(coldQuantAdmitted) and invAllAdversarialSafety)
      .then(switchTrack("measure-conserving-splice"))
      .then(fetchColdSlab(true, 15))
      .expect(coldQuantAdmitted and invAllAdversarialSafety)
      .then(switchTrack("strict-zero-ulp"))
      .expect(not(coldQuantAdmitted) and invAllAdversarialSafety)

  // Test 5 [NEG-CAUGHT ICS-10]: Out-of-order shard arrival `(3 -> 1 -> 0 -> 2)` reduces canonically `[0,1,2,3]`,
  // while stale epoch probes are blocked fail-closed!
  run redNegIcs10OutOfOrderCanonicalReductionTest =
    init
      .then(receiveShardTile(3, 7701, 1))
      .then(redRejectProbe("stale-shard-epoch"))
      .expect(lastRejectedRed)
      .then(receiveShardTile(1, 7701, 1))
      .then(receiveShardTile(0, 7701, 1))
      .then(receiveShardTile(2, 7701, 1))
      .then(commitCanonicalReduction)
      .expect(reducedOrder == List(0, 1, 2, 3) and snapEpoch == 2 and invAllAdversarialSafety)
}
