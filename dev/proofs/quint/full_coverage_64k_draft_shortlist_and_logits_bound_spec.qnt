// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Specification for:
//   1. 64K Bilingual Draft Shortlist Capacity & Exact 32-Split Hardware Top-K
//   2. Zero-Overshoot Logits Buffer Sizing Across Block-Size Transitions
//   3. 512 MiB UMA Context-Preserving Adaptive Envelope & Tail-Pinning Safety

module full_coverage_64k_draft_shortlist_and_logits_bound_spec {

  pure def clampInt(x: int, lo: int, hi: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def ceilDiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def dflashDraftFrspecK(kTarget: int, vocabSize: int, draftCap: int): int =
    val clamped = clampInt(draftCap, 16384, 65536)
    val effCap = (clamped / 64) * 64
    val bounded = if (kTarget < vocabSize) kTarget else vocabSize
    val aligned = (bounded / 64) * 64
    if (aligned < 256) (if (bounded < effCap) bounded else effCap)
    else if (aligned <= effCap) aligned
    else effCap

  pure def topkRawSplits(kFr: int): int =
    ceilDiv(if (kFr < 1) 1 else kFr, 2048)

  pure def frspecHead(kFr: int): int =
    val tailLen = if (2048 < kFr / 8) 2048 else kFr / 8
    if (kFr >= 256) kFr - tailLen else kFr

  pure def frspecPackedMib(kFr: int, hiddenDim: int): int =
    ceilDiv(ceilDiv(kFr, 32) * (hiddenDim / 64) * 1152, 1048576)

  pure def frspecAdaptiveK(vocabSize: int, reqK: int, ramLimMb: int, baseMb: int, hiddenDim: int): int =
    val raw0 = (reqK / 64) * 64
    val raw1 = if (raw0 < 256) 256 else raw0
    val raw2 = if (raw1 > 131072) 131072 else raw1
    val rawCap = if (raw2 < vocabSize) raw2 else vocabSize
    val alignedCap = (rawCap / 64) * 64
    if (hiddenDim < 64 or ramLimMb <= baseMb)
      if (alignedCap < 256) alignedCap else 256
    else
      val availBytes = (ramLimMb - baseMb) * 1048576
      val rowPairBytes = (hiddenDim / 64) * 1152 * 2
      if (rowPairBytes <= 0) alignedCap
      else
        val fitK = (availBytes / rowPairBytes) * 64
        val eff0 = if (fitK > 131072) 131072 else fitK
        val eff = if (alignedCap < eff0) alignedCap else eff0
        if (eff >= 256) eff else (if (alignedCap < 256) alignedCap else 256)

  pure def effectiveMaxCtx(reqMaxCtx: int, ramLimMb: int, baseNoKvMb: int, kvBpt: int, frReqMb: int): int =
    val b0 = if (reqMaxCtx > 4096) 4096 else reqMaxCtx
    val base = if (b0 < 64) 64 else b0
    val kv4096 = ceilDiv(4096 * kvBpt, 1048576)
    val kv2048 = ceilDiv(2048 * kvBpt, 1048576)
    if (kvBpt <= 0) base
    else if (baseNoKvMb + kv4096 + frReqMb <= ramLimMb) (if (base > 4096) base else 4096)
    else if (baseNoKvMb + kv2048 + frReqMb <= ramLimMb) (if (base > 2048) base else 2048)
    else base

  var vocabSize: int
  var kTarget: int
  var draftCap: int
  var ramLimMb: int
  var maxBd: int
  var activeBd: int
  var allocKfr: int
  var effKfr: int
  var effMaxCtx: int
  var kHead: int
  var ramUsedMb: int
  var logitsAllocBytes: int
  var logitsUsedBytes: int
  var tailPinnedCount: int

  action init = all {
    vocabSize' = 262144,
    kTarget' = 88064,
    draftCap' = 65536,
    ramLimMb' = 512,
    maxBd' = 16,
    activeBd' = 8,
    allocKfr' = 65536,
    effKfr' = 65536,
    effMaxCtx' = 4096,
    kHead' = 63488,
    ramUsedMb' = 447,
    logitsAllocBytes' = 16 * 65536 * 4,
    logitsUsedBytes' = 8 * 65536 * 4,
    tailPinnedCount' = 0,
  }

  action reconfigurePolicy = {
    nondet newCap = oneOf(Set(16384, 32768, 49152, 65536))
    nondet newRam = oneOf(Set(384, 448, 512, 640))
    nondet newKtgt = oneOf(Set(32768, 65536, 88064))
    val k0 = dflashDraftFrspecK(newKtgt, vocabSize, newCap)
    val frReq = frspecPackedMib(k0, 2816)
    val mctx = effectiveMaxCtx(2048, newRam, 268, 20480, frReq)
    val kvMb = ceilDiv(mctx * 20480, 1048576)
    val baseMb = 268 + kvMb
    val kAdapt = frspecAdaptiveK(vocabSize, k0, newRam, baseMb, 2816)
    val kEff = if (kAdapt < k0) kAdapt else k0
    val frAct = frspecPackedMib(kEff, 2816)
    all {
      vocabSize' = vocabSize,
      kTarget' = newKtgt,
      draftCap' = newCap,
      ramLimMb' = newRam,
      maxBd' = maxBd,
      activeBd' = 8,
      allocKfr' = k0,
      effKfr' = kEff,
      effMaxCtx' = mctx,
      kHead' = frspecHead(kEff),
      ramUsedMb' = baseMb + frAct,
      logitsAllocBytes' = maxBd * k0 * 4,
      logitsUsedBytes' = 8 * kEff * 4,
      tailPinnedCount' = 0,
    }
  }

  action runDiffusionWave = {
    nondet bd = oneOf(Set(4, 8, 16))
    all {
      vocabSize' = vocabSize,
      kTarget' = kTarget,
      draftCap' = draftCap,
      ramLimMb' = ramLimMb,
      maxBd' = maxBd,
      activeBd' = bd,
      allocKfr' = allocKfr,
      effKfr' = effKfr,
      effMaxCtx' = effMaxCtx,
      kHead' = kHead,
      ramUsedMb' = ramUsedMb,
      logitsAllocBytes' = logitsAllocBytes,
      logitsUsedBytes' = bd * effKfr * 4,
      tailPinnedCount' = tailPinnedCount,
    }
  }

  action pinOovTail = {
    val tailCap = effKfr - kHead
    nondet addN = oneOf(Set(1, 8, 64, 512))
    val nextPin = if (tailPinnedCount + addN > tailCap) tailCap else tailPinnedCount + addN
    all {
      vocabSize' = vocabSize,
      kTarget' = kTarget,
      draftCap' = draftCap,
      ramLimMb' = ramLimMb,
      maxBd' = maxBd,
      activeBd' = activeBd,
      allocKfr' = allocKfr,
      effKfr' = effKfr,
      effMaxCtx' = effMaxCtx,
      kHead' = kHead,
      ramUsedMb' = ramUsedMb,
      logitsAllocBytes' = logitsAllocBytes,
      logitsUsedBytes' = logitsUsedBytes,
      tailPinnedCount' = nextPin,
    }
  }

  action step = any {
    reconfigurePolicy,
    runDiffusionWave,
    pinOovTail,
  }

  val inv_draft_k_bounded_and_aligned =
    effKfr >= 256 and effKfr <= kTarget and effKfr <= 65536 and effKfr % 64 == 0

  val inv_exact_32_splits =
    topkRawSplits(effKfr) >= 1 and topkRawSplits(effKfr) <= 32

  val inv_logits_buffer_zero_overshoot =
    logitsUsedBytes <= logitsAllocBytes and activeBd <= maxBd

  val inv_ram_envelope_respected =
    ramUsedMb <= ramLimMb

  val inv_high_mem_preserves_4k_ctx_and_64k =
    (ramLimMb >= 512 and kTarget >= 65536 and draftCap >= 65536) implies
      (effMaxCtx == 4096 and effKfr == 65536)

  val inv_head_tail_disjoint_and_tile_aligned =
    kHead > 0 and kHead < effKfr and kHead % 32 == 0 and tailPinnedCount <= effKfr - kHead

  val inv_all = and {
    inv_draft_k_bounded_and_aligned,
    inv_exact_32_splits,
    inv_logits_buffer_zero_overshoot,
    inv_ram_envelope_respected,
    inv_high_mem_preserves_4k_ctx_and_64k,
    inv_head_tail_disjoint_and_tile_aligned,
  }
}
