// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #42 (ADR-0034):
// Multi-Core 0-ULP SIMD 2D Block-Scaled FP8 & Batch-Tiled 4B x 4N CPU Microkernels.

module cpu_simd_frontier_quant_adversarial {
  import cpu_simd_frontier_quant.* from "./cpu_simd_frontier_quant"

  // Mutant 1: Happy-path B=16 8-thread 2D-FP8 [48,32] + MXFP4 + BF16 execution.
  run happyPathMultiCore4x4FrontierTest =
    init
      .then(dispatchFrontierGemm("FP8_2D_BLOCK", 16, 512, 512, 48, 32, 8))
      .expect(invAll and unpackPasses == 4)
      .then(dispatchFrontierGemm("MXFP4", 16, 512, 512, 64, 64, 8))
      .expect(invAll and unpackPasses == 4)
      .then(dispatchFrontierGemm("BF16", 3, 67, 256, 64, 64, 4))
      .expect(invAll)

  // Mutant 2: Incomplete FP8 bit-unpack verification violates invFp8BitUnpackExact.
  run incompleteFp8UnpackMutantCaughtTest =
    init
      .then(all {
        phase' = "EXECUTED", dtype' = "FP8_2D_BLOCK",
        B' = 16, N' = 512, K' = 512, br' = 64, bc' = 64,
        activeThreads' = 8, coveredRows' = 512, overlapRows' = 0,
        unpackPasses' = 4, fp8CodesVerified' = 254, maxUlpDrift' = 0,
        tileScaleMismatch' = false
      })
      .expect(not(invFp8BitUnpackExact) and not(invAll))

  // Mutant 3: Non-zero ULP drift from reordered 4B x 4N FMA violates invBatch4x4ZeroUlpOrder.
  run ulpDriftMutantCaughtTest =
    init
      .then(all {
        phase' = "EXECUTED", dtype' = "MXFP4",
        B' = 16, N' = 512, K' = 512, br' = 64, bc' = 64,
        activeThreads' = 8, coveredRows' = 512, overlapRows' = 0,
        unpackPasses' = 4, fp8CodesVerified' = 256, maxUlpDrift' = 1,
        tileScaleMismatch' = false
      })
      .expect(not(invBatch4x4ZeroUlpOrder) and not(invAll))

  // Mutant 4: Thread-slice row overlap violates invThreadSlicesDisjointComplete.
  run threadSliceOverlapMutantCaughtTest =
    init
      .then(all {
        phase' = "EXECUTED", dtype' = "FP8_2D_BLOCK",
        B' = 16, N' = 67, K' = 256, br' = 64, bc' = 64,
        activeThreads' = 8, coveredRows' = 67, overlapRows' = 4,
        unpackPasses' = 4, fp8CodesVerified' = 256, maxUlpDrift' = 0,
        tileScaleMismatch' = false
      })
      .expect(not(invThreadSlicesDisjointComplete) and not(invAll))

  // Mutant 5: Dropped tail rows (coveredRows < N) violates invThreadSlicesDisjointComplete.
  run droppedTailRowsMutantCaughtTest =
    init
      .then(all {
        phase' = "EXECUTED", dtype' = "BF16",
        B' = 4, N' = 67, K' = 256, br' = 64, bc' = 64,
        activeThreads' = 4, coveredRows' = 64, overlapRows' = 0,
        unpackPasses' = 1, fp8CodesVerified' = 256, maxUlpDrift' = 0,
        tileScaleMismatch' = false
      })
      .expect(not(invThreadSlicesDisjointComplete) and not(invAll))

  // Mutant 6: Regression to naive B=16 unpack passes violates invWeightUnpackReuse4x.
  run naiveUnpackRegressionMutantCaughtTest =
    init
      .then(all {
        phase' = "EXECUTED", dtype' = "MXFP4",
        B' = 16, N' = 512, K' = 512, br' = 64, bc' = 64,
        activeThreads' = 8, coveredRows' = 512, overlapRows' = 0,
        unpackPasses' = 16, fp8CodesVerified' = 256, maxUlpDrift' = 0,
        tileScaleMismatch' = false
      })
      .expect(not(invWeightUnpackReuse4x) and not(invAll))

  // Mutant 7: Scale-tile mismatch on non-aligned bc violates invTileScaleIndexExact.
  run tileScaleMismatchMutantCaughtTest =
    init
      .then(all {
        phase' = "EXECUTED", dtype' = "FP8_2D_BLOCK",
        B' = 16, N' = 512, K' = 512, br' = 48, bc' = 32,
        activeThreads' = 8, coveredRows' = 512, overlapRows' = 0,
        unpackPasses' = 4, fp8CodesVerified' = 256, maxUlpDrift' = 0,
        tileScaleMismatch' = true
      })
      .expect(not(invTileScaleIndexExact) and not(invAll))
}
