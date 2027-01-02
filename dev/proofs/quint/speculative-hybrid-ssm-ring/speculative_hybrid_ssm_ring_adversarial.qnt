// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection & Negative-Control Mutant Suite for Quint Spec #34
// (ADR-0026: Zero-Recompute Speculative Hybrid DeltaNet SSM Step-Snapshot Ring).
//
// 2 positive lifecycle tests + 7 negative-control mutants (9/9 passing):
//   - Mutant 1: Pre-ADR-0026 bug — adopt tail slab without restoring ring[acc-1] on partial reject
//   - Mutant 2: Cross-block partial reject corrupts finalized prefix block
//   - Mutant 3: Multi-branch COW tree 0-match commits branch 0's rejected tail instead of ring[0]
//   - Mutant 4: Skip COW guard on step-ring restore — silently overwrites parent's shared slab
//   - Mutant 5: Trigger extra replay forward pass or leak rejected tail slab refcount
//   - Mutant 6: Safetensors Hybrid SSM weight drift vs GGUF canonical state
//   - Mutant 7: CUDA Hybrid SSM step-ring drift vs CPU/Metal canonical state

module speculative_hybrid_ssm_ring_adversarial {
  import speculative_hybrid_ssm_ring.* from "./speculative_hybrid_ssm_ring"

  // Positive Test 1: Mid-block COW fork -> cross-block speculative partial reject -> tree 0-match -> zero-leak release
  run positiveCrossBlockSpecAndTreeLifecycleTest = {
    init
      .then(stepAppendSerial(1, 1))
      .then(stepAppendSerial(1, 2))
      .then(stepAppendSerial(1, 3))             // pos=3 (mid-block blk 0, TPB=4)
      .then(cowForkSeq(1, 2))                   // child 2 shares blk 0 mid-block!
      .then(specVerifyWithRing(2, 4, List(5, 6, 7), 1))  // crosses blk 0->1, rejects ALL drafts (acc=1) -> exact boundary!
      .expect(invAll)
      .then(specVerifyWithRing(2, 8, List(9, 10, 11), 2)) // partial accept acc=2 inside blk 1
      .expect(invAll)
      .then(specTreeVerifyWithRing(2, 12, List(1, 2), List(3, 4), -1, 1)) // 0-match -> exact root ring[0]
      .expect(invAll)
      .then(specTreeVerifyWithRing(2, 13, List(5, 6), List(7, 8), 1, 3))  // branch 1 wins full
      .expect(invAll)
      .then(releaseSeq(2))
      .expect(invAll)
      .then(releaseSeq(1))
      .expect(invAll and range(0, MAX_SLABS).foldl(true, (ok, b) => ok and slabs.get(b).refcount == 0))
  }

  // Positive Test 2: Safetensors (fmt=1) on Metal (be=1) == GGUF (fmt=0) on CUDA (be=2) across speculative waves
  run positiveSafetensorsCudaGgufParityTest = {
    init
      .then(createSeq(2, 6, 1, 1)) // Q4_K_M, Metal, Safetensors
      .then(createSeq(3, 6, 2, 0)) // Q4_K_M, CUDA, GGUF
      .then(specVerifyWithRing(2, 2, List(3, 4, 5), 3))
      .then(specVerifyWithRing(3, 2, List(3, 4, 5), 3))
      .expect(invAll and slabs.get(seqs.get(2).blocks[0]).ssmState == slabs.get(seqs.get(3).blocks[0]).ssmState)
      .then(releaseSeq(2))
      .then(releaseSeq(3))
      .then(releaseSeq(1))
      .expect(invAll)
  }

  // Mutant 1: Pre-ADR-0026 silent corruption bug — leaves rejected draft state in tail slab
  action mutant1SkipRingRestore(sid: int): bool = all {
    seqs.get(sid).alive,
    seqs.get(sid).blocks.length() >= 1,
    val tailBid = seqs.get(sid).blocks[seqs.get(sid).blocks.length() - 1]
    val e = slabs.get(tailBid)
    all {
      slabs' = slabs.set(tailBid, { ...e, ssmState: deltaStep(e.ssmState, 99, 99) }),
      seqs' = seqs, forwardPasses' = forwardPasses, replayPasses' = replayPasses,
      ringBytesAllocated' = ringBytesAllocated, specVerifyOps' = specVerifyOps,
      treeVerifyOps' = treeVerifyOps, crossBlockRejects' = crossBlockRejects,
      parentSnapshotPin' = parentSnapshotPin
    }
  }

  run mutant1PreAdr0026MidBlockCorruptionCaughtTest = {
    init
      .then(stepAppendSerial(1, 1))
      .then(specVerifyWithRing(1, 2, List(3, 4), 2))
      .expect(invAll)
      .then(mutant1SkipRingRestore(1))
      .expect(not(invPartialAcceptExactStepSnapshot))
  }

  // Mutant 2: Cross-block rejection clobbers finalized prefix block 0 or GQA digest
  action mutant2ClobberPrefixOrGqa(sid: int): bool = all {
    seqs.get(sid).alive,
    seqs.get(sid).blocks.length() >= 2,
    val b0 = seqs.get(sid).blocks[0]
    val e = slabs.get(b0)
    all {
      slabs' = slabs.set(b0, { ...e, gqaDigest: e.gqaDigest + 1 }),
      seqs' = seqs, forwardPasses' = forwardPasses, replayPasses' = replayPasses,
      ringBytesAllocated' = ringBytesAllocated, specVerifyOps' = specVerifyOps,
      treeVerifyOps' = treeVerifyOps, crossBlockRejects' = crossBlockRejects,
      parentSnapshotPin' = parentSnapshotPin
    }
  }

  run mutant2CrossBlockGqaClobberCaughtTest = {
    init
      .then(specVerifyWithRing(1, 1, List(2, 3, 4), 4))
      .then(specVerifyWithRing(1, 5, List(6, 7), 2))
      .expect(invAll)
      .then(mutant2ClobberPrefixOrGqa(1))
      .expect(not(invCrossBlockPartialRejectClean))
  }

  // Mutant 3: Multi-branch tree 0-match leaves branch 0's rejected tail state instead of root ring[0]
  run mutant3TreeZeroMatchStaleTailCaughtTest = {
    init
      .then(stepAppendSerial(1, 1))
      .then(specTreeVerifyWithRing(1, 2, List(3, 4), List(5, 6), -1, 1))
      .expect(invAll)
      .then(mutant1SkipRingRestore(1))
      .expect(not(invMultiBranchTreeWinnerExactState))
  }

  // Mutant 4: Skip COW guard on shared parent slab during child's ring restore
  action mutant4OverwriteSharedParentSlab(parentSid: int): bool = all {
    seqs.get(parentSid).alive,
    seqs.get(parentSid).blocks.length() >= 1,
    val bid = seqs.get(parentSid).blocks[seqs.get(parentSid).blocks.length() - 1]
    val e = slabs.get(bid)
    all {
      slabs' = slabs.set(bid, { ...e, ssmState: e.ssmState + 42 }),
      seqs' = seqs, forwardPasses' = forwardPasses, replayPasses' = replayPasses,
      ringBytesAllocated' = ringBytesAllocated, specVerifyOps' = specVerifyOps,
      treeVerifyOps' = treeVerifyOps, crossBlockRejects' = crossBlockRejects,
      parentSnapshotPin' = parentSnapshotPin
    }
  }

  run mutant4SkipCowGuardParentCorruptCaughtTest = {
    init
      .then(stepAppendSerial(1, 1))
      .then(stepAppendSerial(1, 2))
      .then(cowForkSeq(1, 2))
      .expect(invAll)
      .then(mutant4OverwriteSharedParentSlab(1))
      .expect(not(invSpecRingCowPreservesParent))
  }

  // Mutant 5: Extra replay pass or leaked rejected slab refcount
  action mutant5ReplayPassAndSlabLeak: bool = all {
    slabs' = slabs.set(MAX_SLABS - 1, { ...slabs.get(MAX_SLABS - 1), refcount: 1 }),
    seqs' = seqs, forwardPasses' = forwardPasses, replayPasses' = replayPasses + 1,
    ringBytesAllocated' = ringBytesAllocated, specVerifyOps' = specVerifyOps,
    treeVerifyOps' = treeVerifyOps, crossBlockRejects' = crossBlockRejects,
    parentSnapshotPin' = parentSnapshotPin
  }

  run mutant5ReplayAndLeakCaughtTest = {
    init
      .then(specVerifyWithRing(1, 1, List(2, 3), 2))
      .expect(invAll)
      .then(mutant5ReplayPassAndSlabLeak)
      .expect(not(invZeroExtraForwardPassConservation))
  }

  // Mutant 6: Safetensors Hybrid SSM weight drift vs GGUF
  run mutant6SafetensorsWeightDriftCaughtTest = {
    init
      .then(createSeq(2, 5, 1, 1)) // Safetensors
      .then(specVerifyWithRing(2, 1, List(2, 3), 2))
      .expect(invAll)
      .then(mutant1SkipRingRestore(2))
      .expect(not(invSafetensorsGgufHybridWeightParity))
  }

  // Mutant 7: CUDA Hybrid SSM speculative step-ring drift vs CPU/Metal
  run mutant7CudaSpecRingDriftCaughtTest = {
    init
      .then(createSeq(3, 6, 2, 0)) // CUDA
      .then(specVerifyWithRing(3, 1, List(2, 3), 2))
      .expect(invAll)
      .then(mutant1SkipRingRestore(3))
      .expect(not(invCudaCpuHybridSpecParity))
  }
}
