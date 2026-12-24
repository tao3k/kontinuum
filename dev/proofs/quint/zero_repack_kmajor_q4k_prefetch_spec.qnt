// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for Zero-Repack K-Major Non-Transposed
// Software-Prefetched Raw Q4_K Linear MMA (`BM in {8, 16}, BN=32, BK=64, 4 warps`).
// Mirrors `dev/proofs/lean/ZeroRepackKMajorQ4kPrefetchSafety.lean`.

module zero_repack_kmajor_q4k_prefetch_spec {
  pure val BK: int = 64
  pure val BN: int = 32
  pure val SA_STRIDE: int = 68
  pure val SB_STRIDE: int = 36
  pure val CORE_SRAM: int = 32768
  pure val SB_BYTES: int = 2 * BK * SB_STRIDE

  pure def sramBytes(bm: int): int = 2 * (bm * SA_STRIDE + BK * SB_STRIDE)
  pure def scBytes(bm: int): int = 4 * bm * BN
  pure def tgsPerCore(bm: int): int = CORE_SRAM / sramBytes(bm)
  pure def superblockOf(kp: int): int = kp / 4
  pure def subpairOf(kp: int): int = kp % 4

  var bm: int
  var kDim: int
  var nDim: int
  var bDim: int
  var kp: int
  var nk64: int
  var nsb: int
  var loadedHdSb: int
  var loadedQvKp: int
  var headerLoads: int
  var extraDramBytes: int
  var done: bool
  var errFlag: bool

  action init = {
    nondet bm0 = Set(8, 16).oneOf()
    nondet nsb0 = Set(1, 2, 4, 8, 11, 16).oneOf()
    nondet n0 = Set(32, 128, 2816, 4096).oneOf()
    nondet b0 = Set(1, 3, 4, 7, 8, 10, 12, 16).oneOf()
    all {
      bm' = bm0,
      kDim' = nsb0 * 256,
      nDim' = n0,
      bDim' = b0,
      kp' = 0,
      nk64' = nsb0 * 4,
      nsb' = nsb0,
      // Prologue loads superblock 0 header and kp=0 quant slice.
      loadedHdSb' = 0,
      loadedQvKp' = 0,
      headerLoads' = 1,
      extraDramBytes' = 0,
      done' = false,
      errFlag' = false,
    }
  }

  // Execute one K-slice iteration (kp -> kp + 1) with hoisted header & software prefetch.
  action stepKSlice = all {
    not(done),
    kp < nk64,
    val expectedSb = superblockOf(kp)
    val badState = (loadedHdSb != expectedSb) or (loadedQvKp != kp)
    val kp1 = kp + 1
    val hasNext = kp1 < nk64
    val reloadHd = hasNext and (subpairOf(kp1) == 0)
    all {
      errFlag' = (errFlag or badState),
      kp' = kp1,
      loadedHdSb' = if (reloadHd) superblockOf(kp1) else loadedHdSb,
      loadedQvKp' = if (hasNext) kp1 else loadedQvKp,
      headerLoads' = if (reloadHd) headerLoads + 1 else headerLoads,
      done' = not(hasNext),
      bm' = bm, kDim' = kDim, nDim' = nDim, bDim' = bDim,
      nk64' = nk64, nsb' = nsb, extraDramBytes' = extraDramBytes,
    }
  }

  // After K-loop finishes, start a fresh tile dispatch with new geometry.
  action restartTile = all {
    done,
    nondet bm0 = Set(8, 16).oneOf()
    nondet nsb0 = Set(1, 2, 4, 8, 11).oneOf()
    nondet b0 = Set(3, 5, 8, 12, 16).oneOf()
    all {
      bm' = bm0,
      kDim' = nsb0 * 256,
      nDim' = nDim,
      bDim' = b0,
      kp' = 0,
      nk64' = nsb0 * 4,
      nsb' = nsb0,
      loadedHdSb' = 0,
      loadedQvKp' = 0,
      headerLoads' = 1,
      extraDramBytes' = 0,
      done' = false,
      errFlag' = errFlag,
    }
  }

  action step = any {
    stepKSlice,
    restartTile,
  }

  // Safety invariants mirrored from Lean 4 theorem suite.
  val invNoHeaderOrPrefetchMismatch = not(errFlag)
  val invExactHeaderLoadCount =
    if (done) headerLoads == nsb
    else headerLoads == superblockOf(kp) + 1
  val invInBoundsPrefetch =
    loadedHdSb >= 0 and loadedHdSb < nsb and
    loadedQvKp >= 0 and loadedQvKp < nk64
  val invCompactSramAndOccupancy =
    (bm == 8 implies (sramBytes(bm) == 5696 and tgsPerCore(bm) == 5)) and
    (bm == 16 implies (sramBytes(bm) == 6784 and tgsPerCore(bm) == 4))
  val invEpilogueAliasSafe = scBytes(bm) <= SB_BYTES
  val invZeroExtraDram = extraDramBytes == 0

  val invAll = all {
    invNoHeaderOrPrefetchMismatch,
    invExactHeaderLoadCount,
    invInBoundsPrefetch,
    invCompactSramAndOccupancy,
    invEpilogueAliasSafe,
    invZeroExtraDram,
  }
}
