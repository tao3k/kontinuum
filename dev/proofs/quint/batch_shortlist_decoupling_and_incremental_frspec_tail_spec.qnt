// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Batch-Decoupled Coverage-Exact Target LM-Head
// Shortlist Admission & Incremental Tile-Sliced FR-Spec Tail Repacking.

module batch_shortlist_decoupling_and_incremental_frspec_tail_spec {

  pure def ceilDiv32(n: int): int = (n + 31) / 32

  pure def frspecDynamicHeadSize(kFr: int): int =
    if (kFr >= 256) kFr - (if (2048 < kFr / 8) 2048 else kFr / 8)
    else kFr

  pure def targetShortlistCoverageOk(
    certRank: int, hardEsc: bool, tempPos: bool,
    slBufValid: bool, certZeroUlp: bool, slLen: int, vocabSize: int
  ): bool =
    (certZeroUlp or (slLen * 3 >= vocabSize)) and
    certRank < 2 and
    not(hardEsc) and
    not(tempPos) and
    slBufValid and
    vocabSize > 65536 and
    slLen >= 16384 and
    slLen < vocabSize

  pure def targetBatchShortlistOk(
    batchSize: int, certRank: int, hardEsc: bool, tempPos: bool,
    slBufValid: bool, certZeroUlp: bool, slLen: int, vocabSize: int
  ): bool =
    batchSize >= 2 and
    targetShortlistCoverageOk(
      certRank, hardEsc, tempPos, slBufValid, certZeroUlp, slLen, vocabSize
    )

  pure def tailSliceValid(kFr: int, kHead: int, tailOnly: bool): bool =
    tailOnly and kHead > 0 and kHead < kFr and (kHead % 32 == 0)

  pure def sliceTnBase(kFr: int, kHead: int, tailOnly: bool): int =
    if (tailSliceValid(kFr, kHead, tailOnly)) kHead / 32 else 0

  pure def sliceGridX(kFr: int, kHead: int, tailOnly: bool): int =
    if (tailSliceValid(kFr, kHead, tailOnly)) ceilDiv32(kFr - kHead) else ceilDiv32(kFr)

  var vocabSize: int
  var kFr: int
  var kHead: int
  var slBufValid: bool
  var certRank: int
  var hardEsc: bool
  var tempPos: bool
  var lastBatch: int
  var lastShortlistUsed: bool
  var lastB1PrunerActive: bool
  var headEpoch: int
  var packedHeadEpoch: int
  var tailEpoch: int
  var packedTailEpoch: int
  var lastTnBase: int
  var lastGridX: int
  var lastTailOnly: bool
  var headOverwritesDuringTail: int

  action init = all {
    vocabSize' = 262144,
    kFr' = 88064,
    kHead' = frspecDynamicHeadSize(88064),
    slBufValid' = true,
    certRank' = 0,
    hardEsc' = false,
    tempPos' = false,
    lastBatch' = 0,
    lastShortlistUsed' = false,
    lastB1PrunerActive' = false,
    headEpoch' = 1,
    packedHeadEpoch' = 1,
    tailEpoch' = 1,
    packedTailEpoch' = 1,
    lastTnBase' = 0,
    lastGridX' = ceilDiv32(88064),
    lastTailOnly' = false,
    headOverwritesDuringTail' = 0,
  }

  action stepConfig = {
    nondet cr = oneOf(Set(0, 1, 2))
    nondet esc = oneOf(Set(false, true))
    nondet tmp = oneOf(Set(false, true))
    nondet k = oneOf(Set(49152, 81920, 88064, 98304))
    all {
      certRank' = cr,
      hardEsc' = esc,
      tempPos' = tmp,
      kFr' = k,
      kHead' = frspecDynamicHeadSize(k),
      vocabSize' = vocabSize,
      slBufValid' = slBufValid,
      lastBatch' = 0,
      lastShortlistUsed' = false,
      lastB1PrunerActive' = false,
      headEpoch' = headEpoch + 1,
      packedHeadEpoch' = headEpoch + 1,
      tailEpoch' = tailEpoch + 1,
      packedTailEpoch' = tailEpoch + 1,
      lastTnBase' = 0,
      lastGridX' = ceilDiv32(k),
      lastTailOnly' = false,
      headOverwritesDuringTail' = headOverwritesDuringTail,
    }
  }

  action stepVerifyWave = {
    nondet b = oneOf(Set(1, 2, 4, 8, 16))
    val useSl = targetBatchShortlistOk(b, certRank, hardEsc, tempPos, slBufValid, false, kFr, vocabSize)
    val b1Prn = (b == 1) and not(useSl)
    all {
      lastBatch' = b,
      lastShortlistUsed' = useSl,
      lastB1PrunerActive' = b1Prn,
      vocabSize' = vocabSize,
      kFr' = kFr,
      kHead' = kHead,
      slBufValid' = slBufValid,
      certRank' = certRank,
      hardEsc' = hardEsc,
      tempPos' = tempPos,
      headEpoch' = headEpoch,
      packedHeadEpoch' = packedHeadEpoch,
      tailEpoch' = tailEpoch,
      packedTailEpoch' = packedTailEpoch,
      lastTnBase' = lastTnBase,
      lastGridX' = lastGridX,
      lastTailOnly' = lastTailOnly,
      headOverwritesDuringTail' = headOverwritesDuringTail,
    }
  }

  action stepTailPinAndRepack = {
    val tb = sliceTnBase(kFr, kHead, true)
    val gx = sliceGridX(kFr, kHead, true)
    val touchesHead = (tb * 32 < kHead)
    all {
      tailEpoch' = tailEpoch + 1,
      packedTailEpoch' = tailEpoch + 1,
      lastTnBase' = tb,
      lastGridX' = gx,
      lastTailOnly' = true,
      headOverwritesDuringTail' = if (touchesHead) headOverwritesDuringTail + 1 else headOverwritesDuringTail,
      vocabSize' = vocabSize,
      kFr' = kFr,
      kHead' = kHead,
      slBufValid' = slBufValid,
      certRank' = certRank,
      hardEsc' = hardEsc,
      tempPos' = tempPos,
      lastBatch' = 0,
      lastShortlistUsed' = false,
      lastB1PrunerActive' = false,
      headEpoch' = headEpoch,
      packedHeadEpoch' = packedHeadEpoch,
    }
  }

  action step = any {
    stepConfig,
    stepVerifyWave,
    stepTailPinAndRepack,
  }

  // Inv 1: B=1 NEVER activates shortlist and ALWAYS preserves the exact bitplane pruner
  val invB1NeverShortlist = (lastBatch == 1) implies (not(lastShortlistUsed) and lastB1PrunerActive)

  // Inv 2: ZeroUlpExact, hard-escape, or stochastic temp NEVER activates shortlist
  val invExactGuard = (certRank >= 2 or hardEsc or tempPos) implies not(lastShortlistUsed)

  // Inv 3: Admitted shortlist ALWAYS guarantees >= 1/3 vocab coverage and B >= 2
  val invCoverageBound = lastShortlistUsed implies (lastBatch >= 2 and kFr * 3 >= vocabSize)

  // Inv 4: Tail-only repack NEVER overwrites head tiles [0 .. kHead)
  val invHeadImmutability = headOverwritesDuringTail == 0

  // Inv 5: Every pack slice covers all rows through kFr
  val invFullTailCoverage = (lastTnBase + lastGridX) * 32 >= kFr

  // Inv 6: Tail-only repack dispatches strictly fewer tiles than full pack
  val invTailStrictReduction = lastTailOnly implies (lastGridX < ceilDiv32(kFr))

  // Inv 7: Head and tail packed epochs stay coherent with host IDs
  val invPackedCoherence = (packedHeadEpoch == headEpoch) and (packedTailEpoch == tailEpoch)

  val allInvariants =
    invB1NeverShortlist and invExactGuard and invCoverageBound and
    invHeadImmutability and invFullTailCoverage and invTailStrictReduction and
    invPackedCoherence
}
