// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine verification for:
//   1. Zero-Barrier Magic-Bias Q6_K Multi-Row LM-Head & Linear Schedule (m1/m2/m4/m8)
//   2. Single-CB Batched Zero-Hole MTP Prompt KV Sync (chunk <= 64, maxCap = 256)
//   3. Inductive MTP KV Alignment across Speculative & B=1 Waves
//   4. Over-RAM Silence-Warm MTP Priming & Optimal B=2 Native MTP Admission
//   5. Double-Monotone Q6_K-ZShift Tau Priors

module q6k_zero_barrier_multirow_and_batched_mtp_prefill_spec {
  pure val MAX_CAP_BATCHED = 256
  pure val CHUNK_CAP = 64

  pure def ceilDiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def q6kLmHeadNr(bm: int): int =
    if (bm <= 1) 4 else if (bm <= 4) 2 else 1

  pure def q6kLmHeadBn(bm: int): int =
    4 * q6kLmHeadNr(bm)

  pure def q6kLmHeadRegs(bm: int): int =
    q6kLmHeadNr(bm) * bm

  pure def mtpFinalLslot(compacted: bool, lastCb: int, bFinal: int): int =
    val eff = if (compacted and bFinal > 0 and bFinal <= lastCb) bFinal else lastCb
    if (eff > 0) eff - 1 else 0

  pure def mtpSyncLen(compacted: bool, mc: int, lastCb: int, bFinal: int, maxCap: int): int =
    val lslot = mtpFinalLslot(compacted, lastCb, bFinal)
    val m1 = if (mc < lslot) mc else lslot
    val m2 = if (maxCap < m1) maxCap else m1
    if (m2 < 0) 0 else m2

  pure def mtpSrcOff(compacted: bool, mc: int, lastCb: int, bFinal: int, maxCap: int): int =
    val lslot = mtpFinalLslot(compacted, lastCb, bFinal)
    val slen = mtpSyncLen(compacted, mc, lastCb, bFinal, maxCap)
    if (lslot >= slen) lslot - slen else 0

  pure def mtpKvAligned(mtpBase: int, mainPos: int): bool =
    mainPos >= 1 and mtpBase + 1 == mainPos

  pure def mtpBonusReq(nAcc: int, dr: int): bool =
    dr > 0 and nAcc > dr

  pure def mtpOverRamB2Admissible(overRam: bool, splitInd: bool, mtpWarm: bool,
                                    kvSynced: bool, hot0: int, nExp: int): bool =
    if (not(overRam)) true
    else splitInd and mtpWarm and kvSynced and nExp > 0 and hot0 * 100 >= nExp * 30

  pure def tauQ6kMilli(lane: int, B: int): int =
    if (lane == 0) (if (B <= 2) 1320 else if (B <= 4) 1680 else if (B <= 8) 1980 else 2850)
    else if (lane == 1) (if (B <= 2) 1380 else if (B <= 4) 1780 else if (B <= 8) 2120 else 3000)
    else (if (B <= 2) 1780 else if (B <= 4) 2150 else if (B <= 8) 2650 else 3600)

  // State variables
  var overRam: bool
  var splitIndReady: bool
  var mtpWarm: bool
  var hot0: int
  var nExp: int
  var mainPos: int
  var mtpBasePos: int
  var kvHoleCount: int
  var lastLmBm: int
  var lastLmVocab: int
  var lastSpecB: int
  var lastWaveDrafted: int
  var desyncDraftFired: bool
  var coldBootMtpFired: bool
  var oobLmWrite: bool
  var oobMtpSrcRead: bool

  action init = all {
    overRam' = true,
    splitIndReady' = true,
    mtpWarm' = false,
    hot0' = 16,
    nExp' = 256,
    mainPos' = 0,
    mtpBasePos' = 0,
    kvHoleCount' = 0,
    lastLmBm' = 1,
    lastLmVocab' = 262144,
    lastSpecB' = 1,
    lastWaveDrafted' = 0,
    desyncDraftFired' = false,
    coldBootMtpFired' = false,
    oobLmWrite' = false,
    oobMtpSrcRead' = false,
  }

  // Action 1: Silence-warm priming + quiescent expert promotion
  action actSilenceWarm(shouldYield: bool, nextHot: int): bool = all {
    nextHot >= hot0,
    nextHot <= nExp,
    mtpWarm' = if (not(shouldYield)) true else mtpWarm,
    hot0' = if (not(shouldYield)) nextHot else hot0,
    nExp' = nExp,
    overRam' = overRam,
    splitIndReady' = splitIndReady,
    mainPos' = mainPos,
    mtpBasePos' = mtpBasePos,
    kvHoleCount' = kvHoleCount,
    lastLmBm' = lastLmBm,
    lastLmVocab' = lastLmVocab,
    lastSpecB' = lastSpecB,
    lastWaveDrafted' = lastWaveDrafted,
    desyncDraftFired' = desyncDraftFired,
    coldBootMtpFired' = coldBootMtpFired,
    oobLmWrite' = oobLmWrite,
    oobMtpSrcRead' = oobMtpSrcRead,
  }

  // Action 2: Turn prefill + batched single-CB MTP prompt KV sync
  action actPrefillPrompt(tot: int, compacted: bool, bFinal: int): bool = {
    val effBFin = if (bFinal > tot) tot else bFinal
    val mc = tot - 1
    val cap = if (compacted) 32 else MAX_CAP_BATCHED
    val slen = mtpSyncLen(compacted, mc, tot, effBFin, cap)
    val soff = mtpSrcOff(compacted, mc, tot, effBFin, cap)
    val lslot = mtpFinalLslot(compacted, tot, effBFin)
    val sc0 = if (tot - 1 >= slen) (tot - 1) - slen else 0
    all {
      tot >= 2,
      tot <= 257,
      effBFin >= 1,
      mainPos' = tot,
      mtpBasePos' = sc0 + slen,
      kvHoleCount' = if (not(compacted) and tot - 1 <= 256) sc0 else 0,
      oobMtpSrcRead' = (oobMtpSrcRead or (soff + slen > lslot)),
      overRam' = overRam,
      splitIndReady' = splitIndReady,
      mtpWarm' = mtpWarm,
      hot0' = hot0,
      nExp' = nExp,
      lastLmBm' = lastLmBm,
      lastLmVocab' = lastLmVocab,
      lastSpecB' = 1,
      lastWaveDrafted' = 0,
      desyncDraftFired' = desyncDraftFired,
      coldBootMtpFired' = coldBootMtpFired,
      oobLmWrite' = oobLmWrite,
    }
  }

  // Action 3: Speculative MTP verify wave (strictly B=2 on Over-RAM, gated by alignment & warm residency)
  action actMtpSpecWave(nAcc: int, lmBm: int, vocab: int): bool = {
    val aligned = mtpKvAligned(mtpBasePos, mainPos)
    val adm = mtpOverRamB2Admissible(overRam, splitIndReady, mtpWarm, aligned, hot0, nExp)
    val dr = if (adm) 1 else 0
    val effAcc = if (adm) nAcc else 1
    val keep = if (dr > 0) (if (effAcc < dr) effAcc else dr) else 0
    val bonus = if (mtpBonusReq(effAcc, dr)) 1 else 0
    val nb = ceilDiv(vocab, q6kLmHeadBn(lmBm))
    val bufCap = ceilDiv(vocab, 4)
    all {
      mainPos >= 2,
      nAcc >= 1,
      nAcc <= 2,
      lmBm.in(Set(1, 2, 4, 8)),
      vocab.in(Set(151936, 248320, 262144)),
      mainPos' = mainPos + effAcc,
      mtpBasePos' = mtpBasePos + keep + bonus,
      lastLmBm' = lmBm,
      lastLmVocab' = vocab,
      lastSpecB' = if (adm) 2 else 1,
      lastWaveDrafted' = dr,
      desyncDraftFired' = (desyncDraftFired or (dr > 0 and not(aligned))),
      coldBootMtpFired' = (coldBootMtpFired or (dr > 0 and overRam and (not(mtpWarm) or hot0 * 100 < nExp * 30))),
      oobLmWrite' = (oobLmWrite or (nb > bufCap)),
      overRam' = overRam,
      splitIndReady' = splitIndReady,
      mtpWarm' = mtpWarm,
      hot0' = hot0,
      nExp' = nExp,
      kvHoleCount' = kvHoleCount,
      oobMtpSrcRead' = oobMtpSrcRead,
    }
  }

  // Action 4: Non-MTP B=1 fallback wave (e.g., cooldown or high entropy)
  action actB1FallbackWave = all {
    mainPos >= 2,
    mainPos' = mainPos + 1,
    mtpBasePos' = mtpBasePos,
    lastSpecB' = 1,
    lastWaveDrafted' = 0,
    overRam' = overRam,
    splitIndReady' = splitIndReady,
    mtpWarm' = mtpWarm,
    hot0' = hot0,
    nExp' = nExp,
    kvHoleCount' = kvHoleCount,
    lastLmBm' = lastLmBm,
    lastLmVocab' = lastLmVocab,
    desyncDraftFired' = desyncDraftFired,
    coldBootMtpFired' = coldBootMtpFired,
    oobLmWrite' = oobLmWrite,
    oobMtpSrcRead' = oobMtpSrcRead,
  }

  action step = any {
    nondet y = oneOf(Set(false, true))
    nondet h = oneOf(Set(16, 48, 80, 120, 200))
    actSilenceWarm(y, h),

    nondet tot = oneOf(Set(16, 29, 75, 128, 256))
    nondet comp = oneOf(Set(false, true))
    nondet bf = oneOf(Set(16, 32, 75, 128))
    actPrefillPrompt(tot, comp, bf),

    nondet na = oneOf(Set(1, 2))
    nondet bm = oneOf(Set(1, 2, 4, 8))
    nondet v = oneOf(Set(151936, 248320, 262144))
    actMtpSpecWave(na, bm, v),

    actB1FallbackWave,
  }

  // Invariants
  val invQ6kRegsAndBufSafe =
    q6kLmHeadRegs(lastLmBm) <= 8 and not(oobLmWrite)

  val invZeroPromptKvHoles =
    kvHoleCount == 0 and not(oobMtpSrcRead)

  val invNoDesyncOrColdMtpDraft =
    not(desyncDraftFired) and not(coldBootMtpFired)

  val invOverRamSpecWidthBounded =
    (not(overRam) or lastSpecB <= 2)

  val invTauDoubleMonotone =
    Set(0, 1, 2).forall(l =>
      1000 <= tauQ6kMilli(l, 2) and
      tauQ6kMilli(l, 2) <= tauQ6kMilli(l, 4) and
      tauQ6kMilli(l, 4) <= tauQ6kMilli(l, 8) and
      tauQ6kMilli(l, 8) <= tauQ6kMilli(l, 16))
    and
    Set(2, 4, 8, 16).forall(b =>
      tauQ6kMilli(0, b) <= tauQ6kMilli(1, b) and
      tauQ6kMilli(1, b) <= tauQ6kMilli(2, b))

  val invAll =
    invQ6kRegsAndBufSafe and
    invZeroPromptKvHoles and
    invNoDesyncOrColdMtpDraft and
    invOverRamSpecWidthBounded and
    invTauDoubleMonotone
}
