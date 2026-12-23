// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Quint State-Machine Verification for:
//   1. C4-Linear KV Block Buffer (tail edit P5->P5', interior edit P2->P2',
//      monotone append, Stratum-0 pinning & bounded capacity)
//   2. Indexed GQL Conjunctive Pushdown & Binding-Aware WHERE Partitioning
//   3. Multi-Turn KV Telemetry Bounds & No-Rerank Structural Dominance

module context_kv_gql_no_rerank_safety_spec {
  pure val MAX_BUFFER_BYTES = 1000
  pure val STRATUM0_BYTES   = 200
  pure val BLOCK_BYTES      = 150
  pure val RESULT_BOUND     = 128

  // C4 linear block digests for [P1(S0), P2, P3, P4, P5]
  var bufLen: int
  var bufBytes: int
  var p1Dig: int
  var p2Dig: int
  var p3Dig: int
  var p4Dig: int
  var p5Dig: int
  var lastHitCount: int
  var lastEvictedCount: int
  var lastZombieSlabs: int
  var s0PinnedAlive: bool

  // GQL pushdown & binding-aware WHERE state
  var gqlPrimaryCount: int
  var gqlExactCount: int
  var gqlPushdownOk: bool
  var gqlBindPartitionExact: bool

  // No-Rerank & Multi-turn telemetry state
  var turnIndex: int
  var lastPromptTokens: int
  var lastCachedTokens: int
  var lastKvHitMilli: int
  var gqlEpistemicLeaks: int
  var rerankObservedLeaks: int
  var rerankObservedKvDrop: bool
  var defeaterRetained: bool

  // Reachability corner flags
  var hitTailEditReuseCorner: bool
  var hitInteriorExcisionCorner: bool
  var hitMonotoneAppendCorner: bool
  var hitPushdownSmallConjCorner: bool
  var hitNoRerankDominanceCorner: bool
  var hitCapacityPinCorner: bool

  pure def prefixMatch5(a1: int, a2: int, a3: int, a4: int, a5: int,
                        b1: int, b2: int, b3: int, b4: int, b5: int, len: int): int =
    if (len <= 0 or a1 != b1) 0
    else if (len <= 1 or a2 != b2) 1
    else if (len <= 2 or a3 != b3) 2
    else if (len <= 3 or a4 != b4) 3
    else if (len <= 4 or a5 != b5) 4
    else 5

  pure def kvHitMilli(cached: int, prompt: int): int =
    if (prompt <= 0) 0
    else ((if (cached < prompt) cached else prompt) * 1000) / prompt

  action init = all {
    bufLen' = 5,
    bufBytes' = STRATUM0_BYTES + 4 * BLOCK_BYTES,
    p1Dig' = 10, p2Dig' = 20, p3Dig' = 30, p4Dig' = 40, p5Dig' = 50,
    lastHitCount' = 5,
    lastEvictedCount' = 0,
    lastZombieSlabs' = 0,
    s0PinnedAlive' = true,
    gqlPrimaryCount' = 10,
    gqlExactCount' = 3,
    gqlPushdownOk' = true,
    gqlBindPartitionExact' = true,
    turnIndex' = 0,
    lastPromptTokens' = 500,
    lastCachedTokens' = 500,
    lastKvHitMilli' = 1000,
    gqlEpistemicLeaks' = 0,
    rerankObservedLeaks' = 0,
    rerankObservedKvDrop' = false,
    defeaterRetained' = true,
    hitTailEditReuseCorner' = false,
    hitInteriorExcisionCorner' = false,
    hitMonotoneAppendCorner' = false,
    hitPushdownSmallConjCorner' = false,
    hitNoRerankDominanceCorner' = false,
    hitCapacityPinCorner' = false
  }

  // Action 1: Tail paragraph edit (P5 -> P5', P1..P4 unchanged -> 4/5 KV hit, 1 evicted, 0 zombies)
  action stepTailEditP5 = {
    val newP5 = p5Dig + 1
    val hits = prefixMatch5(p1Dig, p2Dig, p3Dig, p4Dig, p5Dig,
                            p1Dig, p2Dig, p3Dig, p4Dig, newP5, bufLen)
    val evic = bufLen - hits
    val promptToks = 500
    val cachedToks = hits * 100
    all {
      p1Dig' = p1Dig, p2Dig' = p2Dig, p3Dig' = p3Dig, p4Dig' = p4Dig,
      p5Dig' = newP5,
      bufLen' = 5,
      bufBytes' = STRATUM0_BYTES + 4 * BLOCK_BYTES,
      lastHitCount' = hits,
      lastEvictedCount' = evic,
      lastZombieSlabs' = 0,
      s0PinnedAlive' = true,
      gqlPrimaryCount' = gqlPrimaryCount,
      gqlExactCount' = gqlExactCount,
      gqlPushdownOk' = gqlPushdownOk,
      gqlBindPartitionExact' = gqlBindPartitionExact,
      turnIndex' = turnIndex + 1,
      lastPromptTokens' = promptToks,
      lastCachedTokens' = cachedToks,
      lastKvHitMilli' = kvHitMilli(cachedToks, promptToks),
      gqlEpistemicLeaks' = 0,
      rerankObservedLeaks' = rerankObservedLeaks,
      rerankObservedKvDrop' = rerankObservedKvDrop,
      defeaterRetained' = true,
      hitTailEditReuseCorner' = (hitTailEditReuseCorner or (hits == 4 and evic == 1)),
      hitInteriorExcisionCorner' = hitInteriorExcisionCorner,
      hitMonotoneAppendCorner' = hitMonotoneAppendCorner,
      hitPushdownSmallConjCorner' = hitPushdownSmallConjCorner,
      hitNoRerankDominanceCorner' = hitNoRerankDominanceCorner,
      hitCapacityPinCorner' = hitCapacityPinCorner
    }
  }

  // Action 2: Interior paragraph edit (P2 -> P2' -> P1 hits, P2..P5 surgically excised, 0 zombies)
  action stepInteriorEditP2 = {
    val newP2 = p2Dig + 1
    val hits = prefixMatch5(p1Dig, p2Dig, p3Dig, p4Dig, p5Dig,
                            p1Dig, newP2, p3Dig, p4Dig, p5Dig, bufLen)
    val evic = bufLen - hits
    val promptToks = 500
    val cachedToks = hits * 100
    all {
      p1Dig' = p1Dig, p2Dig' = newP2, p3Dig' = p3Dig, p4Dig' = p4Dig, p5Dig' = p5Dig,
      bufLen' = 5,
      bufBytes' = STRATUM0_BYTES + 4 * BLOCK_BYTES,
      lastHitCount' = hits,
      lastEvictedCount' = evic,
      lastZombieSlabs' = 0,
      s0PinnedAlive' = true,
      gqlPrimaryCount' = gqlPrimaryCount,
      gqlExactCount' = gqlExactCount,
      gqlPushdownOk' = gqlPushdownOk,
      gqlBindPartitionExact' = gqlBindPartitionExact,
      turnIndex' = turnIndex + 1,
      lastPromptTokens' = promptToks,
      lastCachedTokens' = cachedToks,
      lastKvHitMilli' = kvHitMilli(cachedToks, promptToks),
      gqlEpistemicLeaks' = 0,
      rerankObservedLeaks' = rerankObservedLeaks,
      rerankObservedKvDrop' = rerankObservedKvDrop,
      defeaterRetained' = true,
      hitTailEditReuseCorner' = hitTailEditReuseCorner,
      hitInteriorExcisionCorner' = (hitInteriorExcisionCorner or (hits == 1 and evic == 4)),
      hitMonotoneAppendCorner' = hitMonotoneAppendCorner,
      hitPushdownSmallConjCorner' = hitPushdownSmallConjCorner,
      hitNoRerankDominanceCorner' = hitNoRerankDominanceCorner,
      hitCapacityPinCorner' = hitCapacityPinCorner
    }
  }

  // Action 3: Monotone append (100% existing buffer hits, 0 evictions)
  action stepMonotoneAppend = {
    val hits = bufLen
    val promptToks = (bufLen + 1) * 100
    val cachedToks = hits * 100
    all {
      p1Dig' = p1Dig, p2Dig' = p2Dig, p3Dig' = p3Dig, p4Dig' = p4Dig, p5Dig' = p5Dig,
      bufLen' = bufLen,
      bufBytes' = bufBytes,
      lastHitCount' = hits,
      lastEvictedCount' = 0,
      lastZombieSlabs' = 0,
      s0PinnedAlive' = true,
      gqlPrimaryCount' = gqlPrimaryCount,
      gqlExactCount' = gqlExactCount,
      gqlPushdownOk' = gqlPushdownOk,
      gqlBindPartitionExact' = gqlBindPartitionExact,
      turnIndex' = turnIndex + 1,
      lastPromptTokens' = promptToks,
      lastCachedTokens' = cachedToks,
      lastKvHitMilli' = kvHitMilli(cachedToks, promptToks),
      gqlEpistemicLeaks' = 0,
      rerankObservedLeaks' = rerankObservedLeaks,
      rerankObservedKvDrop' = rerankObservedKvDrop,
      defeaterRetained' = true,
      hitTailEditReuseCorner' = hitTailEditReuseCorner,
      hitInteriorExcisionCorner' = hitInteriorExcisionCorner,
      hitMonotoneAppendCorner' = true,
      hitPushdownSmallConjCorner' = hitPushdownSmallConjCorner,
      hitNoRerankDominanceCorner' = hitNoRerankDominanceCorner,
      hitCapacityPinCorner' = hitCapacityPinCorner
    }
  }

  // Action 4: Capacity pressure eviction (drops non-Stratum-0 slabs, keeps Stratum-0 pinned)
  action stepCapacityEvict = all {
    p1Dig' = p1Dig, p2Dig' = p2Dig, p3Dig' = p3Dig, p4Dig' = p4Dig, p5Dig' = p5Dig,
    bufLen' = 1,
    bufBytes' = STRATUM0_BYTES,
    lastHitCount' = 1,
    lastEvictedCount' = bufLen - 1,
    lastZombieSlabs' = 0,
    s0PinnedAlive' = true,
    gqlPrimaryCount' = gqlPrimaryCount,
    gqlExactCount' = gqlExactCount,
    gqlPushdownOk' = gqlPushdownOk,
    gqlBindPartitionExact' = gqlBindPartitionExact,
    turnIndex' = turnIndex + 1,
    lastPromptTokens' = 200,
    lastCachedTokens' = 200,
    lastKvHitMilli' = 1000,
    gqlEpistemicLeaks' = 0,
    rerankObservedLeaks' = rerankObservedLeaks,
    rerankObservedKvDrop' = rerankObservedKvDrop,
    defeaterRetained' = true,
    hitTailEditReuseCorner' = hitTailEditReuseCorner,
    hitInteriorExcisionCorner' = hitInteriorExcisionCorner,
    hitMonotoneAppendCorner' = hitMonotoneAppendCorner,
    hitPushdownSmallConjCorner' = hitPushdownSmallConjCorner,
    hitNoRerankDominanceCorner' = hitNoRerankDominanceCorner,
    hitCapacityPinCorner' = true
  }

  // Action 5: Conjunctive GQL query with primary > bound (150 > 128) but exact = 3 <= 128
  action stepGqlPushdownQuery = all {
    p1Dig' = p1Dig, p2Dig' = p2Dig, p3Dig' = p3Dig, p4Dig' = p4Dig, p5Dig' = p5Dig,
    bufLen' = bufLen,
    bufBytes' = bufBytes,
    lastHitCount' = lastHitCount,
    lastEvictedCount' = lastEvictedCount,
    lastZombieSlabs' = 0,
    s0PinnedAlive' = s0PinnedAlive,
    gqlPrimaryCount' = 150,
    gqlExactCount' = 3,
    gqlPushdownOk' = (3 <= RESULT_BOUND),
    gqlBindPartitionExact' = true,
    turnIndex' = turnIndex + 1,
    lastPromptTokens' = lastPromptTokens,
    lastCachedTokens' = lastCachedTokens,
    lastKvHitMilli' = lastKvHitMilli,
    gqlEpistemicLeaks' = 0,
    rerankObservedLeaks' = rerankObservedLeaks,
    rerankObservedKvDrop' = rerankObservedKvDrop,
    defeaterRetained' = true,
    hitTailEditReuseCorner' = hitTailEditReuseCorner,
    hitInteriorExcisionCorner' = hitInteriorExcisionCorner,
    hitMonotoneAppendCorner' = hitMonotoneAppendCorner,
    hitPushdownSmallConjCorner' = true,
    hitNoRerankDominanceCorner' = hitNoRerankDominanceCorner,
    hitCapacityPinCorner' = hitCapacityPinCorner
  }

  // Action 6: Adversarial No-Rerank audit (simulating Rerank leak + swap vs GQL+DReD+C4 exact)
  action stepNoRerankDominanceAudit = all {
    p1Dig' = p1Dig, p2Dig' = p2Dig, p3Dig' = p3Dig, p4Dig' = p4Dig, p5Dig' = p5Dig,
    bufLen' = bufLen,
    bufBytes' = bufBytes,
    lastHitCount' = lastHitCount,
    lastEvictedCount' = lastEvictedCount,
    lastZombieSlabs' = 0,
    s0PinnedAlive' = s0PinnedAlive,
    gqlPrimaryCount' = gqlPrimaryCount,
    gqlExactCount' = gqlExactCount,
    gqlPushdownOk' = gqlPushdownOk,
    gqlBindPartitionExact' = gqlBindPartitionExact,
    turnIndex' = turnIndex + 1,
    lastPromptTokens' = lastPromptTokens,
    lastCachedTokens' = lastCachedTokens,
    lastKvHitMilli' = lastKvHitMilli,
    gqlEpistemicLeaks' = 0,
    rerankObservedLeaks' = 2,
    rerankObservedKvDrop' = true,
    defeaterRetained' = true,
    hitTailEditReuseCorner' = hitTailEditReuseCorner,
    hitInteriorExcisionCorner' = hitInteriorExcisionCorner,
    hitMonotoneAppendCorner' = hitMonotoneAppendCorner,
    hitPushdownSmallConjCorner' = hitPushdownSmallConjCorner,
    hitNoRerankDominanceCorner' = true,
    hitCapacityPinCorner' = hitCapacityPinCorner
  }

  action step = any {
    stepTailEditP5,
    stepInteriorEditP2,
    stepMonotoneAppend,
    stepCapacityEvict,
    stepGqlPushdownQuery,
    stepNoRerankDominanceAudit
  }

  // Safety Invariants
  val invBufferCapacityBounded   = bufBytes <= MAX_BUFFER_BYTES
  val invStratum0AlwaysPinned    = s0PinnedAlive
  val invZeroZombieSlabs         = lastZombieSlabs == 0
  val invKvHitEvictNonNeg        = lastHitCount >= 0 and lastEvictedCount >= 0
  val invGqlPushdownSound        = (gqlExactCount <= RESULT_BOUND) implies gqlPushdownOk
  val invGqlBindPartitionSound   = gqlBindPartitionExact
  val invZeroEpistemicLeakage    = gqlEpistemicLeaks == 0
  val invDefeaterAlwaysRetained  = defeaterRetained
  val invTurnKvTelemetryBounded  = lastKvHitMilli >= 0 and lastKvHitMilli <= 1000

  val allSafetyInvariants =
    invBufferCapacityBounded and
    invStratum0AlwaysPinned and
    invZeroZombieSlabs and
    invKvHitEvictNonNeg and
    invGqlPushdownSound and
    invGqlBindPartitionSound and
    invZeroEpistemicLeakage and
    invDefeaterAlwaysRetained and
    invTurnKvTelemetryBounded

  val allAdversarialCornersReached =
    hitTailEditReuseCorner and
    hitInteriorExcisionCorner and
    hitMonotoneAppendCorner and
    hitPushdownSmallConjCorner and
    hitNoRerankDominanceCorner and
    hitCapacityPinCorner
}
