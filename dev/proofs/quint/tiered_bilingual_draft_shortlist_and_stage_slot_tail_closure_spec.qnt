// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State-Machine Model for:
//   1. Tiered Bilingual Prefix Shortlist Layout + Decoupled `K_draft = 32768` vs `K_target = 88064`
//      with guaranteed multi-char CJK core coverage and duplicate-free swap/fresh tail pinning
//   2. Complete `stage-slot = 0 -> 1` Dyadic Prefill Tail Closure (`B in {1,2,4,8}, lm=true`)

module tiered_bilingual_draft_shortlist_and_stage_slot_tail_closure_spec {
  pure val DYADIC_TAIL_WIDTHS: Set[int] = Set(1, 2, 4, 8, 16, 32, 64)
  pure val STAGE_SLOTS: Set[int] = Set(0, 1)

  pure def alignDown64(n: int): int = (n / 64) * 64

  pure def clampInt(x: int, lo: int, hi: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def dflashDraftFrspecK(kTarget: int, vocabSize: int, draftCap: int): int =
    val effCap = alignDown64(clampInt(draftCap, 16384, 32768))
    val bt = if (kTarget < vocabSize) kTarget else vocabSize
    val at = alignDown64(bt)
    if (at < 256) (if (bt < effCap) bt else effCap)
    else if (at <= effCap) at
    else effCap

  pure def targetCoverageExact(kTarget: int, vocabSize: int): bool =
    vocabSize > 65536 and kTarget >= 16384 and kTarget < vocabSize and 3 * kTarget >= vocabSize

  pure def tieredCjkMultiCount(kHeadDraft: int, fixed: int, ncN: int): int =
    val avail = kHeadDraft - fixed
    val want = (avail * 40) / 100
    if (ncN < want) ncN else want

  pure def isDyadicSmallTail(bw: int): bool =
    bw == 1 or bw == 2 or bw == 4 or bw == 8

  pure def inramStageSlotCloneEligible(runLm: bool, bw: int, slActive: bool): bool =
    not(runLm) or bw >= 16 or (isDyadicSmallTail(bw) and not(slActive))

  // Compact isomorphic shortlist model:
  //   0: ascii core, 1: cjk-multi core (BOTH inside Tier-0 draft prefix `[0..kHeadDraft)`!)
  //   2..3: draft dynamic tail `[kHeadDraft..kDraft)`
  //   4..7: target-only suffix `[kDraft..kTarget)`
  var vocabSize: int
  var kTarget: int
  var kDraft: int
  var draftLmWidth: int
  var tier0CjkMulti: int
  var ids: int -> int
  var slot0Keys: Set[(int, bool, bool)] // (bw, runLm, slActive)
  var slot1Keys: Set[(int, bool, bool)]
  var cloneDone: bool
  var prefillTailMisses: int

  pure def allDistinct(m: int -> int): bool =
    0.to(7).forall(i => 0.to(7).forall(j => (i == j) or (m.get(i) != m.get(j))))

  action init = all {
    vocabSize' = 262144,
    kTarget' = 88064,
    kDraft' = dflashDraftFrspecK(88064, 262144, 32768),
    draftLmWidth' = dflashDraftFrspecK(88064, 262144, 32768),
    tier0CjkMulti' = tieredCjkMultiCount(30720, 4362, 27000),
    ids' = Map(0 -> 10, 1 -> 5000, 2 -> 12, 3 -> 13, 4 -> 14, 5 -> 5001, 6 -> 16, 7 -> 17),
    slot0Keys' = tuples(DYADIC_TAIL_WIDTHS, Set(false, true), Set(false))
      .union(tuples(Set(1, 2, 4, 8), Set(true), Set(true))),
    slot1Keys' = Set(),
    cloneDone' = false,
    prefillTailMisses' = 0,
  }

  action runStageSlotClone = {
    val cloned = slot0Keys.filter(k => inramStageSlotCloneEligible(k._2, k._1, k._3))
    all {
      not(cloneDone),
      slot1Keys' = cloned,
      cloneDone' = true,
      vocabSize' = vocabSize,
      kTarget' = kTarget,
      kDraft' = kDraft,
      draftLmWidth' = draftLmWidth,
      tier0CjkMulti' = tier0CjkMulti,
      ids' = ids,
      slot0Keys' = slot0Keys,
      prefillTailMisses' = prefillTailMisses,
    }
  }

  // Execute a live dyadic prefill chunk (interior lm=false OR final tail lm=true on slot 0 or 1).
  action livePrefillChunk = {
    nondet bw = oneOf(DYADIC_TAIL_WIDTHS)
    nondet runLm = oneOf(Set(false, true))
    nondet sslot = oneOf(STAGE_SLOTS)
    val key = (bw, runLm, false)
    val hit = if (sslot == 0) slot0Keys.contains(key) else slot1Keys.contains(key)
    all {
      cloneDone,
      prefillTailMisses' = if (hit) prefillTailMisses else prefillTailMisses + 1,
      draftLmWidth' = kDraft,
      vocabSize' = vocabSize,
      kTarget' = kTarget,
      kDraft' = kDraft,
      tier0CjkMulti' = tier0CjkMulti,
      ids' = ids,
      slot0Keys' = slot0Keys,
      slot1Keys' = slot1Keys,
      cloneDone' = cloneDone,
    }
  }

  // Duplicate-free swap pin from target suffix into draft dynamic tail.
  action pinFromTargetSuffix = {
    nondet slot = oneOf(Set(2, 3))
    nondet sufIdx = oneOf(Set(4, 5, 6, 7))
    val tk = ids.get(sufIdx)
    val old = ids.get(slot)
    all {
      ids' = ids.set(slot, tk).set(sufIdx, old),
      vocabSize' = vocabSize,
      kTarget' = kTarget,
      kDraft' = kDraft,
      draftLmWidth' = draftLmWidth,
      tier0CjkMulti' = tier0CjkMulti,
      slot0Keys' = slot0Keys,
      slot1Keys' = slot1Keys,
      cloneDone' = cloneDone,
      prefillTailMisses' = prefillTailMisses,
    }
  }

  // Fresh OOV pin into draft dynamic tail.
  action pinFreshOov = {
    nondet slot = oneOf(Set(2, 3))
    nondet tk = oneOf(Set(9001, 9002, 9003, 9004, 9005))
    all {
      not(0.to(7).exists(i => ids.get(i) == tk)),
      ids' = ids.set(slot, tk),
      vocabSize' = vocabSize,
      kTarget' = kTarget,
      kDraft' = kDraft,
      draftLmWidth' = draftLmWidth,
      tier0CjkMulti' = tier0CjkMulti,
      slot0Keys' = slot0Keys,
      slot1Keys' = slot1Keys,
      cloneDone' = cloneDone,
      prefillTailMisses' = prefillTailMisses,
    }
  }

  action step = any {
    runStageSlotClone,
    livePrefillChunk,
    pinFromTargetSuffix,
    pinFreshOov,
  }

  val invDraftCapacityAndCoverage =
    kDraft >= 256 and kDraft <= kTarget and (kDraft % 64 == 0) and
    kDraft == 32768 and draftLmWidth == 32768 and
    targetCoverageExact(kTarget, vocabSize)

  val invBilingualCjkMultiCorePreserved =
    tier0CjkMulti >= 10000 and ids.get(1) == 5000

  val invTargetShortlistDistinct =
    allDistinct(ids)

  val invZeroPrefillTailMisses =
    prefillTailMisses == 0

  val invShortlistDecodeNotClonedToSlot1 =
    not(slot1Keys.exists(k => k._3))

  val invAll =
    invDraftCapacityAndCoverage and
    invBilingualCjkMultiCorePreserved and
    invTargetShortlistDistinct and
    invZeroPrefillTailMisses and
    invShortlistDecodeNotClonedToSlot1
}
