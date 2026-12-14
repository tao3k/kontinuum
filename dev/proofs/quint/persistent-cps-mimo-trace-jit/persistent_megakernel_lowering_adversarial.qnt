// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentMegakernelLoweringSpec.lean`.
// Red-Blue Adversarial Verification for Persistent Megakernel VM Subgraph Lowering.

module persistent_megakernel_lowering_adversarial {
  import persistent_megakernel_lowering.* from "./persistent_megakernel_lowering"

  action neg23_OverOccupancyLaunch: bool = all {
    activeTgs' = ((computeUnits * kRes) + 1),
    occupancyViolationCount' = (occupancyViolationCount + 1),
    computeUnits' = computeUnits, kRes' = kRes, stage0Done' = stage0Done, totalStage1Tiles' = totalStage1Tiles, stage1Cursor' = stage1Cursor, stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles, stage2Cursor' = stage2Cursor, stage2Done' = stage2Done, exitArrived' = exitArrived, ctrlResetCount' = ctrlResetCount, lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted, regSpillViolationCount' = regSpillViolationCount, chainDtypeViolationCount' = chainDtypeViolationCount, prematureResetCount' = prematureResetCount,
  }

  action neg24_RegisterEnvelopeSpillAdmitted: bool = all {
    regSpillViolationCount' = (regSpillViolationCount + 1),
    computeUnits' = computeUnits, kRes' = kRes, activeTgs' = activeTgs, stage0Done' = stage0Done, totalStage1Tiles' = totalStage1Tiles, stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done, totalStage2Tiles' = totalStage2Tiles, stage2Cursor' = stage2Cursor, stage2Done' = stage2Done, exitArrived' = exitArrived, ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed, lastDispatchesEmitted' = lastDispatchesEmitted, occupancyViolationCount' = occupancyViolationCount, chainDtypeViolationCount' = chainDtypeViolationCount, prematureResetCount' = prematureResetCount,
  }

  action neg25_BrokenChainOrDtypeAdmitted: bool = all {
    chainDtypeViolationCount' = (chainDtypeViolationCount + 1),
    computeUnits' = computeUnits, kRes' = kRes, activeTgs' = activeTgs, stage0Done' = stage0Done, totalStage1Tiles' = totalStage1Tiles, stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done, totalStage2Tiles' = totalStage2Tiles, stage2Cursor' = stage2Cursor, stage2Done' = stage2Done, exitArrived' = exitArrived, ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed, lastDispatchesEmitted' = lastDispatchesEmitted, occupancyViolationCount' = occupancyViolationCount, regSpillViolationCount' = regSpillViolationCount, prematureResetCount' = prematureResetCount,
  }

  action neg26_PrematureCtrlSelfReset: bool = all {
    (activeTgs > 1),
    stage0Done' = 0,
    prematureResetCount' = (prematureResetCount + 1),
    ctrlResetCount' = (ctrlResetCount + 1),
    computeUnits' = computeUnits, kRes' = kRes, activeTgs' = activeTgs, totalStage1Tiles' = totalStage1Tiles, stage1Cursor' = stage1Cursor, stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles, stage2Cursor' = stage2Cursor, stage2Done' = stage2Done, exitArrived' = exitArrived, lastOpsCollapsed' = lastOpsCollapsed, lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount, regSpillViolationCount' = regSpillViolationCount, chainDtypeViolationCount' = chainDtypeViolationCount,
  }

  run blue_ffn4FullLifecycleTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 48, 2, 2))
      .expect(and {
    (activeTgs == 2),
    (lastOpsCollapsed == 4),
    (lastDispatchesEmitted == 1),
    invAll
  })
      .then(completeStage0Norm)
      .then(stealStage1Tile)
      .then(stealStage1Tile)
      .then(stealStage2Tile)
      .then(stealStage2Tile)
      .then(exitWorkerAndMaybeSelfReset)
      .then(exitWorkerAndMaybeSelfReset)
      .expect(and {
    (activeTgs == 0),
    (ctrlResetCount == 1),
    invAll
  })

  run blue_qkv4UnifiedWorkStealingTest =
    init
      .then(launchPersistentSubgraph(KIND_QKV4, 1, 2048, 2048, QUANT_Q4_0, true, true, 44, 3, 0))
      .expect(and {
    (activeTgs == 3),
    (lastOpsCollapsed == 4),
    (lastDispatchesEmitted == 1),
    invAll
  })
      .then(completeStage0Norm)
      .then(stealStage1Tile)
      .then(stealStage1Tile)
      .then(stealStage1Tile)
      .then(exitWorkerAndMaybeSelfReset)
      .then(exitWorkerAndMaybeSelfReset)
      .then(exitWorkerAndMaybeSelfReset)
      .expect(and {
    (activeTgs == 0),
    (ctrlResetCount == 1),
    invAll
  })

  run blue_failClosedRejectionTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN4, 2, 2048, 8192, QUANT_Q4_0, true, true, 48, 8, 4))
      .expect(and {
    (activeTgs == 0),
    (lastOpsCollapsed == 0),
    invAll
  })
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q8_0, true, true, 48, 8, 4))
      .expect(((activeTgs == 0) and invAll))
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, false, true, 48, 8, 4))
      .expect(((activeTgs == 0) and invAll))
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 64, 8, 4))
      .expect(((activeTgs == 0) and invAll))

  run blue_occupancyClampTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN_CHAIN2, 1, 4096, 14336, QUANT_Q4_0, true, true, 52, 896, 256))
      .expect(and {
    (activeTgs == 38),
    (lastOpsCollapsed == 8),
    invAll
  })
      .then(completeStage0Norm)

  run red_neg23_overOccupancyCaughtTest =
    init
      .then(neg23_OverOccupancyLaunch)
      .expect((not(invAll) and not(invResidentOccupancyBound)))

  run red_neg24_regSpillCaughtTest =
    init
      .then(neg24_RegisterEnvelopeSpillAdmitted)
      .expect((not(invAll) and not(invZeroViolations)))

  run red_neg25_chainDtypeCaughtTest =
    init
      .then(neg25_BrokenChainOrDtypeAdmitted)
      .expect((not(invAll) and not(invZeroViolations)))

  run red_neg26_prematureResetCaughtTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 48, 4, 2))
      .then(completeStage0Norm)
      .then(neg26_PrematureCtrlSelfReset)
      .expect((not(invAll) and not(invZeroViolations)))
}
