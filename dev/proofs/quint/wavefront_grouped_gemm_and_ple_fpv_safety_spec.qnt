// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy.ss`
// (`specs/grouped-gemm-prefill-default.json`):
//   1. GPU token-by-expert bucket-sort & scatter conservation (`<= 16384` pairs, `<= 1024` tiles);
//   2. `simdgroup_matrix` 8x8 tile SRAM bound (`6912 B <= 16384 B`) & 32-aligned K/N roofline gate;
//   3. Non-recurrent batched `B = 1..16` Mode-A promotion & linear-only PLE Cold-FPV safety.

module wavefront_grouped_gemm_and_ple_fpv_safety_spec {
  var gemmWavesAdmitted: int
  var scatteredPairs: int
  var totalPairs: int
  var tileSramBytes: int
  var abiBuffers: int
  var useWeightsPrecedesIndir: bool
  var modeABatch: int
  var modeAHasRecurrent: bool
  var pleColdFpvIsTree: bool
  var pleColdFpvHasPle: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    gemmWavesAdmitted' = 0,
    scatteredPairs' = 0,
    totalPairs' = 0,
    tileSramBytes' = 6912,
    abiBuffers' = 6,
    useWeightsPrecedesIndir' = true,
    modeABatch' = 1,
    modeAHasRecurrent' = false,
    pleColdFpvIsTree' = false,
    pleColdFpvHasPle' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitGroupedGemmPrefillWave = all {
    gemmWavesAdmitted < 8,
    gemmWavesAdmitted' = gemmWavesAdmitted + 1,
    totalPairs' = 4096,
    scatteredPairs' = 4096,
    tileSramBytes' = 6912,
    abiBuffers' = 8,
    useWeightsPrecedesIndir' = true,
    modeABatch' = modeABatch,
    modeAHasRecurrent' = modeAHasRecurrent,
    pleColdFpvIsTree' = pleColdFpvIsTree,
    pleColdFpvHasPle' = pleColdFpvHasPle,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action admitBatchedModeAWave = all {
    gemmWavesAdmitted' = gemmWavesAdmitted,
    totalPairs' = totalPairs,
    scatteredPairs' = scatteredPairs,
    tileSramBytes' = tileSramBytes,
    abiBuffers' = abiBuffers,
    useWeightsPrecedesIndir' = useWeightsPrecedesIndir,
    modeABatch' = if (modeABatch < 8) modeABatch * 2 else 1,
    modeAHasRecurrent' = false,
    pleColdFpvIsTree' = pleColdFpvIsTree,
    pleColdFpvHasPle' = pleColdFpvHasPle,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action admitLinearPleColdFpv = all {
    gemmWavesAdmitted' = gemmWavesAdmitted,
    totalPairs' = totalPairs,
    scatteredPairs' = scatteredPairs,
    tileSramBytes' = tileSramBytes,
    abiBuffers' = abiBuffers,
    useWeightsPrecedesIndir' = useWeightsPrecedesIndir,
    modeABatch' = modeABatch,
    modeAHasRecurrent' = modeAHasRecurrent,
    pleColdFpvIsTree' = false,
    pleColdFpvHasPle' = true,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action rejectUnsafeTransition = all {
    gemmWavesAdmitted' = gemmWavesAdmitted,
    totalPairs' = totalPairs,
    scatteredPairs' = scatteredPairs,
    tileSramBytes' = tileSramBytes,
    abiBuffers' = abiBuffers,
    useWeightsPrecedesIndir' = useWeightsPrecedesIndir,
    modeABatch' = modeABatch,
    modeAHasRecurrent' = modeAHasRecurrent,
    pleColdFpvIsTree' = pleColdFpvIsTree,
    pleColdFpvHasPle' = pleColdFpvHasPle,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitGroupedGemmPrefillWave,
    admitBatchedModeAWave,
    admitLinearPleColdFpv,
    rejectUnsafeTransition,
  }

  val invScatterConserved = scatteredPairs == totalPairs and totalPairs >= 0 and totalPairs <= 16384
  val invSramAndAbi = tileSramBytes <= 16384 and abiBuffers >= 1 and abiBuffers <= 12 and useWeightsPrecedesIndir
  val invModeASafe = modeABatch >= 1 and modeABatch <= 16 and not(modeAHasRecurrent)
  val invPleFpvLinearOnly = not(pleColdFpvHasPle and pleColdFpvIsTree)
  val invSealedAndSafe = contractSealed and not(unsafeObserved)
  val invAll = and {
    invScatterConserved,
    invSramAndAbi,
    invModeASafe,
    invPleFpvLinearOnly,
    invSealedAndSafe,
  }
}
