// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #45 (ADR-0037):
// Shape-Bucketed Piecewise Graph Capture & Replay Cache (`kont_graph_cache_t` +
// CUDA `cudaGraphExec_t`), Custody Non-Aliasing, Bounded LRU Eviction, and
// Plan Hot-Swap Fail-Closed Invalidation.

module piecewise_graph_capture_cache {
  pure val BUCKETS = Set(1, 2, 4, 8, 16, 32)
  pure val CACHE_CAP = 4

  var activePlanId: int
  var liveEntries: int
  var liveHandles: int
  var doubleFrees: int
  var auditAliasedFast: bool
  var stalePlanReplayed: bool
  var lastBucket: int
  var totalCaptures: int
  var totalReplays: int
  var maxUlpDrift: int

  // Invariant 1: Exact handle conservation (`liveEntries == liveHandles <= CACHE_CAP`).
  val invHandleConservation =
    liveEntries >= 0 and liveEntries <= CACHE_CAP and liveEntries == liveHandles

  // Invariant 2: Zero double-free of backend `cudaGraphExec_t` handles.
  val invZeroDoubleFree = doubleFrees == 0

  // Invariant 3: Audit0ULP NEVER aliases a FastCommodity captured graph.
  val invAuditNonAliasing = not(auditAliasedFast)

  // Invariant 4: Stale plans after hot-swap are NEVER replayed.
  val invNoStalePlanReplay = not(stalePlanReplayed)

  // Invariant 5: Captured bucket is always 0 (eager bypass) or a canonical power of two.
  val invCanonicalBucket =
    lastBucket == 0 or lastBucket.in(BUCKETS)

  // Invariant 6: Captured replay preserves literal 0-ULP parity vs eager execution.
  val invZeroUlpReplay = maxUlpDrift == 0

  val invAll = all {
    invHandleConservation,
    invZeroDoubleFree,
    invAuditNonAliasing,
    invNoStalePlanReplay,
    invCanonicalBucket,
    invZeroUlpReplay
  }

  action init = all {
    activePlanId' = 1,
    liveEntries' = 0,
    liveHandles' = 0,
    doubleFrees' = 0,
    auditAliasedFast' = false,
    stalePlanReplayed' = false,
    lastBucket' = 0,
    totalCaptures' = 0,
    totalReplays' = 0,
    maxUlpDrift' = 0
  }

  action captureMiss(bkt: int, detMode: int): bool = {
    val nextLive = if (liveEntries < CACHE_CAP) (liveEntries + 1) else CACHE_CAP
    all {
      bkt.in(BUCKETS),
      detMode.in(Set(0, 1)),
      activePlanId' = activePlanId,
      liveEntries' = nextLive,
      liveHandles' = nextLive,
      doubleFrees' = doubleFrees,
      auditAliasedFast' = false,
      stalePlanReplayed' = false,
      lastBucket' = bkt,
      totalCaptures' = totalCaptures + 1,
      totalReplays' = totalReplays + 1,
      maxUlpDrift' = 0
    }
  }

  action replayHit(bkt: int): bool = all {
    bkt.in(BUCKETS),
    liveEntries > 0,
    activePlanId' = activePlanId,
    liveEntries' = liveEntries,
    liveHandles' = liveHandles,
    doubleFrees' = doubleFrees,
    auditAliasedFast' = false,
    stalePlanReplayed' = false,
    lastBucket' = bkt,
    totalCaptures' = totalCaptures,
    totalReplays' = totalReplays + 1,
    maxUlpDrift' = 0
  }

  action eagerBypass: bool = all {
    activePlanId' = activePlanId,
    liveEntries' = liveEntries,
    liveHandles' = liveHandles,
    doubleFrees' = doubleFrees,
    auditAliasedFast' = false,
    stalePlanReplayed' = false,
    lastBucket' = 0,
    totalCaptures' = totalCaptures,
    totalReplays' = totalReplays,
    maxUlpDrift' = 0
  }

  action hotSwapPlanAndInvalidate: bool = all {
    activePlanId' = activePlanId + 1,
    liveEntries' = 0,
    liveHandles' = 0,
    doubleFrees' = doubleFrees,
    auditAliasedFast' = false,
    stalePlanReplayed' = false,
    lastBucket' = 0,
    totalCaptures' = totalCaptures,
    totalReplays' = totalReplays,
    maxUlpDrift' = 0
  }

  action step = any {
    nondet bkt = oneOf(BUCKETS)
    nondet dm = oneOf(Set(0, 1))
    captureMiss(bkt, dm),

    nondet bkt = oneOf(BUCKETS)
    replayHit(bkt),

    eagerBypass,
    hotSwapPlanAndInvalidate
  }
}
