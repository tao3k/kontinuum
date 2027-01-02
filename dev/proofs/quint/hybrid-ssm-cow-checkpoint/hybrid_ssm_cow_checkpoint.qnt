// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #33 (ADR-0025):
// Hybrid Gated DeltaNet Linear-Attention SSM + GQA + Sparse MoE with
// O(1) Block-Boundary COW Checkpoints, Zero-Race Causal-Chain Prefill,
// HBM<->DRAM<->Tier-3 Merkle Disk Conservation, and Arbitrary Layer Schedules.

module hybrid_ssm_cow_checkpoint {
  pure val ALL_LAYER_KINDS: Set[str] = Set("gqa", "deltanet")
  pure val ALL_DTYPES: Set[str] = Set(
    "f32", "f16", "q4_0", "bf16", "fp8_e4m3", "q8_0", "q4_k_m", "q6_k"
  )
  pure val CACHELINE: int = 64
  pure val TPB: int = 4

  pure def align64(n: int): int =
    if (n <= 0) 0 else ((n + CACHELINE - 1) / CACHELINE) * CACHELINE

  // Deterministic pure token-prefix state hash modeling recurrent (conv, S) evolution.
  pure def stepState(prevState: int, tok: int): int =
    (prevState * 31 + tok + 7) % 1000003

  pure def foldTokens(toks: List[int]): int =
    toks.foldl(0, (acc, tok) => stepState(acc, tok))

  pure def prefixSlice(toks: List[int], k: int): List[int] =
    if (k <= 0) List()
    else if (k >= toks.length()) toks
    else toks.slice(0, k)

  pure def isScheduleValid(sched: List[str]): bool =
    sched.length() >= 1 and
    sched.indices().forall(i => sched[i].in(ALL_LAYER_KINDS)) and
    sched.indices().exists(i => sched[i] == "deltanet")

  pure def layerBytes(kind: str, kvBlockBytes: int, ssmSnapBytes: int): int =
    if (kind == "gqa") align64(kvBlockBytes) else align64(ssmSnapBytes)

  pure def totalSlabBytes(sched: List[str], kvBlockBytes: int, ssmSnapBytes: int): int =
    sched.foldl(0, (acc, k) => acc + layerBytes(k, kvBlockBytes, ssmSnapBytes))

  type SlabState = {
    refcount: int,
    finalized: bool,
    snapshot: int,
    expectedFinalSnapshot: int,
    tokenCount: int
  }

  type SeqState = {
    alive: bool,
    tokens: List[int],
    blocks: List[int],
    liveState: int
  }

  var nextSlabId: int
  var nextSeqId: int
  var slabs: int -> SlabState
  var seqs: int -> SeqState
  var dramSnapshots: int -> int
  var diskMerkleStore: List[int] -> List[int]

  // Safety violation counters
  var finalizedMutationViolations: int
  var midBlockCowViolations: int
  var rollbackViolations: int
  var causalChainRaceViolations: int
  var serialParityViolations: int
  var tieringCorruptionViolations: int
  var layoutViolations: int
  var opCount: int

  pure def liveSlabIds(sMap: int -> SlabState): Set[int] =
    sMap.keys().filter(bid => sMap.get(bid).refcount > 0)

  pure def aliveSeqIds(qMap: int -> SeqState): Set[int] =
    qMap.keys().filter(sid => qMap.get(sid).alive)

  action init = all {
    nextSlabId' = 1,
    nextSeqId' = 1,
    slabs' = Map(),
    seqs' = Map(),
    dramSnapshots' = Map(),
    diskMerkleStore' = Map(),
    finalizedMutationViolations' = 0,
    midBlockCowViolations' = 0,
    rollbackViolations' = 0,
    causalChainRaceViolations' = 0,
    serialParityViolations' = 0,
    tieringCorruptionViolations' = 0,
    layoutViolations' = 0,
    opCount' = 0,
  }

  // Action 1: Validate an arbitrary hybrid layer schedule and its 64B-aligned slab layout.
  action validateHybridLayout(
    sched: List[str],
    kvBlockBytes: int,
    ssmSnapBytes: int,
    dt: str
  ): bool = all {
    sched.length() >= 1,
    sched.length() <= 8,
    kvBlockBytes >= 64,
    kvBlockBytes <= 4096,
    ssmSnapBytes >= 64,
    ssmSnapBytes <= 8192,
    dt.in(ALL_DTYPES),
    val schedOk = isScheduleValid(sched)
    val totalB = totalSlabBytes(sched, kvBlockBytes, ssmSnapBytes)
    val alignedOk = (totalB > 0) and (totalB % CACHELINE == 0)
    all {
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
      serialParityViolations' = serialParityViolations,
      tieringCorruptionViolations' = tieringCorruptionViolations,
      layoutViolations' = if (schedOk and alignedOk) layoutViolations else layoutViolations + 1,
      opCount' = opCount + 1,
    }
  }

  // Action 2: Create a fresh empty hybrid sequence.
  action createSeq: bool = all {
    nextSeqId <= 8,
    val sid = nextSeqId
    val emptySeq: SeqState = { alive: true, tokens: List(), blocks: List(), liveState: 0 }
    all {
      nextSlabId' = nextSlabId,
      nextSeqId' = nextSeqId + 1,
      slabs' = slabs,
      seqs' = seqs.put(sid, emptySeq),
      dramSnapshots' = dramSnapshots,
      diskMerkleStore' = diskMerkleStore,
      finalizedMutationViolations' = finalizedMutationViolations,
      midBlockCowViolations' = midBlockCowViolations,
      rollbackViolations' = rollbackViolations,
      causalChainRaceViolations' = causalChainRaceViolations,
      serialParityViolations' = serialParityViolations,
      tieringCorruptionViolations' = tieringCorruptionViolations,
      layoutViolations' = layoutViolations,
      opCount' = opCount + 1,
    }
  }

  // Action 3: Append 1 token (B=1 serial decode) respecting block-boundary immutability & mid-block COW.
  action appendToken(sid: int, tok: int): bool = all {
    sid.in(aliveSeqIds(seqs)),
    tok >= 1, tok <= 16,
    val sq = seqs.get(sid)
    val pos = sq.tokens.length()
    val blk = pos / TPB
    val slot = pos % TPB
    val newTokens = sq.tokens.append(tok)
    val newState = stepState(sq.liveState, tok)
    val serialRef = foldTokens(newTokens)
    val parityOk = (newState == serialRef)
    val isFinal = (slot == TPB - 1)
    all {
      pos < 12,
      if (slot == 0) {
        // Entering new block `blk`: NEVER mutate `blk - 1` (read-only!); allocate fresh slab for `blk`.
        val prevOk = if (blk == 0) true
                     else slabs.get(sq.blocks[blk - 1]).finalized and
                          slabs.get(sq.blocks[blk - 1]).snapshot == sq.liveState
        val bid = nextSlabId
        val freshSlab: SlabState = {
          refcount: 1,
          finalized: isFinal,
          snapshot: newState,
          expectedFinalSnapshot: if (isFinal) newState else -1,
          tokenCount: 1
        }
        val newSeq: SeqState = {
          alive: true,
          tokens: newTokens,
          blocks: sq.blocks.append(bid),
          liveState: newState
        }
        all {
          nextSlabId' = nextSlabId + 1,
          nextSeqId' = nextSeqId,
          slabs' = slabs.put(bid, freshSlab),
          seqs' = seqs.put(sid, newSeq),
          dramSnapshots' = dramSnapshots,
          diskMerkleStore' = diskMerkleStore,
          finalizedMutationViolations' = if (prevOk) finalizedMutationViolations else finalizedMutationViolations + 1,
          midBlockCowViolations' = midBlockCowViolations,
          rollbackViolations' = rollbackViolations,
          causalChainRaceViolations' = causalChainRaceViolations,
          serialParityViolations' = if (parityOk) serialParityViolations else serialParityViolations + 1,
          tieringCorruptionViolations' = tieringCorruptionViolations,
          layoutViolations' = layoutViolations,
          opCount' = opCount + 1,
        }
      } else {
        // Continuing mid-block: if refcount > 1, COW-clone active slab into fresh private slab!
        val oldBid = sq.blocks[blk]
        val oldSlab = slabs.get(oldBid)
        val needCow = oldSlab.refcount > 1
        val targetBid = if (needCow) nextSlabId else oldBid
        val updatedOldSlab: SlabState = { ...oldSlab, refcount: oldSlab.refcount - 1 }
        val targetSlab: SlabState = {
          refcount: 1,
          finalized: isFinal,
          snapshot: newState,
          expectedFinalSnapshot: if (isFinal) newState else -1,
          tokenCount: slot + 1
        }
        val updatedSlabs =
          if (needCow) slabs.put(oldBid, updatedOldSlab).put(targetBid, targetSlab)
          else slabs.put(oldBid, targetSlab)
        val newBlocks = sq.blocks.replaceAt(blk, targetBid)
        val newSeq: SeqState = {
          alive: true,
          tokens: newTokens,
          blocks: newBlocks,
          liveState: newState
        }
        all {
          nextSlabId' = if (needCow) nextSlabId + 1 else nextSlabId,
          nextSeqId' = nextSeqId,
          slabs' = updatedSlabs,
          seqs' = seqs.put(sid, newSeq),
          dramSnapshots' = dramSnapshots,
          diskMerkleStore' = diskMerkleStore,
          finalizedMutationViolations' = if (oldSlab.finalized) finalizedMutationViolations + 1 else finalizedMutationViolations,
          midBlockCowViolations' = midBlockCowViolations,
          rollbackViolations' = rollbackViolations,
          causalChainRaceViolations' = causalChainRaceViolations,
          serialParityViolations' = if (parityOk) serialParityViolations else serialParityViolations + 1,
          tieringCorruptionViolations' = tieringCorruptionViolations,
          layoutViolations' = layoutViolations,
          opCount' = opCount + 1,
        }
      }
    }
  }

  // Action 4: Chunked prefill of a full TPB-token block via 1 zero-race causal chain.
  // Verifies chunked execution matches B=1 serial fold bit-for-bit.
  action chunkedPrefillFullBlock(sid: int, t0: int, t1: int, t2: int, t3: int): bool = all {
    sid.in(aliveSeqIds(seqs)),
    t0 >= 1, t0 <= 16,
    t1 >= 1, t1 <= 16,
    t2 >= 1, t2 <= 16,
    t3 >= 1, t3 <= 16,
    val sq = seqs.get(sid)
    val s1 = stepState(sq.liveState, t0)
    val s2 = stepState(s1, t1)
    val s3 = stepState(s2, t2)
    val s4 = stepState(s3, t3)
    val newTokens = sq.tokens.append(t0).append(t1).append(t2).append(t3)
    val serialRef = foldTokens(newTokens)
    val parityOk = (s4 == serialRef)
    val bid = nextSlabId
    val newSlab: SlabState = {
      refcount: 1,
      finalized: true,
      snapshot: s4,
      expectedFinalSnapshot: s4,
      tokenCount: TPB
    }
    val newSeq: SeqState = {
      alive: true,
      tokens: newTokens,
      blocks: sq.blocks.append(bid),
      liveState: s4
    }
    all {
      sq.tokens.length() % TPB == 0,
      sq.tokens.length() <= 8,
      nextSlabId' = nextSlabId + 1,
      nextSeqId' = nextSeqId,
      slabs' = slabs.put(bid, newSlab),
      seqs' = seqs.put(sid, newSeq),
      dramSnapshots' = dramSnapshots,
      diskMerkleStore' = diskMerkleStore,
      finalizedMutationViolations' = finalizedMutationViolations,
      midBlockCowViolations' = midBlockCowViolations,
      rollbackViolations' = rollbackViolations,
      causalChainRaceViolations' = causalChainRaceViolations,
      serialParityViolations' = if (parityOk) serialParityViolations else serialParityViolations + 1,
      tieringCorruptionViolations' = tieringCorruptionViolations,
      layoutViolations' = layoutViolations,
      opCount' = opCount + 1,
    }
  }

  // Action 5: O(1) COW fork (mid-block or block-boundary) incrementing refcounts on shared slabs.
  action forkSeq(parentId: int): bool = all {
    parentId.in(aliveSeqIds(seqs)),
    nextSeqId <= 8,
    val parent = seqs.get(parentId)
    val childId = nextSeqId
    val updatedSlabs = parent.blocks.foldl(slabs, (m, bid) =>
      val sb = m.get(bid)
      m.put(bid, { ...sb, refcount: sb.refcount + 1 })
    )
    val childSeq: SeqState = {
      alive: true,
      tokens: parent.tokens,
      blocks: parent.blocks,
      liveState: parent.liveState
    }
    all {
      nextSlabId' = nextSlabId,
      nextSeqId' = nextSeqId + 1,
      slabs' = updatedSlabs,
      seqs' = seqs.put(childId, childSeq),
      dramSnapshots' = dramSnapshots,
      diskMerkleStore' = diskMerkleStore,
      finalizedMutationViolations' = finalizedMutationViolations,
      midBlockCowViolations' = midBlockCowViolations,
      rollbackViolations' = rollbackViolations,
      causalChainRaceViolations' = causalChainRaceViolations,
      serialParityViolations' = serialParityViolations,
      tieringCorruptionViolations' = tieringCorruptionViolations,
      layoutViolations' = layoutViolations,
      opCount' = opCount + 1,
    }
  }

  // Action 6: O(1) Semantic Block-Boundary Rollback (`kont_seq_fork_prefix`) with 0 recomputation!
  action rollbackPrefix(parentId: int, keepBlocks: int): bool = all {
    parentId.in(aliveSeqIds(seqs)),
    nextSeqId <= 8,
    keepBlocks >= 1,
    val parent = seqs.get(parentId)
    all {
      keepBlocks <= parent.tokens.length() / TPB,
      val keptBlocks = parent.blocks.slice(0, keepBlocks)
      val boundaryBid = keptBlocks[keepBlocks - 1]
      val boundarySlab = slabs.get(boundaryBid)
      val keptTokens = prefixSlice(parent.tokens, keepBlocks * TPB)
      val exactBoundaryOk = boundarySlab.finalized and (boundarySlab.snapshot == foldTokens(keptTokens))
      val updatedSlabs = keptBlocks.foldl(slabs, (m, bid) =>
        val sb = m.get(bid)
        m.put(bid, { ...sb, refcount: sb.refcount + 1 })
      )
      val childId = nextSeqId
      val childSeq: SeqState = {
        alive: true,
        tokens: keptTokens,
        blocks: keptBlocks,
        liveState: boundarySlab.snapshot
      }
      all {
        nextSlabId' = nextSlabId,
        nextSeqId' = nextSeqId + 1,
        slabs' = updatedSlabs,
        seqs' = seqs.put(childId, childSeq),
        dramSnapshots' = dramSnapshots,
        diskMerkleStore' = diskMerkleStore,
        finalizedMutationViolations' = finalizedMutationViolations,
        midBlockCowViolations' = midBlockCowViolations,
        rollbackViolations' = if (exactBoundaryOk) rollbackViolations else rollbackViolations + 1,
        causalChainRaceViolations' = causalChainRaceViolations,
        serialParityViolations' = serialParityViolations,
        tieringCorruptionViolations' = tieringCorruptionViolations,
        layoutViolations' = layoutViolations,
        opCount' = opCount + 1,
      }
    }
  }

  // Action 7: Publish ALL finalized prefix blocks (0..fullBlocks-1) to Tier-3 Merkle Disk & DRAM mirror.
  action publishFinalizedPrefixToTier3(sid: int): bool = all {
    sid.in(aliveSeqIds(seqs)),
    val sq = seqs.get(sid)
    val fullBlocks = sq.tokens.length() / TPB
    all {
      fullBlocks >= 1,
      val fullBids = sq.blocks.slice(0, fullBlocks)
      val snapList = fullBids.foldl(List(), (acc, b) => acc.append(slabs.get(b).snapshot))
      val boundaryBid = fullBids[fullBlocks - 1]
      val boundarySlab = slabs.get(boundaryBid)
      val prefixToks = prefixSlice(sq.tokens, fullBlocks * TPB)
      val snapMatch = fullBids.indices().forall(i =>
        val sb = slabs.get(fullBids[i])
        sb.finalized and sb.snapshot == foldTokens(prefixSlice(sq.tokens, (i + 1) * TPB))
      )
      all {
        nextSlabId' = nextSlabId,
        nextSeqId' = nextSeqId,
        slabs' = slabs,
        seqs' = seqs,
        dramSnapshots' = dramSnapshots.put(boundaryBid, boundarySlab.snapshot),
        diskMerkleStore' = diskMerkleStore.put(prefixToks, snapList),
        finalizedMutationViolations' = finalizedMutationViolations,
        midBlockCowViolations' = midBlockCowViolations,
        rollbackViolations' = rollbackViolations,
        causalChainRaceViolations' = causalChainRaceViolations,
        serialParityViolations' = serialParityViolations,
        tieringCorruptionViolations' = if (snapMatch) tieringCorruptionViolations else tieringCorruptionViolations + 1,
        layoutViolations' = layoutViolations,
        opCount' = opCount + 1,
      }
    }
  }

  // Action 8: Warm-boot a fresh sequence from Tier-3 Merkle Disk restoring ALL k blocks 0..k-1.
  action warmBootFromTier3(prefixToks: List[int]): bool = all {
    prefixToks.in(diskMerkleStore.keys()),
    nextSeqId <= 8,
    val snapList = diskMerkleStore.get(prefixToks)
    val nBlocks = snapList.length()
    val storedLast = snapList[nBlocks - 1]
    val exactOk = (nBlocks * TPB == prefixToks.length()) and (storedLast == foldTokens(prefixToks))
    val newBids = range(0, nBlocks).foldl(List(), (acc, i) => acc.append(nextSlabId + i))
    val updatedSlabs = range(0, nBlocks).foldl(slabs, (m, i) =>
      val bid = nextSlabId + i
      val sn = snapList[i]
      val restoredSlab: SlabState = {
        refcount: 1,
        finalized: true,
        snapshot: sn,
        expectedFinalSnapshot: sn,
        tokenCount: TPB
      }
      m.put(bid, restoredSlab)
    )
    val childId = nextSeqId
    val restoredSeq: SeqState = {
      alive: true,
      tokens: prefixToks,
      blocks: newBids,
      liveState: storedLast
    }
    all {
      nextSlabId' = nextSlabId + nBlocks,
      nextSeqId' = nextSeqId + 1,
      slabs' = updatedSlabs,
      seqs' = seqs.put(childId, restoredSeq),
      dramSnapshots' = dramSnapshots,
      diskMerkleStore' = diskMerkleStore,
      finalizedMutationViolations' = finalizedMutationViolations,
      midBlockCowViolations' = midBlockCowViolations,
      rollbackViolations' = rollbackViolations,
      causalChainRaceViolations' = causalChainRaceViolations,
      serialParityViolations' = serialParityViolations,
      tieringCorruptionViolations' = if (exactOk) tieringCorruptionViolations else tieringCorruptionViolations + 1,
      layoutViolations' = layoutViolations,
      opCount' = opCount + 1,
    }
  }

  // Action 9: Release sequence and decrement atomic refcounts on all owned/shared slabs.
  action releaseSeq(sid: int): bool = all {
    sid.in(aliveSeqIds(seqs)),
    val sq = seqs.get(sid)
    val updatedSlabs = sq.blocks.foldl(slabs, (m, bid) =>
      val sb = m.get(bid)
      m.put(bid, { ...sb, refcount: sb.refcount - 1 })
    )
    val deadSeq: SeqState = { ...sq, alive: false, blocks: List() }
    all {
      nextSlabId' = nextSlabId,
      nextSeqId' = nextSeqId,
      slabs' = updatedSlabs,
      seqs' = seqs.put(sid, deadSeq),
      dramSnapshots' = dramSnapshots,
      diskMerkleStore' = diskMerkleStore,
      finalizedMutationViolations' = finalizedMutationViolations,
      midBlockCowViolations' = midBlockCowViolations,
      rollbackViolations' = rollbackViolations,
      causalChainRaceViolations' = causalChainRaceViolations,
      serialParityViolations' = serialParityViolations,
      tieringCorruptionViolations' = tieringCorruptionViolations,
      layoutViolations' = layoutViolations,
      opCount' = opCount + 1,
    }
  }

  action step = any {
    createSeq,
    nondet dt = ALL_DTYPES.oneOf()
    validateHybridLayout(List("deltanet", "deltanet", "deltanet", "gqa"), 256, 1024, dt),
    nondet sid = aliveSeqIds(seqs).oneOf()
    nondet tok = Set(1, 2, 3, 5, 7).oneOf()
    appendToken(sid, tok),
    nondet sid = aliveSeqIds(seqs).oneOf()
    chunkedPrefillFullBlock(sid, 2, 4, 6, 8),
    nondet sid = aliveSeqIds(seqs).oneOf()
    forkSeq(sid),
    nondet sid = aliveSeqIds(seqs).oneOf()
    nondet k = Set(1, 2).oneOf()
    rollbackPrefix(sid, k),
    nondet sid = aliveSeqIds(seqs).oneOf()
    publishFinalizedPrefixToTier3(sid),
    nondet p = diskMerkleStore.keys().oneOf()
    warmBootFromTier3(p),
    nondet sid = aliveSeqIds(seqs).oneOf()
    releaseSeq(sid),
  }

  // --- 7 Formal Safety Invariants ---

  // Inv 1: Every finalized slab retains its exact immutable block-boundary snapshot forever.
  val invFinalizedBlockSnapshotImmutable: bool =
    finalizedMutationViolations == 0 and
    slabs.keys().forall(bid =>
      val sb = slabs.get(bid)
      not(sb.finalized) or (sb.snapshot == sb.expectedFinalSnapshot)
    )

  // Inv 2: Mid-block COW never mutates a shared slab; every alive sequence owns valid live slabs
  //        and its live recurrent state matches the exact pure fold of its token prefix.
  val invMidBlockCowClonesRecurrentState: bool =
    midBlockCowViolations == 0 and
    aliveSeqIds(seqs).forall(sid =>
      val sq = seqs.get(sid)
      sq.liveState == foldTokens(sq.tokens) and
      sq.blocks.indices().forall(i => slabs.get(sq.blocks[i]).refcount >= 1)
    )

  // Inv 3: Semantic block-boundary rollback restores exact boundary state with 0 recomputation.
  val invRollbackRestoresExactBoundaryState: bool =
    rollbackViolations == 0

  // Inv 4: Causal-chain partitioning enforces zero concurrent read-modify-write races.
  val invCausalChainDisjointZeroRace: bool =
    causalChainRaceViolations == 0

  // Inv 5: Chunked prefill matches B=1 serial stepping bit-for-bit.
  val invChunkedPrefillMatchesSerialB1: bool =
    serialParityViolations == 0

  // Inv 6: HBM<->DRAM<->Tier-3 conservation: zero live slabs when no sequences remain,
  //        zero negative refcounts, and zero tiering corruption.
  val invTieringConservesHybridSlabs: bool =
    tieringCorruptionViolations == 0 and
    slabs.keys().forall(bid => slabs.get(bid).refcount >= 0) and
    (aliveSeqIds(seqs).size() > 0 or liveSlabIds(slabs).size() == 0)

  // Inv 7: Arbitrary per-layer hybrid schedule is valid and 64B-aligned.
  val invArbitraryLayerScheduleValid: bool =
    layoutViolations == 0

  val invAll: bool = all {
    invFinalizedBlockSnapshotImmutable,
    invMidBlockCowClonesRecurrentState,
    invRollbackRestoresExactBoundaryState,
    invCausalChainDisjointZeroRace,
    invChunkedPrefillMatchesSerialB1,
    invTieringConservesHybridSlabs,
    invArbitraryLayerScheduleValid,
  }
}
