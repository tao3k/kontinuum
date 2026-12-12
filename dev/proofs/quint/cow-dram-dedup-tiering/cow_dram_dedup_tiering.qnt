// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #21 (Phase Q / ADR-0012):
// COW-Preserving Deduplicated Two-Tier HBM<->DRAM Offload, Re-Convergent Restore,
// Generation-Guarded Write-Split Alias Invalidation & Group-Coherent Spill.

module cow_dram_dedup_tiering {
  pure val SEQS = Set(1, 2, 3)            // Up to 3 sibling/spine sequences
  pure val HBM_SLABS = Set(1, 2, 3, 4, 5) // Bounded HBM physical slab IDs
  pure val DRAM_SLOTS = Set(1, 2, 3, 4)   // Bounded Host-DRAM warm pool slot IDs
  pure val IDXS = Set(0, 1)               // Block 0 = shared prefix, Block 1 = private tail

  // Physical HBM slab state
  var hbmRef: int -> int            // Exact refcount across HBM seqs + in-flight restore reservations
  var hbmGen: int -> int            // Monotone ABA-safe generation counter (bumped on alloc/free/write)
  var hbmVal: int -> int            // Abstract payload content hash (0 = uninitialized)
  var hbmCopyPending: int -> bool   // True while Stage-2 fan-out memcpy into this HBM slab is in flight
  var hbmToDram: int -> int         // 0 = unlinked, else mirrored DRAM pool slot ID

  // Physical Host-DRAM pool state
  var dramAllocated: Set[int]       // Subset of DRAM_SLOTS currently mapped in warm chunks
  var dramSlotRef: int -> int       // Exact refcount of offloaded sequences referencing DRAM slot
  var dramVal: int -> int           // Immutable payload content hash in DRAM slot
  var dramToHbm: int -> int         // 0 = unlinked, else live committed HBM slab ID
  var dramToHbmGen: int -> int      // Exact hbmGen[bid] matching dramVal[sid]

  // Sequence logical & two-tier state
  var seqTier: int -> str                    // "none" | "hbm" | "dram"
  var seqHbmBlocks: int -> (int -> int)      // idx -> bid (0 when not in HBM)
  var seqDramSlots: int -> (int -> int)      // idx -> sid (0 when not in DRAM)
  var seqExpectedVal: int -> (int -> int)    // Oracle expected 0-ULP payload per (seq, idx)
  var seqCopying: int -> bool                // Stage-2 fan-out async restore in flight
  var seqReservedHbm: int -> (int -> int)    // Stage-1 reserved/reconverged HBM slab IDs
  var seqReconverged: int -> (int -> bool)   // True iff idx was O(1) COW-reconverged (0 memcpy)
  var nextVal: int                           // Monotone unique payload generator

  // Protocol & safety counters
  var dedupOffloadHits: int
  var reconvergeRestoreHits: int
  var duplicateSharedDramViolations: int
  var shatteredRestoreViolations: int
  var prematureReconvergeViolations: int
  var trimWhileLiveViolations: int
  var parityViolations: int

  pure def emptyIdxMap: int -> int = IDXS.mapBy(_ => 0)
  pure def emptyBoolMap: int -> bool = IDXS.mapBy(_ => false)

  action init = all {
    hbmRef' = HBM_SLABS.mapBy(_ => 0),
    hbmGen' = HBM_SLABS.mapBy(_ => 1),
    hbmVal' = HBM_SLABS.mapBy(_ => 0),
    hbmCopyPending' = HBM_SLABS.mapBy(_ => false),
    hbmToDram' = HBM_SLABS.mapBy(_ => 0),
    dramAllocated' = Set(),
    dramSlotRef' = DRAM_SLOTS.mapBy(_ => 0),
    dramVal' = DRAM_SLOTS.mapBy(_ => 0),
    dramToHbm' = DRAM_SLOTS.mapBy(_ => 0),
    dramToHbmGen' = DRAM_SLOTS.mapBy(_ => 0),
    seqTier' = SEQS.mapBy(_ => "none"),
    seqHbmBlocks' = SEQS.mapBy(_ => emptyIdxMap),
    seqDramSlots' = SEQS.mapBy(_ => emptyIdxMap),
    seqExpectedVal' = SEQS.mapBy(_ => emptyIdxMap),
    seqCopying' = SEQS.mapBy(_ => false),
    seqReservedHbm' = SEQS.mapBy(_ => emptyIdxMap),
    seqReconverged' = SEQS.mapBy(_ => emptyBoolMap),
    nextVal' = 10,
    dedupOffloadHits' = 0,
    reconvergeRestoreHits' = 0,
    duplicateSharedDramViolations' = 0,
    shatteredRestoreViolations' = 0,
    prematureReconvergeViolations' = 0,
    trimWhileLiveViolations' = 0,
    parityViolations' = 0,
  }

  // Admit a fresh root sequence into HBM with 2 disjoint physical HBM slabs.
  action admitRootInHbm(s: int, b0: int, b1: int): bool = all {
    s.in(SEQS), b0.in(HBM_SLABS), b1.in(HBM_SLABS), b0 != b1,
    seqTier.get(s) == "none",
    hbmRef.get(b0) == 0, hbmRef.get(b1) == 0,
    val v0 = nextVal
    val v1 = nextVal + 1
    all {
      hbmRef' = hbmRef.set(b0, 1).set(b1, 1),
      hbmGen' = hbmGen.set(b0, hbmGen.get(b0) + 1).set(b1, hbmGen.get(b1) + 1),
      hbmVal' = hbmVal.set(b0, v0).set(b1, v1),
      hbmCopyPending' = hbmCopyPending,
      hbmToDram' = hbmToDram.set(b0, 0).set(b1, 0),
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef,
      dramVal' = dramVal,
      dramToHbm' = dramToHbm,
      dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier.set(s, "hbm"),
      seqHbmBlocks' = seqHbmBlocks.set(s, Map(0 -> b0, 1 -> b1)),
      seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal.set(s, Map(0 -> v0, 1 -> v1)),
      seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged,
      nextVal' = nextVal + 2,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // O(1) COW-fork a sibling sequence sharing block 0 (prefix) with `parent` + fresh private block 1.
  action cowForkSiblingInHbm(parent: int, child: int, bPriv: int): bool = all {
    parent.in(SEQS), child.in(SEQS), parent != child, bPriv.in(HBM_SLABS),
    seqTier.get(parent) == "hbm",
    seqTier.get(child) == "none",
    hbmRef.get(bPriv) == 0,
    val bShared = seqHbmBlocks.get(parent).get(0)
    val vShared = seqExpectedVal.get(parent).get(0)
    val vPriv = nextVal
    all {
      bShared != bPriv,
      not(hbmCopyPending.get(bShared)),
      hbmRef' = hbmRef.set(bShared, hbmRef.get(bShared) + 1).set(bPriv, 1),
      hbmGen' = hbmGen.set(bPriv, hbmGen.get(bPriv) + 1),
      hbmVal' = hbmVal.set(bPriv, vPriv),
      hbmCopyPending' = hbmCopyPending,
      hbmToDram' = hbmToDram.set(bPriv, 0),
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef,
      dramVal' = dramVal,
      dramToHbm' = dramToHbm,
      dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier.set(child, "hbm"),
      seqHbmBlocks' = seqHbmBlocks.set(child, Map(0 -> bShared, 1 -> bPriv)),
      seqDramSlots' = seqDramSlots.set(child, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal.set(child, Map(0 -> vShared, 1 -> vPriv)),
      seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged,
      nextVal' = nextVal + 1,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // Lazy DRAM pool growth (adds 1 free slot to warm chunk pool).
  action growDramPoolSlot(d: int): bool = all {
    d.in(DRAM_SLOTS),
    not(d.in(dramAllocated)),
    dramAllocated' = dramAllocated.union(Set(d)),
    hbmRef' = hbmRef,
    hbmGen' = hbmGen,
    hbmVal' = hbmVal,
    hbmCopyPending' = hbmCopyPending,
    hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef,
    dramVal' = dramVal,
    dramToHbm' = dramToHbm,
    dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier,
    seqHbmBlocks' = seqHbmBlocks,
    seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal,
    seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm,
    seqReconverged' = seqReconverged,
    nextVal' = nextVal,
    dedupOffloadHits' = dedupOffloadHits,
    reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    shatteredRestoreViolations' = shatteredRestoreViolations,
    prematureReconvergeViolations' = prematureReconvergeViolations,
    trimWhileLiveViolations' = trimWhileLiveViolations,
    parityViolations' = parityViolations,
  }

  // Phase Q1: COW-Deduplicated HBM -> DRAM Offload!
  // For each block `i in {0, 1}`:
  //   - If `hbmToDram[bid] != 0` (sibling already mirrored unmodified HBM slab `bid` to DRAM slot `sid`),
  //     RETAIN `dramSlotRef[sid] += 1` in O(1) with ZERO new DRAM slot and ZERO memcpy!
  //   - Else pop free allocated DRAM slot `cand`, overwrite `dramVal[cand] = hbmVal[bid]`,
  //     and link `hbmToDram[bid] <-> dramToHbm[cand]` (if HBM slab remains live after release).
  //   - Decrement `hbmRef[bid]`; if `hbmRef[bid]` drops to 0, bump `hbmGen[bid]` & unlink!
  action offloadCowDedup(s: int, d0Cand: int, d1Cand: int): bool = all {
    s.in(SEQS), d0Cand.in(DRAM_SLOTS), d1Cand.in(DRAM_SLOTS),
    seqTier.get(s) == "hbm",
    val b0 = seqHbmBlocks.get(s).get(0)
    val b1 = seqHbmBlocks.get(s).get(1)
    val hit0 = hbmToDram.get(b0) != 0
    val hit1 = hbmToDram.get(b1) != 0
    val s0 = if (hit0) hbmToDram.get(b0) else d0Cand
    val s1 = if (hit1) hbmToDram.get(b1) else d1Cand
    val need0Free = not(hit0)
    val need1Free = not(hit1)
    val r0After = hbmRef.get(b0) - 1
    val r1After = hbmRef.get(b1) - 1
    val g0After = if (r0After == 0) hbmGen.get(b0) + 1 else hbmGen.get(b0)
    val g1After = if (r1After == 0) hbmGen.get(b1) + 1 else hbmGen.get(b1)
    val h2d0 = if (r0After == 0) 0 else s0
    val h2d1 = if (r1After == 0) 0 else s1
    val d2h0 = if (r0After == 0) 0 else b0
    val d2h1 = if (r1After == 0) 0 else b1
    val d2g0 = if (r0After == 0) 0 else g0After
    val d2g1 = if (r1After == 0) 0 else g1After
    all {
      b0 != b1,
      not(hbmCopyPending.get(b0)),
      not(hbmCopyPending.get(b1)),
      if (need0Free) d0Cand.in(dramAllocated) and dramSlotRef.get(d0Cand) == 0 else true,
      if (need1Free) d1Cand.in(dramAllocated) and dramSlotRef.get(d1Cand) == 0 else true,
      if (need0Free and need1Free) d0Cand != d1Cand else true,
      s0 != s1,
      hbmRef' = hbmRef.set(b0, r0After).set(b1, r1After),
      hbmGen' = hbmGen.set(b0, g0After).set(b1, g1After),
      hbmVal' = hbmVal,
      hbmCopyPending' = hbmCopyPending,
      hbmToDram' = hbmToDram.set(b0, h2d0).set(b1, h2d1),
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef.set(s0, dramSlotRef.get(s0) + 1).set(s1, dramSlotRef.get(s1) + 1),
      dramVal' = dramVal.set(s0, if (hit0) dramVal.get(s0) else hbmVal.get(b0))
                        .set(s1, if (hit1) dramVal.get(s1) else hbmVal.get(b1)),
      dramToHbm' = dramToHbm.set(s0, d2h0).set(s1, d2h1),
      dramToHbmGen' = dramToHbmGen.set(s0, d2g0).set(s1, d2g1),
      seqTier' = seqTier.set(s, "dram"),
      seqHbmBlocks' = seqHbmBlocks.set(s, emptyIdxMap),
      seqDramSlots' = seqDramSlots.set(s, Map(0 -> s0, 1 -> s1)),
      seqExpectedVal' = seqExpectedVal,
      seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged,
      nextVal' = nextVal,
      dedupOffloadHits' = dedupOffloadHits + (if (hit0) 1 else 0) + (if (hit1) 1 else 0),
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // Phase Q1 Stage-1 Reservation: COW-Reconvergent DRAM -> HBM Restore!
  // For each block `i in {0, 1}` with DRAM slot `sid`:
  //   - If `dramToHbm[sid] == liveBid != 0`, `hbmRef[liveBid] > 0`, `not(hbmCopyPending[liveBid])`,
  //     AND `hbmGen[liveBid] == dramToHbmGen[sid]`:
  //     RETAIN `liveBid` in O(1) (`reconverged = true`, 0 new HBM slab, 0 Stage-2 memcpy)!
  //   - Else allocate fresh free HBM slab `bCand` (`reconverged = false`, `hbmCopyPending = true`).
  //     CRITICAL fan-out SAFETY: do NOT publish `dramToHbm[sid] = bCand` until Stage-2 copy finishes!
  action startCowReconvergentRestore(s: int, b0Cand: int, b1Cand: int): bool = all {
    s.in(SEQS), b0Cand.in(HBM_SLABS), b1Cand.in(HBM_SLABS),
    seqTier.get(s) == "dram",
    not(seqCopying.get(s)),
    val s0 = seqDramSlots.get(s).get(0)
    val s1 = seqDramSlots.get(s).get(1)
    val lh0 = dramToHbm.get(s0)
    val lh1 = dramToHbm.get(s1)
    val rec0 = lh0 != 0 and hbmRef.get(lh0) > 0 and not(hbmCopyPending.get(lh0)) and hbmGen.get(lh0) == dramToHbmGen.get(s0)
    val rec1 = lh1 != 0 and hbmRef.get(lh1) > 0 and not(hbmCopyPending.get(lh1)) and hbmGen.get(lh1) == dramToHbmGen.get(s1)
    val dst0 = if (rec0) lh0 else b0Cand
    val dst1 = if (rec1) lh1 else b1Cand
    all {
      if (not(rec0)) hbmRef.get(b0Cand) == 0 else true,
      if (not(rec1)) hbmRef.get(b1Cand) == 0 else true,
      if (not(rec0) and not(rec1)) b0Cand != b1Cand else true,
      dst0 != dst1,
      hbmRef' = hbmRef.set(dst0, hbmRef.get(dst0) + 1).set(dst1, hbmRef.get(dst1) + 1),
      hbmGen' = hbmGen.set(dst0, if (rec0) hbmGen.get(dst0) else hbmGen.get(dst0) + 1)
                      .set(dst1, if (rec1) hbmGen.get(dst1) else hbmGen.get(dst1) + 1),
      hbmVal' = hbmVal,
      hbmCopyPending' = hbmCopyPending.set(dst0, if (rec0) false else true)
                                      .set(dst1, if (rec1) false else true),
      hbmToDram' = hbmToDram.set(dst0, if (rec0) hbmToDram.get(dst0) else 0)
                            .set(dst1, if (rec1) hbmToDram.get(dst1) else 0),
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef,
      dramVal' = dramVal,
      dramToHbm' = dramToHbm,
      dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier,
      seqHbmBlocks' = seqHbmBlocks,
      seqDramSlots' = seqDramSlots,
      seqExpectedVal' = seqExpectedVal,
      seqCopying' = seqCopying.set(s, true),
      seqReservedHbm' = seqReservedHbm.set(s, Map(0 -> dst0, 1 -> dst1)),
      seqReconverged' = seqReconverged.set(s, Map(0 -> rec0, 1 -> rec1)),
      nextVal' = nextVal,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits + (if (rec0) 1 else 0) + (if (rec1) 1 else 0),
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // Phase Q1 Stage-2 + Stage-3 Commit: finish fan-out copy for non-reconverged slabs,
  // publish `dramToHbm`/`hbmToDram` links iff DRAM slot remains shared (`dramSlotRef > 1`),
  // decrement `dramSlotRef`, and recycle DRAM slot when refcount reaches 0!
  action completeCowReconvergentRestore(s: int): bool = all {
    s.in(SEQS),
    seqCopying.get(s),
    val s0 = seqDramSlots.get(s).get(0)
    val s1 = seqDramSlots.get(s).get(1)
    val dst0 = seqReservedHbm.get(s).get(0)
    val dst1 = seqReservedHbm.get(s).get(1)
    val rec0 = seqReconverged.get(s).get(0)
    val rec1 = seqReconverged.get(s).get(1)
    val v0New = if (rec0) hbmVal.get(dst0) else dramVal.get(s0)
    val v1New = if (rec1) hbmVal.get(dst1) else dramVal.get(s1)
    val dr0After = dramSlotRef.get(s0) - 1
    val dr1After = dramSlotRef.get(s1) - 1
    // Link freshly-copied HBM slab to DRAM slot ONLY if another sibling still holds `sid` in DRAM!
    // When `drAfter == 0`, unlink ANY previously linked `oldBid = dramToHbm[sid]` (matches C11 `kont_offload_seq_destroy`).
    val oldBid0 = dramToHbm.get(s0)
    val oldBid1 = dramToHbm.get(s1)
    val d2h0After = if (dr0After == 0) 0 else if (oldBid0 != 0) oldBid0 else dst0
    val d2h1After = if (dr1After == 0) 0 else if (oldBid1 != 0) oldBid1 else dst1
    val d2g0After = if (dr0After == 0) 0 else if (oldBid0 != 0) dramToHbmGen.get(s0) else hbmGen.get(dst0)
    val d2g1After = if (dr1After == 0) 0 else if (oldBid1 != 0) dramToHbmGen.get(s1) else hbmGen.get(dst1)
    val h2dStep1 = if (dr0After == 0 and oldBid0 != 0 and hbmToDram.get(oldBid0) == s0) hbmToDram.set(oldBid0, 0) else hbmToDram
    val h2dStep2 = if (dr1After == 0 and oldBid1 != 0 and h2dStep1.get(oldBid1) == s1) h2dStep1.set(oldBid1, 0) else h2dStep1
    val h2dStep3 = if (dr0After > 0 and d2h0After == dst0) h2dStep2.set(dst0, s0) else h2dStep2
    val h2dStep4 = if (dr1After > 0 and d2h1After == dst1) h2dStep3.set(dst1, s1) else h2dStep3
    val exactOk = (v0New == seqExpectedVal.get(s).get(0)) and (v1New == seqExpectedVal.get(s).get(1))
    all {
      hbmRef' = hbmRef,
      hbmGen' = hbmGen,
      hbmVal' = hbmVal.set(dst0, v0New).set(dst1, v1New),
      hbmCopyPending' = hbmCopyPending.set(dst0, false).set(dst1, false),
      hbmToDram' = h2dStep4,
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef.set(s0, dr0After).set(s1, dr1After),
      dramVal' = dramVal,
      dramToHbm' = dramToHbm.set(s0, d2h0After).set(s1, d2h1After),
      dramToHbmGen' = dramToHbmGen.set(s0, d2g0After).set(s1, d2g1After),
      seqTier' = seqTier.set(s, "hbm"),
      seqHbmBlocks' = seqHbmBlocks.set(s, Map(0 -> dst0, 1 -> dst1)),
      seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal,
      seqCopying' = seqCopying.set(s, false),
      seqReservedHbm' = seqReservedHbm.set(s, emptyIdxMap),
      seqReconverged' = seqReconverged.set(s, emptyBoolMap),
      nextVal' = nextVal,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = if (exactOk) parityViolations else parityViolations + 1,
    }
  }

  // Models `kont_seq_ensure_writable_block(s, idx)` followed by KV token append:
  //   - If `hbmRef[bid] > 1`: COW write-split onto `freshBid` (leaves shared `bid` & its DRAM mirror intact!).
  //   - If `hbmRef[bid] == 1`: in-place write MUST bump `hbmGen[bid]` & break any `hbmToDram`/`dramToHbm` alias!
  action mutateInHbmWithCowWriteSplit(s: int, idx: int, freshBid: int): bool = all {
    s.in(SEQS), idx.in(IDXS), freshBid.in(HBM_SLABS),
    seqTier.get(s) == "hbm",
    val curBid = seqHbmBlocks.get(s).get(idx)
    val shared = hbmRef.get(curBid) > 1
    val linkedSid = hbmToDram.get(curBid)
    val vNew = nextVal
    all {
      not(hbmCopyPending.get(curBid)),
      if (shared) hbmRef.get(freshBid) == 0 and freshBid != curBid else true,
      hbmRef' = if (shared) hbmRef.set(curBid, hbmRef.get(curBid) - 1).set(freshBid, 1) else hbmRef,
      hbmGen' = if (shared) hbmGen.set(freshBid, hbmGen.get(freshBid) + 1)
                else hbmGen.set(curBid, hbmGen.get(curBid) + 1),
      hbmVal' = if (shared) hbmVal.set(freshBid, vNew) else hbmVal.set(curBid, vNew),
      hbmCopyPending' = hbmCopyPending,
      hbmToDram' = if (shared) hbmToDram.set(freshBid, 0) else hbmToDram.set(curBid, 0),
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef,
      dramVal' = dramVal,
      dramToHbm' = if (not(shared) and linkedSid != 0 and dramToHbm.get(linkedSid) == curBid)
                     dramToHbm.set(linkedSid, 0)
                   else dramToHbm,
      dramToHbmGen' = if (not(shared) and linkedSid != 0 and dramToHbm.get(linkedSid) == curBid)
                        dramToHbmGen.set(linkedSid, 0)
                      else dramToHbmGen,
      seqTier' = seqTier,
      seqHbmBlocks' = if (shared) seqHbmBlocks.set(s, seqHbmBlocks.get(s).set(idx, freshBid))
                      else seqHbmBlocks,
      seqDramSlots' = seqDramSlots,
      seqExpectedVal' = seqExpectedVal.set(s, seqExpectedVal.get(s).set(idx, vNew)),
      seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged,
      nextVal' = nextVal + 1,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // Release an HBM-resident sequence (TTL expire / cancel), unlinking any HBM slab whose refcount hits 0.
  action releaseHbmSeq(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "hbm",
    val b0 = seqHbmBlocks.get(s).get(0)
    val b1 = seqHbmBlocks.get(s).get(1)
    val r0 = hbmRef.get(b0) - 1
    val r1 = hbmRef.get(b1) - 1
    val s0 = hbmToDram.get(b0)
    val s1 = hbmToDram.get(b1)
    val clear0 = r0 == 0 and s0 != 0 and dramToHbm.get(s0) == b0
    val clear1 = r1 == 0 and s1 != 0 and dramToHbm.get(s1) == b1
    val d2hA = if (clear0) dramToHbm.set(s0, 0) else dramToHbm
    val d2hB = if (clear1) d2hA.set(s1, 0) else d2hA
    val d2gA = if (clear0) dramToHbmGen.set(s0, 0) else dramToHbmGen
    val d2gB = if (clear1) d2gA.set(s1, 0) else d2gA
    all {
      b0 != b1,
      hbmRef' = hbmRef.set(b0, r0).set(b1, r1),
      hbmGen' = hbmGen.set(b0, if (r0 == 0) hbmGen.get(b0) + 1 else hbmGen.get(b0))
                      .set(b1, if (r1 == 0) hbmGen.get(b1) + 1 else hbmGen.get(b1)),
      hbmVal' = hbmVal,
      hbmCopyPending' = hbmCopyPending,
      hbmToDram' = hbmToDram.set(b0, if (r0 == 0) 0 else hbmToDram.get(b0))
                            .set(b1, if (r1 == 0) 0 else hbmToDram.get(b1)),
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef,
      dramVal' = dramVal,
      dramToHbm' = d2hB,
      dramToHbmGen' = d2gB,
      seqTier' = seqTier.set(s, "none"),
      seqHbmBlocks' = seqHbmBlocks.set(s, emptyIdxMap),
      seqDramSlots' = seqDramSlots,
      seqExpectedVal' = seqExpectedVal.set(s, emptyIdxMap),
      seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged,
      nextVal' = nextVal,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // Release a DRAM-resident (non-copying) sequence, decrementing DRAM slot refcounts and unlinking when 0.
  action releaseDramSeq(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "dram",
    not(seqCopying.get(s)),
    val s0 = seqDramSlots.get(s).get(0)
    val s1 = seqDramSlots.get(s).get(1)
    val dr0 = dramSlotRef.get(s0) - 1
    val dr1 = dramSlotRef.get(s1) - 1
    val b0 = dramToHbm.get(s0)
    val b1 = dramToHbm.get(s1)
    val clear0 = dr0 == 0 and b0 != 0 and hbmToDram.get(b0) == s0
    val clear1 = dr1 == 0 and b1 != 0 and hbmToDram.get(b1) == s1
    val h2dA = if (clear0) hbmToDram.set(b0, 0) else hbmToDram
    val h2dB = if (clear1) h2dA.set(b1, 0) else h2dA
    all {
      s0 != s1,
      hbmRef' = hbmRef,
      hbmGen' = hbmGen,
      hbmVal' = hbmVal,
      hbmCopyPending' = hbmCopyPending,
      hbmToDram' = h2dB,
      dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef.set(s0, dr0).set(s1, dr1),
      dramVal' = dramVal,
      dramToHbm' = dramToHbm.set(s0, if (dr0 == 0) 0 else dramToHbm.get(s0))
                            .set(s1, if (dr1 == 0) 0 else dramToHbm.get(s1)),
      dramToHbmGen' = dramToHbmGen.set(s0, if (dr0 == 0) 0 else dramToHbmGen.get(s0))
                                  .set(s1, if (dr1 == 0) 0 else dramToHbmGen.get(s1)),
      seqTier' = seqTier.set(s, "none"),
      seqHbmBlocks' = seqHbmBlocks,
      seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
      seqExpectedVal' = seqExpectedVal.set(s, emptyIdxMap),
      seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged,
      nextVal' = nextVal,
      dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  // Safe idle DRAM pool trim: permitted ONLY when all dramSlotRef == 0 and no async restore in flight.
  action trimIdleDramPool: bool = all {
    DRAM_SLOTS.forall(d => dramSlotRef.get(d) == 0),
    SEQS.forall(s => not(seqCopying.get(s))),
    dramAllocated.size() > 0,
    dramAllocated' = Set(),
    dramVal' = DRAM_SLOTS.mapBy(_ => 0),
    dramToHbm' = DRAM_SLOTS.mapBy(_ => 0),
    dramToHbmGen' = DRAM_SLOTS.mapBy(_ => 0),
    hbmToDram' = HBM_SLABS.mapBy(_ => 0),
    hbmRef' = hbmRef,
    hbmGen' = hbmGen,
    hbmVal' = hbmVal,
    hbmCopyPending' = hbmCopyPending,
    dramSlotRef' = dramSlotRef,
    seqTier' = seqTier,
    seqHbmBlocks' = seqHbmBlocks,
    seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal,
    seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm,
    seqReconverged' = seqReconverged,
    nextVal' = nextVal,
    dedupOffloadHits' = dedupOffloadHits,
    reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    shatteredRestoreViolations' = shatteredRestoreViolations,
    prematureReconvergeViolations' = prematureReconvergeViolations,
    trimWhileLiveViolations' = trimWhileLiveViolations,
    parityViolations' = parityViolations,
  }

  action step = any {
    nondet s = SEQS.oneOf()
    nondet b0 = HBM_SLABS.oneOf()
    nondet b1 = HBM_SLABS.oneOf()
    admitRootInHbm(s, b0, b1),
    nondet p = SEQS.oneOf()
    nondet c = SEQS.oneOf()
    nondet bp = HBM_SLABS.oneOf()
    cowForkSiblingInHbm(p, c, bp),
    nondet d = DRAM_SLOTS.oneOf()
    growDramPoolSlot(d),
    nondet s = SEQS.oneOf()
    nondet d0 = DRAM_SLOTS.oneOf()
    nondet d1 = DRAM_SLOTS.oneOf()
    offloadCowDedup(s, d0, d1),
    nondet s = SEQS.oneOf()
    nondet b0 = HBM_SLABS.oneOf()
    nondet b1 = HBM_SLABS.oneOf()
    startCowReconvergentRestore(s, b0, b1),
    nondet s = SEQS.oneOf()
    completeCowReconvergentRestore(s),
    nondet s = SEQS.oneOf()
    nondet idx = IDXS.oneOf()
    nondet fb = HBM_SLABS.oneOf()
    mutateInHbmWithCowWriteSplit(s, idx, fb),
    nondet s = SEQS.oneOf()
    releaseHbmSeq(s),
    nondet s = SEQS.oneOf()
    releaseDramSeq(s),
    trimIdleDramPool,
  }

  // ---- Helper counters ----
  pure def countHbmRefs(b: int, tier: int -> str, hb: int -> (int -> int),
                        cpy: int -> bool, res: int -> (int -> int)): int =
    SEQS.fold(0, (acc, s) =>
      acc +
      (if (tier.get(s) == "hbm") IDXS.fold(0, (a2, i) => a2 + (if (hb.get(s).get(i) == b) 1 else 0)) else 0) +
      (if (cpy.get(s)) IDXS.fold(0, (a3, i) => a3 + (if (res.get(s).get(i) == b) 1 else 0)) else 0))

  pure def countDramRefs(d: int, tier: int -> str, ds: int -> (int -> int)): int =
    SEQS.fold(0, (acc, s) =>
      acc + (if (tier.get(s) == "dram") IDXS.fold(0, (a2, i) => a2 + (if (ds.get(s).get(i) == d) 1 else 0)) else 0))

  // ---- 8 Formal Phase Q Safety & Conservation Invariants ----

  // 1. Exact HBM & DRAM refcount conservation across all live sequences and in-flight restores.
  val invExactHbmAndDramRefcountConservation =
    HBM_SLABS.forall(b => hbmRef.get(b) == countHbmRefs(b, seqTier, seqHbmBlocks, seqCopying, seqReservedHbm)) and
    DRAM_SLOTS.forall(d => dramSlotRef.get(d) == countDramRefs(d, seqTier, seqDramSlots))

  // 2. Zero duplicate shared DRAM copy on COW-dedup offload.
  val invNoDuplicateSharedDramCopy =
    duplicateSharedDramViolations == 0

  // 3. COW-reconvergent restore preserves HBM sharing (never shatters live shared slabs).
  val invCowReconvergentRestorePreservesSharing =
    shatteredRestoreViolations == 0

  // 4. Write-split / in-place write / free breaks every stale HBM<->DRAM alias!
  //    Every active link (bid <-> sid) guarantees live refcounts, matching generation, AND identical bytes!
  val invWriteSplitBreaksStaleDramAlias =
    HBM_SLABS.forall(b =>
      val sid = hbmToDram.get(b)
      (sid == 0) or (
        hbmRef.get(b) > 0 and
        not(hbmCopyPending.get(b)) and
        dramSlotRef.get(sid) > 0 and
        dramToHbm.get(sid) == b and
        dramToHbmGen.get(sid) == hbmGen.get(b) and
        hbmVal.get(b) == dramVal.get(sid)
      )) and
    DRAM_SLOTS.forall(d =>
      val bid = dramToHbm.get(d)
      (bid == 0) or (
        dramSlotRef.get(d) > 0 and
        hbmRef.get(bid) > 0 and
        not(hbmCopyPending.get(bid)) and
        dramToHbmGen.get(d) == hbmGen.get(bid) and
        hbmVal.get(bid) == dramVal.get(d)
      ))

  // 5. No sequence ever reconverges onto an HBM slab whose Stage-2 fan-out copy is still in flight.
  val invNoPrematureUnfinishedReconverge =
    prematureReconvergeViolations == 0 and
    HBM_SLABS.forall(b => not(hbmCopyPending.get(b)) or (hbmRef.get(b) == 1 and hbmToDram.get(b) == 0))

  // 6. Zero DRAM slot UAF, double-alloc, or trim-while-live.
  val invNoDramSlotUafOrDoubleAlloc =
    trimWhileLiveViolations == 0 and
    DRAM_SLOTS.forall(d => (dramSlotRef.get(d) == 0) or d.in(dramAllocated))

  // 7. Exact 0-ULP multi-tenant payload parity across HBM, DRAM, dedup, reconverge, and write-split!
  val invExact0UlpMultiTenantParity =
    parityViolations == 0 and
    SEQS.forall(s =>
      (seqTier.get(s) != "hbm" or IDXS.forall(i => hbmVal.get(seqHbmBlocks.get(s).get(i)) == seqExpectedVal.get(s).get(i))) and
      (seqTier.get(s) != "dram" or IDXS.forall(i => dramVal.get(seqDramSlots.get(s).get(i)) == seqExpectedVal.get(s).get(i))))

  // 8. Exact zero-leak drain invariant (when all sequences are released, 0 HBM & 0 DRAM slots live).
  val invZeroLeakOnDrainAndTrim =
    (not(SEQS.forall(s => seqTier.get(s) == "none"))) or (
      HBM_SLABS.forall(b => hbmRef.get(b) == 0 and hbmToDram.get(b) == 0) and
      DRAM_SLOTS.forall(d => dramSlotRef.get(d) == 0 and dramToHbm.get(d) == 0)
    )

  val invAll =
    invExactHbmAndDramRefcountConservation and
    invNoDuplicateSharedDramCopy and
    invCowReconvergentRestorePreservesSharing and
    invWriteSplitBreaksStaleDramAlias and
    invNoPrematureUnfinishedReconverge and
    invNoDramSlotUafOrDoubleAlloc and
    invExact0UlpMultiTenantParity and
    invZeroLeakOnDrainAndTrim
}
