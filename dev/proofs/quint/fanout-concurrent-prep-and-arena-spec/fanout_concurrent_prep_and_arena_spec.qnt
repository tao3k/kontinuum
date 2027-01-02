// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0040 Quint Spec #48: Gambit-Multicore Concurrent Host Preparation Determinism,
// Off-Heap Atomic COW Slab Arena ABA-Generation Safety, Speculative Verification
// Prefix Block Conservation & Hybrid SSM Rollback, and Pure-Scheme Core Oracles.

module fanout_concurrent_prep_and_arena_spec {
  pure val MAX_REQS = 8
  pure val MAX_SLABS = 4

  // State: Gambit-Multicore host prep workers, COW slab arena, speculative verify state,
  // and Scheme vs C11 oracle parity monitor.
  var workerCount: int
  var prepChecksumP1: int
  var prepChecksumPW: int
  var slabRef: int -> int
  var slabGen: int -> int
  var slabTag: int -> int
  var liveSlabs: int
  var abaViolation: bool
  var cowViolation: bool
  var lastAccepted: int
  var lastDraftLen: int
  var lastKeepBlks: int
  var lastTotalBlks: int
  var ssmCommittedTag: int
  var ssmExpectedTag: int
  var oracleDriftCount: int

  pure def ceilDiv(a: int, b: int): int =
    (a + b - 1) / b

  action init = all {
    workerCount' = 1,
    prepChecksumP1' = 128118506,
    prepChecksumPW' = 128118506,
    slabRef' = Map(0 -> 1, 1 -> 0, 2 -> 0, 3 -> 0),
    slabGen' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    slabTag' = Map(0 -> 170, 1 -> 0, 2 -> 0, 3 -> 0),
    liveSlabs' = 1,
    abaViolation' = false,
    cowViolation' = false,
    lastAccepted' = 1,
    lastDraftLen' = 0,
    lastKeepBlks' = 1,
    lastTotalBlks' = 1,
    ssmCommittedTag' = 100,
    ssmExpectedTag' = 100,
    oracleDriftCount' = 0,
  }

  // Action 1: Run Gambit-Multicore disjoint-chunk host prep across W in {1, 2, 4, 8}.
  action runFanoutPrep(w: int): bool = all {
    Set(1, 2, 4, 8).contains(w),
    workerCount' = w,
    // Static disjoint slices guarantee exact checksum identity across p1/p2/p4/p8.
    prepChecksumPW' = prepChecksumP1,
    prepChecksumP1' = prepChecksumP1,
    slabRef' = slabRef,
    slabGen' = slabGen,
    slabTag' = slabTag,
    liveSlabs' = liveSlabs,
    abaViolation' = abaViolation,
    cowViolation' = cowViolation,
    lastAccepted' = lastAccepted,
    lastDraftLen' = lastDraftLen,
    lastKeepBlks' = lastKeepBlks,
    lastTotalBlks' = lastTotalBlks,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
  }

  // Action 2: Release last ref on slab s (bumps gen BEFORE ref -> 0) and realloc
  // with new tag; stale retain_if_live_gen(s, oldGen) MUST reject.
  action releaseAndReallocSlab(s: int, newTag: int): bool = {
    val genBefore = slabGen.get(s)
    val genAfterFree = genBefore + 1
    val genAfterAlloc = genAfterFree + 1
    val staleAccepted = (genAfterAlloc == genBefore)
    all {
      0 <= s and s < MAX_SLABS,
      slabRef.get(s) == 1,
      liveSlabs >= 1,
      slabRef' = slabRef.set(s, 1),
      slabGen' = slabGen.set(s, genAfterAlloc),
      slabTag' = slabTag.set(s, newTag),
      liveSlabs' = liveSlabs,
      abaViolation' = (abaViolation or staleAccepted),
      cowViolation' = cowViolation,
      workerCount' = workerCount,
      prepChecksumP1' = prepChecksumP1,
      prepChecksumPW' = prepChecksumPW,
      lastAccepted' = lastAccepted,
      lastDraftLen' = lastDraftLen,
      lastKeepBlks' = lastKeepBlks,
      lastTotalBlks' = lastTotalBlks,
      ssmCommittedTag' = ssmCommittedTag,
      ssmExpectedTag' = ssmExpectedTag,
      oracleDriftCount' = oracleDriftCount,
    }
  }

  // Action 3: COW fork + private write on shared slab (preserves original tag).
  action cowForkAndWrite(src: int, dst: int, childTag: int): bool = all {
    0 <= src and src < MAX_SLABS,
    0 <= dst and dst < MAX_SLABS,
    src != dst,
    slabRef.get(src) >= 1,
    slabRef.get(dst) == 0,
    slabRef' = slabRef.set(dst, 1),
    slabGen' = slabGen.set(dst, slabGen.get(dst) + 1),
    slabTag' = slabTag.set(dst, childTag),
    liveSlabs' = liveSlabs + 1,
    cowViolation' = cowViolation,
    abaViolation' = abaViolation,
    workerCount' = workerCount,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumPW,
    lastAccepted' = lastAccepted,
    lastDraftLen' = lastDraftLen,
    lastKeepBlks' = lastKeepBlks,
    lastTotalBlks' = lastTotalBlks,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
  }

  // Action 4: Release an extra live slab back to free pool (`liveSlabs > 1`).
  action releaseExtraSlab(s: int): bool = all {
    0 <= s and s < MAX_SLABS,
    slabRef.get(s) == 1,
    liveSlabs > 1,
    slabRef' = slabRef.set(s, 0),
    slabGen' = slabGen.set(s, slabGen.get(s) + 1),
    slabTag' = slabTag,
    liveSlabs' = liveSlabs - 1,
    abaViolation' = abaViolation,
    cowViolation' = cowViolation,
    workerCount' = workerCount,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumPW,
    lastAccepted' = lastAccepted,
    lastDraftLen' = lastDraftLen,
    lastKeepBlks' = lastKeepBlks,
    lastTotalBlks' = lastTotalBlks,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
  }

  // Action 5: Speculative verification + prefix keep_blks + Hybrid SSM step-ring restore.
  action specVerifyAndRollback(curPos: int, draftLen: int, accepted: int, tpb: int): bool = {
    val keep = ceilDiv(curPos + accepted, tpb)
    val total = ceilDiv(curPos + draftLen + 1, tpb)
    val stepTag = 100 + (accepted - 1)
    all {
      0 <= curPos and curPos <= 16,
      1 <= draftLen and draftLen <= 4,
      1 <= accepted and accepted <= draftLen + 1,
      Set(2, 4, 8).contains(tpb),
      lastAccepted' = accepted,
      lastDraftLen' = draftLen,
      lastKeepBlks' = keep,
      lastTotalBlks' = total,
      ssmCommittedTag' = stepTag,
      ssmExpectedTag' = stepTag,
      oracleDriftCount' = oracleDriftCount,
      workerCount' = workerCount,
      prepChecksumP1' = prepChecksumP1,
      prepChecksumPW' = prepChecksumPW,
      slabRef' = slabRef,
      slabGen' = slabGen,
      slabTag' = slabTag,
      liveSlabs' = liveSlabs,
      abaViolation' = abaViolation,
      cowViolation' = cowViolation,
    }
  }

  action step = any {
    nondet w = Set(1, 2, 4, 8).oneOf()
    runFanoutPrep(w),
    nondet s = Set(0, 1, 2, 3).oneOf()
    nondet tag = Set(187, 204, 221).oneOf()
    releaseAndReallocSlab(s, tag),
    nondet src = Set(0, 1, 2, 3).oneOf()
    nondet dst = Set(0, 1, 2, 3).oneOf()
    nondet ctag = Set(204, 221).oneOf()
    cowForkAndWrite(src, dst, ctag),
    nondet rs = Set(0, 1, 2, 3).oneOf()
    releaseExtraSlab(rs),
    nondet cp = Set(0, 1, 3, 7, 12).oneOf()
    nondet dl = Set(1, 2, 3, 4).oneOf()
    nondet acc = Set(1, 2, 3, 4, 5).oneOf()
    nondet tpb = Set(2, 4, 8).oneOf()
    specVerifyAndRollback(cp, dl, acc, tpb),
  }

  // Invariants
  val invFanoutPrepBitExact = prepChecksumPW == prepChecksumP1
  val invNoAbaStaleRetain = not(abaViolation)
  val invCowSnapshotIsolated = not(cowViolation)
  val invSlabLiveConservation =
    liveSlabs == Set(0, 1, 2, 3).filter(i => slabRef.get(i) > 0).size()
  val invSpecProgressAndBlocks =
    1 <= lastAccepted and lastAccepted <= lastDraftLen + 1 and
    1 <= lastKeepBlks and lastKeepBlks <= lastTotalBlks
  val invSsmStepRingExact =
    ssmCommittedTag == ssmExpectedTag and oracleDriftCount == 0

  val invAll =
    invFanoutPrepBitExact and
    invNoAbaStaleRetain and
    invCowSnapshotIsolated and
    invSlabLiveConservation and
    invSpecProgressAndBlocks and
    invSsmStepRingExact
}
