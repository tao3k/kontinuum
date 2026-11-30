// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #23 (ADR-0013 Stage 3A):
// Sliced Pipelined HBM<->DRAM KV Offload & Restore with COW-Dedup Preservation,
// Safe Mid-Slice Abort/Hit-Rescue, No Premature Mirror Publication, and
// Victim-Bounded Per-Wave ITL Envelope.

module sliced_pipelined_kv_tiering {
  pure val SEQS = Set(1, 2)
  pure val IDXS = Set(0, 1, 2, 3)            // 4 blocks: 0..1 shared prefix, 2..3 private tail
  pure val N_BLOCKS = 4
  pure val SLICE_MAX = 2                     // Max slabs copied per wave while streaming victim active
  pure val PF_SLICE_MAX = 2                  // Bounded long-ctx prefill slice while victim active
  pure val DECODE_BASE = 40                  // Base victim decode wave cost (ms)
  pure val SLICE_COST_PER_BLK = 8            // Bus contention per copied slab (ms)
  pure val PF_COST_PER_ROW = 20              // 13K KV prefill cost per row (ms)
  pure val SPEC_COST_PER_DRAFT = 15          // Extra speculative draft cost on overlapped wave (ms)
  pure val VICTIM_ITL_BUDGET = 100           // Strict per-wave victim ITL ceiling (ms)

  pure val HBM_SLABS = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)
  pure val DRAM_SLOTS = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 10)

  // Physical HBM slab state
  var hbmRef: int -> int
  var hbmGen: int -> int
  var hbmVal: int -> int
  var hbmToDram: int -> int                  // 0 = unlinked, else committed DRAM mirror slot

  // Physical DRAM pool state
  var dramSlotRef: int -> int
  var dramVal: int -> int
  var dramToHbm: int -> int                  // 0 = unlinked, else committed HBM mirror slab
  var dramToHbmGen: int -> int

  // Per-sequence two-tier + sliced staging state
  var seqTier: int -> str                    // "none" | "hbm" | "dram"
  var seqHbmBlocks: int -> (int -> int)
  var seqDramSlots: int -> (int -> int)
  var seqExpectedVal: int -> (int -> int)

  // Sliced HBM -> DRAM offload state: 0=idle, 1=slicing, 2=ready_to_commit
  var seqOffState: int -> int
  var seqOffCursor: int -> int
  var seqOffStagingDram: int -> (int -> int)
  var seqOffNeedCopy: int -> (int -> bool)
  var seqOffSavedGen: int -> (int -> int)

  // Sliced DRAM -> HBM restore state: 0=idle, 1=slicing, 2=ready_to_commit
  var seqRstState: int -> int
  var seqRstCursor: int -> int
  var seqRstStagingHbm: int -> (int -> int)
  var seqRstReconverged: int -> (int -> bool)

  // Streaming victim & per-wave ITL accounting
  var victimActive: bool
  var lastWaveSliceBlks: int
  var lastWavePrefillRows: int
  var lastWaveSpecDrafts: int
  var lastWaveItlCost: int
  var nextVal: int

  // Protocol & safety counters
  var slicedOffCommits: int
  var slicedRstCommits: int
  var slicedAborts: int
  var prematureCommitViolations: int
  var prematureMirrorViolations: int
  var itlViolationCount: int

  pure def emptyIdxMap: int -> int = IDXS.mapBy(_ => 0)
  pure def emptyBoolMap: int -> bool = IDXS.mapBy(_ => false)

  action init = all {
    hbmRef' = HBM_SLABS.mapBy(_ => 0),
    hbmGen' = HBM_SLABS.mapBy(_ => 1),
    hbmVal' = HBM_SLABS.mapBy(_ => 0),
    hbmToDram' = HBM_SLABS.mapBy(_ => 0),
    dramSlotRef' = DRAM_SLOTS.mapBy(_ => 0),
    dramVal' = DRAM_SLOTS.mapBy(_ => 0),
    dramToHbm' = DRAM_SLOTS.mapBy(_ => 0),
    dramToHbmGen' = DRAM_SLOTS.mapBy(_ => 0),
    seqTier' = SEQS.mapBy(_ => "none"),
    seqHbmBlocks' = SEQS.mapBy(_ => emptyIdxMap),
    seqDramSlots' = SEQS.mapBy(_ => emptyIdxMap),
    seqExpectedVal' = SEQS.mapBy(_ => emptyIdxMap),
    seqOffState' = SEQS.mapBy(_ => 0),
    seqOffCursor' = SEQS.mapBy(_ => 0),
    seqOffStagingDram' = SEQS.mapBy(_ => emptyIdxMap),
    seqOffNeedCopy' = SEQS.mapBy(_ => emptyBoolMap),
    seqOffSavedGen' = SEQS.mapBy(_ => emptyIdxMap),
    seqRstState' = SEQS.mapBy(_ => 0),
    seqRstCursor' = SEQS.mapBy(_ => 0),
    seqRstStagingHbm' = SEQS.mapBy(_ => emptyIdxMap),
    seqRstReconverged' = SEQS.mapBy(_ => emptyBoolMap),
    victimActive' = true,
    lastWaveSliceBlks' = 0,
    lastWavePrefillRows' = 0,
    lastWaveSpecDrafts' = 0,
    lastWaveItlCost' = DECODE_BASE,
    nextVal' = 10,
    slicedOffCommits' = 0,
    slicedRstCommits' = 0,
    slicedAborts' = 0,
    prematureCommitViolations' = 0,
    prematureMirrorViolations' = 0,
    itlViolationCount' = 0,
  }

  // Toggle streaming victim presence (switches between victim-bounded slicing and full-speed batch).
  action toggleVictim(on: bool): bool = all {
    victimActive != on,
    victimActive' = on,
    lastWaveSliceBlks' = 0,
    lastWavePrefillRows' = 0,
    lastWaveSpecDrafts' = 0,
    lastWaveItlCost' = if (on) DECODE_BASE else 0,
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
    seqRstReconverged' = seqRstReconverged,
    nextVal' = nextVal, slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // Admit a fresh root sequence into HBM with 4 distinct free physical HBM slabs.
  action admitRootInHbm(s: int, b0: int, b1: int, b2: int, b3: int): bool = all {
    s.in(SEQS), b0.in(HBM_SLABS), b1.in(HBM_SLABS), b2.in(HBM_SLABS), b3.in(HBM_SLABS),
    Set(b0, b1, b2, b3).size() == 4,
    seqTier.get(s) == "none",
    hbmRef.get(b0) == 0, hbmRef.get(b1) == 0, hbmRef.get(b2) == 0, hbmRef.get(b3) == 0,
    val v0 = nextVal
    val v1 = nextVal + 1
    val v2 = nextVal + 2
    val v3 = nextVal + 3
    all {
      hbmRef' = hbmRef.set(b0, 1).set(b1, 1).set(b2, 1).set(b3, 1),
      hbmGen' = hbmGen.set(b0, hbmGen.get(b0) + 1).set(b1, hbmGen.get(b1) + 1)
                      .set(b2, hbmGen.get(b2) + 1).set(b3, hbmGen.get(b3) + 1),
      hbmVal' = hbmVal.set(b0, v0).set(b1, v1).set(b2, v2).set(b3, v3),
      hbmToDram' = hbmToDram.set(b0, 0).set(b1, 0).set(b2, 0).set(b3, 0),
      dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier.set(s, "hbm"),
      seqHbmBlocks' = seqHbmBlocks.set(s, Map(0 -> b0, 1 -> b1, 2 -> b2, 3 -> b3)),
      seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal.set(s, Map(0 -> v0, 1 -> v1, 2 -> v2, 3 -> v3)),
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost,
      nextVal' = nextVal + 4,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // O(1) COW-fork sibling sharing prefix blocks 0..1 with parent + 2 fresh private blocks 2..3.
  action cowForkSiblingInHbm(parent: int, child: int, b2: int, b3: int): bool = all {
    parent.in(SEQS), child.in(SEQS), parent != child,
    b2.in(HBM_SLABS), b3.in(HBM_SLABS), b2 != b3,
    seqTier.get(parent) == "hbm",
    seqTier.get(child) == "none",
    hbmRef.get(b2) == 0, hbmRef.get(b3) == 0,
    val b0 = seqHbmBlocks.get(parent).get(0)
    val b1 = seqHbmBlocks.get(parent).get(1)
    val v0 = seqExpectedVal.get(parent).get(0)
    val v1 = seqExpectedVal.get(parent).get(1)
    val v2 = nextVal
    val v3 = nextVal + 1
    all {
      Set(b0, b1, b2, b3).size() == 4,
      hbmRef' = hbmRef.set(b0, hbmRef.get(b0) + 1).set(b1, hbmRef.get(b1) + 1).set(b2, 1).set(b3, 1),
      hbmGen' = hbmGen.set(b2, hbmGen.get(b2) + 1).set(b3, hbmGen.get(b3) + 1),
      hbmVal' = hbmVal.set(b2, v2).set(b3, v3),
      hbmToDram' = hbmToDram.set(b2, 0).set(b3, 0),
      dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier.set(child, "hbm"),
      seqHbmBlocks' = seqHbmBlocks.set(child, Map(0 -> b0, 1 -> b1, 2 -> b2, 3 -> b3)),
      seqDramSlots' = seqDramSlots.set(child, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal.set(child, Map(0 -> v0, 1 -> v1, 2 -> v2, 3 -> v3)),
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost,
      nextVal' = nextVal + 2,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Stage-1 O(1) Sliced Offload Begin: allocate/dedup DRAM slots, keep HBM seq pinned,
  // publish ZERO `dramToHbm` links until final slice completes (`invNoPrematureMirrorPublish`).
  action beginSlicedOffload(s: int, d0: int, d1: int, d2: int, d3: int): bool = all {
    s.in(SEQS), d0.in(DRAM_SLOTS), d1.in(DRAM_SLOTS), d2.in(DRAM_SLOTS), d3.in(DRAM_SLOTS),
    seqTier.get(s) == "hbm",
    seqOffState.get(s) == 0,
    seqRstState.get(s) == 0,
    val bs = seqHbmBlocks.get(s)
    val cands = Map(0 -> d0, 1 -> d1, 2 -> d2, 3 -> d3)
    val sids = IDXS.mapBy(i =>
      val mir = hbmToDram.get(bs.get(i))
      if (mir != 0) mir else cands.get(i))
    val needs = IDXS.mapBy(i => hbmToDram.get(bs.get(i)) == 0)
    val gens = IDXS.mapBy(i => hbmGen.get(bs.get(i)))
    all {
      IDXS.forall(i => if (needs.get(i)) dramSlotRef.get(cands.get(i)) == 0 else true),
      IDXS.forall(i => IDXS.forall(j => (i != j) implies (sids.get(i) != sids.get(j)))),
      dramSlotRef' = DRAM_SLOTS.mapBy(d =>
        val add = IDXS.filter(i => sids.get(i) == d).size()
        dramSlotRef.get(d) + add),
      seqOffState' = seqOffState.set(s, 1),
      seqOffCursor' = seqOffCursor.set(s, 0),
      seqOffStagingDram' = seqOffStagingDram.set(s, sids),
      seqOffNeedCopy' = seqOffNeedCopy.set(s, needs),
      seqOffSavedGen' = seqOffSavedGen.set(s, gens),
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
      dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Stage-2 Bounded-Slice Offload Step: copy at most `SLICE_MAX` blocks when `victimActive`,
  // or all remaining blocks when no victim is active.
  action stepSlicedOffload(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "hbm",
    seqOffState.get(s) == 1,
    val cur = seqOffCursor.get(s)
    val lim = if (victimActive) SLICE_MAX else N_BLOCKS
    val endIdx = if (cur + lim < N_BLOCKS) cur + lim else N_BLOCKS
    val take = endIdx - cur
    val bs = seqHbmBlocks.get(s)
    val sids = seqOffStagingDram.get(s)
    val needs = seqOffNeedCopy.get(s)
    val waveCost = if (victimActive) DECODE_BASE + SLICE_COST_PER_BLK * take else 0
    all {
      cur < N_BLOCKS,
      dramVal' = DRAM_SLOTS.mapBy(d =>
        val matches = IDXS.filter(i => i >= cur and i < endIdx and needs.get(i) and sids.get(i) == d)
        if (matches.size() == 1)
          val idx = matches.fold(0, (_, x) => x)
          hbmVal.get(bs.get(idx))
        else
          dramVal.get(d)),
      seqOffCursor' = seqOffCursor.set(s, endIdx),
      seqOffState' = seqOffState.set(s, if (endIdx >= N_BLOCKS) 2 else 1),
      lastWaveSliceBlks' = take,
      lastWavePrefillRows' = 0,
      lastWaveSpecDrafts' = 0,
      lastWaveItlCost' = waveCost,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
      dramSlotRef' = dramSlotRef, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqOffStagingDram' = seqOffStagingDram, seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Stage-3 O(1) Commit Sliced Offload: ONLY when `seqOffState == 2` (`cursor == N_BLOCKS`).
  // Publishes HBM<->DRAM mirrors for slabs still held by another HBM sibling (`ref > 1`),
  // releases `s`'s HBM slabs, and moves `s` to `"dram"`.
  action commitSlicedOffload(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "hbm",
    seqOffState.get(s) == 2,
    seqOffCursor.get(s) == N_BLOCKS,
    val bs = seqHbmBlocks.get(s)
    val sids = seqOffStagingDram.get(s)
    val needs = seqOffNeedCopy.get(s)
    val gens = seqOffSavedGen.get(s)
    val newHbmRef = HBM_SLABS.mapBy(b =>
      val sub = IDXS.filter(i => bs.get(i) == b).size()
      hbmRef.get(b) - sub)
    val newHbmGen = HBM_SLABS.mapBy(b =>
      if (hbmRef.get(b) > 0 and newHbmRef.get(b) == 0) hbmGen.get(b) + 1 else hbmGen.get(b))
    all {
      hbmRef' = newHbmRef,
      hbmGen' = newHbmGen,
      hbmToDram' = HBM_SLABS.mapBy(b =>
        if (newHbmRef.get(b) == 0) 0
        else
          val matches = IDXS.filter(i => needs.get(i) and bs.get(i) == b and hbmGen.get(b) == gens.get(i) and hbmToDram.get(b) == 0)
          if (matches.size() == 1)
            val idx = matches.fold(0, (_, x) => x)
            sids.get(idx)
          else hbmToDram.get(b)),
      dramToHbm' = DRAM_SLOTS.mapBy(d =>
        val prevB = dramToHbm.get(d)
        if (prevB != 0 and newHbmRef.get(prevB) == 0) 0
        else
          val matches = IDXS.filter(i => needs.get(i) and sids.get(i) == d and newHbmRef.get(bs.get(i)) > 0 and hbmGen.get(bs.get(i)) == gens.get(i) and hbmToDram.get(bs.get(i)) == 0)
          if (matches.size() == 1)
            val idx = matches.fold(0, (_, x) => x)
            bs.get(idx)
          else prevB),
      dramToHbmGen' = DRAM_SLOTS.mapBy(d =>
        val prevB = dramToHbm.get(d)
        if (prevB != 0 and newHbmRef.get(prevB) == 0) 0
        else
          val matches = IDXS.filter(i => needs.get(i) and sids.get(i) == d and newHbmRef.get(bs.get(i)) > 0 and hbmGen.get(bs.get(i)) == gens.get(i) and hbmToDram.get(bs.get(i)) == 0)
          if (matches.size() == 1)
            val idx = matches.fold(0, (_, x) => x)
            gens.get(idx)
          else dramToHbmGen.get(d)),
      seqTier' = seqTier.set(s, "dram"),
      seqHbmBlocks' = seqHbmBlocks.set(s, emptyIdxMap),
      seqDramSlots' = seqDramSlots.set(s, sids),
      seqOffState' = seqOffState.set(s, 0),
      seqOffCursor' = seqOffCursor.set(s, 0),
      seqOffStagingDram' = seqOffStagingDram.set(s, emptyIdxMap),
      seqOffNeedCopy' = seqOffNeedCopy.set(s, emptyBoolMap),
      seqOffSavedGen' = seqOffSavedGen.set(s, emptyIdxMap),
      slicedOffCommits' = slicedOffCommits + 1,
      hbmVal' = hbmVal, dramSlotRef' = dramSlotRef, dramVal' = dramVal,
      seqExpectedVal' = seqExpectedVal,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedRstCommits' = slicedRstCommits, slicedAborts' = slicedAborts,
      prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Mid-Slice Abort / Hit-Rescue during Sliced Offload (valid at ANY 0 <= cursor <= N_BLOCKS):
  // Releases staging DRAM slots cleanly while keeping `s` 100% intact in HBM!
  action abortSlicedOffload(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "hbm",
    seqOffState.get(s) == 1 or seqOffState.get(s) == 2,
    val sids = seqOffStagingDram.get(s)
    val newDramRef = DRAM_SLOTS.mapBy(d =>
      val sub = IDXS.filter(i => sids.get(i) == d).size()
      dramSlotRef.get(d) - sub)
    all {
      dramSlotRef' = newDramRef,
      dramToHbm' = DRAM_SLOTS.mapBy(d => if (newDramRef.get(d) == 0) 0 else dramToHbm.get(d)),
      dramToHbmGen' = DRAM_SLOTS.mapBy(d => if (newDramRef.get(d) == 0) 0 else dramToHbmGen.get(d)),
      hbmToDram' = HBM_SLABS.mapBy(b =>
        val mir = hbmToDram.get(b)
        if (mir != 0 and newDramRef.get(mir) == 0) 0 else mir),
      seqOffState' = seqOffState.set(s, 0),
      seqOffCursor' = seqOffCursor.set(s, 0),
      seqOffStagingDram' = seqOffStagingDram.set(s, emptyIdxMap),
      seqOffNeedCopy' = seqOffNeedCopy.set(s, emptyBoolMap),
      seqOffSavedGen' = seqOffSavedGen.set(s, emptyIdxMap),
      slicedAborts' = slicedAborts + 1,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, dramVal' = dramVal,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Stage-1 O(1) Sliced Restore Begin: COW-reconverge live HBM slabs with matching gen,
  // allocate fresh HBM slabs for non-reconverged blocks, publish ZERO `dramToHbm` links yet.
  action beginSlicedRestore(s: int, b0: int, b1: int, b2: int, b3: int): bool = all {
    s.in(SEQS), b0.in(HBM_SLABS), b1.in(HBM_SLABS), b2.in(HBM_SLABS), b3.in(HBM_SLABS),
    seqTier.get(s) == "dram",
    seqOffState.get(s) == 0,
    seqRstState.get(s) == 0,
    val sids = seqDramSlots.get(s)
    val cands = Map(0 -> b0, 1 -> b1, 2 -> b2, 3 -> b3)
    val reconv = IDXS.mapBy(i =>
      val sid = sids.get(i)
      val lb = dramToHbm.get(sid)
      lb != 0 and hbmRef.get(lb) > 0 and hbmGen.get(lb) == dramToHbmGen.get(sid))
    val dsts = IDXS.mapBy(i => if (reconv.get(i)) dramToHbm.get(sids.get(i)) else cands.get(i))
    all {
      IDXS.forall(i => if (not(reconv.get(i))) hbmRef.get(cands.get(i)) == 0 else true),
      IDXS.forall(i => IDXS.forall(j => (i != j) implies (dsts.get(i) != dsts.get(j)))),
      hbmRef' = HBM_SLABS.mapBy(b =>
        val add = IDXS.filter(i => dsts.get(i) == b).size()
        hbmRef.get(b) + add),
      hbmGen' = HBM_SLABS.mapBy(b =>
        val fresh = IDXS.exists(i => not(reconv.get(i)) and dsts.get(i) == b)
        if (fresh) hbmGen.get(b) + 1 else hbmGen.get(b)),
      hbmToDram' = HBM_SLABS.mapBy(b =>
        val fresh = IDXS.exists(i => not(reconv.get(i)) and dsts.get(i) == b)
        if (fresh) 0 else hbmToDram.get(b)),
      seqRstState' = seqRstState.set(s, 1),
      seqRstCursor' = seqRstCursor.set(s, 0),
      seqRstStagingHbm' = seqRstStagingHbm.set(s, dsts),
      seqRstReconverged' = seqRstReconverged.set(s, reconv),
      hbmVal' = hbmVal, dramSlotRef' = dramSlotRef, dramVal' = dramVal,
      dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Stage-2 Bounded-Slice Restore Step: copy at most `SLICE_MAX` non-reconverged blocks per wave.
  action stepSlicedRestore(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "dram",
    seqRstState.get(s) == 1,
    val cur = seqRstCursor.get(s)
    val lim = if (victimActive) SLICE_MAX else N_BLOCKS
    val endIdx = if (cur + lim < N_BLOCKS) cur + lim else N_BLOCKS
    val take = endIdx - cur
    val sids = seqDramSlots.get(s)
    val dsts = seqRstStagingHbm.get(s)
    val reconv = seqRstReconverged.get(s)
    val copiedInSlice = IDXS.filter(i => i >= cur and i < endIdx and not(reconv.get(i))).size()
    val waveCost = if (victimActive) DECODE_BASE + SLICE_COST_PER_BLK * copiedInSlice else 0
    all {
      cur < N_BLOCKS,
      hbmVal' = HBM_SLABS.mapBy(b =>
        val matches = IDXS.filter(i => i >= cur and i < endIdx and not(reconv.get(i)) and dsts.get(i) == b)
        if (matches.size() == 1)
          val idx = matches.fold(0, (_, x) => x)
          dramVal.get(sids.get(idx))
        else hbmVal.get(b)),
      seqRstCursor' = seqRstCursor.set(s, endIdx),
      seqRstState' = seqRstState.set(s, if (endIdx >= N_BLOCKS) 2 else 1),
      lastWaveSliceBlks' = copiedInSlice,
      lastWavePrefillRows' = 0,
      lastWaveSpecDrafts' = 0,
      lastWaveItlCost' = waveCost,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmToDram' = hbmToDram,
      dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstStagingHbm' = seqRstStagingHbm, seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Stage-3 O(1) Commit Sliced Restore: ONLY when `seqRstState == 2` (`cursor == N_BLOCKS`).
  // Publishes `dramToHbm` for shared DRAM slots (`dramSlotRef > 1` -> remaining `>= 1`),
  // releases `s`'s DRAM slots, and moves `s` to `"hbm"`.
  action commitSlicedRestore(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "dram",
    seqRstState.get(s) == 2,
    seqRstCursor.get(s) == N_BLOCKS,
    val sids = seqDramSlots.get(s)
    val dsts = seqRstStagingHbm.get(s)
    val reconv = seqRstReconverged.get(s)
    val newDramRef = DRAM_SLOTS.mapBy(d =>
      val sub = IDXS.filter(i => sids.get(i) == d).size()
      dramSlotRef.get(d) - sub)
    all {
      dramSlotRef' = newDramRef,
      dramToHbm' = DRAM_SLOTS.mapBy(d =>
        if (newDramRef.get(d) == 0) 0
        else
          val matches = IDXS.filter(i => not(reconv.get(i)) and sids.get(i) == d and dramToHbm.get(d) == 0 and hbmToDram.get(dsts.get(i)) == 0)
          if (matches.size() == 1)
            val idx = matches.fold(0, (_, x) => x)
            dsts.get(idx)
          else dramToHbm.get(d)),
      dramToHbmGen' = DRAM_SLOTS.mapBy(d =>
        if (newDramRef.get(d) == 0) 0
        else
          val matches = IDXS.filter(i => not(reconv.get(i)) and sids.get(i) == d and dramToHbm.get(d) == 0 and hbmToDram.get(dsts.get(i)) == 0)
          if (matches.size() == 1)
            val idx = matches.fold(0, (_, x) => x)
            hbmGen.get(dsts.get(idx))
          else dramToHbmGen.get(d)),
      hbmToDram' = HBM_SLABS.mapBy(b =>
        val prevD = hbmToDram.get(b)
        if (prevD != 0 and newDramRef.get(prevD) == 0) 0
        else
          val matches = IDXS.filter(i => not(reconv.get(i)) and dsts.get(i) == b and newDramRef.get(sids.get(i)) > 0 and dramToHbm.get(sids.get(i)) == 0 and prevD == 0)
          if (matches.size() == 1)
            val idx = matches.fold(0, (_, x) => x)
            sids.get(idx)
          else prevD),
      seqTier' = seqTier.set(s, "hbm"),
      seqHbmBlocks' = seqHbmBlocks.set(s, dsts),
      seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
      seqRstState' = seqRstState.set(s, 0),
      seqRstCursor' = seqRstCursor.set(s, 0),
      seqRstStagingHbm' = seqRstStagingHbm.set(s, emptyIdxMap),
      seqRstReconverged' = seqRstReconverged.set(s, emptyBoolMap),
      slicedRstCommits' = slicedRstCommits + 1,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, dramVal' = dramVal,
      seqExpectedVal' = seqExpectedVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedAborts' = slicedAborts,
      prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Mid-Slice Abort / Reclaim during Sliced Restore (valid at ANY 0 <= cursor <= N_BLOCKS):
  // Releases staging HBM slabs cleanly while keeping `s` 100% intact in DRAM!
  action abortSlicedRestore(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "dram",
    seqRstState.get(s) == 1 or seqRstState.get(s) == 2,
    val dsts = seqRstStagingHbm.get(s)
    val newHbmRef = HBM_SLABS.mapBy(b =>
      val sub = IDXS.filter(i => dsts.get(i) == b).size()
      hbmRef.get(b) - sub)
    val newHbmGen = HBM_SLABS.mapBy(b =>
      if (hbmRef.get(b) > 0 and newHbmRef.get(b) == 0) hbmGen.get(b) + 1 else hbmGen.get(b))
    all {
      hbmRef' = newHbmRef,
      hbmGen' = newHbmGen,
      hbmToDram' = HBM_SLABS.mapBy(b => if (newHbmRef.get(b) == 0) 0 else hbmToDram.get(b)),
      dramToHbm' = DRAM_SLOTS.mapBy(d =>
        val lb = dramToHbm.get(d)
        if (lb != 0 and newHbmRef.get(lb) == 0) 0 else lb),
      dramToHbmGen' = DRAM_SLOTS.mapBy(d =>
        val lb = dramToHbm.get(d)
        if (lb != 0 and newHbmRef.get(lb) == 0) 0 else dramToHbmGen.get(d)),
      seqRstState' = seqRstState.set(s, 0),
      seqRstCursor' = seqRstCursor.set(s, 0),
      seqRstStagingHbm' = seqRstStagingHbm.set(s, emptyIdxMap),
      seqRstReconverged' = seqRstReconverged.set(s, emptyBoolMap),
      slicedAborts' = slicedAborts + 1,
      hbmVal' = hbmVal, dramSlotRef' = dramSlotRef, dramVal' = dramVal,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Victim-bounded interleaved prefill+decode wave: caps long-context prefill chunk <= PF_SLICE_MAX
  // and suppresses overlapped speculative drafts (`specDrafts == 0`) while `victimActive`.
  action runVictimBoundedWave(pfRows: int): bool = all {
    victimActive,
    pfRows.in(Set(0, 1, 2)),
    val sliceBlks = if (pfRows == 0) SLICE_MAX else 0
    val specDrafts = 0
    val cost = DECODE_BASE + SLICE_COST_PER_BLK * sliceBlks + PF_COST_PER_ROW * pfRows + SPEC_COST_PER_DRAFT * specDrafts
    all {
      lastWaveSliceBlks' = sliceBlks,
      lastWavePrefillRows' = pfRows,
      lastWaveSpecDrafts' = specDrafts,
      lastWaveItlCost' = cost,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
      dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  // Release an idle sequence from HBM or DRAM (must have no active sliced transfer).
  action releaseIdleSeq(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) != "none",
    seqOffState.get(s) == 0,
    seqRstState.get(s) == 0,
    val inHbm = seqTier.get(s) == "hbm"
    val bs = seqHbmBlocks.get(s)
    val sids = seqDramSlots.get(s)
    val newHbmRef = HBM_SLABS.mapBy(b =>
      if (inHbm) hbmRef.get(b) - IDXS.filter(i => bs.get(i) == b).size() else hbmRef.get(b))
    val newHbmGen = HBM_SLABS.mapBy(b =>
      if (hbmRef.get(b) > 0 and newHbmRef.get(b) == 0) hbmGen.get(b) + 1 else hbmGen.get(b))
    val newDramRef = DRAM_SLOTS.mapBy(d =>
      if (not(inHbm)) dramSlotRef.get(d) - IDXS.filter(i => sids.get(i) == d).size() else dramSlotRef.get(d))
    all {
      hbmRef' = newHbmRef,
      hbmGen' = newHbmGen,
      dramSlotRef' = newDramRef,
      hbmToDram' = HBM_SLABS.mapBy(b =>
        val mir = hbmToDram.get(b)
        if (newHbmRef.get(b) == 0 or (mir != 0 and newDramRef.get(mir) == 0)) 0 else mir),
      dramToHbm' = DRAM_SLOTS.mapBy(d =>
        val lb = dramToHbm.get(d)
        if (newDramRef.get(d) == 0 or (lb != 0 and newHbmRef.get(lb) == 0)) 0 else lb),
      dramToHbmGen' = DRAM_SLOTS.mapBy(d =>
        val lb = dramToHbm.get(d)
        if (newDramRef.get(d) == 0 or (lb != 0 and newHbmRef.get(lb) == 0)) 0 else dramToHbmGen.get(d)),
      seqTier' = seqTier.set(s, "none"),
      seqHbmBlocks' = seqHbmBlocks.set(s, emptyIdxMap),
      seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal.set(s, emptyIdxMap),
      hbmVal' = hbmVal, dramVal' = dramVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
    }
  }

  pure def pickNthFree(freeSet: Set[int], n: int): int =
    // Deterministic index over sorted fold of `freeSet` (fast O(|S|), zero 4-tuple collision reject).
    freeSet.fold((0, 0), (acc, x) =>
      if (acc._1 == n) (acc._1 + 1, x) else (acc._1 + 1, acc._2))._2

  action step = {
    val freeHbm = HBM_SLABS.filter(b => hbmRef.get(b) == 0)
    val freeDram = DRAM_SLOTS.filter(d => dramSlotRef.get(d) == 0)
    any {
      nondet on = oneOf(Set(true, false))
      toggleVictim(on),
      all {
        freeHbm.size() >= 4,
        nondet s = oneOf(SEQS)
        admitRootInHbm(s, pickNthFree(freeHbm, 0), pickNthFree(freeHbm, 1),
                          pickNthFree(freeHbm, 2), pickNthFree(freeHbm, 3)),
      },
      all {
        freeHbm.size() >= 2,
        nondet p = oneOf(SEQS)
        nondet c = oneOf(SEQS)
        cowForkSiblingInHbm(p, c, pickNthFree(freeHbm, 0), pickNthFree(freeHbm, 1)),
      },
      all {
        freeDram.size() >= 4,
        nondet s = oneOf(SEQS)
        beginSlicedOffload(s, pickNthFree(freeDram, 0), pickNthFree(freeDram, 1),
                              pickNthFree(freeDram, 2), pickNthFree(freeDram, 3)),
      },
      nondet s = oneOf(SEQS)
      stepSlicedOffload(s),
      nondet s = oneOf(SEQS)
      commitSlicedOffload(s),
      nondet s = oneOf(SEQS)
      abortSlicedOffload(s),
      all {
        freeHbm.size() >= 4,
        nondet s = oneOf(SEQS)
        beginSlicedRestore(s, pickNthFree(freeHbm, 0), pickNthFree(freeHbm, 1),
                              pickNthFree(freeHbm, 2), pickNthFree(freeHbm, 3)),
      },
      nondet s = oneOf(SEQS)
      stepSlicedRestore(s),
      nondet s = oneOf(SEQS)
      commitSlicedRestore(s),
      nondet s = oneOf(SEQS)
      abortSlicedRestore(s),
      nondet pf = oneOf(Set(0, 1, 2))
      runVictimBoundedWave(pf),
      nondet s = oneOf(SEQS)
      releaseIdleSeq(s),
    }
  }

  // ==================== 8 FORMAL INVARIANTS ====================

  // 1. Exact HBM physical refcount conservation (live HBM seqs + in-flight restore staging).
  val invExactHbmRefConservation: bool =
    HBM_SLABS.forall(b =>
      val liveCnt = SEQS.fold(0, (acc, s) =>
        acc + (if (seqTier.get(s) == "hbm") IDXS.filter(i => seqHbmBlocks.get(s).get(i) == b).size() else 0))
      val stageCnt = SEQS.fold(0, (acc, s) =>
        acc + (if (seqRstState.get(s) > 0) IDXS.filter(i => seqRstStagingHbm.get(s).get(i) == b).size() else 0))
      hbmRef.get(b) == liveCnt + stageCnt and hbmRef.get(b) >= 0)

  // 2. Exact DRAM pool refcount conservation (live DRAM seqs + in-flight offload staging).
  val invExactDramRefConservation: bool =
    DRAM_SLOTS.forall(d =>
      val liveCnt = SEQS.fold(0, (acc, s) =>
        acc + (if (seqTier.get(s) == "dram") IDXS.filter(i => seqDramSlots.get(s).get(i) == d).size() else 0))
      val stageCnt = SEQS.fold(0, (acc, s) =>
        acc + (if (seqOffState.get(s) > 0) IDXS.filter(i => seqOffStagingDram.get(s).get(i) == d).size() else 0))
      dramSlotRef.get(d) == liveCnt + stageCnt and dramSlotRef.get(d) >= 0)

  // 3. No uncopied staging HBM slab or DRAM slot is ever published in mirror tables.
  val invNoPrematureMirrorPublish: bool =
    SEQS.forall(s =>
      (seqOffState.get(s) == 1 implies
        IDXS.forall(i =>
          (i >= seqOffCursor.get(s) and seqOffNeedCopy.get(s).get(i)) implies
            dramToHbm.get(seqOffStagingDram.get(s).get(i)) == 0)) and
      (seqRstState.get(s) == 1 implies
        IDXS.forall(i =>
          (i >= seqRstCursor.get(s) and not(seqRstReconverged.get(s).get(i))) implies
            hbmToDram.get(seqRstStagingHbm.get(s).get(i)) == 0)))

  // 4. Cursor soundness & ready-to-commit only when all N_BLOCKS have been sliced.
  val invNoUseBeforeSliceComplete: bool =
    SEQS.forall(s =>
      (seqOffState.get(s) == 0 implies seqOffCursor.get(s) == 0) and
      (seqOffState.get(s) == 1 implies (seqOffCursor.get(s) >= 0 and seqOffCursor.get(s) < N_BLOCKS)) and
      (seqOffState.get(s) == 2 implies seqOffCursor.get(s) == N_BLOCKS) and
      (seqRstState.get(s) == 0 implies seqRstCursor.get(s) == 0) and
      (seqRstState.get(s) == 1 implies (seqRstCursor.get(s) >= 0 and seqRstCursor.get(s) < N_BLOCKS)) and
      (seqRstState.get(s) == 2 implies seqRstCursor.get(s) == N_BLOCKS))

  // 5. 0-ULP bitwise parity on all committed slabs AND every already-copied slice prefix [0..cursor).
  val invCopiedPrefixBitExact: bool =
    SEQS.forall(s =>
      (seqTier.get(s) == "hbm" implies
        IDXS.forall(i => hbmVal.get(seqHbmBlocks.get(s).get(i)) == seqExpectedVal.get(s).get(i))) and
      (seqTier.get(s) == "dram" implies
        IDXS.forall(i => dramVal.get(seqDramSlots.get(s).get(i)) == seqExpectedVal.get(s).get(i))) and
      (seqOffState.get(s) > 0 implies
        IDXS.forall(i =>
          (i < seqOffCursor.get(s) or not(seqOffNeedCopy.get(s).get(i))) implies
            dramVal.get(seqOffStagingDram.get(s).get(i)) == seqExpectedVal.get(s).get(i))) and
      (seqRstState.get(s) > 0 implies
        IDXS.forall(i =>
          (i < seqRstCursor.get(s) or seqRstReconverged.get(s).get(i)) implies
            hbmVal.get(seqRstStagingHbm.get(s).get(i)) == seqExpectedVal.get(s).get(i))))

  // 6. Strict mutual exclusion between sliced offload and sliced restore on any sequence.
  val invMutualExclusionOffloadRestore: bool =
    SEQS.forall(s =>
      not(seqOffState.get(s) > 0 and seqRstState.get(s) > 0) and
      (seqOffState.get(s) > 0 implies seqTier.get(s) == "hbm") and
      (seqRstState.get(s) > 0 implies seqTier.get(s) == "dram"))

  // 7. Strict per-wave streaming victim ITL bound (bounded slice, bounded prefill, 0 overlapped spec).
  val invVictimWaveItlBounded: bool =
    victimActive implies (
      lastWaveSliceBlks <= SLICE_MAX and
      lastWavePrefillRows <= PF_SLICE_MAX and
      (lastWavePrefillRows > 0 implies lastWaveSpecDrafts == 0) and
      lastWaveItlCost <= VICTIM_ITL_BUDGET)

  // 8. Zero protocol violation flags.
  val invNoViolations: bool =
    prematureCommitViolations == 0 and
    prematureMirrorViolations == 0 and
    itlViolationCount == 0

  val invAll: bool = all {
    invExactHbmRefConservation,
    invExactDramRefConservation,
    invNoPrematureMirrorPublish,
    invNoUseBeforeSliceComplete,
    invCopiedPrefixBitExact,
    invMutualExclusionOffloadRestore,
    invVictimWaveItlBounded,
    invNoViolations,
  }
}
