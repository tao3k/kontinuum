// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for:
//   1. Two-Half FP16-Unpacked Register-Streamed Q6_K Multi-Query LM-Head & Linear
//   2. Above-Shannon Adaptive DFlash Block-Diffusion Horizon (16 <-> 8 hysteresis)

module q6k_two_half_zero_spill_and_adaptive_dflash_horizon_spec {
  var cfgBlk: int
  var curBlk: int
  var obsWaves: int
  var satStreak: int
  var maxNeedK: int
  var q6kM: int
  var q6kNr: int
  var q6kRegs: int
  var q6kSram: int
  var q6kBarriers: int
  var tapeCacheHits: int
  var tapeCacheCompiles: int
  var certRank: int
  var hardEsc: bool
  var shortlistActive: bool
  var slLen: int
  var vocabSize: int

  pure def normBlock(c: int): int =
    if (c >= 16) 16 else if (c >= 8) 8 else 4

  pure def twoHalfRegs(nr: int, m: int): int =
    nr * m + 16

  pure def epilogueSram(m: int): int =
    4 * m * 8

  pure def adaptiveHorizon(c: int, cur: int, needK: int, obs: int, sat: int): int =
    val top = normBlock(c)
    if (top <= 8) top
    else if (obs < 4) top
    else if (cur <= 8) (if (sat >= 3) 16 else 8)
    else if (needK <= 6) 8
    else 16

  pure def shortlistAdmissible(rank: int, esc: bool, sl: int, v: int): bool =
    rank < 2 and not(esc) and v > 65536 and sl >= 16384 and sl < v

  action init = all {
    cfgBlk' = 16,
    curBlk' = 16,
    obsWaves' = 0,
    satStreak' = 0,
    maxNeedK' = 4,
    q6kM' = 4,
    q6kNr' = 1,
    q6kRegs' = twoHalfRegs(1, 4),
    q6kSram' = epilogueSram(4),
    q6kBarriers' = 1,
    tapeCacheHits' = 0,
    tapeCacheCompiles' = 1,
    certRank' = 0,
    hardEsc' = false,
    shortlistActive' = true,
    slLen' = 49152,
    vocabSize' = 262144,
  }

  action dispatchQ6k(m: int): bool = all {
    m.in(Set(2, 4, 8)),
    q6kM' = m,
    q6kNr' = 1,
    q6kRegs' = twoHalfRegs(1, m),
    q6kSram' = epilogueSram(m),
    q6kBarriers' = 1,
    cfgBlk' = cfgBlk,
    curBlk' = curBlk,
    obsWaves' = obsWaves,
    satStreak' = satStreak,
    maxNeedK' = maxNeedK,
    tapeCacheHits' = tapeCacheHits,
    tapeCacheCompiles' = tapeCacheCompiles,
    certRank' = certRank,
    hardEsc' = hardEsc,
    shortlistActive' = shortlistActive,
    slLen' = slLen,
    vocabSize' = vocabSize,
  }

  action observeDflashWave(needK: int): bool = {
    val nextObs = obsWaves + 1
    val nextSat = if (needK >= 7) satStreak + 1 else 0
    val nextBlk = adaptiveHorizon(cfgBlk, curBlk, needK, nextObs, nextSat)
    all {
      needK.in(Set(2, 3, 4, 5, 6, 7, 10)),
      obsWaves' = nextObs,
      maxNeedK' = needK,
      satStreak' = if (nextBlk != curBlk) 0 else nextSat,
      curBlk' = nextBlk,
      tapeCacheCompiles' = if (nextBlk != curBlk and tapeCacheCompiles < 2) tapeCacheCompiles + 1 else tapeCacheCompiles,
      tapeCacheHits' = if (nextBlk == curBlk) tapeCacheHits + 1 else tapeCacheHits,
      cfgBlk' = cfgBlk,
      q6kM' = q6kM,
      q6kNr' = q6kNr,
      q6kRegs' = q6kRegs,
      q6kSram' = q6kSram,
      q6kBarriers' = q6kBarriers,
      certRank' = certRank,
      hardEsc' = hardEsc,
      shortlistActive' = shortlistActive,
      slLen' = slLen,
      vocabSize' = vocabSize,
    }
  }

  action switchCertOrEscape(nextRank: int, nextEsc: bool): bool = all {
    nextRank.in(Set(0, 1, 2)),
    certRank' = nextRank,
    hardEsc' = nextEsc,
    shortlistActive' = shortlistAdmissible(nextRank, nextEsc, slLen, vocabSize),
    cfgBlk' = cfgBlk,
    curBlk' = curBlk,
    obsWaves' = obsWaves,
    satStreak' = satStreak,
    maxNeedK' = maxNeedK,
    q6kM' = q6kM,
    q6kNr' = q6kNr,
    q6kRegs' = q6kRegs,
    q6kSram' = q6kSram,
    q6kBarriers' = q6kBarriers,
    tapeCacheHits' = tapeCacheHits,
    tapeCacheCompiles' = tapeCacheCompiles,
    slLen' = slLen,
    vocabSize' = vocabSize,
  }

  action switchSmallCkpt = all {
    cfgBlk' = 8,
    curBlk' = 8,
    obsWaves' = 0,
    satStreak' = 0,
    maxNeedK' = 4,
    q6kM' = q6kM,
    q6kNr' = q6kNr,
    q6kRegs' = q6kRegs,
    q6kSram' = q6kSram,
    q6kBarriers' = q6kBarriers,
    tapeCacheHits' = tapeCacheHits,
    tapeCacheCompiles' = tapeCacheCompiles,
    certRank' = certRank,
    hardEsc' = hardEsc,
    shortlistActive' = shortlistActive,
    slLen' = slLen,
    vocabSize' = vocabSize,
  }

  action step = any {
    nondet m = Set(2, 4, 8).oneOf()
    dispatchQ6k(m),
    nondet nk = Set(2, 3, 4, 5, 6, 7, 10).oneOf()
    observeDflashWave(nk),
    nondet rk = Set(0, 1, 2).oneOf()
    nondet esc = Set(false, true).oneOf()
    switchCertOrEscape(rk, esc),
    switchSmallCkpt,
  }

  val invQ6kZeroSpillAndSingleBarrier =
    q6kNr == 1 and q6kRegs <= 24 and q6kSram <= 256 and q6kBarriers == 1

  val invHorizonBoundedAndValid =
    curBlk.in(Set(4, 8, 16)) and curBlk <= normBlock(cfgBlk)

  val invTapeCacheBounded =
    tapeCacheCompiles <= 2

  val invShortlistRespectsZeroUlpAndEscape =
    shortlistActive implies (certRank < 2 and not(hardEsc) and slLen < vocabSize)

  val invAll =
    invQ6kZeroSpillAndSingleBarrier and invHorizonBoundedAndValid and invTapeCacheBounded and invShortlistRespectsZeroUlpAndEscape
}
