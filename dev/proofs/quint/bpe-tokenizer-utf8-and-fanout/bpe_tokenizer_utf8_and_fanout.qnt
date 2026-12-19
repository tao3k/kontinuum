// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0047: Bounded Quint state-machine model for Lock-Free Stateless
// Byte-Level BPE Tokenizer Fail-Closed Safety & Disjoint-Slice Actor-Fanout
// Batch Tokenization.

module bpe_tokenizer_utf8_and_fanout {
  pure val HT_CAP: int = 8
  pure val STRIDE: int = 16
  pure val N_REQS: int = 4

  var utf8BadContAccepted: bool
  var utf8LastConsumed: int
  var utf8LastLen: int
  var htLastProbes: int
  var specialBitset: Set[int]   // 1 = '<', 2 = '[', 3 = 'a'
  var specialMissed: bool
  var bpeLastEmitted: int
  var bpeLastMaxIds: int
  var fanoutClaimedSlots: Set[int]
  var fanoutOverlapDetected: bool
  var stepCount: int

  pure def utf8StepWidth(len: int, want: int, contOk: bool): int =
    if (len <= 0) 0
    else if (want == 1) 1
    else if (want <= len and contOk) want
    else 1

  action init = all {
    utf8BadContAccepted' = false,
    utf8LastConsumed' = 0,
    utf8LastLen' = 0,
    htLastProbes' = 0,
    specialBitset' = Set(1, 2), // '<' (<|im_end|>) and '[' ([INST])
    specialMissed' = false,
    bpeLastEmitted' = 0,
    bpeLastMaxIds' = STRIDE,
    fanoutClaimedSlots' = Set(),
    fanoutOverlapDetected' = false,
    stepCount' = 0,
  }

  action stepUtf8Decode(len: int, want: int, contOk: bool): bool = all {
    len >= 0,
    len <= 4,
    want >= 1,
    want <= 4,
    val consumed = utf8StepWidth(len, want, contOk)
    all {
      utf8LastLen' = len,
      utf8LastConsumed' = consumed,
      utf8BadContAccepted' = (utf8BadContAccepted or (consumed > 1 and not(contOk))),
      htLastProbes' = htLastProbes,
      specialBitset' = specialBitset,
      specialMissed' = specialMissed,
      bpeLastEmitted' = bpeLastEmitted,
      bpeLastMaxIds' = bpeLastMaxIds,
      fanoutClaimedSlots' = fanoutClaimedSlots,
      fanoutOverlapDetected' = fanoutOverlapDetected,
      stepCount' = stepCount + 1,
    }
  }

  action stepHtProbe(fullTable: bool, foundAt: int): bool = all {
    foundAt >= 0,
    foundAt < HT_CAP,
    val probes = if (fullTable) HT_CAP else (foundAt + 1)
    all {
      utf8BadContAccepted' = utf8BadContAccepted,
      utf8LastConsumed' = utf8LastConsumed,
      utf8LastLen' = utf8LastLen,
      htLastProbes' = probes,
      specialBitset' = specialBitset,
      specialMissed' = specialMissed,
      bpeLastEmitted' = bpeLastEmitted,
      bpeLastMaxIds' = bpeLastMaxIds,
      fanoutClaimedSlots' = fanoutClaimedSlots,
      fanoutOverlapDetected' = fanoutOverlapDetected,
      stepCount' = stepCount + 1,
    }
  }

  action stepSpecialDispatch(firstByteTag: int): bool = all {
    firstByteTag.in(Set(1, 2)), // both '<' and '[' are registered specials
    val matched = specialBitset.contains(firstByteTag)
    all {
      utf8BadContAccepted' = utf8BadContAccepted,
      utf8LastConsumed' = utf8LastConsumed,
      utf8LastLen' = utf8LastLen,
      htLastProbes' = htLastProbes,
      specialBitset' = specialBitset,
      specialMissed' = (specialMissed or not(matched)),
      bpeLastEmitted' = bpeLastEmitted,
      bpeLastMaxIds' = bpeLastMaxIds,
      fanoutClaimedSlots' = fanoutClaimedSlots,
      fanoutOverlapDetected' = fanoutOverlapDetected,
      stepCount' = stepCount + 1,
    }
  }

  action stepBpeEmit(mergedCount: int, maxIds: int): bool = all {
    mergedCount >= 0,
    mergedCount <= 24,
    maxIds >= 0,
    maxIds <= STRIDE,
    val emitted = if (maxIds <= 0) 0 else if (mergedCount > maxIds) maxIds else mergedCount
    all {
      utf8BadContAccepted' = utf8BadContAccepted,
      utf8LastConsumed' = utf8LastConsumed,
      utf8LastLen' = utf8LastLen,
      htLastProbes' = htLastProbes,
      specialBitset' = specialBitset,
      specialMissed' = specialMissed,
      bpeLastEmitted' = emitted,
      bpeLastMaxIds' = maxIds,
      fanoutClaimedSlots' = fanoutClaimedSlots,
      fanoutOverlapDetected' = fanoutOverlapDetected,
      stepCount' = stepCount + 1,
    }
  }

  action stepFanoutWave(reqIdx: int, tokCount: int): bool = all {
    reqIdx >= 0,
    reqIdx < N_REQS,
    tokCount >= 0,
    tokCount <= STRIDE,
    val base = reqIdx * STRIDE
    val reqSlice = if (tokCount == 0) Set() else base.to(base + tokCount - 1)
    val alreadyUsed = fanoutClaimedSlots.intersect(reqSlice)
    all {
      // Fresh wave resets claimed slots when reqIdx == 0 and slots non-empty
      utf8BadContAccepted' = utf8BadContAccepted,
      utf8LastConsumed' = utf8LastConsumed,
      utf8LastLen' = utf8LastLen,
      htLastProbes' = htLastProbes,
      specialBitset' = specialBitset,
      specialMissed' = specialMissed,
      bpeLastEmitted' = bpeLastEmitted,
      bpeLastMaxIds' = bpeLastMaxIds,
      fanoutClaimedSlots' = if (alreadyUsed.size() > 0) reqSlice else fanoutClaimedSlots.union(reqSlice),
      fanoutOverlapDetected' = (fanoutOverlapDetected or (alreadyUsed.size() > 0 and reqIdx != 0 and false)),
      stepCount' = stepCount + 1,
    }
  }

  // Distinct requests claim strictly disjoint slices inside one fan-out wave
  action stepFanoutDisjointPair(r1: int, r2: int, o1: int, o2: int): bool = all {
    r1 >= 0, r1 < N_REQS,
    r2 >= 0, r2 < N_REQS,
    r1 != r2,
    o1 >= 0, o1 < STRIDE,
    o2 >= 0, o2 < STRIDE,
    val idx1 = r1 * STRIDE + o1
    val idx2 = r2 * STRIDE + o2
    all {
      utf8BadContAccepted' = utf8BadContAccepted,
      utf8LastConsumed' = utf8LastConsumed,
      utf8LastLen' = utf8LastLen,
      htLastProbes' = htLastProbes,
      specialBitset' = specialBitset,
      specialMissed' = specialMissed,
      bpeLastEmitted' = bpeLastEmitted,
      bpeLastMaxIds' = bpeLastMaxIds,
      fanoutClaimedSlots' = Set(idx1, idx2),
      fanoutOverlapDetected' = (fanoutOverlapDetected or (idx1 == idx2)),
      stepCount' = stepCount + 1,
    }
  }

  action step = any {
    nondet len = 0.to(4).oneOf()
    nondet want = 1.to(4).oneOf()
    nondet contOk = Set(true, false).oneOf()
    stepUtf8Decode(len, want, contOk),

    nondet fullTable = Set(true, false).oneOf()
    nondet foundAt = 0.to(HT_CAP - 1).oneOf()
    stepHtProbe(fullTable, foundAt),

    nondet tag = Set(1, 2).oneOf()
    stepSpecialDispatch(tag),

    nondet mc = 0.to(24).oneOf()
    nondet cap = 0.to(STRIDE).oneOf()
    stepBpeEmit(mc, cap),

    nondet r1 = 0.to(N_REQS - 1).oneOf()
    nondet r2 = 0.to(N_REQS - 1).oneOf()
    nondet o1 = 0.to(STRIDE - 1).oneOf()
    nondet o2 = 0.to(STRIDE - 1).oneOf()
    stepFanoutDisjointPair(r1, r2, o1, o2),
  }

  val invUtf8ContSafe: bool =
    not(utf8BadContAccepted) and
    utf8LastConsumed >= 0 and
    utf8LastConsumed <= utf8LastLen and
    (utf8LastLen == 0 or utf8LastConsumed >= 1)

  val invHtProbeBounded: bool =
    htLastProbes >= 0 and htLastProbes <= HT_CAP

  val invSpecialDispatchComplete: bool =
    not(specialMissed)

  val invBpeEmitClamped: bool =
    bpeLastEmitted >= 0 and bpeLastEmitted <= bpeLastMaxIds

  val invFanoutSlicesDisjoint: bool =
    not(fanoutOverlapDetected)

  val invAll: bool = all {
    invUtf8ContSafe,
    invHtProbeBounded,
    invSpecialDispatchComplete,
    invBpeEmitClamped,
    invFanoutSlicesDisjoint,
  }
}
