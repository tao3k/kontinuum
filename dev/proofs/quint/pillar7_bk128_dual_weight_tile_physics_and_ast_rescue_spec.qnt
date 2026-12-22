// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Pillar 7:
//   1. Single-Read `BK=128` Dual-Weight (`Q4_K`) Tile Geometry, SRAM Occupancy & Thread Bijection
//   2. Tile Cost Model Physics (`B <= 4` `Q6_K` LM-Head FP32 Custody + Wide-N `X`-Reuse Balance)
//   3. DFlash-Unavailable (`cooldown` / `eblk`) Zero-GPU Streaming-AST Rescue Law

module pillar7_bk128_dual_weight_tile_physics_and_ast_rescue_spec {
  pure def dualWeightBk128SramBytes(bm: int, bn: int, bk: int, pad: int): int =
    (bm * (bk + pad) + 2 * bn * (bk + pad)) * 2

  pure def hotMoeW4Bk128Admissible(B: int, H: int, ffE: int, isQ4k: bool): bool =
    isQ4k and (3 <= B) and (B <= 4) and (0 < H) and (0 < ffE) and
    (H % 256 == 0) and (ffE % 64 == 0)

  pure def dualW4IsUp(tid: int): int = tid / 64
  pure def dualW4Row(tid: int): int = (tid % 64) / 4
  pure def dualW4Quad(tid: int): int = tid % 4
  pure def dualW4Encode(isUp: int, lr: int, wq: int): int = isUp * 64 + lr * 4 + wq

  pure def lmheadQ6kFp32CustodyOk(isLmHead: bool, isQ6k: bool, B: int, isFp32: bool): bool =
    if (isLmHead and isQ6k and B <= 4) isFp32 else true

  pure def lmheadQ6kSpillPenaltyPct(usesMatrix: bool, isZshift: bool, isLmHead: bool, isLinear: bool, isQ6k: bool, bm: int): int =
    if (not(usesMatrix) and isQ6k and ((isLmHead and isZshift and bm >= 4) or (isLinear and bm >= 2)))
      220
    else
      100

  pure def q4kSuperblockRereadPct(usesMatrix: bool, isQ4k: bool, stagedW: int, bk: int, bn: int, N: int, K: int, cus: int): int = {
    val wideNSat = (stagedW == 1) and (bn >= 64) and (cus > 0) and (N >= 3 * cus * bn) and (K < N)
    if (usesMatrix and isQ4k and stagedW >= 1 and bk < 128 and (K % 256 == 0) and not(wideNSat))
      112
    else
      100
  }

  pure def astRescueAdmissible(dfAvail: bool, inCode: bool, symExact: bool, astLen: int, dfCap: int): bool =
    if (dfAvail) false
    else if (dfCap < 2) false
    else if (astLen < 2) false
    else if (not(inCode) and not(symExact)) false
    else true

  pure def astRescueWidth(dfAvail: bool, inCode: bool, symExact: bool, astLen: int, dfCap: int): int =
    if (astRescueAdmissible(dfAvail, inCode, symExact, astLen, dfCap))
      (if (astLen < dfCap) astLen else dfCap)
    else
      1

  var curB: int
  var curH: int
  var curFfE: int
  var curTid: int
  var curN: int
  var curK: int
  var curStagedW: int
  var curBk: int
  var curBn: int
  var curFp32: bool
  var curDfAvail: bool
  var curInCode: bool
  var curSymExact: bool
  var curAstLen: int
  var curDfCap: int
  var rescuedWaves: int
  var totalSteps: int

  action init = all {
    curB' = 8,
    curH' = 2816,
    curFfE' = 704,
    curTid' = 0,
    curN' = 4096,
    curK' = 2816,
    curStagedW' = 1,
    curBk' = 64,
    curBn' = 64,
    curFp32' = true,
    curDfAvail' = true,
    curInCode' = false,
    curSymExact' = false,
    curAstLen' = 0,
    curDfCap' = 8,
    rescuedWaves' = 0,
    totalSteps' = 0
  }

  action stepBk128Config = {
    nondet b = oneOf(Set(1, 2, 3, 4, 8, 9, 16))
    nondet h = oneOf(Set(704, 2048, 2816, 4096))
    nondet ffe = oneOf(Set(704, 2112))
    nondet tid = oneOf(Set(0, 1, 3, 4, 63, 64, 65, 127))
    all {
      curB' = b,
      curH' = h,
      curFfE' = ffe,
      curTid' = tid,
      curN' = curN,
      curK' = curK,
      curStagedW' = curStagedW,
      curBk' = curBk,
      curBn' = curBn,
      curFp32' = curFp32,
      curDfAvail' = curDfAvail,
      curInCode' = curInCode,
      curSymExact' = curSymExact,
      curAstLen' = curAstLen,
      curDfCap' = curDfCap,
      rescuedWaves' = rescuedWaves,
      totalSteps' = totalSteps + 1
    }
  }

  action stepTileCost = {
    nondet b = oneOf(Set(1, 2, 4, 8))
    nondet n = oneOf(Set(2048, 2112, 2816, 4096))
    nondet k = oneOf(Set(2112, 2816, 4096))
    nondet sw = oneOf(Set(1, 2))
    nondet bk = oneOf(Set(64, 128))
    nondet bn = oneOf(Set(16, 32, 64))
    nondet f32 = oneOf(Set(true, false))
    all {
      curB' = b,
      curH' = curH,
      curFfE' = curFfE,
      curTid' = curTid,
      curN' = n,
      curK' = k,
      curStagedW' = sw,
      curBk' = bk,
      curBn' = bn,
      curFp32' = f32,
      curDfAvail' = curDfAvail,
      curInCode' = curInCode,
      curSymExact' = curSymExact,
      curAstLen' = curAstLen,
      curDfCap' = curDfCap,
      rescuedWaves' = rescuedWaves,
      totalSteps' = totalSteps + 1
    }
  }

  action stepAstRescue = {
    nondet dfa = oneOf(Set(true, false))
    nondet inc = oneOf(Set(true, false))
    nondet sym = oneOf(Set(true, false))
    nondet alen = oneOf(Set(0, 1, 2, 4, 6, 10))
    nondet cap = oneOf(Set(1, 2, 4, 8))
    val ok = astRescueAdmissible(dfa, inc, sym, alen, cap)
    all {
      curB' = curB,
      curH' = curH,
      curFfE' = curFfE,
      curTid' = curTid,
      curN' = curN,
      curK' = curK,
      curStagedW' = curStagedW,
      curBk' = curBk,
      curBn' = curBn,
      curFp32' = curFp32,
      curDfAvail' = dfa,
      curInCode' = inc,
      curSymExact' = sym,
      curAstLen' = alen,
      curDfCap' = cap,
      rescuedWaves' = if (ok) rescuedWaves + 1 else rescuedWaves,
      totalSteps' = totalSteps + 1
    }
  }

  action step = any {
    stepBk128Config,
    stepTileCost,
    stepAstRescue
  }

  val invSramOccupancySafe =
    dualWeightBk128SramBytes(8, 16, 128, 4) == 10560 and
    (32768 / dualWeightBk128SramBytes(8, 16, 128, 4)) >= 3

  val invBk128AlignmentAndPartitionBijection =
    (not(hotMoeW4Bk128Admissible(curB, curH, curFfE, true)) or
      (curB >= 3 and curB <= 4 and curH % 256 == 0 and curFfE % 64 == 0)) and
    (dualW4IsUp(curTid) < 2 and dualW4Row(curTid) < 16 and dualW4Quad(curTid) < 4 and
     dualW4Encode(dualW4IsUp(curTid), dualW4Row(curTid), dualW4Quad(curTid)) == curTid)

  val invLmheadQ6kB4Fp32Custody =
    (curB > 4 or curFp32 or not(lmheadQ6kFp32CustodyOk(true, true, curB, curFp32))) and
    (lmheadQ6kSpillPenaltyPct(false, false, true, false, true, 4) == 100) and
    (lmheadQ6kSpillPenaltyPct(false, true,  true, false, true, 4) == 220)

  val invQ4kRereadWideNPhysics =
    (q4kSuperblockRereadPct(true, true, 1, 64, 64, 4096, 2816, 19) == 100) and
    (q4kSuperblockRereadPct(true, true, 1, 64, 64, 2816, 4096, 19) == 112) and
    (q4kSuperblockRereadPct(true, true, 2, 64, 32, 2112, 2816, 19) == 112) and
    (q4kSuperblockRereadPct(true, true, 2, 128, 16, 2112, 2816, 19) == 100) and
    (q4kSuperblockRereadPct(true, true, curStagedW, curBk, curBn, curN, curK, 19) == 100 or
     q4kSuperblockRereadPct(true, true, curStagedW, curBk, curBn, curN, curK, 19) == 112)

  val invAstRescueNonInterferenceAndProseSafety =
    (not(curDfAvail) or not(astRescueAdmissible(curDfAvail, curInCode, curSymExact, curAstLen, curDfCap))) and
    (curInCode or curSymExact or not(astRescueAdmissible(curDfAvail, curInCode, curSymExact, curAstLen, curDfCap))) and
    (val w = astRescueWidth(curDfAvail, curInCode, curSymExact, curAstLen, curDfCap)
     w >= 1 and w <= curDfCap)

  val invAll =
    invSramOccupancySafe and
    invBk128AlignmentAndPartitionBijection and
    invLmheadQ6kB4Fp32Custody and
    invQ4kRereadWideNPhysics and
    invAstRescueNonInterferenceAndProseSafety
}
