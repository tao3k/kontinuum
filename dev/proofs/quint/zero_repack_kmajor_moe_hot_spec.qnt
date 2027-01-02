// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for Zero-Repack K-Major Software-Prefetched
// Hot-MoE Gate+Up (Q4_K) & Down (Q8_0 / Q5_0) MMA (`BM=8, BN=32, BK=64`).
// Mirrors `dev/proofs/lean/ZeroRepackKMajorMoeHotSafety.lean`.

module zero_repack_kmajor_moe_hot_spec {
  pure val CORE_SRAM: int = 32768
  pure val GU_SRAM: int = 2 * (8 * 68 + 2 * 64 * 36)
  pure val DN_SRAM: int = 2 * (8 * 68 + 64 * 36)
  pure val SB_BYTES: int = 2 * 64 * 36
  pure val SC_BYTES: int = 4 * 8 * 32

  // kind: 0 = MoE GU Q4_K (K%256==0), 1 = MoE Down Q8_0 (K%64==0), 2 = MoE Down Q5_0 (K%64==0)
  var kind: int
  var kDim: int
  var kp: int
  var nk64: int
  var nsb: int
  var loadedHdSb: int
  var loadedSliceKp: int
  var headerLoads: int
  var extraDramBytes: int
  var done: bool
  var errFlag: bool

  action init = {
    nondet k0 = Set(0, 1, 2).oneOf()
    nondet kdim0 = (if (k0 == 0) Set(256, 512, 2816) else Set(64, 128, 704, 2112)).oneOf()
    all {
      kind' = k0,
      kDim' = kdim0,
      kp' = 0,
      nk64' = kdim0 / 64,
      nsb' = if (k0 == 0) kdim0 / 256 else kdim0 / 64,
      loadedHdSb' = 0,
      loadedSliceKp' = 0,
      headerLoads' = 1,
      extraDramBytes' = 0,
      done' = false,
      errFlag' = false,
    }
  }

  action stepK = all {
    not(done),
    kp < nk64,
    val expectedSb = if (kind == 0) kp / 4 else kp
    val bad = (loadedHdSb != expectedSb) or (loadedSliceKp != kp)
    val kp1 = kp + 1
    val hasNext = kp1 < nk64
    val reloadHd = hasNext and (if (kind == 0) (kp1 % 4 == 0) else true)
    all {
      errFlag' = (errFlag or bad),
      kp' = kp1,
      loadedHdSb' = if (reloadHd) (if (kind == 0) kp1 / 4 else kp1) else loadedHdSb,
      loadedSliceKp' = if (hasNext) kp1 else loadedSliceKp,
      headerLoads' = if (reloadHd) headerLoads + 1 else headerLoads,
      done' = not(hasNext),
      kind' = kind, kDim' = kDim, nk64' = nk64, nsb' = nsb, extraDramBytes' = extraDramBytes,
    }
  }

  action nextDispatch = all {
    done,
    nondet k0 = Set(0, 1, 2).oneOf()
    nondet kdim0 = (if (k0 == 0) Set(256, 2816) else Set(704, 2112)).oneOf()
    all {
      kind' = k0,
      kDim' = kdim0,
      kp' = 0,
      nk64' = kdim0 / 64,
      nsb' = if (k0 == 0) kdim0 / 256 else kdim0 / 64,
      loadedHdSb' = 0,
      loadedSliceKp' = 0,
      headerLoads' = 1,
      extraDramBytes' = 0,
      done' = false,
      errFlag' = errFlag,
    }
  }

  action step = any {
    stepK,
    nextDispatch,
  }

  val invNoPrefetchMismatch = not(errFlag)
  val invExactHeaderLoads =
    if (done) headerLoads == nsb
    else headerLoads == (if (kind == 0) kp / 4 else kp) + 1
  val invOccupancy =
    (GU_SRAM == 10304 and CORE_SRAM / GU_SRAM == 3) and
    (DN_SRAM == 5696 and CORE_SRAM / DN_SRAM == 5)
  val invEpilogueSafe = SC_BYTES <= SB_BYTES
  val invBounds = loadedSliceKp >= 0 and loadedSliceKp < nk64 and loadedHdSb >= 0 and loadedHdSb < nsb
  val invZeroExtraDram = extraDramBytes == 0

  val invAll = all {
    invNoPrefetchMismatch,
    invExactHeaderLoads,
    invOccupancy,
    invEpilogueSafe,
    invBounds,
    invZeroExtraDram,
  }
}
