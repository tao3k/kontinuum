// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine verifying:
//   1. Double-buffered `stage-slot = 0/1` dyadic small-delta prefill `ind-cache` closure
//   2. `Q4_K` wide-output-tile amortization (`BN=32, BK=128` linear & `BN=64, BK=64` SwiGLU)

module stage_slot_closure_and_wide_tile_amortization_spec {

  // ---- Pure model functions ----

  pure def dyadicChunks(n: int): List[int] = {
    val c16 = if ((n / 16) % 2 == 1) [16] else []
    val c8  = if ((n / 8)  % 2 == 1) [8]  else []
    val c4  = if ((n / 4)  % 2 == 1) [4]  else []
    val c2  = if ((n / 2)  % 2 == 1) [2]  else []
    val c1  = if (n        % 2 == 1) [1]  else []
    c16.concat(c8).concat(c4).concat(c2).concat(c1)
  }

  pure def chunkStageSlot(idx: int): int = idx % 2

  pure def narrowBn16PenaltyPct(usesMatrix: bool, bn: int, stagedW: int, nDim: int): int =
    if (usesMatrix and bn > 0 and bn <= 16 and nDim >= 1024)
      (if (stagedW >= 2) 145 else 120)
    else
      100

  pure def q4kRereadPct(usesMatrix: bool, isQ4k: bool, stagedW: int, bk: int, kDim: int, bn: int, nDim: int, cus: int): int = {
    val wideSat = (stagedW == 1) and (bn >= 64) and (cus > 0) and (nDim >= 3 * cus * bn) and (kDim < nDim)
    if (usesMatrix and isQ4k and stagedW >= 1 and bk < 128 and (kDim % 256 == 0) and not(wideSat))
      112
    else
      100
  }

  pure def combinedCostBps(usesMatrix: bool, isQ4k: bool, stagedW: int, bn: int, bk: int, nDim: int, kDim: int, cus: int): int =
    q4kRereadPct(usesMatrix, isQ4k, stagedW, bk, kDim, bn, nDim, cus) *
    narrowBn16PenaltyPct(usesMatrix, bn, stagedW, nDim)

  pure def selectLinearQ4kTile(nDim: int, kDim: int, cus: int): str = {
    val cBn32Bk128 = combinedCostBps(true, true, 1, 32, 128, nDim, kDim, cus)
    val cBn32Bk64  = combinedCostBps(true, true, 1, 32, 64,  nDim, kDim, cus)
    val cBn16Bk128 = combinedCostBps(true, true, 1, 16, 128, nDim, kDim, cus)
    if (kDim % 128 == 0 and cBn32Bk128 <= cBn32Bk64 and cBn32Bk128 <= cBn16Bk128)
      "q4k_bk128_bn32"
    else if (cBn32Bk64 <= cBn16Bk128)
      "q4k_w4_bn32"
    else
      "q4k_bk128_bn16"
  }

  pure def selectGluQ4kTile(nDim: int, kDim: int, cus: int): str = {
    val cBn64Bk64  = combinedCostBps(true, true, 2, 64, 64,  nDim, kDim, cus)
    val cBn16Bk128 = combinedCostBps(true, true, 2, 16, 128, nDim, kDim, cus)
    if (cBn64Bk64 <= cBn16Bk128) "glu_q4k_bn64" else "glu_q4k_bk128_bn16"
  }

  // ---- State ----

  var prewarmSlot0Widths: Set[int]
  var prewarmSlot1Widths: Set[int]
  var prefillColdMisses: int
  var prefillChunksExecuted: int
  var activeStageSlot: int
  var lastLinearTile: str
  var lastGluTile: str
  var linearSramBytes: int
  var linearTgsPerCore: int

  action init = all {
    prewarmSlot0Widths' = Set(1, 2, 4, 8, 16),
    prewarmSlot1Widths' = Set(1, 2, 4, 8, 16),
    prefillColdMisses' = 0,
    prefillChunksExecuted' = 0,
    activeStageSlot' = 0,
    lastLinearTile' = "q4k_bk128_bn32",
    lastGluTile' = "glu_q4k_bn64",
    linearSramBytes' = 2 * (8 + 32) * (128 + 4),
    linearTgsPerCore' = 32768 / (2 * (8 + 32) * (128 + 4)),
  }

  action runSmallDeltaPrefill = {
    nondet delta = oneOf(1.to(31))
    val chunks = dyadicChunks(delta)
    val nChunks = chunks.length()
    val misses = chunks.indices().fold(0, (acc, i) => {
      val w = chunks[i]
      val sl = chunkStageSlot(i)
      val hit = if (sl == 0) prewarmSlot0Widths.contains(w) else prewarmSlot1Widths.contains(w)
      if (hit) acc else acc + 1
    })
    all {
      prefillColdMisses' = prefillColdMisses + misses,
      prefillChunksExecuted' = prefillChunksExecuted + nChunks,
      activeStageSlot' = 0,
      prewarmSlot0Widths' = prewarmSlot0Widths,
      prewarmSlot1Widths' = prewarmSlot1Widths,
      lastLinearTile' = lastLinearTile,
      lastGluTile' = lastGluTile,
      linearSramBytes' = linearSramBytes,
      linearTgsPerCore' = linearTgsPerCore,
    }
  }

  action solveDenseQ4kWave = {
    nondet nDim = oneOf(Set(1024, 2048, 2560, 4096))
    nondet kDim = oneOf(Set(2048, 2560, 4096))
    nondet cus  = oneOf(Set(16, 19, 32, 40))
    all {
      lastLinearTile' = selectLinearQ4kTile(nDim, kDim, cus),
      lastGluTile' = selectGluQ4kTile(nDim, kDim, cus),
      linearSramBytes' = 2 * (8 + 32) * (128 + 4),
      linearTgsPerCore' = 32768 / (2 * (8 + 32) * (128 + 4)),
      prewarmSlot0Widths' = prewarmSlot0Widths,
      prewarmSlot1Widths' = prewarmSlot1Widths,
      prefillColdMisses' = prefillColdMisses,
      prefillChunksExecuted' = prefillChunksExecuted,
      activeStageSlot' = activeStageSlot,
    }
  }

  action step = any {
    runSmallDeltaPrefill,
    solveDenseQ4kWave,
  }

  // ---- Invariants ----

  val invZeroPrefillSlotMisses: bool = prefillColdMisses == 0
  val invStageSlotRestored: bool = activeStageSlot == 0
  val invLinearSelectsWideBk128: bool = lastLinearTile == "q4k_bk128_bn32"
  val invGluSelectsWideBn64: bool = lastGluTile == "glu_q4k_bn64"
  val invLinearSramFits3Tgs: bool =
    linearSramBytes > 0 and linearSramBytes <= 32768 and (32768 / linearSramBytes) >= 3 and linearTgsPerCore >= 3

  val invAll: bool = and {
    invZeroPrefillSlotMisses,
    invStageSlotRestored,
    invLinearSelectsWideBk128,
    invGluSelectsWideBn64,
    invLinearSramFits3Tgs,
  }
}
