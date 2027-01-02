// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial transition-rule mutants for `moe_ple_burst.qnt` (Red-Line B compliant:
// EVERY mutant weakens an actual transition action guard and drives a multi-step
// execution trace — ZERO single-step bad-state assignments!).

module moe_ple_burst_adversarial {
  import moe_ple_burst.* from "./moe_ple_burst"

  // Mutant Action 1: Anonymous count-only eviction guard (hot.size() > pinned.size()),
  // exposing the blind spot in `MoeStrataLookaheadSafety.lean` Thm 2.
  action buggyEvictCountOnly(victim: int): bool = all {
    hot.contains(victim),
    hot.size() > pinned.size(),
    hot' = hot.exclude(Set(victim)),
    pinned' = pinned,
    inflight' = inflight,
    activeWave' = activeWave,
    useAfterEvict' = (useAfterEvict or activeWave.contains(victim)),
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Mutant Action 2: GPU wave starts without waiting for inflight NVMe prefetch completion.
  action buggyBeginWaveBeforePrefetchDone(req: Set[int]): bool = all {
    activeWave.size() == 0,
    req.size() > 0,
    req.subseteq(hot.union(inflight)),
    hot' = hot,
    pinned' = pinned.union(req.intersect(hot)),
    inflight' = inflight,
    activeWave' = req,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = (unreadInflightHit or req.intersect(inflight).size() > 0),
    waveCount' = waveCount + 1,
    throttledCount' = throttledCount,
  }

  // Mutant Action 3: Unbounded speculative forest prefetch (drops PREFETCH_Q_CAP guard).
  action buggyUnboundedBurstPrefetch(req: Set[int]): bool = {
    val cold = req.exclude(hot).exclude(inflight)
    all {
      req.subseteq(BUCKETS),
      cold.size() > 0,
      hot' = hot,
      pinned' = pinned,
      inflight' = inflight.union(cold),
      activeWave' = activeWave,
      useAfterEvict' = useAfterEvict,
      unreadInflightHit' = unreadInflightHit,
      waveCount' = waveCount,
      throttledCount' = throttledCount,
    }
  }

  // Mutant Action 4: Early unpin before GPU fence clears `activeWave`.
  action buggyEarlyUnpinBeforeFence: bool = all {
    activeWave.size() > 0,
    hot' = hot,
    pinned' = Set(),
    inflight' = inflight,
    activeWave' = activeWave,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Mutant Action 5: Prefetch completion inserts directly into `hot` without checking HOT_CAP.
  action buggyCompletePrefetchNoCap(b: int): bool = all {
    inflight.contains(b),
    hot' = hot.union(Set(b)),
    pinned' = pinned,
    inflight' = inflight.exclude(Set(b)),
    activeWave' = activeWave,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Mutant Action 6: Prefetch re-issues DMA for an already-hot bucket (duplicate DMA hazard).
  action buggyDuplicateHotPrefetch(req: Set[int]): bool = all {
    req.subseteq(BUCKETS),
    req.size() > 0,
    inflight.size() + req.size() <= PREFETCH_Q_CAP,
    hot' = hot,
    pinned' = pinned,
    inflight' = inflight.union(req),
    activeWave' = activeWave,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Multi-step execution witness tests: every weakened action produces a reachable failure.
  run mutantM1CountOnlyEvictsPinnedActiveTest = {
    init
      .then(beginGpuWave(Set(0)))
      // hot={0,1} (size 2) > pinned={0} (size 1), yet evicting 0 kills the active pinned bucket!
      .then(buggyEvictCountOnly(0))
      .expect(not(invPinnedSubsetHot) and not(invNoMemoryHazards))
  }

  run mutantM2WaveReadsInflightPrefetchTest = {
    init
      .then(issueLookaheadPrefetch(Set(2)))
      .then(buggyBeginWaveBeforePrefetchDone(Set(0, 2)))
      .expect(not(invActivePinned) and not(invNoMemoryHazards))
  }

  run mutantM3UnboundedBurstOverflowsQueueTest = {
    init
      .then(buggyUnboundedBurstPrefetch(Set(2, 3, 4)))
      .expect(not(invPrefetchQueueBounded))
  }

  run mutantM4EarlyUnpinAllowsUseAfterEvictTest = {
    init
      .then(beginGpuWave(Set(0, 1)))
      .then(buggyEarlyUnpinBeforeFence)
      .expect(not(invActivePinned))
  }

  run mutantM5PrefetchCompleteExceedsHotCapTest = {
    init
      .then(issueLookaheadPrefetch(Set(2, 3)))
      .then(completePrefetchDirect(2))
      .then(buggyCompletePrefetchNoCap(3))
      .expect(not(invHotCapBounded))
  }

  run mutantM6DuplicateDmaOnHotBucketTest = {
    init
      .then(buggyDuplicateHotPrefetch(Set(0)))
      .expect(not(invInflightDisjointHot))
  }

  // Positive multi-step round-trip smoke test (prefetch -> evict -> wave -> throttle -> end).
  run validLifecycleRoundTripTest = {
    init
      .then(issueLookaheadPrefetch(Set(2, 3)))
      .then(completePrefetchDirect(2))
      .then(beginGpuWave(Set(0, 2)))
      .then(completePrefetchWithEvict(3, 1))
      .then(endGpuWave)
      .then(throttleBurstToSingle(3))
      .then(endGpuWave)
      .then(evictUnpinned(0))
      .expect(invAll and waveCount == 2 and throttledCount == 1)
  }
}
