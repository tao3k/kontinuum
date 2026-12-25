// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for EMMU OS-Page-Aligned Interleaved
// Expert-Bundle Sidecar (`KEXB1`, `REQ-EMMU-19`) & Lock-Free Async Cross-Layer
// Lookahead Prefetch Pipeline (`REQ-EMMU-20`).

module epistemic_mmu_expert_bundle {
  pure val PAGE_BYTES = 16384
  pure val NUM_EXPERTS = 6
  pure val RING_CAP = 4

  // State: page-aligned KEXB1 directory layout + wait-free SPSC ring + async worker
  var bundleOff : int -> int
  var bundleLen : int -> int
  var bundleCrcValid : int -> bool
  var bundleResident : int -> bool
  var ringHead : int
  var ringTail : int
  var ringSlot : int -> int
  var droppedHints : int
  var workerRunning : bool
  var mapped : bool
  var burstsIssued : int
  var exactReclaims : int

  pure def alignUp(n: int): int =
    ((n + PAGE_BYTES - 1) / PAGE_BYTES) * PAGE_BYTES

  action init = all {
    // 6 page-aligned contiguous bundles starting at page 1 (page 0 is header+dir)
    bundleOff' = Map(
      0 -> 1 * PAGE_BYTES,
      1 -> 3 * PAGE_BYTES,
      2 -> 6 * PAGE_BYTES,
      3 -> 8 * PAGE_BYTES,
      4 -> 11 * PAGE_BYTES,
      5 -> 14 * PAGE_BYTES
    ),
    bundleLen' = Map(
      0 -> 2 * PAGE_BYTES,
      1 -> 3 * PAGE_BYTES,
      2 -> 2 * PAGE_BYTES,
      3 -> 3 * PAGE_BYTES,
      4 -> 3 * PAGE_BYTES,
      5 -> 2 * PAGE_BYTES
    ),
    bundleCrcValid' = Map(0 -> true, 1 -> true, 2 -> true, 3 -> true, 4 -> true, 5 -> true),
    bundleResident' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false, 4 -> false, 5 -> false),
    ringHead' = 0,
    ringTail' = 0,
    ringSlot' = Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1),
    droppedHints' = 0,
    workerRunning' = true,
    mapped' = true,
    burstsIssued' = 0,
    exactReclaims' = 0,
  }

  // Producer (Plane-B lookahead) pushes an expert prefetch ticket into wait-free SPSC ring
  action enqueuePrefetch(eid: int): bool = {
    val inflight = ringHead - ringTail
    all {
      mapped,
      workerRunning,
      0 <= eid and eid < NUM_EXPERTS,
      if (inflight < RING_CAP) all {
        ringSlot' = ringSlot.set(ringHead % RING_CAP, eid),
        ringHead' = ringHead + 1,
        droppedHints' = droppedHints,
      } else all {
        ringSlot' = ringSlot,
        ringHead' = ringHead,
        droppedHints' = droppedHints + 1,
      },
      bundleOff' = bundleOff,
      bundleLen' = bundleLen,
      bundleCrcValid' = bundleCrcValid,
      bundleResident' = bundleResident,
      ringTail' = ringTail,
      workerRunning' = workerRunning,
      mapped' = mapped,
      burstsIssued' = burstsIssued,
      exactReclaims' = exactReclaims,
    }
  }

  // Async E-core worker pops 1 ticket and issues 1 single page-aligned DMA burst
  action workerConsume: bool = {
    val hasItem = ringHead > ringTail
    val eid = ringSlot.get(ringTail % RING_CAP)
    all {
      mapped,
      workerRunning,
      hasItem,
      0 <= eid and eid < NUM_EXPERTS,
      bundleCrcValid.get(eid),
      ringTail' = ringTail + 1,
      bundleResident' = bundleResident.set(eid, true),
      burstsIssued' = burstsIssued + 1,
      bundleOff' = bundleOff,
      bundleLen' = bundleLen,
      bundleCrcValid' = bundleCrcValid,
      ringHead' = ringHead,
      ringSlot' = ringSlot,
      droppedHints' = droppedHints,
      workerRunning' = workerRunning,
      mapped' = mapped,
      exactReclaims' = exactReclaims,
    }
  }

  // 100% page-exact MADV_DONTNEED reclamation of a resident bundle
  action reclaimBundle(eid: int): bool = all {
    mapped,
    0 <= eid and eid < NUM_EXPERTS,
    bundleResident.get(eid),
    bundleOff.get(eid) % PAGE_BYTES == 0,
    bundleLen.get(eid) % PAGE_BYTES == 0,
    bundleResident' = bundleResident.set(eid, false),
    exactReclaims' = exactReclaims + 1,
    bundleOff' = bundleOff,
    bundleLen' = bundleLen,
    bundleCrcValid' = bundleCrcValid,
    ringHead' = ringHead,
    ringTail' = ringTail,
    ringSlot' = ringSlot,
    droppedHints' = droppedHints,
    workerRunning' = workerRunning,
    mapped' = mapped,
    burstsIssued' = burstsIssued,
  }

  // Clean shutdown: stop & join worker BEFORE munmap (never unmap while worker active!)
  action stopWorker: bool = all {
    workerRunning,
    workerRunning' = false,
    bundleOff' = bundleOff,
    bundleLen' = bundleLen,
    bundleCrcValid' = bundleCrcValid,
    bundleResident' = bundleResident,
    ringHead' = ringHead,
    ringTail' = ringTail,
    ringSlot' = ringSlot,
    droppedHints' = droppedHints,
    mapped' = mapped,
    burstsIssued' = burstsIssued,
    exactReclaims' = exactReclaims,
  }

  action closeMap: bool = all {
    mapped,
    not(workerRunning),
    mapped' = false,
    bundleOff' = bundleOff,
    bundleLen' = bundleLen,
    bundleCrcValid' = bundleCrcValid,
    bundleResident' = bundleResident,
    ringHead' = ringHead,
    ringTail' = ringTail,
    ringSlot' = ringSlot,
    droppedHints' = droppedHints,
    workerRunning' = workerRunning,
    burstsIssued' = burstsIssued,
    exactReclaims' = exactReclaims,
  }

  action step = any {
    nondet eid = 0.to(NUM_EXPERTS - 1).oneOf()
    enqueuePrefetch(eid),
    workerConsume,
    nondet rid = 0.to(NUM_EXPERTS - 1).oneOf()
    reclaimBundle(rid),
    stopWorker,
    closeMap,
  }

  // --- Safety Invariants ---

  // Inv 1: Every bundle offset and length is strictly OS-page-aligned (Metal zero-copy safe)
  val invAllBundlesPageAligned: bool =
    0.to(NUM_EXPERTS - 1).forall(i =>
      bundleOff.get(i) >= PAGE_BYTES and
      bundleLen.get(i) >= PAGE_BYTES and
      bundleOff.get(i) % PAGE_BYTES == 0 and
      bundleLen.get(i) % PAGE_BYTES == 0
    )

  // Inv 2: Any two distinct experts occupy strictly disjoint OS page intervals
  val invDistinctBundlesDisjoint: bool =
    0.to(NUM_EXPERTS - 1).forall(i =>
      0.to(NUM_EXPERTS - 1).forall(j =>
        (i == j) or
        (bundleOff.get(i) + bundleLen.get(i) <= bundleOff.get(j)) or
        (bundleOff.get(j) + bundleLen.get(j) <= bundleOff.get(i))
      )
    )

  // Inv 3: Wait-free SPSC ring never overflows or underflows
  val invSpscRingBounded: bool =
    ringHead >= ringTail and (ringHead - ringTail) <= RING_CAP and droppedHints >= 0

  // Inv 4: Worker thread is NEVER running after mmap is closed (zero UAF on munmap)
  val invNoWorkerAfterUnmap: bool =
    mapped or not(workerRunning)

  // Inv 5: Exact reclaim count never exceeds bursts issued
  val invReclaimBounded: bool =
    exactReclaims <= burstsIssued

  val invAll: bool = all {
    invAllBundlesPageAligned,
    invDistinctBundlesDisjoint,
    invSpscRingBounded,
    invNoWorkerAfterUnmap,
    invReclaimBounded,
  }
}
