// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for:
//   - REQ-EMMU-34: Apple Silicon Platform FP16-Input / FP32-Acc K64 AMX Tile Contract
//   - REQ-EMMU-35: Single-Read Super-Block Pair Decoding & Open Pareto
//                  Split-N (M8/M16) + Split-M (M32/M64 N16) Multi-Strata Dispatch

module epistemic_mmu_apple_fp16_amx_k64 {
  pure val TILE_K = 64
  pure val SRAM_STRIDE = 72
  pure val CORE_SRAM = 32768
  pure val HALF_SRAM_CAP = 16384

  pure def tgRowsOf(mCap: int): int =
    if (mCap == 8 or mCap == 16) 32
    else if (mCap == 32 or mCap == 64) 16
    else 0

  pure def sramBytes(mCap: int): int =
    val r = tgRowsOf(mCap)
    (mCap + 2 * r) * SRAM_STRIDE * 2 + mCap * 8

  pure def stageAvailBytes(mCap: int): int =
    val r = tgRowsOf(mCap)
    if (r == 32) r * SRAM_STRIDE * 2 else mCap * SRAM_STRIDE * 2

  pure def stageNeedBytes(mCap: int): int =
    val r = tgRowsOf(mCap)
    if (r == 32) mCap * r * 4 else 2 * mCap * r * 4

  pure def selectCap(b: int): int =
    if (b <= 0) 0
    else if (b <= 8) 8
    else if (b <= 16) 16
    else if (b <= 32) 32
    else 64

  pure def isAdmittedCap(mCap: int): bool =
    mCap == 8 or mCap == 16 or mCap == 32 or mCap == 64

  var curBatch: int
  var curCap: int
  var curHidden: int
  var curFfn: int
  var curKPair: int
  var maxKPairs: int
  var phase: str
  var barriersExecuted: int
  var q4kChunkReads: int
  var totalWaves: int
  var activeSramBytes: int

  action init = all {
    curBatch' = 0,
    curCap' = 0,
    curHidden' = 2048,
    curFfn' = 512,
    curKPair' = 0,
    maxKPairs' = 0,
    phase' = "idle",
    barriersExecuted' = 0,
    q4kChunkReads' = 0,
    totalWaves' = 0,
    activeSramBytes' = 0,
  }

  action dispatchWave = {
    nondet b = oneOf(Set(1, 4, 8, 12, 16, 24, 32, 48, 64, 96))
    nondet dims = oneOf(Set({ h: 2048, f: 512 }, { h: 2816, f: 704 }, { h: 1024, f: 256 }))
    val cap = selectCap(b)
    all {
      phase == "idle" or phase == "done",
      isAdmittedCap(cap),
      dims.h % TILE_K == 0,
      dims.f % TILE_K == 0,
      sramBytes(cap) <= HALF_SRAM_CAP,
      curBatch' = b,
      curCap' = cap,
      curHidden' = dims.h,
      curFfn' = dims.f,
      curKPair' = 0,
      maxKPairs' = dims.h / TILE_K,
      phase' = "decoding_k64",
      barriersExecuted' = 0,
      q4kChunkReads' = 0,
      totalWaves' = totalWaves + 1,
      activeSramBytes' = sramBytes(cap),
    }
  }

  action stepDecodeK64Pair = all {
    phase == "decoding_k64",
    curKPair < maxKPairs,
    q4kChunkReads' = q4kChunkReads + 1,
    barriersExecuted' = barriersExecuted + 1,
    phase' = "amx_acc",
    curBatch' = curBatch,
    curCap' = curCap,
    curHidden' = curHidden,
    curFfn' = curFfn,
    curKPair' = curKPair,
    maxKPairs' = maxKPairs,
    totalWaves' = totalWaves,
    activeSramBytes' = activeSramBytes,
  }

  action stepAmxFp16AccFp32 = all {
    phase == "amx_acc",
    curKPair < maxKPairs,
    curKPair' = curKPair + 1,
    barriersExecuted' = barriersExecuted + 1,
    phase' = if (curKPair + 1 == maxKPairs) "staging_out" else "decoding_k64",
    curBatch' = curBatch,
    curCap' = curCap,
    curHidden' = curHidden,
    curFfn' = curFfn,
    maxKPairs' = maxKPairs,
    q4kChunkReads' = q4kChunkReads,
    totalWaves' = totalWaves,
    activeSramBytes' = activeSramBytes,
  }

  action commitInPlaceStaging = all {
    phase == "staging_out",
    curKPair == maxKPairs,
    stageNeedBytes(curCap) <= stageAvailBytes(curCap),
    phase' = "done",
    curBatch' = curBatch,
    curCap' = curCap,
    curHidden' = curHidden,
    curFfn' = curFfn,
    curKPair' = curKPair,
    maxKPairs' = maxKPairs,
    barriersExecuted' = barriersExecuted + 1,
    q4kChunkReads' = q4kChunkReads,
    totalWaves' = totalWaves,
    activeSramBytes' = activeSramBytes,
  }

  action step = any {
    dispatchWave,
    stepDecodeK64Pair,
    stepAmxFp16AccFp32,
    commitInPlaceStaging,
  }

  val invOccupancySramBound =
    activeSramBytes * 2 <= CORE_SRAM

  val invInPlaceStagingNoOverflow =
    (curCap == 0) or (stageNeedBytes(curCap) <= stageAvailBytes(curCap))

  val invK64ExactChunkReads =
    (phase == "done") implies (q4kChunkReads == curHidden / TILE_K)

  val invK64HalvedBarriers =
    (phase == "done") implies (barriersExecuted == 2 * (curHidden / TILE_K) + 1)

  val invParetoTightCap =
    (curBatch == 0) or (
      (curBatch <= 8 implies curCap == 8) and
      (curBatch > 8 and curBatch <= 16 implies curCap == 16) and
      (curBatch > 16 and curBatch <= 32 implies curCap == 32) and
      (curBatch > 32 implies curCap == 64)
    )

  val invAll = all {
    invOccupancySramBound,
    invInPlaceStagingNoOverflow,
    invK64ExactChunkReads,
    invK64HalvedBarriers,
    invParetoTightCap,
  }
}
