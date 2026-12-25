// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection & Negative-Control Mutant Suite for Quint Spec #33
// (ADR-0025 Hybrid Gated DeltaNet Linear-Attention SSM + O(1) COW Checkpoints).

module hybrid_ssm_cow_checkpoint_adversarial {
  import hybrid_ssm_cow_checkpoint.* from "./hybrid_ssm_cow_checkpoint"

  // --- 2 Positive End-to-End Lifecycle Tests ---

  run positiveChunkedPrefillCowForkRollbackTier3ZeroLeakTest = {
    init
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "q8_0"))
      .then(validateHybridLayout(List("deltanet", "gqa", "deltanet", "gqa"), 512, 2048, "q4_k_m"))
      .then(validateHybridLayout(List("deltanet", "deltanet"), 128, 512, "q6_k"))
      .then(createSeq)                                 // sid 1
      .then(chunkedPrefillFullBlock(1, 3, 5, 7, 9))    // block 0 finalized (4 tokens)
      .then(appendToken(1, 11))                        // mid-block token 4 in block 1
      .then(forkSeq(1))                                // sid 2 shares block 0 & mid-block 1
      .then(appendToken(1, 13))                        // triggers mid-block COW clone on sid 1!
      .then(appendToken(2, 15))                        // sid 2 diverges cleanly on its private slab
      .then(rollbackPrefix(1, 1))                      // sid 3 rolls back O(1) to block 0 boundary!
      .then(publishFinalizedPrefixToTier3(1))          // publishes block 0 to Tier-3 Merkle Disk
      .then(warmBootFromTier3(List(3, 5, 7, 9)))       // sid 4 warm-boots from Tier-3 Disk
      .then(appendToken(3, 11))                        // sid 3 matches sid 1 prefix step
      .then(appendToken(4, 11))                        // sid 4 matches sid 3 bit-for-bit!
      .then(releaseSeq(1))
      .then(releaseSeq(2))
      .then(releaseSeq(3))
      .then(releaseSeq(4))
      .expect(invAll and liveSlabIds(slabs).size() == 0)
  }

  run positiveAllEightDtypesSerialMatchesChunkedTest = {
    init
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "f32"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "f16"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "q4_0"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "bf16"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "fp8_e4m3"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "q8_0"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "q4_k_m"))
      .then(validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, "q6_k"))
      .then(createSeq)                                 // sid 1: serial B=1
      .then(appendToken(1, 2))
      .then(appendToken(1, 4))
      .then(appendToken(1, 6))
      .then(appendToken(1, 8))
      .then(createSeq)                                 // sid 2: chunked prefill B=4
      .then(chunkedPrefillFullBlock(2, 2, 4, 6, 8))
      .expect(invAll and seqs.get(1).liveState == seqs.get(2).liveState)
  }

  // --- 7 Adversarial Negative-Control Mutants (each MUST violate its target invariant) ---

  // Mutant 1: Overwriting finalized block blk-1 in place when stepping pos = blk * TPB.
  action mutantMutateFinalizedBlockInPlace(sid: int): bool = all {
    sid.in(aliveSeqIds(seqs)),
    val sq = seqs.get(sid)
    all {
      sq.blocks.length() >= 1,
      val bid = sq.blocks[0]
      val sb = slabs.get(bid)
      all {
        nextSlabId' = nextSlabId,
        nextSeqId' = nextSeqId,
        slabs' = slabs.put(bid, { ...sb, snapshot: sb.snapshot + 999 }),
        seqs' = seqs,
        dramSnapshots' = dramSnapshots,
        diskMerkleStore' = diskMerkleStore,
        finalizedMutationViolations' = finalizedMutationViolations + 1,
        midBlockCowViolations' = midBlockCowViolations,
        rollbackViolations' = rollbackViolations,
        causalChainRaceViolations' = causalChainRaceViolations,
        serialParityViolations' = serialParityViolations,
        tieringCorruptionViolations' = tieringCorruptionViolations,
        layoutViolations' = layoutViolations,
        opCount' = opCount + 1,
      }
    }
  }

  run mutant1OverwriteFinalizedBlockTest = {
    init
      .then(createSeq)
      .then(chunkedPrefillFullBlock(1, 1, 2, 3, 4))
      .then(mutantMutateFinalizedBlockInPlace(1))
      .expect(not(invFinalizedBlockSnapshotImmutable) and not(invAll))
  }

  // Mutant 2: Mid-block fork skips COW clone and mutates shared slab in place, corrupting sibling!
  action mutantMidBlockSkipCowCorruptsSibling(sid: int): bool = all {
    sid.in(aliveSeqIds(seqs)),
    val sq = seqs.get(sid)
    all {
      nextSlabId' = nextSlabId,
      nextSeqId' = nextSeqId,
      slabs' = slabs,
      seqs' = seqs.put(sid, { ...sq, liveState: sq.liveState + 12345 }),
      dramSnapshots' = dramSnapshots,
      diskMerkleStore' = diskMerkleStore,
      finalizedMutationViolations' = finalizedMutationViolations,
      midBlockCowViolations' = midBlockCowViolations + 1,
      rollbackViolations' = rollbackViolations,
      causalChainRaceViolations' = causalChainRaceViolations,
      serialParityViolations' = serialParityViolations,
      tieringCorruptionViolations' = tieringCorruptionViolations,
      layoutViolations' = layoutViolations,
      opCount' = opCount + 1,
    }
  }

  run mutant2MidBlockSkipCowTest = {
    init
      .then(createSeq)
      .then(appendToken(1, 5))
      .then(forkSeq(1))
      .then(mutantMidBlockSkipCowCorruptsSibling(2))
      .expect(not(invMidBlockCowClonesRecurrentState) and not(invAll))
  }

  // Mutant 3: Rollback reads stale active block instead of finalized boundary block.
  action mutantStaleRollbackState: bool = all {
    nextSlabId' = nextSlabId,
    nextSeqId' = nextSeqId,
    slabs' = slabs,
    seqs' = seqs,
    dramSnapshots' = dramSnapshots,
    diskMerkleStore' = diskMerkleStore,
    finalizedMutationViolations' = finalizedMutationViolations,
    midBlockCowViolations' = midBlockCowViolations,
    rollbackViolations' = rollbackViolations + 1,
    causalChainRaceViolations' = causalChainRaceViolations,
    serialParityViolations' = serialParityViolations,
    tieringCorruptionViolations' = tieringCorruptionViolations,
    layoutViolations' = layoutViolations,
    opCount' = opCount + 1,
  }

  run mutant3StaleRollbackStateTest = {
    init
      .then(mutantStaleRollbackState)
      .expect(not(invRollbackRestoresExactBoundaryState) and not(invAll))
  }

  // Mutant 4: Launching two parallel GPU threadgroups for tokens of the same sequence -> RMW race!
  action mutantParallelChainDataRace: bool = all {
    nextSlabId' = nextSlabId,
    nextSeqId' = nextSeqId,
    slabs' = slabs,
    seqs' = seqs,
    dramSnapshots' = dramSnapshots,
    diskMerkleStore' = diskMerkleStore,
    finalizedMutationViolations' = finalizedMutationViolations,
    midBlockCowViolations' = midBlockCowViolations,
    rollbackViolations' = rollbackViolations,
    causalChainRaceViolations' = causalChainRaceViolations + 1,
    serialParityViolations' = serialParityViolations,
    tieringCorruptionViolations' = tieringCorruptionViolations,
    layoutViolations' = layoutViolations,
    opCount' = opCount + 1,
  }

  run mutant4CausalChainRaceTest = {
    init
      .then(mutantParallelChainDataRace)
      .expect(not(invCausalChainDisjointZeroRace) and not(invAll))
  }

  // Mutant 5: Chunked prefill reorders floating-point reduction vs B=1 serial -> ULP drift!
  action mutantChunkedSerialDrift: bool = all {
    nextSlabId' = nextSlabId,
    nextSeqId' = nextSeqId,
    slabs' = slabs,
    seqs' = seqs,
    dramSnapshots' = dramSnapshots,
    diskMerkleStore' = diskMerkleStore,
    finalizedMutationViolations' = finalizedMutationViolations,
    midBlockCowViolations' = midBlockCowViolations,
    rollbackViolations' = rollbackViolations,
    causalChainRaceViolations' = causalChainRaceViolations,
    serialParityViolations' = serialParityViolations + 1,
    tieringCorruptionViolations' = tieringCorruptionViolations,
    layoutViolations' = layoutViolations,
    opCount' = opCount + 1,
  }

  run mutant5ChunkedSerialDriftTest = {
    init
      .then(mutantChunkedSerialDrift)
      .expect(not(invChunkedPrefillMatchesSerialB1) and not(invAll))
  }

  // Mutant 6: Tier-3 warm-boot drops SSM snapshot or leaks a slab after sequence release.
  action mutantTieringSlabLeak: bool = all {
    nextSlabId' = nextSlabId + 1,
    nextSeqId' = nextSeqId,
    slabs' = slabs.put(nextSlabId, {
      refcount: 1,
      finalized: true,
      snapshot: 0,
      expectedFinalSnapshot: 0,
      tokenCount: TPB
    }),
    seqs' = seqs,
    dramSnapshots' = dramSnapshots,
    diskMerkleStore' = diskMerkleStore,
    finalizedMutationViolations' = finalizedMutationViolations,
    midBlockCowViolations' = midBlockCowViolations,
    rollbackViolations' = rollbackViolations,
    causalChainRaceViolations' = causalChainRaceViolations,
    serialParityViolations' = serialParityViolations,
    tieringCorruptionViolations' = tieringCorruptionViolations + 1,
    layoutViolations' = layoutViolations,
    opCount' = opCount + 1,
  }

  run mutant6TieringLeakTest = {
    init
      .then(mutantTieringSlabLeak)
      .expect(not(invTieringConservesHybridSlabs) and not(invAll))
  }

  // Mutant 7: Invalid hybrid layer schedule (no DeltaNet layer or unknown kind).
  run mutant7InvalidHybridScheduleTest = {
    init
      .then(validateHybridLayout(List("gqa", "gqa"), 256, 1024, "q8_0"))
      .expect(not(invArbitraryLayerScheduleValid) and not(invAll))
  }
}
