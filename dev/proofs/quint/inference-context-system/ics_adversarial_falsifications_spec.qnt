// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Generated deterministically from `dev/proofs/lean/QuintProjection/IcsAdversarialFalsificationsSpec.lean`
// via `LeanPoo.Quint` (state-bound `fixedArg` step params + automatic framing).

module ics_adversarial_falsifications_spec {
  pure val ANCHOR_LEN = 4096
  pure val REGION_LEN = 10000
  pure val L_TRAIN = 131072
  pure val MAX_EPS_MILLI = 25
  pure val SHARD_IDS = Set(0, 1, 2, 3)

  var snapDigest: int
  var snapEpoch: int
  var verifyTrack: str
  var contextTopology: str
  var mountedRegions: int
  var maxObservedRopePos: int
  var shardReceived: Set[int]
  var reducedOrder: List[int]
  var coldQuantAdmitted: bool
  var staleShardAdmitted: bool
  var gdnReorderStrict: bool
  var lastRejectedRed: bool

  pure def gdnComposeM(m1: int, m2: int): int =
    (m1 * m2)

  pure def gdnComposeB(b1: int, m2: int, b2: int): int =
    ((b1 * m2) + b2)

  action init = all {
    snapDigest' = 7701,
    snapEpoch' = 1,
    verifyTrack' = "strict-zero-ulp",
    contextTopology' = "star-causal",
    mountedRegions' = 10,
    maxObservedRopePos' = (ANCHOR_LEN + REGION_LEN),
    shardReceived' = Set(),
    reducedOrder' = [],
    coldQuantAdmitted' = false,
    staleShardAdmitted' = false,
    gdnReorderStrict' = false,
    lastRejectedRed' = false,
  }

  action mountStarRegion(addN: int): bool = all {
    (contextTopology == "star-causal"),
    (addN > 0),
    ((mountedRegions + addN) <= 300),
    mountedRegions' = (mountedRegions + addN),
    maxObservedRopePos' = (ANCHOR_LEN + REGION_LEN),
    lastRejectedRed' = false,
    snapDigest' = snapDigest,
    snapEpoch' = snapEpoch,
    verifyTrack' = verifyTrack,
    contextTopology' = contextTopology,
    shardReceived' = shardReceived,
    reducedOrder' = reducedOrder,
    coldQuantAdmitted' = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict' = gdnReorderStrict,
  }

  action receiveShardTile(sid: int, dig: int, ep: int): bool = all {
    SHARD_IDS.contains(sid),
    (dig == snapDigest),
    (ep == snapEpoch),
    shardReceived' = shardReceived.union(Set(sid)),
    lastRejectedRed' = false,
    snapDigest' = snapDigest,
    snapEpoch' = snapEpoch,
    verifyTrack' = verifyTrack,
    contextTopology' = contextTopology,
    mountedRegions' = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    reducedOrder' = reducedOrder,
    coldQuantAdmitted' = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict' = gdnReorderStrict,
  }

  action commitCanonicalReduction: bool = all {
    (shardReceived == SHARD_IDS),
    reducedOrder' = [0, 1, 2, 3],
    shardReceived' = Set(),
    snapEpoch' = (snapEpoch + 1),
    lastRejectedRed' = false,
    snapDigest' = snapDigest,
    verifyTrack' = verifyTrack,
    contextTopology' = contextTopology,
    mountedRegions' = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    coldQuantAdmitted' = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict' = gdnReorderStrict,
  }

  action fetchColdSlab(isQuantized: bool, epsMilli: int): bool = {
    val allowed = (not(isQuantized) or ((verifyTrack == "measure-conserving-splice") and (epsMilli <= MAX_EPS_MILLI)))
    all {
      allowed,
      coldQuantAdmitted' = isQuantized,
      lastRejectedRed' = false,
      snapDigest' = snapDigest,
      snapEpoch' = snapEpoch,
      verifyTrack' = verifyTrack,
      contextTopology' = contextTopology,
      mountedRegions' = mountedRegions,
      maxObservedRopePos' = maxObservedRopePos,
      shardReceived' = shardReceived,
      reducedOrder' = reducedOrder,
      staleShardAdmitted' = staleShardAdmitted,
      gdnReorderStrict' = gdnReorderStrict,
    }
  }

  action switchTrack(nextTrack: str): bool = all {
    ((nextTrack == "strict-zero-ulp") or (nextTrack == "measure-conserving-splice")),
    verifyTrack' = nextTrack,
    coldQuantAdmitted' = (if ((nextTrack == "strict-zero-ulp")) false else coldQuantAdmitted),
    lastRejectedRed' = false,
    snapDigest' = snapDigest,
    snapEpoch' = snapEpoch,
    contextTopology' = contextTopology,
    mountedRegions' = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    shardReceived' = shardReceived,
    reducedOrder' = reducedOrder,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict' = gdnReorderStrict,
  }

  action redRejectProbe(kind: str): bool = all {
    or {
    (kind == "seq-anchor-drift"),
    ((kind == "gdn-reorder-strict") and (verifyTrack == "strict-zero-ulp")),
    ((kind == "quant-cold-strict") and (verifyTrack == "strict-zero-ulp")),
    (kind == "stale-shard-epoch")
  },
    lastRejectedRed' = true,
    snapDigest' = snapDigest,
    snapEpoch' = snapEpoch,
    verifyTrack' = verifyTrack,
    contextTopology' = contextTopology,
    mountedRegions' = mountedRegions,
    maxObservedRopePos' = maxObservedRopePos,
    shardReceived' = shardReceived,
    reducedOrder' = reducedOrder,
    coldQuantAdmitted' = coldQuantAdmitted,
    staleShardAdmitted' = staleShardAdmitted,
    gdnReorderStrict' = gdnReorderStrict,
  }

  action step = any {
    {
      nondet addN = oneOf(Set(10, 50, 100))
      mountStarRegion(addN)
    },
    {
      nondet sid = oneOf(SHARD_IDS)
      receiveShardTile(sid, snapDigest, snapEpoch)
    },
    commitCanonicalReduction,
    {
      nondet isQuantized = oneOf(Set(false, true))
      nondet epsMilli = oneOf(Set(10, 20, 40))
      fetchColdSlab(isQuantized, epsMilli)
    },
    {
      nondet nextTrack = oneOf(Set("strict-zero-ulp", "measure-conserving-splice"))
      switchTrack(nextTrack)
    },
    {
      nondet kind = oneOf(Set("seq-anchor-drift", "gdn-reorder-strict", "quant-cold-strict", "stale-shard-epoch"))
      redRejectProbe(kind)
    },
  }

  val invNoRopeOodAt3M = ((contextTopology == "star-causal") implies (maxObservedRopePos <= L_TRAIN))
  val invStrictNeverQuantizedCold = ((verifyTrack == "strict-zero-ulp") implies not(coldQuantAdmitted))
  val invNoStaleShardSplitBrain = not(staleShardAdmitted)
  val invNoFakeGdnCommutativity = not(gdnReorderStrict)
  val invCanonicalReductionDeterministic = ((reducedOrder == []) or (reducedOrder == [0, 1, 2, 3]))

  val invAll = all {
    invNoRopeOodAt3M,
    invStrictNeverQuantizedCold,
    invNoStaleShardSplitBrain,
    invNoFakeGdnCommutativity,
    invCanonicalReductionDeterministic,
  }

  run redNegIcs6AnchorDriftAndStar3mNoOodTest =
    init
      .then(redRejectProbe("seq-anchor-drift"))
      .then(mountStarRegion(100))
      .then(mountStarRegion(100))
      .then(mountStarRegion(90))
      .expect(and {
    (lastRejectedRed == false),
    (mountedRegions == 300),
    ((mountedRegions * REGION_LEN) == 3000000),
    (maxObservedRopePos <= L_TRAIN),
    invAll
  })

  run redNegIcs7RopeBoxBlowupTest =
    init
      .expect(((((10 * 10) + (10 * 10)) * ((10 * 10) + (10 * 10))) == (2 * (((10 * 10) + (10 * 10)) * (10 * 10)))))

  run redNegIcs8GdnNonCommutativeTest =
    init
      .then(redRejectProbe("gdn-reorder-strict"))
      .expect(and {
    lastRejectedRed,
    (gdnComposeB(3, 5, 7) != gdnComposeB(7, 2, 3)),
    invAll
  })

  run redNegIcs9QuantColdTrackIsolationTest =
    init
      .then(redRejectProbe("quant-cold-strict"))
      .expect(and {
    lastRejectedRed,
    not(coldQuantAdmitted),
    invAll
  })
      .then(switchTrack("measure-conserving-splice"))
      .then(fetchColdSlab(true, 15))
      .expect(and {
    coldQuantAdmitted,
    invAll
  })
      .then(switchTrack("strict-zero-ulp"))
      .expect(and {
    not(coldQuantAdmitted),
    invAll
  })

  run redNegIcs10OutOfOrderCanonicalReductionTest =
    init
      .then(receiveShardTile(3, 7701, 1))
      .then(redRejectProbe("stale-shard-epoch"))
      .expect(lastRejectedRed)
      .then(receiveShardTile(1, 7701, 1))
      .then(receiveShardTile(0, 7701, 1))
      .then(receiveShardTile(2, 7701, 1))
      .then(commitCanonicalReduction)
      .expect(and {
    (reducedOrder == [0, 1, 2, 3]),
    (snapEpoch == 2),
    invAll
  })
}
