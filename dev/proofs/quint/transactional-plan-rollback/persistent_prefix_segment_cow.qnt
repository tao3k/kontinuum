// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Immutable Persistent Prefix Page-Table Segment COW
// (`dev/proofs/quint/transactional-plan-rollback/persistent_prefix_segment_cow.qnt`).
//
// Models `kont_pt_seg_t` in `csrc/core/arena.c` with explicit separation of:
//   - Immutable shared prefix segment (`[0 .. P-2]`, 1 refcount unit on physical slabs)
//   - Direct tail slab (`P-1`, retained per sequence handle)
//   - O(1) full-prefix fork & O(1) non-final sibling discard
//   - Mid-block tail COW write-split without prefix detach
//   - Partial-prefix rewind (`keepBlocks < numBlocks`) with zero zombie tail slabs
//   - Retain-before-release historical detach (`no transient 0 refcount`)
//
// Includes 3 adversarial negative-control mutants proving invariants catch:
//   - Mutant 1: release-before-retain on historical detach (`invNoTransientZeroRef`)
//   - Mutant 2: pinning segment with `ownedBlocks > keepBlocks` (`invZeroZombieTail`)
//   - Mutant 3: mutating shared prefix bytes without COW split (`invPrefixImmutable`)

module persistent_prefix_segment_cow {
  pure val PREFIX_BODY = 4  // Immutable body blocks [0..3]
  pure val TOTAL_INIT  = 5  // Body [0..3] + partial tail block [4]

  var segRefcount: int          // Owners of immutable prefix segment [0..3]
  var bodySlabRef: int          // Physical slab refcount on body slabs [0..3]
  var tailSlabRef: int          // Physical slab refcount on original tail slab [4]
  var liveSlabs: int            // Total live physical slabs in arena
  var liveSegs: int             // Total live kont_pt_seg_t nodes
  var childTailAlive: bool      // Whether a forked sibling holds direct tail [4]
  var childUsesSeg: bool        // Whether child still references segment [0..3]
  var parentAlive: bool         // Whether parent handle is still live
  var parentUsesSeg: bool       // Whether parent still references segment [0..3]
  var prefixMutatedUnsafe: bool // True iff shared prefix bytes were overwritten in place
  var zombieTailPinned: int     // Number of slabs >= keepBlocks pinned after rewind
  var transientZeroHit: bool    // True iff a live slab transiently dropped to refcount 0
  var lastForkAtomicOps: int    // Atomic ops executed on most recent full fork
  var lastDiscardPrefixOps: int // Prefix slab releases on most recent non-final discard

  action init = all {
    segRefcount' = 1,
    bodySlabRef' = 1,
    tailSlabRef' = 1,
    liveSlabs' = TOTAL_INIT,
    liveSegs' = 1,
    childTailAlive' = false,
    childUsesSeg' = false,
    parentAlive' = true,
    parentUsesSeg' = true,
    prefixMutatedUnsafe' = false,
    zombieTailPinned' = 0,
    transientZeroHit' = false,
    lastForkAtomicOps' = 0,
    lastDiscardPrefixOps' = 0,
  }

  // O(1) full-prefix fork: 1 seg refcount++ + 1 tail slab retain = 2 atomic ops, 0 loop!
  action forkFullO1 = all {
    parentAlive,
    parentUsesSeg,
    not(childTailAlive),
    not(childUsesSeg),
    segRefcount' = segRefcount + 1,
    bodySlabRef' = bodySlabRef,
    tailSlabRef' = tailSlabRef + 1,
    liveSlabs' = liveSlabs,
    liveSegs' = liveSegs,
    childTailAlive' = true,
    childUsesSeg' = true,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    zombieTailPinned' = zombieTailPinned,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = 2,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  // Tail COW write-split on partial last block [4]: copies 1 slab, keeps segment intact!
  action childCowWriteTail = all {
    childTailAlive,
    tailSlabRef > 1,
    tailSlabRef' = tailSlabRef - 1,
    liveSlabs' = liveSlabs + 1, // Fresh private tail allocated (child owns it separately)
    childTailAlive' = false,    // Child released original shared tail
    // Segment [0..3] stays 100% untouched & shared!
    segRefcount' = segRefcount,
    bodySlabRef' = bodySlabRef,
    liveSegs' = liveSegs,
    childUsesSeg' = childUsesSeg,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    zombieTailPinned' = zombieTailPinned,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  // Historical-block detach (`blk_idx < prefix_blocks`): RETAIN slabs BEFORE releasing seg!
  action childDetachHistoricalSafe = all {
    childUsesSeg,
    segRefcount > 1,
    // Step 1 (retain): bodySlabRef -> bodySlabRef + 1 (>= 2)
    // Step 2 (seg release): segRefcount -> segRefcount - 1 (>= 1), bodySlabRef stays >= 2
    bodySlabRef' = bodySlabRef + 1,
    segRefcount' = segRefcount - 1,
    childUsesSeg' = false,
    // Allocate 1 COW copy for mutated historical block & release old copy cleanly -> net +1 slab
    liveSlabs' = liveSlabs + 1,
    tailSlabRef' = tailSlabRef,
    liveSegs' = liveSegs,
    childTailAlive' = childTailAlive,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    zombieTailPinned' = zombieTailPinned,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  // Non-final sibling discard: O(1) seg decrement, 0 prefix slab releases!
  action discardChildNonFinalO1 = all {
    childUsesSeg,
    segRefcount > 1,
    segRefcount' = segRefcount - 1,
    tailSlabRef' = if (childTailAlive) tailSlabRef - 1 else tailSlabRef,
    liveSlabs' = if (childTailAlive and tailSlabRef == 1) liveSlabs - 1 else liveSlabs,
    childTailAlive' = false,
    childUsesSeg' = false,
    bodySlabRef' = bodySlabRef,
    liveSegs' = liveSegs,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    zombieTailPinned' = zombieTailPinned,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = 0,
  }

  // Partial-prefix rewind to `keepBlocks < PREFIX_BODY`: never pins segment [0..3], 0 zombie slabs!
  action rewindPartialZeroZombie(keepBlocks: int): bool = all {
    parentAlive,
    keepBlocks >= 1,
    keepBlocks < PREFIX_BODY,
    // Ancestor segment owned_blocks (4) > keepBlocks -> do NOT retain segment!
    zombieTailPinned' = 0,
    segRefcount' = segRefcount,
    bodySlabRef' = bodySlabRef,
    tailSlabRef' = tailSlabRef,
    liveSlabs' = liveSlabs,
    liveSegs' = liveSegs,
    childTailAlive' = childTailAlive,
    childUsesSeg' = childUsesSeg,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  // Final owner release: segRefcount 1 -> 0 releases PREFIX_BODY slabs ONCE and frees segment!
  action releaseFinalParent = all {
    parentAlive,
    parentUsesSeg,
    not(childUsesSeg),
    segRefcount == 1,
    bodySlabRef == 1,
    segRefcount' = 0,
    bodySlabRef' = 0,
    tailSlabRef' = 0,
    liveSlabs' = 0,
    liveSegs' = 0,
    parentAlive' = false,
    parentUsesSeg' = false,
    childTailAlive' = false,
    childUsesSeg' = false,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    zombieTailPinned' = zombieTailPinned,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  // --- Adversarial negative-control mutants ---
  action mutantReleaseBeforeRetainOnDetach = all {
    parentAlive,
    segRefcount == 1,
    // BUG: releasing segment BEFORE retaining slabs transiently drops bodySlabRef to 0!
    transientZeroHit' = true,
    segRefcount' = 0,
    bodySlabRef' = 0,
    tailSlabRef' = tailSlabRef,
    liveSlabs' = liveSlabs,
    liveSegs' = 0,
    childTailAlive' = childTailAlive,
    childUsesSeg' = childUsesSeg,
    parentAlive' = parentAlive,
    parentUsesSeg' = false,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    zombieTailPinned' = zombieTailPinned,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  action mutantRewindPinsZombieSegment = all {
    parentAlive,
    // BUG: child pins segment owning 4 blocks when keepBlocks = 2 -> 2 zombie tail slabs!
    zombieTailPinned' = PREFIX_BODY - 2,
    segRefcount' = segRefcount + 1,
    bodySlabRef' = bodySlabRef,
    tailSlabRef' = tailSlabRef,
    liveSlabs' = liveSlabs,
    liveSegs' = liveSegs,
    childTailAlive' = childTailAlive,
    childUsesSeg' = true,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    prefixMutatedUnsafe' = prefixMutatedUnsafe,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  action mutantOverwriteSharedPrefixInPlace = all {
    childUsesSeg,
    segRefcount > 1,
    // BUG: mutating shared prefix slab without COW detach corrupts sibling!
    prefixMutatedUnsafe' = true,
    segRefcount' = segRefcount,
    bodySlabRef' = bodySlabRef,
    tailSlabRef' = tailSlabRef,
    liveSlabs' = liveSlabs,
    liveSegs' = liveSegs,
    childTailAlive' = childTailAlive,
    childUsesSeg' = childUsesSeg,
    parentAlive' = parentAlive,
    parentUsesSeg' = parentUsesSeg,
    zombieTailPinned' = zombieTailPinned,
    transientZeroHit' = transientZeroHit,
    lastForkAtomicOps' = lastForkAtomicOps,
    lastDiscardPrefixOps' = lastDiscardPrefixOps,
  }

  action step = any {
    forkFullO1,
    childCowWriteTail,
    childDetachHistoricalSafe,
    discardChildNonFinalO1,
    rewindPartialZeroZombie(2),
    releaseFinalParent,
  }

  // --- Safety Invariants ---
  val invForkO1 = lastForkAtomicOps <= 2
  val invNonFinalDiscardO1 = lastDiscardPrefixOps == 0
  val invNoTransientZeroRef = not(transientZeroHit)
  val invZeroZombieTail = zombieTailPinned == 0
  val invPrefixImmutable = not(prefixMutatedUnsafe)
  val invNoSegLeakOnDrain = (segRefcount == 0) implies (liveSegs == 0 and liveSlabs == 0)
  val invAll = invForkO1 and invNonFinalDiscardO1 and invNoTransientZeroRef and
               invZeroZombieTail and invPrefixImmutable and invNoSegLeakOnDrain

  // --- Positive & Negative-Control Tests ---
  run happyLifecycleAndDrainTest =
    init
      .then(forkFullO1)
      .expect(invAll and segRefcount == 2 and lastForkAtomicOps == 2)
      .then(childCowWriteTail)
      .expect(invAll and childUsesSeg and segRefcount == 2)
      .then(discardChildNonFinalO1)
      .expect(invAll and segRefcount == 1 and lastDiscardPrefixOps == 0)
      .then(rewindPartialZeroZombie(2))
      .expect(invAll and zombieTailPinned == 0)
      .then(releaseFinalParent)
      .expect(invAll and liveSlabs == 0 and liveSegs == 0)

  run mutant1ReleaseBeforeRetainCaughtTest =
    init
      .then(mutantReleaseBeforeRetainOnDetach)
      .expect(not(invNoTransientZeroRef) and not(invAll))

  run mutant2ZombieTailRewindCaughtTest =
    init
      .then(mutantRewindPinsZombieSegment)
      .expect(not(invZeroZombieTail) and not(invAll))

  run mutant3SharedPrefixOverwriteCaughtTest =
    init
      .then(forkFullO1)
      .then(mutantOverwriteSharedPrefixInPlace)
      .expect(not(invPrefixImmutable) and not(invAll))
}
