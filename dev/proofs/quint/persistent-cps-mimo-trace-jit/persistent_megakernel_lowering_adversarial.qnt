// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Verification & Negative Mutants [NEG 23..26] for
// Persistent Megakernel VM Multi-Op Subgraph Lowering.
//
// Every `[NEG]` mutant injects a real hardware/compiler bug and proves that
// `invAll` catches it immediately (all 8 tests must pass via `quint test`).

module persistent_megakernel_lowering_adversarial {
  import persistent_megakernel_lowering.* from "./persistent_megakernel_lowering"

  // [NEG 23] Over-occupancy launch exceeding `computeUnits * kRes` (Apple GPU watchdog deadlock)
  action neg23_OverOccupancyLaunch = all {
    activeTgs' = (computeUnits * kRes) + 1,
    occupancyViolationCount' = occupancyViolationCount + 1,
    computeUnits' = computeUnits,
    kRes' = kRes,
    stage0Done' = stage0Done,
    totalStage1Tiles' = totalStage1Tiles,
    stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles,
    stage2Cursor' = stage2Cursor,
    stage2Done' = stage2Done,
    exitArrived' = exitArrived,
    ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    regSpillViolationCount' = regSpillViolationCount,
    chainDtypeViolationCount' = chainDtypeViolationCount,
    prematureResetCount' = prematureResetCount
  }

  // [NEG 24] Register-envelope union spill (`regs > MAX_REGS_PER_THREAD`) admitted
  action neg24_RegisterEnvelopeSpillAdmitted = all {
    regSpillViolationCount' = regSpillViolationCount + 1,
    computeUnits' = computeUnits,
    kRes' = kRes,
    activeTgs' = activeTgs,
    stage0Done' = stage0Done,
    totalStage1Tiles' = totalStage1Tiles,
    stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles,
    stage2Cursor' = stage2Cursor,
    stage2Done' = stage2Done,
    exitArrived' = exitArrived,
    ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount,
    chainDtypeViolationCount' = chainDtypeViolationCount,
    prematureResetCount' = prematureResetCount
  }

  // [NEG 25] Broken buffer chain or unsupported quant dtype admitted into fused megakernel
  action neg25_BrokenChainOrDtypeAdmitted = all {
    chainDtypeViolationCount' = chainDtypeViolationCount + 1,
    computeUnits' = computeUnits,
    kRes' = kRes,
    activeTgs' = activeTgs,
    stage0Done' = stage0Done,
    totalStage1Tiles' = totalStage1Tiles,
    stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles,
    stage2Cursor' = stage2Cursor,
    stage2Done' = stage2Done,
    exitArrived' = exitArrived,
    ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount,
    regSpillViolationCount' = regSpillViolationCount,
    prematureResetCount' = prematureResetCount
  }

  // [NEG 26] Premature `ctrl` self-reset while sibling workers remain active
  action neg26_PrematureCtrlSelfReset = all {
    activeTgs > 1,
    stage0Done' = 0,
    prematureResetCount' = prematureResetCount + 1,
    computeUnits' = computeUnits,
    kRes' = kRes,
    activeTgs' = activeTgs,
    totalStage1Tiles' = totalStage1Tiles,
    stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles,
    stage2Cursor' = stage2Cursor,
    stage2Done' = stage2Done,
    exitArrived' = exitArrived,
    ctrlResetCount' = ctrlResetCount + 1,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount,
    regSpillViolationCount' = regSpillViolationCount,
    chainDtypeViolationCount' = chainDtypeViolationCount
  }

  // Blue-team positive test 1: Full 4-op FFN subgraph lifecycle (4 ops -> 1 dispatch + clean self-reset)
  run blue_ffn4FullLifecycleTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 48, 2, 2))
      .then(all { assert(activeTgs == 2), assert(lastOpsCollapsed == 4), assert(lastDispatchesEmitted == 1), assert(invAll), completeStage0Norm })
      .then(stealStage1Tile)
      .then(stealStage1Tile)
      .then(stealStage2Tile)
      .then(stealStage2Tile)
      .then(exitWorkerAndMaybeSelfReset)
      .then(exitWorkerAndMaybeSelfReset)
      .then(all { assert(activeTgs == 0), assert(ctrlResetCount == 1), assert(invAll), init })

  // Blue-team positive test 2: Full 4-op QKV subgraph lifecycle (4 ops -> 1 dispatch, 0 stage2 tiles)
  run blue_qkv4UnifiedWorkStealingTest =
    init
      .then(launchPersistentSubgraph(KIND_QKV4, 1, 2048, 2048, QUANT_Q4_0, true, true, 44, 3, 0))
      .then(all { assert(activeTgs == 3), assert(lastOpsCollapsed == 4), assert(lastDispatchesEmitted == 1), assert(invAll), completeStage0Norm })
      .then(stealStage1Tile)
      .then(stealStage1Tile)
      .then(stealStage1Tile)
      .then(exitWorkerAndMaybeSelfReset)
      .then(exitWorkerAndMaybeSelfReset)
      .then(exitWorkerAndMaybeSelfReset)
      .then(all { assert(activeTgs == 0), assert(ctrlResetCount == 1), assert(invAll), init })

  // Blue-team positive test 3: Fail-closed rejection on batch=2, Q8_0, broken chain, and register spill
  run blue_failClosedRejectionTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN4, 2, 2048, 8192, QUANT_Q4_0, true, true, 48, 8, 4))
      .then(all { assert(activeTgs == 0), assert(lastOpsCollapsed == 0), assert(invAll),
                  launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q8_0, true, true, 48, 8, 4) })
      .then(all { assert(activeTgs == 0), assert(invAll),
                  launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, false, true, 48, 8, 4) })
      .then(all { assert(activeTgs == 0), assert(invAll),
                  launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 64, 8, 4) })
      .then(all { assert(activeTgs == 0), assert(invAll), init })

  // Blue-team positive test 4: Hardware-parametric occupancy clamping on large tile grid
  run blue_occupancyClampTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN_CHAIN2, 1, 4096, 14336, QUANT_Q4_0, true, true, 52, 896, 256))
      .then(all { assert(activeTgs == 38), assert(lastOpsCollapsed == 8), assert(invAll), completeStage0Norm })

  // Red-team negative mutant [NEG 23]: Over-occupancy launch caught
  run red_neg23_overOccupancyCaughtTest =
    init
      .then(neg23_OverOccupancyLaunch)
      .then(all { assert(not(invAll)), assert(not(invResidentOccupancyBound)), init })

  // Red-team negative mutant [NEG 24]: Register envelope spill caught
  run red_neg24_regSpillCaughtTest =
    init
      .then(neg24_RegisterEnvelopeSpillAdmitted)
      .then(all { assert(not(invAll)), assert(not(invZeroViolations)), init })

  // Red-team negative mutant [NEG 25]: Broken chain / dtype mismatch caught
  run red_neg25_chainDtypeCaughtTest =
    init
      .then(neg25_BrokenChainOrDtypeAdmitted)
      .then(all { assert(not(invAll)), assert(not(invZeroViolations)), init })

  // Red-team negative mutant [NEG 26]: Premature self-reset caught
  run red_neg26_prematureResetCaughtTest =
    init
      .then(launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 48, 4, 2))
      .then(completeStage0Norm)
      .then(neg26_PrematureCtrlSelfReset)
      .then(all { assert(not(invAll)), assert(not(invZeroViolations)), init })
}
