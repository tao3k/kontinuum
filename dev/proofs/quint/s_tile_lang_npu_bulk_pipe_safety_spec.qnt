// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/STileLangNpuPipeSpec.lean`.
// S-Tile-Lang NPU Bulk-Tile, 5-Tier Routing, Operational Buffer-Liveness WAR & 3-Stage Ring Safety.

module s_tile_lang_npu_pipe_core {
  pure val CAP_UB = 196608
  pure val CAP_L1 = 524288
  pure val CAP_L0A = 65536
  pure val CAP_L0B = 65536
  pure val CAP_L0C = 131072

  var illegalDmaAdmitted: bool
  var slot0Pending: bool
  var slot1Pending: bool
  var l1Slot0Live: bool
  var inWs0Live: bool
  var outWs0Live: bool
  var reentryFault: bool
  var unmatchedWaitFault: bool
  var aicCrossSent: int
  var aivCrossWaited: int
  var l0aUsedBytes: int
  var ubUsedBytes: int
  var doubleBuffer: int
  var kAccumCount: int
  var kOrderFault: bool
  var paretoUnsafeWinner: bool
  var warClobberFault: bool
  var wsWarClobberFault: bool
  var prologueWarClobberFault: bool

  action init = all {
    illegalDmaAdmitted' = false,
    slot0Pending' = false,
    slot1Pending' = false,
    l1Slot0Live' = false,
    inWs0Live' = false,
    outWs0Live' = false,
    reentryFault' = false,
    unmatchedWaitFault' = false,
    aicCrossSent' = 0,
    aivCrossWaited' = 0,
    l0aUsedBytes' = 0,
    ubUsedBytes' = 0,
    doubleBuffer' = 2,
    kAccumCount' = 0,
    kOrderFault' = false,
    paretoUnsafeWinner' = false,
    warClobberFault' = false,
    wsWarClobberFault' = false,
    prologueWarClobberFault' = false,
  }

  action aiv0UnpackToInWs0: bool = all {
    not(inWs0Live),
    inWs0Live' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, outWs0Live' = outWs0Live, reentryFault' = reentryFault,
    unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer,
    kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action legalDmaGmToL1: bool = all {
    not(slot0Pending),
    not(l1Slot0Live),
    inWs0Live,
    slot0Pending' = true,
    l1Slot0Live' = true,
    inWs0Live' = false,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot1Pending' = slot1Pending, outWs0Live' = outWs0Live, reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent,
    aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault,
    paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action waitSlot0AndLoadL0A: bool = all {
    slot0Pending,
    l1Slot0Live,
    (((l0aUsedBytes + 16384) * doubleBuffer) <= CAP_L0A),
    slot0Pending' = false,
    l1Slot0Live' = false,
    l0aUsedBytes' = (l0aUsedBytes + 16384),
    illegalDmaAdmitted' = illegalDmaAdmitted, slot1Pending' = slot1Pending, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live, reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault,
    aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault,
    paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action setSlot1Mte1ToCube: bool = all {
    not(slot1Pending),
    slot1Pending' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live, reentryFault' = reentryFault,
    unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer,
    kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action waitSlot1AndEmitCrossCore: bool = all {
    slot1Pending,
    not(outWs0Live),
    (aicCrossSent < 8),
    slot1Pending' = false,
    outWs0Live' = true,
    aicCrossSent' = (aicCrossSent + 1),
    kAccumCount' = (kAccumCount + 1),
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault,
    aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner,
    warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action aivConsumeCrossCoreAndAllocUb: bool = all {
    (aivCrossWaited < aicCrossSent),
    outWs0Live,
    (((ubUsedBytes + 32768) * doubleBuffer) <= CAP_UB),
    aivCrossWaited' = (aivCrossWaited + 1),
    outWs0Live' = false,
    ubUsedBytes' = (ubUsedBytes + 32768),
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, reentryFault' = reentryFault,
    unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, l0aUsedBytes' = l0aUsedBytes, doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault,
    paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action releaseTilePools: bool = all {
    (aivCrossWaited == aicCrossSent),
    not(outWs0Live),
    l0aUsedBytes' = 0,
    ubUsedBytes' = 0,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount,
    kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action baseStep = any {
    aiv0UnpackToInWs0,
    legalDmaGmToL1,
    waitSlot0AndLoadL0A,
    setSlot1Mte1ToCube,
    waitSlot1AndEmitCrossCore,
    aivConsumeCrossCoreAndAllocUb,
    releaseTilePools,
  }

  val invNoIllegalDmaRoute = not(illegalDmaAdmitted)
  val invNoPipeDeadlockOrReentry = and {
    not(reentryFault),
    not(unmatchedWaitFault)
  }
  val invMultiPoolSramZeroOverflow = and {
    ((l0aUsedBytes * doubleBuffer) <= CAP_L0A),
    ((ubUsedBytes * doubleBuffer) <= CAP_UB)
  }
  val invCrossCoreCausalOrder = and {
    (aivCrossWaited >= 0),
    (aivCrossWaited <= aicCrossSent)
  }
  val invKLoop0UlpSequentialOrder = and {
    not(kOrderFault),
    (kAccumCount == aicCrossSent)
  }
  val invParetoWinnerAdmitsOnlySafe = not(paretoUnsafeWinner)
  val invNoBufferWarClobber = not(warClobberFault)
  val invNoWorkspaceWarClobber = not(wsWarClobberFault)
  val invNoPrologueUnpackWarClobber = not(prologueWarClobberFault)

  val invAll = all {
    invNoIllegalDmaRoute,
    invNoPipeDeadlockOrReentry,
    invMultiPoolSramZeroOverflow,
    invCrossCoreCausalOrder,
    invKLoop0UlpSequentialOrder,
    invParetoWinnerAdmitsOnlySafe,
    invNoBufferWarClobber,
    invNoWorkspaceWarClobber,
    invNoPrologueUnpackWarClobber,
  }
}

module s_tile_lang_npu_bulk_pipe_safety_spec {
  import s_tile_lang_npu_pipe_core.*
  export s_tile_lang_npu_pipe_core.*

  action step = baseStep
}

module neg_illegal_gm_to_l0c_bypass_admitted {
  import s_tile_lang_npu_pipe_core.*

  action bugAdmitGmToL0C: bool = all {
    illegalDmaAdmitted' = true,
    slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live, reentryFault' = reentryFault,
    unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer,
    kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    baseStep,
    bugAdmitGmToL0C,
  }
}

module neg_reentrant_setflag_same_event_slot {
  import s_tile_lang_npu_pipe_core.*

  action bugReentrantSetFlag0: bool = all {
    slot0Pending,
    reentryFault' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer,
    kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    baseStep,
    bugReentrantSetFlag0,
  }
}

module neg_double_buffer_l0a_sram_overflow {
  import s_tile_lang_npu_pipe_core.*

  action waitSlot0AndLoadL0A__mut: bool = all {
    slot0Pending,
    l1Slot0Live,
    slot0Pending' = false,
    l1Slot0Live' = false,
    l0aUsedBytes' = (l0aUsedBytes + 40960),
    illegalDmaAdmitted' = illegalDmaAdmitted, slot1Pending' = slot1Pending, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live, reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault,
    aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault,
    paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    aiv0UnpackToInWs0,
    legalDmaGmToL1,
    waitSlot0AndLoadL0A__mut,
    setSlot1Mte1ToCube,
    waitSlot1AndEmitCrossCore,
    aivConsumeCrossCoreAndAllocUb,
    releaseTilePools,
  }
}

module neg_orphaned_aiv_cross_core_wait_deadlock {
  import s_tile_lang_npu_pipe_core.*

  action aivConsumeCrossCoreAndAllocUb__mut: bool = all {
    aivCrossWaited' = (aivCrossWaited + 1),
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes, doubleBuffer' = doubleBuffer,
    kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    aiv0UnpackToInWs0,
    legalDmaGmToL1,
    waitSlot0AndLoadL0A,
    setSlot1Mte1ToCube,
    waitSlot1AndEmitCrossCore,
    aivConsumeCrossCoreAndAllocUb__mut,
    releaseTilePools,
  }
}

module neg_out_of_order_kloop_fp32_accum {
  import s_tile_lang_npu_pipe_core.*

  action bugReassociatePingPongKAccum: bool = all {
    (kAccumCount >= 1),
    kOrderFault' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes,
    doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    baseStep,
    bugReassociatePingPongKAccum,
  }
}

module neg_pareto_selects_unsafe_overflow_candidate {
  import s_tile_lang_npu_pipe_core.*

  action bugAdmitUnsafeParetoWinner: bool = all {
    (l0aUsedBytes > 0),
    paretoUnsafeWinner' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes,
    doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    baseStep,
    bugAdmitUnsafeParetoWinner,
  }
}

module neg_mte2_overwrites_l1_before_mte1_war_barrier {
  import s_tile_lang_npu_pipe_core.*

  action bugOverwriteLiveL1BeforeMte1War: bool = all {
    l1Slot0Live,
    warClobberFault' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes,
    doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, wsWarClobberFault' = wsWarClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    baseStep,
    bugOverwriteLiveL1BeforeMte1War,
  }
}

module neg_aic_overwrites_workspace_before_aiv_cross_core_war {
  import s_tile_lang_npu_pipe_core.*

  action bugOverwriteLiveOutWs0BeforeEpiWar: bool = all {
    outWs0Live,
    wsWarClobberFault' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes,
    doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, prologueWarClobberFault' = prologueWarClobberFault,
  }

  action step = any {
    baseStep,
    bugOverwriteLiveOutWs0BeforeEpiWar,
  }
}

module neg_aiv_prologue_overwrites_unpacked_buffer_before_aic_war {
  import s_tile_lang_npu_pipe_core.*

  action bugOverwriteLiveInWs0BeforeProWar: bool = all {
    inWs0Live,
    prologueWarClobberFault' = true,
    illegalDmaAdmitted' = illegalDmaAdmitted, slot0Pending' = slot0Pending, slot1Pending' = slot1Pending, l1Slot0Live' = l1Slot0Live, inWs0Live' = inWs0Live, outWs0Live' = outWs0Live,
    reentryFault' = reentryFault, unmatchedWaitFault' = unmatchedWaitFault, aicCrossSent' = aicCrossSent, aivCrossWaited' = aivCrossWaited, l0aUsedBytes' = l0aUsedBytes, ubUsedBytes' = ubUsedBytes,
    doubleBuffer' = doubleBuffer, kAccumCount' = kAccumCount, kOrderFault' = kOrderFault, paretoUnsafeWinner' = paretoUnsafeWinner, warClobberFault' = warClobberFault, wsWarClobberFault' = wsWarClobberFault,
  }

  action step = any {
    baseStep,
    bugOverwriteLiveInWs0BeforeProWar,
  }
}
