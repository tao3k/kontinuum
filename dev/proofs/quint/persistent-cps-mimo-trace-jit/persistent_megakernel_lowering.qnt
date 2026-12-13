// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Model for Persistent Megakernel VM Multi-Op Subgraph
// Lowering, Hardware-Parametric Resident Occupancy, and Self-Resetting
// Atomic Work-Stealing Ring Safety.
//
// Companion to `dev/proofs/lean/persistent-cps-mimo/PersistentMegakernelVmSafety.lean`
// (`tao3k/lean-poo`) and `persistent_megakernel_lowering_adversarial.qnt` (`[NEG 23..26]`).

module persistent_megakernel_lowering {
  val MAX_POD_BUFS: int = 12
  val MAX_REGS_PER_THREAD: int = 56
  val QUANT_Q4_0: int = 2
  val QUANT_Q8_0: int = 8

  val KIND_FFN3: int = 1
  val KIND_FFN4: int = 2
  val KIND_QKV4: int = 3
  val KIND_FFN_CHAIN2: int = 4

  var computeUnits: int
  var kRes: int
  var activeTgs: int
  var stage0Done: int
  var totalStage1Tiles: int
  var stage1Cursor: int
  var stage1Done: int
  var totalStage2Tiles: int
  var stage2Cursor: int
  var stage2Done: int
  var exitArrived: int
  var ctrlResetCount: int
  var lastOpsCollapsed: int
  var lastDispatchesEmitted: int
  var occupancyViolationCount: int
  var regSpillViolationCount: int
  var chainDtypeViolationCount: int
  var prematureResetCount: int

  pure def opsConsumed(kind: int): int =
    if (kind == KIND_FFN3) 3
    else if (kind == KIND_FFN4) 4
    else if (kind == KIND_QKV4) 4
    else 8

  pure def bufsRequired(kind: int): int =
    if (kind == KIND_FFN3) 8
    else if (kind == KIND_FFN4) 8
    else if (kind == KIND_QKV4) 10
    else 12

  pure def vmSubgraphAdmitted(
    kind: int,
    batch: int,
    hiddenDim: int,
    ffnDim: int,
    wDtype: int,
    chainOk: bool,
    aliasOk: bool,
    cu: int,
    kr: int,
    regs: int
  ): bool =
    and {
      batch == 1,
      hiddenDim > 0,
      hiddenDim % 32 == 0,
      ffnDim > 0,
      ffnDim % 32 == 0,
      wDtype == QUANT_Q4_0,
      chainOk,
      aliasOk,
      cu > 0,
      kr > 0,
      regs <= MAX_REGS_PER_THREAD,
      bufsRequired(kind) <= MAX_POD_BUFS
    }

  pure def residentWorkers(cu: int, kr: int, maxTiles: int): int =
    val cap = cu * kr
    if (maxTiles <= 0) 0
    else if (cap < maxTiles) cap
    else maxTiles

  action init = all {
    computeUnits' = 19,
    kRes' = 2,
    activeTgs' = 0,
    stage0Done' = 0,
    totalStage1Tiles' = 0,
    stage1Cursor' = 0,
    stage1Done' = 0,
    totalStage2Tiles' = 0,
    stage2Cursor' = 0,
    stage2Done' = 0,
    exitArrived' = 0,
    ctrlResetCount' = 0,
    lastOpsCollapsed' = 0,
    lastDispatchesEmitted' = 0,
    occupancyViolationCount' = 0,
    regSpillViolationCount' = 0,
    chainDtypeViolationCount' = 0,
    prematureResetCount' = 0
  }

  action launchPersistentSubgraph(
    kind: int,
    batch: int,
    hiddenDim: int,
    ffnDim: int,
    wDtype: int,
    chainOk: bool,
    aliasOk: bool,
    regs: int,
    s1Tiles: int,
    s2Tiles: int
  ): bool =
    val ok = vmSubgraphAdmitted(kind, batch, hiddenDim, ffnDim, wDtype, chainOk, aliasOk, computeUnits, kRes, regs)
    val maxT = if (s1Tiles >= s2Tiles) s1Tiles else s2Tiles
    val tgs = if (ok) residentWorkers(computeUnits, kRes, maxT) else 0
    all {
      activeTgs == 0,
      s1Tiles > 0,
      s2Tiles >= 0,
      computeUnits' = computeUnits,
      kRes' = kRes,
      activeTgs' = tgs,
      stage0Done' = 0,
      totalStage1Tiles' = if (ok) s1Tiles else 0,
      stage1Cursor' = 0,
      stage1Done' = 0,
      totalStage2Tiles' = if (ok) s2Tiles else 0,
      stage2Cursor' = 0,
      stage2Done' = 0,
      exitArrived' = 0,
      ctrlResetCount' = ctrlResetCount,
      lastOpsCollapsed' = if (ok) opsConsumed(kind) else 0,
      lastDispatchesEmitted' = if (ok) 1 else opsConsumed(kind),
      occupancyViolationCount' = occupancyViolationCount,
      regSpillViolationCount' = regSpillViolationCount,
      chainDtypeViolationCount' = chainDtypeViolationCount,
      prematureResetCount' = prematureResetCount
    }

  action completeStage0Norm = all {
    activeTgs > 0,
    stage0Done == 0,
    stage0Done' = 1,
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
    ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount,
    regSpillViolationCount' = regSpillViolationCount,
    chainDtypeViolationCount' = chainDtypeViolationCount,
    prematureResetCount' = prematureResetCount
  }

  action stealStage1Tile = all {
    activeTgs > 0,
    stage0Done == 1,
    stage1Cursor < totalStage1Tiles,
    stage1Cursor' = stage1Cursor + 1,
    stage1Done' = stage1Done + 1,
    computeUnits' = computeUnits,
    kRes' = kRes,
    activeTgs' = activeTgs,
    stage0Done' = stage0Done,
    totalStage1Tiles' = totalStage1Tiles,
    totalStage2Tiles' = totalStage2Tiles,
    stage2Cursor' = stage2Cursor,
    stage2Done' = stage2Done,
    exitArrived' = exitArrived,
    ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount,
    regSpillViolationCount' = regSpillViolationCount,
    chainDtypeViolationCount' = chainDtypeViolationCount,
    prematureResetCount' = prematureResetCount
  }

  action stealStage2Tile = all {
    activeTgs > 0,
    stage0Done == 1,
    stage1Done == totalStage1Tiles,
    stage2Cursor < totalStage2Tiles,
    stage2Cursor' = stage2Cursor + 1,
    stage2Done' = stage2Done + 1,
    computeUnits' = computeUnits,
    kRes' = kRes,
    activeTgs' = activeTgs,
    stage0Done' = stage0Done,
    totalStage1Tiles' = totalStage1Tiles,
    stage1Cursor' = stage1Cursor,
    stage1Done' = stage1Done,
    totalStage2Tiles' = totalStage2Tiles,
    exitArrived' = exitArrived,
    ctrlResetCount' = ctrlResetCount,
    lastOpsCollapsed' = lastOpsCollapsed,
    lastDispatchesEmitted' = lastDispatchesEmitted,
    occupancyViolationCount' = occupancyViolationCount,
    regSpillViolationCount' = regSpillViolationCount,
    chainDtypeViolationCount' = chainDtypeViolationCount,
    prematureResetCount' = prematureResetCount
  }

  action exitWorkerAndMaybeSelfReset =
    val nextExit = exitArrived + 1
    val isLast = nextExit == activeTgs
    all {
      activeTgs > 0,
      stage0Done == 1,
      stage1Done == totalStage1Tiles,
      stage2Done == totalStage2Tiles,
      exitArrived < activeTgs,
      computeUnits' = computeUnits,
      kRes' = kRes,
      activeTgs' = if (isLast) 0 else activeTgs,
      stage0Done' = if (isLast) 0 else stage0Done,
      totalStage1Tiles' = if (isLast) 0 else totalStage1Tiles,
      stage1Cursor' = if (isLast) 0 else stage1Cursor,
      stage1Done' = if (isLast) 0 else stage1Done,
      totalStage2Tiles' = if (isLast) 0 else totalStage2Tiles,
      stage2Cursor' = if (isLast) 0 else stage2Cursor,
      stage2Done' = if (isLast) 0 else stage2Done,
      exitArrived' = if (isLast) 0 else nextExit,
      ctrlResetCount' = if (isLast) ctrlResetCount + 1 else ctrlResetCount,
      lastOpsCollapsed' = lastOpsCollapsed,
      lastDispatchesEmitted' = lastDispatchesEmitted,
      occupancyViolationCount' = occupancyViolationCount,
      regSpillViolationCount' = regSpillViolationCount,
      chainDtypeViolationCount' = chainDtypeViolationCount,
      prematureResetCount' = prematureResetCount
    }

  action step = any {
    launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 48, 512, 128),
    launchPersistentSubgraph(KIND_QKV4, 1, 2048, 2048, QUANT_Q4_0, true, true, 44, 192, 0),
    launchPersistentSubgraph(KIND_FFN_CHAIN2, 1, 1024, 4096, QUANT_Q4_0, true, true, 52, 256, 64),
    launchPersistentSubgraph(KIND_FFN4, 2, 2048, 8192, QUANT_Q4_0, true, true, 48, 512, 128),
    launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q8_0, true, true, 48, 512, 128),
    launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, false, true, 48, 512, 128),
    launchPersistentSubgraph(KIND_FFN4, 1, 2048, 8192, QUANT_Q4_0, true, true, 64, 512, 128),
    completeStage0Norm,
    stealStage1Tile,
    stealStage2Tile,
    exitWorkerAndMaybeSelfReset
  }

  val invResidentOccupancyBound: bool =
    activeTgs <= computeUnits * kRes

  val invStageDagOrdering: bool =
    and {
      stage1Done <= totalStage1Tiles,
      stage2Done <= totalStage2Tiles,
      (stage1Done > 0) implies (stage0Done == 1),
      (stage2Done > 0) implies (stage0Done == 1 and stage1Done == totalStage1Tiles),
      (exitArrived > 0) implies (stage0Done == 1 and stage1Done == totalStage1Tiles and stage2Done == totalStage2Tiles)
    }

  val invDispatchCollapse: bool =
    (lastOpsCollapsed > 0) implies (lastDispatchesEmitted == 1 and lastOpsCollapsed >= 3)

  val invZeroViolations: bool =
    and {
      occupancyViolationCount == 0,
      regSpillViolationCount == 0,
      chainDtypeViolationCount == 0,
      prematureResetCount == 0
    }

  val invAll: bool =
    and {
      invResidentOccupancyBound,
      invStageDagOrdering,
      invDispatchCollapse,
      invZeroViolations
    }
}
