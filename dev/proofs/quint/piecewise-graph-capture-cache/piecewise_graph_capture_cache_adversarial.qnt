// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #45 (ADR-0037):
// Shape-Bucketed Piecewise Graph Capture & Replay Cache.

module piecewise_graph_capture_cache_adversarial {
  import piecewise_graph_capture_cache.* from "./piecewise_graph_capture_cache"

  // Mutant 1: Happy path capture -> replay -> LRU fill -> plan hot-swap invalidation.
  run happyPathGraphCaptureLifecycleTest =
    init
      .then(captureMiss(1, 1))
      .expect(invAll and liveEntries == 1 and liveHandles == 1 and totalCaptures == 1)
      .then(replayHit(1))
      .expect(invAll and totalCaptures == 1 and totalReplays == 2)
      .then(captureMiss(8, 0))
      .then(captureMiss(16, 1))
      .then(captureMiss(32, 1))
      .then(captureMiss(4, 1))
      .expect(invAll and liveEntries == 4 and liveHandles == 4)
      .then(hotSwapPlanAndInvalidate)
      .expect(invAll and liveEntries == 0 and liveHandles == 0 and activePlanId == 2)

  // Mutant 2: LRU eviction forgets backend `cudaGraphExecDestroy` -> handle leak caught.
  run handleLeakOnEvictCaughtTest =
    init
      .then(all {
        activePlanId' = 1, liveEntries' = 4, liveHandles' = 5, doubleFrees' = 0,
        auditAliasedFast' = false, stalePlanReplayed' = false, lastBucket' = 8,
        totalCaptures' = 5, totalReplays' = 5, maxUlpDrift' = 0
      })
      .expect(not(invHandleConservation) and not(invAll))

  // Mutant 3: Double-freeing evicted graph exec handle caught.
  run doubleFreeHandleCaughtTest =
    init
      .then(all {
        activePlanId' = 1, liveEntries' = 0, liveHandles' = 0, doubleFrees' = 1,
        auditAliasedFast' = false, stalePlanReplayed' = false, lastBucket' = 0,
        totalCaptures' = 1, totalReplays' = 1, maxUlpDrift' = 0
      })
      .expect(not(invZeroDoubleFree) and not(invAll))

  // Mutant 4: Audit0ULP aliases FastCommodity captured graph -> caught.
  run auditAliasesFastGraphCaughtTest =
    init
      .then(all {
        activePlanId' = 1, liveEntries' = 1, liveHandles' = 1, doubleFrees' = 0,
        auditAliasedFast' = true, stalePlanReplayed' = false, lastBucket' = 8,
        totalCaptures' = 1, totalReplays' = 2, maxUlpDrift' = 0
      })
      .expect(not(invAuditNonAliasing) and not(invAll))

  // Mutant 5: Replaying stale graph after plan hot-swap -> caught.
  run stalePlanReplayCaughtTest =
    init
      .then(all {
        activePlanId' = 2, liveEntries' = 1, liveHandles' = 1, doubleFrees' = 0,
        auditAliasedFast' = false, stalePlanReplayed' = true, lastBucket' = 1,
        totalCaptures' = 1, totalReplays' = 2, maxUlpDrift' = 0
      })
      .expect(not(invNoStalePlanReplay) and not(invAll))

  // Mutant 6: Non-canonical bucket (7) inserted into capture cache -> caught.
  run nonCanonicalBucketCaughtTest =
    init
      .then(all {
        activePlanId' = 1, liveEntries' = 1, liveHandles' = 1, doubleFrees' = 0,
        auditAliasedFast' = false, stalePlanReplayed' = false, lastBucket' = 7,
        totalCaptures' = 1, totalReplays' = 1, maxUlpDrift' = 0
      })
      .expect(not(invCanonicalBucket) and not(invAll))

  // Mutant 7: Captured replay drifts by 1 ULP from eager execution -> caught.
  run replayUlpDriftCaughtTest =
    init
      .then(all {
        activePlanId' = 1, liveEntries' = 1, liveHandles' = 1, doubleFrees' = 0,
        auditAliasedFast' = false, stalePlanReplayed' = false, lastBucket' = 8,
        totalCaptures' = 1, totalReplays' = 2, maxUlpDrift' = 1
      })
      .expect(not(invZeroUlpReplay) and not(invAll))
}
