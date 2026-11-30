// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/// Kontinuum Formal Protocol Model #9 (Phase E / ADR-0008 Track 1):
/// Lineage-Driven Shared-Prefix Batched Attention & In-Flight Shared-State Invalidation.
///
/// Models:
///   1. C4 Lineage Spine holding shared physical prefix slabs `SHARED_SLABS = {1, 2}`.
///   2. Up to 3 concurrent sequences (`SeqId = {1, 2, 3}`) forking the shared Spine and
///      appending private suffix slabs (`PRIV_SLABS = {3, 4, 5}`).
///   3. Lineage-clustered two-phase Split-8 FlashGQA batch execution:
///      - Phase 1 reads each shared prefix slab ONCE per lineage cluster (`[0..P)`).
///      - Phase 2 resumes per-sequence private suffix slabs (`[P..maxBlk]`) without
///        re-reading `[0..P)` and without allowing partial-tail slabs into Phase 1.
///   4. Asynchronous GPU ticket pinning (`gpuPinnedSlabs`): even if the shared Spine
///      is invalidated/evicted while a Metal command buffer is in-flight, pinned slabs
///      remain alive (`refcount >= 1`, zero UAF) and reclaim cleanly to `0` on retire.
module lineage_batched_attention {
  pure val SHARED_SLABS: Set[int] = Set(1, 2)
  pure val PRIV_SLABS: Set[int]   = Set(3, 4, 5)
  pure val ALL_SLABS: Set[int]    = Set(1, 2, 3, 4, 5)
  pure val SEQS: Set[int]         = Set(1, 2, 3)

  var spineLive: bool
  var seqActive: int -> bool
  var seqSlabs: int -> Set[int]
  var seqSharesSpine: int -> bool
  var gpuInFlight: bool
  var gpuPinnedSeqs: Set[int]
  var gpuPinnedSlabs: int -> Set[int]
  var slabRefcount: int -> int
  var kvReadCount: int
  var naiveReadCount: int
  var uafDetected: bool
  var prefixHomogeneous: bool
  var zeroUlpOrderOk: bool

  pure def slabHolders(
    sLive: bool,
    sAct: int -> bool,
    sSlabs: int -> Set[int],
    gPinSeqs: Set[int],
    gPinSlabs: int -> Set[int],
    slab: int
  ): int = {
    val spineCnt = if (sLive and SHARED_SLABS.contains(slab)) 1 else 0
    val seqCnt = SEQS.fold(0, (acc, q) =>
      acc + (if (sAct.get(q) and sSlabs.get(q).contains(slab)) 1 else 0)
    )
    val gpuCnt = gPinSeqs.fold(0, (acc, q) =>
      acc + (if (gPinSlabs.get(q).contains(slab)) 1 else 0)
    )
    spineCnt + seqCnt + gpuCnt
  }

  pure def privSlabFor(q: int): int = q + 2

  action init = all {
    spineLive' = true,
    seqActive' = SEQS.mapBy(_ => false),
    seqSlabs' = SEQS.mapBy(_ => Set()),
    seqSharesSpine' = SEQS.mapBy(_ => false),
    gpuInFlight' = false,
    gpuPinnedSeqs' = Set(),
    gpuPinnedSlabs' = SEQS.mapBy(_ => Set()),
    slabRefcount' = ALL_SLABS.mapBy(s => if (SHARED_SLABS.contains(s)) 1 else 0),
    kvReadCount' = 0,
    naiveReadCount' = 0,
    uafDetected' = false,
    prefixHomogeneous' = true,
    zeroUlpOrderOk' = true,
  }

  action spawnSharedSeq(q: int): bool = all {
    SEQS.contains(q),
    spineLive,
    not(seqActive.get(q)),
    not(gpuInFlight),
    val pSlab = privSlabFor(q)
    val owned = SHARED_SLABS.union(Set(pSlab))
    all {
      spineLive' = spineLive,
      seqActive' = seqActive.set(q, true),
      seqSlabs' = seqSlabs.set(q, owned),
      seqSharesSpine' = seqSharesSpine.set(q, true),
      gpuInFlight' = gpuInFlight,
      gpuPinnedSeqs' = gpuPinnedSeqs,
      gpuPinnedSlabs' = gpuPinnedSlabs,
      slabRefcount' = ALL_SLABS.mapBy(s =>
        slabRefcount.get(s) + (if (owned.contains(s)) 1 else 0)
      ),
      kvReadCount' = kvReadCount,
      naiveReadCount' = naiveReadCount,
      uafDetected' = uafDetected,
      prefixHomogeneous' = prefixHomogeneous,
      zeroUlpOrderOk' = zeroUlpOrderOk,
    }
  }

  action submitLineageBatch: bool = {
    val activeShared = SEQS.filter(q => seqActive.get(q) and seqSharesSpine.get(q))
    val nShared = activeShared.size()
    all {
      not(gpuInFlight),
      nShared >= 1,
      val allMatch = activeShared.forall(q => SHARED_SLABS.subseteq(seqSlabs.get(q)))
      // Phase 1 reads SHARED_SLABS ONCE across the whole lineage cluster (2 slabs),
      // Phase 2 reads each member's private suffix slab ONCE (nShared slabs).
      // Naive unshared attention would read (2 + 1) * nShared slabs.
      val batchReads = SHARED_SLABS.size() + nShared
      val naiveReads = (SHARED_SLABS.size() + 1) * nShared
      val newPinSlabs = SEQS.mapBy(q =>
        if (activeShared.contains(q)) seqSlabs.get(q) else Set()
      )
      all {
        spineLive' = spineLive,
        seqActive' = seqActive,
        seqSlabs' = seqSlabs,
        seqSharesSpine' = seqSharesSpine,
        gpuInFlight' = true,
        gpuPinnedSeqs' = activeShared,
        gpuPinnedSlabs' = newPinSlabs,
        slabRefcount' = ALL_SLABS.mapBy(s =>
          slabRefcount.get(s) + activeShared.fold(0, (acc, q) =>
            acc + (if (seqSlabs.get(q).contains(s)) 1 else 0)
          )
        ),
        kvReadCount' = kvReadCount + batchReads,
        naiveReadCount' = naiveReadCount + naiveReads,
        uafDetected' = uafDetected,
        prefixHomogeneous' = (prefixHomogeneous and allMatch),
        zeroUlpOrderOk' = (zeroUlpOrderOk and allMatch),
      }
    }
  }

  /// Invalidate/evict the global shared Spine (allowed EVEN WHILE gpuInFlight == true!).
  action invalidateSharedSpine: bool = all {
    spineLive,
    spineLive' = false,
    seqActive' = seqActive,
    seqSlabs' = seqSlabs,
    seqSharesSpine' = seqSharesSpine,
    gpuInFlight' = gpuInFlight,
    gpuPinnedSeqs' = gpuPinnedSeqs,
    gpuPinnedSlabs' = gpuPinnedSlabs,
    slabRefcount' = ALL_SLABS.mapBy(s =>
      slabRefcount.get(s) - (if (SHARED_SLABS.contains(s)) 1 else 0)
    ),
    kvReadCount' = kvReadCount,
    naiveReadCount' = naiveReadCount,
    uafDetected' = uafDetected,
    prefixHomogeneous' = prefixHomogeneous,
    zeroUlpOrderOk' = zeroUlpOrderOk,
  }

  /// Cancel/release a client sequence (allowed EVEN WHILE gpuInFlight == true!).
  action releaseSeq(q: int): bool = all {
    SEQS.contains(q),
    seqActive.get(q),
    val owned = seqSlabs.get(q)
    all {
      spineLive' = spineLive,
      seqActive' = seqActive.set(q, false),
      seqSlabs' = seqSlabs.set(q, Set()),
      seqSharesSpine' = seqSharesSpine.set(q, false),
      gpuInFlight' = gpuInFlight,
      gpuPinnedSeqs' = gpuPinnedSeqs,
      gpuPinnedSlabs' = gpuPinnedSlabs,
      slabRefcount' = ALL_SLABS.mapBy(s =>
        slabRefcount.get(s) - (if (owned.contains(s)) 1 else 0)
      ),
      kvReadCount' = kvReadCount,
      naiveReadCount' = naiveReadCount,
      uafDetected' = uafDetected,
      prefixHomogeneous' = prefixHomogeneous,
      zeroUlpOrderOk' = zeroUlpOrderOk,
    }
  }

  /// Retire the in-flight GPU ticket: verify zero UAF on every pinned slab, then release pins.
  action retireGpuBatch: bool = all {
    gpuInFlight,
    val anyZero = gpuPinnedSeqs.exists(q =>
      gpuPinnedSlabs.get(q).exists(s => slabRefcount.get(s) <= 0)
    )
    all {
      spineLive' = spineLive,
      seqActive' = seqActive,
      seqSlabs' = seqSlabs,
      seqSharesSpine' = seqSharesSpine,
      gpuInFlight' = false,
      gpuPinnedSeqs' = Set(),
      gpuPinnedSlabs' = SEQS.mapBy(_ => Set()),
      slabRefcount' = ALL_SLABS.mapBy(s =>
        slabRefcount.get(s) - gpuPinnedSeqs.fold(0, (acc, q) =>
          acc + (if (gpuPinnedSlabs.get(q).contains(s)) 1 else 0)
        )
      ),
      kvReadCount' = kvReadCount,
      naiveReadCount' = naiveReadCount,
      uafDetected' = (uafDetected or anyZero),
      prefixHomogeneous' = prefixHomogeneous,
      zeroUlpOrderOk' = zeroUlpOrderOk,
    }
  }

  action step = any {
    nondet q = SEQS.oneOf()
    spawnSharedSeq(q),
    submitLineageBatch,
    invalidateSharedSpine,
    nondet q2 = SEQS.oneOf()
    releaseSeq(q2),
    retireGpuBatch,
  }

  val invNoGpuUafOnInvalidation: bool =
    not(uafDetected) and
    (not(gpuInFlight) or gpuPinnedSeqs.forall(q =>
      gpuPinnedSlabs.get(q).forall(s => slabRefcount.get(s) >= 1)
    ))

  val invLineageRefcountConservation: bool =
    ALL_SLABS.forall(s =>
      slabRefcount.get(s) >= 0 and
      slabRefcount.get(s) == slabHolders(spineLive, seqActive, seqSlabs, gpuPinnedSeqs, gpuPinnedSlabs, s)
    )

  val invLineagePrefixHomogeneity: bool = prefixHomogeneous

  val invLineageZeroUlpOrder: bool = zeroUlpOrderOk

  val invSharedKvBandwidthBound: bool = kvReadCount <= naiveReadCount

  val invZeroLeakWhenIdle: bool =
    (spineLive or gpuInFlight or SEQS.exists(q => seqActive.get(q))) or
    ALL_SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool =
    invNoGpuUafOnInvalidation and
    invLineageRefcountConservation and
    invLineagePrefixHomogeneity and
    invLineageZeroUlpOrder and
    invSharedKvBandwidthBound and
    invZeroLeakWhenIdle

  run cleanInFlightInvalidationTest = {
    init
      .then(spawnSharedSeq(1))
      .then(spawnSharedSeq(2))
      .then(spawnSharedSeq(3))
      .then(submitLineageBatch)
      .then(invalidateSharedSpine)
      .then(releaseSeq(1))
      .then(releaseSeq(2))
      .then(releaseSeq(3))
      .then(retireGpuBatch)
      .expect(invAll and kvReadCount == 5 and naiveReadCount == 9)
  }
}
