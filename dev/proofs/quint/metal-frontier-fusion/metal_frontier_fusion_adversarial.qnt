// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #43 (ADR-0035):
// Unified 0-ULP Parametric Frontier Metal Fusion & Zero-Spill AMX Tiling.

module metal_frontier_fusion_adversarial {
  import metal_frontier_fusion.* from "./metal_frontier_fusion"

  // Mutant 1: Happy-path Qwen2.5-3B BF16 + Mixed-Precision Frontier (2D-FP8 + MXFP4 MoE).
  run happyPathFrontierMetalFusionTest =
    init
      .then(dispatchExtGemm("BF16", 8, 11008, 2048))
      .expect(invAll and bm == 8 and bn == 32 and tgSramBytes == 10880)
      .then(dispatchFusedSwiglu("BF16", 8, 11008, 2048))
      .expect(invAll and dispatchesIssued == 1 and unfusedDispatches == 3 and accumPerSg == 2)
      .then(dispatchFusedMultiProj("FP8_2D_BLOCK", 8, 512, 4))
      .expect(invAll and dispatchesIssued == 1 and unfusedDispatches == 4)
      .then(dispatchMoeParallelFused8x8("MXFP4", 16, 512))
      .expect(invAll and tgSramBytes == 3456 and accumPerSg == 2)

  // Mutant 2: Non-zero ULP drift from non-step-8 MMA order violates invZeroUlpExact.
  run ulpDriftMutantCaughtTest =
    init
      .then(all {
        mode' = "FUSED_SWIGLU", dtype' = "BF16", B' = 8, K' = 2048, nProjs' = 2,
        bm' = 8, bn' = 32, tgSramBytes' = 10880, accumPerSg' = 2,
        dispatchesIssued' = 1, unfusedDispatches' = 3, maxUlpDrift' = 1,
        dtypeMismatchRejected' = true, kAlignRejected' = true, allTilesDisjointComplete' = true
      })
      .expect(not(invZeroUlpExact) and not(invAll))

  // Mutant 3: TG SRAM overflow (> 16 KB) in fused decode kernel violates invTgSramOccupancyBound.
  run tgSramOverflowMutantCaughtTest =
    init
      .then(all {
        mode' = "FUSED_SWIGLU", dtype' = "FP8_2D_BLOCK", B' = 8, K' = 512, nProjs' = 2,
        bm' = 8, bn' = 64, tgSramBytes' = 18432, accumPerSg' = 2,
        dispatchesIssued' = 1, unfusedDispatches' = 3, maxUlpDrift' = 0,
        dtypeMismatchRejected' = true, kAlignRejected' = true, allTilesDisjointComplete' = true
      })
      .expect(not(invTgSramOccupancyBound) and not(invAll))

  // Mutant 4: Register-spilling 4-accumulator MoE fused 8x16 violates invZeroSpillAccumulatorBound.
  run moeRegisterSpillMutantCaughtTest =
    init
      .then(all {
        mode' = "MOE_FUSED_8X8", dtype' = "MXFP4", B' = 16, K' = 512, nProjs' = 2,
        bm' = 8, bn' = 16, tgSramBytes' = 3456, accumPerSg' = 4,
        dispatchesIssued' = 1, unfusedDispatches' = 3, maxUlpDrift' = 0,
        dtypeMismatchRejected' = true, kAlignRejected' = true, allTilesDisjointComplete' = true
      })
      .expect(not(invZeroSpillAccumulatorBound) and not(invAll))

  // Mutant 5: Unfused dispatch regression in fused mode violates invFusionStrictDispatchReduction.
  run noDispatchReductionMutantCaughtTest =
    init
      .then(all {
        mode' = "FUSED_MULTI_PROJ", dtype' = "BF16", B' = 8, K' = 2048, nProjs' = 3,
        bm' = 8, bn' = 32, tgSramBytes' = 10880, accumPerSg' = 1,
        dispatchesIssued' = 3, unfusedDispatches' = 3, maxUlpDrift' = 0,
        dtypeMismatchRejected' = true, kAlignRejected' = true, allTilesDisjointComplete' = true
      })
      .expect(not(invFusionStrictDispatchReduction) and not(invAll))

  // Mutant 6: Accepting mismatched Gate/Up dtypes violates invFailClosedTypeAndAlign.
  run heterogeneousDtypeBypassMutantCaughtTest =
    init
      .then(all {
        mode' = "FUSED_SWIGLU", dtype' = "MXFP4", B' = 8, K' = 256, nProjs' = 2,
        bm' = 8, bn' = 32, tgSramBytes' = 10880, accumPerSg' = 2,
        dispatchesIssued' = 1, unfusedDispatches' = 3, maxUlpDrift' = 0,
        dtypeMismatchRejected' = false, kAlignRejected' = true, allTilesDisjointComplete' = true
      })
      .expect(not(invFailClosedTypeAndAlign) and not(invAll))

  // Mutant 7: Unaligned K on Q4_K_M (128 % 256 != 0) or incomplete tile coverage caught.
  run unalignedKAndIncompleteTileMutantCaughtTest =
    init
      .then(all {
        mode' = "FUSED_MULTI_PROJ", dtype' = "Q4_K_M", B' = 8, K' = 128, nProjs' = 3,
        bm' = 8, bn' = 32, tgSramBytes' = 10880, accumPerSg' = 1,
        dispatchesIssued' = 1, unfusedDispatches' = 3, maxUlpDrift' = 0,
        dtypeMismatchRejected' = true, kAlignRejected' = true, allTilesDisjointComplete' = false
      })
      .expect(not(invFailClosedTypeAndAlign) and not(invTilePartitionComplete) and not(invAll))
}
