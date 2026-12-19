// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPreWiredExpertSlabPoolSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_pre_wired_expert_slab_pool_base {
  var nLayers: int
  var nExperts: int
  var topK: int
  var capPerLayer: int
  var hotCoreCap: int
  var wholeFileChunksBound: int
  var monolithicExpsBound: int
  var dynamicDecodeBufCreates: int
  var dynamicDecodeBufDestroys: int
  var liveResidentSlots: int
  var activeWaveSize: int
  var submitEpoch: int
  var completedEpoch: int
  var maxCopiedSlotGpuEpoch: int
  var inFlightTickets: int
  var wiredMb: int
  var wiredBudgetMb: int
  var coarseChunkErr: int
  var decodeChurnErr: int
  var um2aOverflowErr: int
  var copyWarRaceErr: int
  var waveOverflowErr: int
  var slotAliasErr: int
  var monolithicExpsErr: int

  action init = all {
    nLayers' = 30,
    nExperts' = 128,
    topK' = 8,
    capPerLayer' = 28,
    hotCoreCap' = 20,
    wholeFileChunksBound' = 0,
    monolithicExpsBound' = 0,
    dynamicDecodeBufCreates' = 0,
    dynamicDecodeBufDestroys' = 0,
    liveResidentSlots' = 0,
    activeWaveSize' = 0,
    submitEpoch' = 0,
    completedEpoch' = 0,
    maxCopiedSlotGpuEpoch' = 0,
    inFlightTickets' = 0,
    wiredMb' = 4854,
    wiredBudgetMb' = 4901,
    coarseChunkErr' = 0,
    decodeChurnErr' = 0,
    um2aOverflowErr' = 0,
    copyWarRaceErr' = 0,
    waveOverflowErr' = 0,
    slotAliasErr' = 0,
    monolithicExpsErr' = 0,
  }

  action allocateContiguousPools: bool = all {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (wiredMb <= wiredBudgetMb),
    liveResidentSlots' = 840,
    activeWaveSize' = 0,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch,
    inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr,
    copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action stageColdMissesIntoQuiescedSlots: bool = all {
    (dynamicDecodeBufCreates == 0),
    (dynamicDecodeBufDestroys == 0),
    (completedEpoch <= submitEpoch),
    (liveResidentSlots <= 840),
    maxCopiedSlotGpuEpoch' = completedEpoch,
    activeWaveSize' = topK,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr,
    copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action submitOverlappedDecodeWave: bool = all {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (dynamicDecodeBufCreates == 0),
    (topK <= capPerLayer),
    (submitEpoch < 64),
    submitEpoch' = (submitEpoch + 1),
    inFlightTickets' = (inFlightTickets + 1),
    activeWaveSize' = topK,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, completedEpoch' = completedEpoch, maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch,
    wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr, copyWarRaceErr' = copyWarRaceErr,
    waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action completeTicketAdvanceEpoch: bool = all {
    (inFlightTickets >= 1),
    (completedEpoch < submitEpoch),
    completedEpoch' = submitEpoch,
    inFlightTickets' = 0,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, submitEpoch' = submitEpoch,
    maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr,
    copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action runPrefillHotLastWave: bool = all {
    (inFlightTickets == 0),
    (capPerLayer <= 32),
    (wiredMb <= wiredBudgetMb),
    (submitEpoch < 64),
    submitEpoch' = (submitEpoch + 1),
    completedEpoch' = (submitEpoch + 1),
    maxCopiedSlotGpuEpoch' = completedEpoch,
    activeWaveSize' = capPerLayer,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb,
    wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr, copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr,
    slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action closeSessionDrainPools: bool = all {
    (inFlightTickets == 0),
    liveResidentSlots' = 0,
    activeWaveSize' = 0,
    wiredMb' = 0,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch,
    inFlightTickets' = inFlightTickets, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr, copyWarRaceErr' = copyWarRaceErr,
    waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action baseStep = any {
    allocateContiguousPools,
    stageColdMissesIntoQuiescedSlots,
    submitOverlappedDecodeWave,
    completeTicketAdvanceEpoch,
    runPrefillHotLastWave,
    closeSessionDrainPools,
  }

  val preWiredPoolWiredChurnAndEpochInv = and {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (dynamicDecodeBufCreates == 0),
    (dynamicDecodeBufDestroys == 0),
    (topK <= capPerLayer),
    (capPerLayer <= 32),
    ((hotCoreCap + topK) == capPerLayer),
    (liveResidentSlots <= 840),
    (activeWaveSize <= capPerLayer),
    (completedEpoch <= submitEpoch),
    (maxCopiedSlotGpuEpoch <= completedEpoch),
    (wiredMb <= wiredBudgetMb)
  }
  val zeroPreWiredPoolFaultsInv = and {
    (coarseChunkErr == 0),
    (decodeChurnErr == 0),
    (um2aOverflowErr == 0),
    (copyWarRaceErr == 0),
    (waveOverflowErr == 0),
    (slotAliasErr == 0),
    (monolithicExpsErr == 0)
  }

  val invAll = all {
    preWiredPoolWiredChurnAndEpochInv,
    zeroPreWiredPoolFaultsInv,
  }
}

module ics_pre_wired_expert_slab_pool_spec {
  import ics_pre_wired_expert_slab_pool_base.*
  export ics_pre_wired_expert_slab_pool_base.*

  action step = baseStep

  run happyPathPreWiredSlabPoolRun =
    init
      .then(allocateContiguousPools)
      .then(runPrefillHotLastWave)
      .then(stageColdMissesIntoQuiescedSlots)
      .then(submitOverlappedDecodeWave)
      .then(completeTicketAdvanceEpoch)
      .then(closeSessionDrainPools)
      .expect(and {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (dynamicDecodeBufCreates == 0),
    (dynamicDecodeBufDestroys == 0),
    (liveResidentSlots == 0),
    (wiredMb <= wiredBudgetMb),
    (maxCopiedSlotGpuEpoch <= completedEpoch),
    (coarseChunkErr == 0),
    (decodeChurnErr == 0),
    (um2aOverflowErr == 0),
    (copyWarRaceErr == 0),
    (waveOverflowErr == 0),
    (slotAliasErr == 0),
    (monolithicExpsErr == 0)
  })
}

module neg1_coarse_whole_file_chunk_leak {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugBindCoarse256MbChunkAlongsidePool: bool = all {
    (coarseChunkErr == 0),
    coarseChunkErr' = 1,
    wholeFileChunksBound' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, monolithicExpsBound' = monolithicExpsBound,
    dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr,
    copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action step = any {
    baseStep,
    bugBindCoarse256MbChunkAlongsidePool,
  }
}

module neg2_decode_dynamic_buf_churn {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugAllocateDynamicMtlBufferDuringDecode: bool = all {
    (decodeChurnErr == 0),
    decodeChurnErr' = 1,
    dynamicDecodeBufCreates' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, um2aOverflowErr' = um2aOverflowErr,
    copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action step = any {
    baseStep,
    bugAllocateDynamicMtlBufferDuringDecode,
  }
}

module neg3_um2a_wired_cap_overflow {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugExceedUm2aWiredBudgetWithOversizedPool: bool = all {
    (um2aOverflowErr == 0),
    um2aOverflowErr' = 1,
    wiredMb' = 5237,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, inFlightTickets' = inFlightTickets, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr,
    copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action step = any {
    baseStep,
    bugExceedUm2aWiredBudgetWithOversizedPool,
  }
}

module neg4_inflight_slot_copy_war_race {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugOverwritePoolSlotBeforeGpuEpochCompletes: bool = all {
    (copyWarRaceErr == 0),
    copyWarRaceErr' = 1,
    submitEpoch' = 5,
    completedEpoch' = 4,
    maxCopiedSlotGpuEpoch' = 5,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, inFlightTickets' = inFlightTickets,
    wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr, waveOverflowErr' = waveOverflowErr,
    slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action step = any {
    baseStep,
    bugOverwritePoolSlotBeforeGpuEpochCompletes,
  }
}

module neg5_oversized_microwave_breaches_pool_cap {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugEmitMicroWaveLargerThanPoolCap: bool = all {
    (waveOverflowErr == 0),
    waveOverflowErr' = 1,
    activeWaveSize' = 29,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr,
    um2aOverflowErr' = um2aOverflowErr, copyWarRaceErr' = copyWarRaceErr, slotAliasErr' = slotAliasErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action step = any {
    baseStep,
    bugEmitMicroWaveLargerThanPoolCap,
  }
}

module neg6_resident_slot_alias_corrupts_weights {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugAssignTwoDistinctExpertsToSamePoolSlot: bool = all {
    (slotAliasErr == 0),
    slotAliasErr' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    monolithicExpsBound' = monolithicExpsBound, dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr,
    decodeChurnErr' = decodeChurnErr, um2aOverflowErr' = um2aOverflowErr, copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, monolithicExpsErr' = monolithicExpsErr,
  }

  action step = any {
    baseStep,
    bugAssignTwoDistinctExpertsToSamePoolSlot,
  }
}

module neg7_monolithic_exps_bound_with_pool_cert {
  import ics_pre_wired_expert_slab_pool_base.*

  action bugBindMonolithicExpsTensorWhileClaimingPool: bool = all {
    (monolithicExpsErr == 0),
    monolithicExpsErr' = 1,
    monolithicExpsBound' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, hotCoreCap' = hotCoreCap, wholeFileChunksBound' = wholeFileChunksBound,
    dynamicDecodeBufCreates' = dynamicDecodeBufCreates, dynamicDecodeBufDestroys' = dynamicDecodeBufDestroys, liveResidentSlots' = liveResidentSlots, activeWaveSize' = activeWaveSize, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    maxCopiedSlotGpuEpoch' = maxCopiedSlotGpuEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredBudgetMb' = wiredBudgetMb, coarseChunkErr' = coarseChunkErr, decodeChurnErr' = decodeChurnErr,
    um2aOverflowErr' = um2aOverflowErr, copyWarRaceErr' = copyWarRaceErr, waveOverflowErr' = waveOverflowErr, slotAliasErr' = slotAliasErr,
  }

  action step = any {
    baseStep,
    bugBindMonolithicExpsTensorWhileClaimingPool,
  }
}
