// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for Wide-Verify (`B = 9..16`) Single-Read
// `BK = 128` Dense & Hot-MoE 4-Warp Tiles, Single-Pass `BM = 16` Closed-Set
// Shortlist LM-Head, AMX Router Admission, and Early Overlapped In-RAM
// Background `MADV_WILLNEED` Prefetch.

module wide_verify_bk128_shortlist_hot_moe_and_early_advise_spec {

  pure def ceilDiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def inramBgAdviseLaunchAdmissible(
      inramStrided: bool,
      alreadyLaunched: bool,
      yieldRequested: bool,
      sameSlot: bool,
      earlyPhase: bool,
      pressureLvl: int): bool =
    inramStrided and not(alreadyLaunched) and not(yieldRequested) and sameSlot and (not(earlyPhase) or pressureLvl == 0)

  pure def lmheadShortlistTileM(lmB: int, v16Ready: bool): int =
    if (lmB >= 9 and v16Ready) 16 else 8

  pure def lmheadShortlistPasses(lmB: int, v16Ready: bool): int =
    ceilDiv(lmB, lmheadShortlistTileM(lmB, v16Ready))

  pure def denseVerifyBk128Bn32Admissible(bm: int, bn: int, bk: int, warps: int, K: int): bool =
    (bm == 8 or bm == 16) and bn == 32 and bk == 128 and warps == 4 and K > 0 and (K % 128 == 0)

  pure def denseVerifySramBytes(bm: int, bn: int, bk: int, pad: int): int =
    2 * (bm + bn) * (bk + pad)

  pure def routerProjAmxAdmissible(B: int, H: int): bool =
    B >= 8 and H > 0 and (H % 32 == 0)

  pure def coalHotPkW4V8Admissible(B: int, H: int, ffE: int): bool =
    B >= 3 and B <= 8 and H > 0 and ffE > 0 and (H % 64 == 0) and (ffE % 64 == 0)

  pure def coalHotPkW4V16Admissible(B: int, H: int, ffE: int): bool =
    B >= 9 and B <= 16 and H > 0 and ffE > 0 and (H % 64 == 0) and (ffE % 64 == 0)

  pure def coalHotPkW4Bk128V16Admissible(B: int, H: int, ffE: int): bool =
    B >= 9 and B <= 16 and H > 0 and ffE > 0 and (H % 256 == 0) and (ffE % 64 == 0)

  pure def coalHotV16ActiveBm(cnt: int): int =
    if (cnt <= 8) 8 else 16

  pure def coalHotGuV16SramBytes(bm: int, bn: int, bk: int, pad: int): int =
    2 * (bm + 2 * bn) * (bk + pad)

  pure def coalHotDnV16SramBytes(bm: int, bn: int, bk: int, pad: int): int =
    2 * (bm + bn) * (bk + pad)

  var inramStrided: bool
  var adviseLaunched: bool
  var adviseLaunchCount: int
  var yieldRequested: bool
  var sameSlot: bool
  var earlyPhase: bool
  var pressureLvl: int
  var lmB: int
  var v16Ready: bool
  var B: int
  var H: int
  var ffE: int
  var hotCnt: int

  action init = all {
    inramStrided' = true,
    adviseLaunched' = false,
    adviseLaunchCount' = 0,
    yieldRequested' = false,
    sameSlot' = true,
    earlyPhase' = true,
    pressureLvl' = 0,
    lmB' = 8,
    v16Ready' = true,
    B' = 8,
    H' = 2816,
    ffE' = 704,
    hotCnt' = 4,
  }

  action stepEarlyAdviseLaunch = {
    val ok = inramBgAdviseLaunchAdmissible(inramStrided, adviseLaunched, yieldRequested, sameSlot, earlyPhase, pressureLvl)
    all {
      adviseLaunched' = if (ok) true else adviseLaunched,
      adviseLaunchCount' = if (ok) adviseLaunchCount + 1 else adviseLaunchCount,
      inramStrided' = inramStrided,
      yieldRequested' = yieldRequested,
      sameSlot' = sameSlot,
      earlyPhase' = earlyPhase,
      pressureLvl' = pressureLvl,
      lmB' = lmB,
      v16Ready' = v16Ready,
      B' = B,
      H' = H,
      ffE' = ffE,
      hotCnt' = hotCnt,
    }
  }

  action stepSlotReset = {
    nondet nextInram = oneOf(Set(true, false))
    nondet nextYield = oneOf(Set(true, false))
    nondet nextSame = oneOf(Set(true, false))
    nondet nextEarly = oneOf(Set(true, false))
    nondet nextPrs = oneOf(Set(0, 1, 2))
    all {
      inramStrided' = nextInram,
      adviseLaunched' = false,
      adviseLaunchCount' = 0,
      yieldRequested' = nextYield,
      sameSlot' = nextSame,
      earlyPhase' = nextEarly,
      pressureLvl' = nextPrs,
      lmB' = lmB,
      v16Ready' = v16Ready,
      B' = B,
      H' = H,
      ffE' = ffE,
      hotCnt' = hotCnt,
    }
  }

  action stepVerifyWave = {
    nondet nextB = oneOf(Set(1, 2, 3, 4, 7, 8, 9, 10, 12, 14, 16, 20))
    nondet nextLmB = oneOf(Set(1, 4, 8, 9, 12, 16))
    nondet nextV16 = oneOf(Set(true, false))
    nondet nextH = oneOf(Set(256, 1024, 2816, 4096))
    nondet nextFfe = oneOf(Set(64, 704, 1024))
    nondet nextCnt = oneOf(Set(2, 4, 8, 9, 12, 16))
    all {
      inramStrided' = inramStrided,
      adviseLaunched' = adviseLaunched,
      adviseLaunchCount' = adviseLaunchCount,
      yieldRequested' = yieldRequested,
      sameSlot' = sameSlot,
      earlyPhase' = earlyPhase,
      pressureLvl' = pressureLvl,
      lmB' = nextLmB,
      v16Ready' = nextV16,
      B' = nextB,
      H' = nextH,
      ffE' = nextFfe,
      hotCnt' = nextCnt,
    }
  }

  action step = any {
    stepEarlyAdviseLaunch,
    stepSlotReset,
    stepVerifyWave,
  }

  val invSingleFlightAdvise: bool =
    adviseLaunchCount <= 1 and
    (adviseLaunchCount == 0 or (inramStrided and sameSlot and not(yieldRequested) and (not(earlyPhase) or pressureLvl == 0)))

  val invShortlistSinglePass: bool =
    (not(v16Ready) or lmheadShortlistPasses(lmB, true) == 1) and
    (lmB <= 8 or lmheadShortlistPasses(lmB, false) == 2)

  val invDenseBk128AndRouter: bool =
    denseVerifyBk128Bn32Admissible(8, 32, 128, 4, H) == (H % 128 == 0) and
    denseVerifyBk128Bn32Admissible(16, 32, 128, 4, H) == (H % 128 == 0) and
    denseVerifySramBytes(16, 32, 128, 4) <= 16384 and
    denseVerifySramBytes(16, 32, 64, 4) <= 6528 and
    routerProjAmxAdmissible(B, H) == (B >= 8 and (H % 32 == 0))

  val invHotMoeV16DisjointAndTierSafe: bool =
    not(coalHotPkW4V8Admissible(B, H, ffE) and coalHotPkW4V16Admissible(B, H, ffE)) and
    (not(coalHotPkW4Bk128V16Admissible(B, H, ffE)) or coalHotPkW4V16Admissible(B, H, ffE)) and
    hotCnt <= coalHotV16ActiveBm(hotCnt) and
    (hotCnt > 8 or coalHotV16ActiveBm(hotCnt) == 8) and
    coalHotGuV16SramBytes(16, 16, 128, 4) <= 16384 and
    coalHotDnV16SramBytes(16, 32, 64, 4) <= 6528

  val invAll: bool =
    invSingleFlightAdvise and
    invShortlistSinglePass and
    invDenseBk128AndRouter and
    invHotMoeV16DisjointAndTierSafe
}
