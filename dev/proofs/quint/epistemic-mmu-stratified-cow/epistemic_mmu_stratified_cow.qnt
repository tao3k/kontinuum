// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 0.33.0 State-Machine Model for EMMU Head-Stratified CoW GDN State
// Compression & Tenant-Isolated NEON Ghost-Resonance Scanning (REQ-EMMU-6..7).

module epistemic_mmu_stratified_cow {
  type HeadTier = str // "COW_PARENT" | "FAST_ELIDED" | "FAST_Q4" | "MID_Q8" | "SLOW_FP16"

  type HeadRec = {
    rhoMilli: int,
    deltaMilli: int,
    chunkLen: int,
    parentImmutable: bool,
    tier: HeadTier,
    bits: int,
    bytes: int
  }

  type SlotRec = {
    domain: int,
    seqVer: int,
    hamming: int
  }

  pure val HEAD_IDS: Set[int] = Set(0, 1, 2, 3)
  pure val SLOT_IDS: Set[int] = Set(0, 1, 2, 3)

  var heads: int -> HeadRec
  var slots: int -> SlotRec
  var lastRecallSlot: int
  var lastRecallDomain: int
  var lastRecallHamming: int
  var lastRecallSeqVer: int
  var recallValid: bool

  pure def tierBits(t: HeadTier): int =
    if (t == "COW_PARENT") 16
    else if (t == "FAST_ELIDED") 0
    else if (t == "FAST_Q4") 4
    else if (t == "MID_Q8") 8
    else 16

  pure def tierBytes(t: HeadTier): int =
    if (t == "COW_PARENT" or t == "FAST_ELIDED") 0
    else if (t == "FAST_Q4") 9216
    else if (t == "MID_Q8") 17408
    else 32768

  pure def classifyHead(rho: int, delta: int, clen: int, parentImm: bool): HeadTier =
    if (parentImm and delta <= 5) "COW_PARENT"
    else if (rho >= 50) "SLOW_FP16"
    else if (rho <= 10 and clen >= 256) "FAST_ELIDED"
    else if (rho <= 10) "FAST_Q4"
    else "MID_Q8"

  action init = all {
    heads' = HEAD_IDS.mapBy(h => {
      rhoMilli: 800, deltaMilli: 100, chunkLen: 256,
      parentImmutable: true, tier: "SLOW_FP16", bits: 16, bytes: 32768
    }),
    slots' = SLOT_IDS.mapBy(s => { domain: 1, seqVer: 0, hamming: 64 }),
    lastRecallSlot' = -1,
    lastRecallDomain' = 0,
    lastRecallHamming' = 128,
    lastRecallSeqVer' = 0,
    recallValid' = false
  }

  action planHead(h: int, rho: int, delta: int, clen: int, parentImm: bool): bool =
    val t = classifyHead(rho, delta, clen, parentImm)
    all {
      heads' = heads.set(h, {
        rhoMilli: rho, deltaMilli: delta, chunkLen: clen,
        parentImmutable: parentImm, tier: t,
        bits: tierBits(t), bytes: tierBytes(t)
      }),
      slots' = slots,
      lastRecallSlot' = lastRecallSlot,
      lastRecallDomain' = lastRecallDomain,
      lastRecallHamming' = lastRecallHamming,
      lastRecallSeqVer' = lastRecallSeqVer,
      recallValid' = recallValid
    }

  action publishSlot(s: int, dom: int, ham: int, dredDead: bool, writing: bool): bool =
    val sv = (if (dredDead) 2 else 0) + (if (writing) 1 else 0)
    all {
      slots' = slots.set(s, { domain: dom, seqVer: sv, hamming: ham }),
      heads' = heads,
      lastRecallSlot' = lastRecallSlot,
      lastRecallDomain' = lastRecallDomain,
      lastRecallHamming' = lastRecallHamming,
      lastRecallSeqVer' = lastRecallSeqVer,
      recallValid' = recallValid
    }

  action ghostScanRecall(s: int, reqDom: int, maxHam: int): bool =
    val rec = slots.get(s)
    val ok = reqDom > 0 and rec.domain == reqDom and (rec.seqVer % 4 == 0)
             and maxHam <= 32 and rec.hamming <= maxHam
    all {
      heads' = heads,
      slots' = slots,
      lastRecallSlot' = if (ok) s else lastRecallSlot,
      lastRecallDomain' = if (ok) reqDom else lastRecallDomain,
      lastRecallHamming' = if (ok) rec.hamming else lastRecallHamming,
      lastRecallSeqVer' = if (ok) rec.seqVer else lastRecallSeqVer,
      recallValid' = if (ok) true else recallValid
    }

  action step = any {
    nondet h = oneOf(HEAD_IDS)
    nondet rho = oneOf(Set(0, 2, 10, 25, 50, 120, 820, 999))
    nondet delta = oneOf(Set(0, 3, 5, 6, 50, 200))
    nondet clen = oneOf(Set(64, 128, 256, 512))
    nondet imm = oneOf(Set(true, false))
    planHead(h, rho, delta, clen, imm),

    nondet s = oneOf(SLOT_IDS)
    nondet dom = oneOf(Set(0, 1, 2))
    nondet ham = oneOf(Set(0, 3, 16, 32, 33, 96))
    nondet dead = oneOf(Set(true, false))
    nondet wr = oneOf(Set(true, false))
    publishSlot(s, dom, ham, dead, wr),

    nondet s = oneOf(SLOT_IDS)
    nondet reqDom = oneOf(Set(0, 1, 2))
    nondet maxHam = oneOf(Set(16, 32, 64))
    ghostScanRecall(s, reqDom, maxHam)
  }

  // --- Safety Invariants (REQ-EMMU-6 & REQ-EMMU-7) ---

  val invSlowHeadProtected = HEAD_IDS.forall(h =>
    val r = heads.get(h)
    (r.rhoMilli < 50) or (r.tier != "FAST_ELIDED" and r.bits >= 16)
  )

  val invCowRequiresImmutableParent = HEAD_IDS.forall(h =>
    val r = heads.get(h)
    (r.tier != "COW_PARENT") or (r.parentImmutable and r.deltaMilli <= 5)
  )

  val invElideRequiresLongChunk = HEAD_IDS.forall(h =>
    val r = heads.get(h)
    (r.tier != "FAST_ELIDED") or (r.rhoMilli <= 10 and r.chunkLen >= 256)
  )

  val invBytesBoundedByFp16 = HEAD_IDS.forall(h =>
    heads.get(h).bytes <= 32768
  )

  val invGhostRecallSound =
    (not(recallValid)) or
    (lastRecallDomain > 0 and (lastRecallSeqVer % 4 == 0) and lastRecallHamming <= 32)

  val invAll =
    invSlowHeadProtected and invCowRequiresImmutableParent and
    invElideRequiresLongChunk and invBytesBoundedByFp16 and invGhostRecallSound
}
