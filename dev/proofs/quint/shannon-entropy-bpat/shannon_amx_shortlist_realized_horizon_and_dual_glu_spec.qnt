// Quint Specification: Shannon Paired-K AMX Shortlist, Realized-Acceptance DFlash Horizon,
// & Dual-Weight Superblock SwiGLU Calibration (`SL-1`..`SL-3`).
module shannon_amx_shortlist_realized_horizon_and_dual_glu_spec {
  pure def AMX_SL_MIN_LEN = 256

  pure def lmheadShortlistAmxAdmissible(
      enableSl: bool, slBufOk: bool, isQ6k: bool, isQ40: bool,
      slLen: int, V: int, H: int, lmB: int): bool =
    enableSl and slBufOk and (isQ6k or isQ40) and
    slLen >= AMX_SL_MIN_LEN and slLen <= V and H > 0 and H % 64 == 0 and lmB >= 1

  pure def realizedDemand(nAcc: int, propN: int): int =
    if (nAcc <= propN) nAcc else propN

  pure def nextBlockSize(cfgBlk: int, curBlk: int, needK: int, obsWaves: int, satStreak: int): int =
    val top = if (cfgBlk >= 16) 16 else if (cfgBlk >= 8) 8 else 4
    if (top <= 8) top
    else if (obsWaves < 4) top
    else if (curBlk <= 8) (if (satStreak >= 3) 16 else 8)
    else if (needK <= 6) 8
    else 16

  pure def zshiftCoalBps(isZshift: bool, stagedW: int, bm: int, bk: int, baseBps: int): int =
    if (isZshift)
      (if (stagedW >= 2 and bm >= 4 and bk >= 256) 16500 else baseBps)
    else 10000

  var curBlk: int
  var obsWaves: int
  var satStreak: int
  var lastAmxUsed: bool
  var lastSlLen: int
  var lastH: int
  var lastLmB: int
  var lastNeedK: int
  var lastPropN: int
  var lastCoalBps: int
  var lastStagedW: int
  var lastBm: int
  var lastBk: int

  action init = all {
    curBlk' = 16,
    obsWaves' = 0,
    satStreak' = 0,
    lastAmxUsed' = false,
    lastSlLen' = 32768,
    lastH' = 2816,
    lastLmB' = 1,
    lastNeedK' = 0,
    lastPropN' = 1,
    lastCoalBps' = 7800,
    lastStagedW' = 1,
    lastBm' = 1,
    lastBk' = 32,
  }

  action stepShortlist = {
    nondet en = oneOf(Set(false, true))
    nondet bok = oneOf(Set(false, true))
    nondet q6 = oneOf(Set(false, true))
    nondet q4 = oneOf(Set(false, true))
    nondet slLen = oneOf(Set(0, 16, 64, 255, 256, 16384, 32768, 300000))
    nondet H = oneOf(Set(0, 100, 2048, 2816, 4096))
    nondet lmB = oneOf(Set(0, 1, 2, 4, 6, 8, 16))
    val adm = lmheadShortlistAmxAdmissible(en, bok, q6, q4, slLen, 262144, H, lmB)
    all {
      lastAmxUsed' = adm,
      lastSlLen' = slLen,
      lastH' = H,
      lastLmB' = lmB,
      curBlk' = curBlk,
      obsWaves' = obsWaves,
      satStreak' = satStreak,
      lastNeedK' = lastNeedK,
      lastPropN' = lastPropN,
      lastCoalBps' = lastCoalBps,
      lastStagedW' = lastStagedW,
      lastBm' = lastBm,
      lastBk' = lastBk,
    }
  }

  action stepHorizon = {
    nondet propN = oneOf(Set(2, 4, 6, 8, 12, 16))
    nondet nAcc = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 12, 16))
    val nk = realizedDemand(nAcc, propN)
    val nobs = obsWaves + 1
    val nsat = if (nk >= 7) satStreak + 1 else 0
    val nblk = nextBlockSize(16, curBlk, nk, nobs, nsat)
    all {
      curBlk' = nblk,
      obsWaves' = nobs,
      satStreak' = if (nblk == curBlk) nsat else 0,
      lastNeedK' = nk,
      lastPropN' = propN,
      lastAmxUsed' = lastAmxUsed,
      lastSlLen' = lastSlLen,
      lastH' = lastH,
      lastLmB' = lastLmB,
      lastCoalBps' = lastCoalBps,
      lastStagedW' = lastStagedW,
      lastBm' = lastBm,
      lastBk' = lastBk,
    }
  }

  action stepDualGlu = {
    nondet stagedW = oneOf(Set(1, 2))
    nondet bm = oneOf(Set(1, 2, 4, 8))
    nondet bk = oneOf(Set(32, 64, 128, 256))
    val bps = zshiftCoalBps(true, stagedW, bm, bk, 7800)
    all {
      lastCoalBps' = bps,
      lastStagedW' = stagedW,
      lastBm' = bm,
      lastBk' = bk,
      curBlk' = curBlk,
      obsWaves' = obsWaves,
      satStreak' = satStreak,
      lastAmxUsed' = lastAmxUsed,
      lastSlLen' = lastSlLen,
      lastH' = lastH,
      lastLmB' = lastLmB,
      lastNeedK' = lastNeedK,
      lastPropN' = lastPropN,
    }
  }

  action step = any {
    stepShortlist,
    stepHorizon,
    stepDualGlu,
  }

  val invAmxShortlistSafe =
    not(lastAmxUsed) or (lastSlLen >= AMX_SL_MIN_LEN and lastSlLen <= 262144 and lastH > 0 and lastH % 64 == 0 and lastLmB >= 1)

  val invHorizonValid =
    (curBlk == 4 or curBlk == 8 or curBlk == 16) and
    lastNeedK <= lastPropN and
    (if (obsWaves < 4) curBlk == 16 else true)

  val invDualGluNoSpuriousBonus =
    if (lastStagedW >= 2 and lastBm >= 4 and lastBk >= 256)
      lastCoalBps == 16500
    else
      lastCoalBps == 7800

  val invAll = invAmxShortlistSafe and invHorizonValid and invDualGluNoSpuriousBonus
}
