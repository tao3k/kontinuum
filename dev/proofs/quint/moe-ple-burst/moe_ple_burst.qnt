// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Challenge C1: Multi-Step Concurrent ID-Based PLE Cold-Strata Prefetch,
// SpecFrontier Burst Throttling, and Pin-Guarded Eviction (`moe_ple_burst.qnt`).
//
// Unlike anonymous-count models (`MoeStrataLookaheadSafety.lean`) or single-step
// constant checks (`qwen4_escape_velocity.qnt`), every bucket is tracked by its
// exact ID in finite sets (`hot`, `pinned`, `inflight`, `activeWave`).

module moe_ple_burst {
  pure val BUCKETS: Set[int] = Set(0, 1, 2, 3, 4, 5)
  pure val HOT_CAP: int = 3
  pure val PREFETCH_Q_CAP: int = 2

  var hot: Set[int]
  var pinned: Set[int]
  var inflight: Set[int]
  var activeWave: Set[int]
  var useAfterEvict: bool
  var unreadInflightHit: bool
  var waveCount: int
  var throttledCount: int

  action init = all {
    hot' = Set(0, 1),
    pinned' = Set(),
    inflight' = Set(),
    activeWave' = Set(),
    useAfterEvict' = false,
    unreadInflightHit' = false,
    waveCount' = 0,
    throttledCount' = 0,
  }

  // Lane-B async token-ID-only lookahead prefetch with strict queue throttling.
  action issueLookaheadPrefetch(req: Set[int]): bool = {
    val cold = req.exclude(hot).exclude(inflight)
    all {
      req.subseteq(BUCKETS),
      cold.size() > 0,
      inflight.size() + cold.size() <= PREFETCH_Q_CAP,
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

  // Complete async NVMe DMA read into `hot` (no eviction needed when below cap).
  action completePrefetchDirect(b: int): bool = all {
    inflight.contains(b),
    hot.size() < HOT_CAP,
    hot' = hot.union(Set(b)),
    pinned' = pinned,
    inflight' = inflight.exclude(Set(b)),
    activeWave' = activeWave,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Complete async NVMe DMA read at cap by evicting an EXPLICITLY unpinned bucket ID.
  action completePrefetchWithEvict(b: int, victim: int): bool = all {
    inflight.contains(b),
    hot.size() == HOT_CAP,
    hot.contains(victim),
    not(pinned.contains(victim)),
    not(activeWave.contains(victim)),
    hot' = hot.exclude(Set(victim)).union(Set(b)),
    pinned' = pinned,
    inflight' = inflight.exclude(Set(b)),
    activeWave' = activeWave,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Lane-A begins GPU SpecFrontier wave ONLY after every required bucket is resident in `hot`.
  action beginGpuWave(req: Set[int]): bool = all {
    activeWave.size() == 0,
    req.size() > 0,
    req.size() <= HOT_CAP,
    req.subseteq(hot),
    req.intersect(inflight).size() == 0,
    hot' = hot,
    pinned' = pinned.union(req),
    inflight' = inflight,
    activeWave' = req,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount + 1,
    throttledCount' = throttledCount,
  }

  // Burst fallback: when speculative forest exceeds queue/cap, throttle W -> 1.
  action throttleBurstToSingle(b: int): bool = all {
    activeWave.size() == 0,
    hot.contains(b),
    hot' = hot,
    pinned' = pinned.union(Set(b)),
    inflight' = inflight,
    activeWave' = Set(b),
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount + 1,
    throttledCount' = throttledCount + 1,
  }

  // GPU wave fence completion releases pins atomically with clearing `activeWave`.
  action endGpuWave: bool = all {
    activeWave.size() > 0,
    hot' = hot,
    pinned' = pinned.exclude(activeWave),
    inflight' = inflight,
    activeWave' = Set(),
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  // Background evictor guarded by exact bucket ID membership (NOT anonymous counts).
  action evictUnpinned(victim: int): bool = all {
    hot.contains(victim),
    not(pinned.contains(victim)),
    not(activeWave.contains(victim)),
    hot' = hot.exclude(Set(victim)),
    pinned' = pinned,
    inflight' = inflight,
    activeWave' = activeWave,
    useAfterEvict' = useAfterEvict,
    unreadInflightHit' = unreadInflightHit,
    waveCount' = waveCount,
    throttledCount' = throttledCount,
  }

  action step = any {
    nondet b1 = BUCKETS.oneOf()
    issueLookaheadPrefetch(Set(b1)),
    nondet b1 = BUCKETS.oneOf()
    nondet b2 = BUCKETS.oneOf()
    issueLookaheadPrefetch(Set(b1, b2)),
    nondet b = BUCKETS.oneOf()
    completePrefetchDirect(b),
    nondet b = BUCKETS.oneOf()
    nondet v = BUCKETS.oneOf()
    completePrefetchWithEvict(b, v),
    nondet b1 = BUCKETS.oneOf()
    nondet b2 = BUCKETS.oneOf()
    beginGpuWave(Set(b1, b2)),
    nondet b = BUCKETS.oneOf()
    throttleBurstToSingle(b),
    endGpuWave,
    nondet v = BUCKETS.oneOf()
    evictUnpinned(v),
  }

  // Invariants (all set-membership / ID-level, zero count-only shortcuts)
  val invHotCapBounded: bool = hot.size() <= HOT_CAP
  val invPinnedSubsetHot: bool = pinned.subseteq(hot)
  val invActivePinned: bool = activeWave.subseteq(pinned) and activeWave.subseteq(hot)
  val invInflightDisjointHot: bool = inflight.intersect(hot).size() == 0
  val invPrefetchQueueBounded: bool = inflight.size() <= PREFETCH_Q_CAP
  val invNoMemoryHazards: bool = not(useAfterEvict) and not(unreadInflightHit)

  val invAll: bool =
    invHotCapBounded and
    invPinnedSubsetHot and
    invActivePinned and
    invInflightDisjointHot and
    invPrefetchQueueBounded and
    invNoMemoryHazards
}
