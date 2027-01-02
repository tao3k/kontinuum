// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsBeladyMoeEnvelopeResidencySpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_belady_moe_envelope_residency_base {
  var envCap: int
  var safeBudgetCap: int
  var liveHotSlots: int
  var stageCap: int
  var stageSlotsUsed: int
  var submitEpoch: int
  var completedEpoch: int
  var lastStageGpuEpoch: int
  var pressureCritical: int
  var swapoutRate: int
  var hotCoreEvictErr: int
  var stagingWarRaceErr: int
  var dynamicStagingAllocErr: int
  var zeroUlpDropErr: int
  var top1DroppedErr: int
  var spinePrunedErr: int
  var budgetOverflowErr: int
  var prefetchEvictErr: int

  action init = all {
    envCap' = 48,
    safeBudgetCap' = 48,
    liveHotSlots' = 0,
    stageCap' = 16,
    stageSlotsUsed' = 0,
    submitEpoch' = 0,
    completedEpoch' = 0,
    lastStageGpuEpoch' = 0,
    pressureCritical' = 0,
    swapoutRate' = 0,
    hotCoreEvictErr' = 0,
    stagingWarRaceErr' = 0,
    dynamicStagingAllocErr' = 0,
    zeroUlpDropErr' = 0,
    top1DroppedErr' = 0,
    spinePrunedErr' = 0,
    budgetOverflowErr' = 0,
    prefetchEvictErr' = 0,
  }

  action fillFreeHotCore: bool = all {
    (liveHotSlots < envCap),
    liveHotSlots' = (liveHotSlots + 1),
    submitEpoch' = (submitEpoch + 1),
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch,
    pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr,
    top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action stageTransientColdWave: bool = all {
    (lastStageGpuEpoch <= completedEpoch),
    (stageCap >= 4),
    stageSlotsUsed' = 4,
    submitEpoch' = (submitEpoch + 1),
    lastStageGpuEpoch' = (submitEpoch + 1),
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, completedEpoch' = completedEpoch, pressureCritical' = pressureCritical,
    swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr,
    spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action promoteHysteresisQuiesced: bool = all {
    (liveHotSlots == envCap),
    (lastStageGpuEpoch <= completedEpoch),
    submitEpoch' = (submitEpoch + 1),
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, completedEpoch' = completedEpoch,
    lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr,
    zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action warmPrefillCoroutedWave: bool = all {
    ((liveHotSlots * 4) >= (envCap * 3)),
    (lastStageGpuEpoch <= completedEpoch),
    (stageCap >= 6),
    stageSlotsUsed' = 6,
    submitEpoch' = (submitEpoch + 1),
    lastStageGpuEpoch' = (submitEpoch + 1),
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, completedEpoch' = completedEpoch, pressureCritical' = pressureCritical,
    swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr,
    spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action speculativeVerifySpineExact: bool = all {
    (lastStageGpuEpoch <= completedEpoch),
    (stageCap >= 4),
    stageSlotsUsed' = 4,
    submitEpoch' = (submitEpoch + 1),
    lastStageGpuEpoch' = (submitEpoch + 1),
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, completedEpoch' = completedEpoch, pressureCritical' = pressureCritical,
    swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr,
    spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action zeroUlpExactPrefill: bool = all {
    (lastStageGpuEpoch <= completedEpoch),
    (stageCap >= 8),
    stageSlotsUsed' = 8,
    submitEpoch' = (submitEpoch + 1),
    lastStageGpuEpoch' = (submitEpoch + 1),
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, completedEpoch' = completedEpoch, pressureCritical' = pressureCritical,
    swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr,
    spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action completeGpuEpoch: bool = all {
    (completedEpoch < submitEpoch),
    completedEpoch' = submitEpoch,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr,
    zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action enterPressureClamp: bool = all {
    (pressureCritical == 0),
    pressureCritical' = 1,
    envCap' = 8,
    liveHotSlots' = (if ((liveHotSlots <= 8)) liveHotSlots else 8),
    safeBudgetCap' = safeBudgetCap, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch,
    swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr,
    spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action baseStep = any {
    fillFreeHotCore,
    stageTransientColdWave,
    promoteHysteresisQuiesced,
    warmPrefillCoroutedWave,
    speculativeVerifySpineExact,
    zeroUlpExactPrefill,
    completeGpuEpoch,
    enterPressureClamp,
  }

  val beEnvelopeBudgetAndPressureInv = and {
    (envCap <= safeBudgetCap),
    (liveHotSlots <= envCap),
    (stageSlotsUsed <= stageCap),
    (or {
    (pressureCritical == 1),
    (swapoutRate > 0)
  } implies (envCap <= 8))
  }
  val beEpochQuiescenceInv = and {
    (completedEpoch <= submitEpoch),
    (lastStageGpuEpoch <= submitEpoch)
  }
  val zeroBeFaultsInv = and {
    (hotCoreEvictErr == 0),
    (stagingWarRaceErr == 0),
    (dynamicStagingAllocErr == 0),
    (zeroUlpDropErr == 0),
    (top1DroppedErr == 0),
    (spinePrunedErr == 0),
    (budgetOverflowErr == 0),
    (prefetchEvictErr == 0)
  }

  val invAll = all {
    beEnvelopeBudgetAndPressureInv,
    beEpochQuiescenceInv,
    zeroBeFaultsInv,
  }
}

module ics_belady_moe_envelope_residency_spec {
  import ics_belady_moe_envelope_residency_base.*
  export ics_belady_moe_envelope_residency_base.*

  action step = baseStep

  run happyPathBeladyMoeEnvelopeResidencyRun =
    init
      .then(fillFreeHotCore)
      .then(completeGpuEpoch)
      .then(stageTransientColdWave)
      .then(completeGpuEpoch)
      .then(speculativeVerifySpineExact)
      .then(completeGpuEpoch)
      .then(zeroUlpExactPrefill)
      .then(completeGpuEpoch)
      .then(enterPressureClamp)
      .expect(and {
    (envCap <= safeBudgetCap),
    (envCap <= 8),
    (liveHotSlots <= envCap),
    (stageSlotsUsed <= stageCap),
    (completedEpoch == submitEpoch),
    (hotCoreEvictErr == 0),
    (stagingWarRaceErr == 0),
    (dynamicStagingAllocErr == 0),
    (zeroUlpDropErr == 0),
    (top1DroppedErr == 0),
    (spinePrunedErr == 0),
    (budgetOverflowErr == 0),
    (prefetchEvictErr == 0)
  })
}

module neg1_envelope_cap_exceeds_um2a_antiswap_budget {
  import ics_belady_moe_envelope_residency_base.*

  action bugEnvelopeExceedsBudget: bool = all {
    true,
    envCap' = (safeBudgetCap + 10),
    budgetOverflowErr' = 1,
    safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr,
    zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugEnvelopeExceedsBudget,
  }
}

module neg2_expand_envelope_under_active_swapout {
  import ics_belady_moe_envelope_residency_base.*

  action bugExpandUnderSwapPressure: bool = all {
    true,
    swapoutRate' = 12,
    envCap' = 30,
    safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch,
    lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr,
    top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugExpandUnderSwapPressure,
  }
}

module neg3_single_use_cold_miss_evicts_pinned_hot_core {
  import ics_belady_moe_envelope_residency_base.*

  action bugSingleColdEvictsHotCore: bool = all {
    true,
    hotCoreEvictErr' = 1,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, stagingWarRaceErr' = stagingWarRaceErr, dynamicStagingAllocErr' = dynamicStagingAllocErr,
    zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugSingleColdEvictsHotCore,
  }
}

module neg4_staging_ring_overwritten_before_gpu_quiescence {
  import ics_belady_moe_envelope_residency_base.*

  action bugStagingWarRace: bool = all {
    true,
    stagingWarRaceErr' = 1,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, dynamicStagingAllocErr' = dynamicStagingAllocErr,
    zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugStagingWarRace,
  }
}

module neg5_zero_ulp_exact_cert_drops_prefill_expert {
  import ics_belady_moe_envelope_residency_base.*

  action bugZeroUlpDropsPrefill: bool = all {
    true,
    zeroUlpDropErr' = 1,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr,
    dynamicStagingAllocErr' = dynamicStagingAllocErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugZeroUlpDropsPrefill,
  }
}

module neg6_prefill_corouting_drops_top1_dominant_expert {
  import ics_belady_moe_envelope_residency_base.*

  action bugPrefillDropsTop1Needle: bool = all {
    true,
    top1DroppedErr' = 1,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr,
    dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugPrefillDropsTop1Needle,
  }
}

module neg7_speculative_verify_spine_row_pruned {
  import ics_belady_moe_envelope_residency_base.*

  action bugSpeculativeSpinePruned: bool = all {
    true,
    spinePrunedErr' = 1,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr,
    dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, budgetOverflowErr' = budgetOverflowErr, prefetchEvictErr' = prefetchEvictErr,
  }

  action step = any {
    baseStep,
    bugSpeculativeSpinePruned,
  }
}

module neg8_corouter_prefetch_evicts_pinned_hot_core {
  import ics_belady_moe_envelope_residency_base.*

  action bugPrefetchEvictsHotCore: bool = all {
    true,
    prefetchEvictErr' = 1,
    envCap' = envCap, safeBudgetCap' = safeBudgetCap, liveHotSlots' = liveHotSlots, stageCap' = stageCap, stageSlotsUsed' = stageSlotsUsed, submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch, lastStageGpuEpoch' = lastStageGpuEpoch, pressureCritical' = pressureCritical, swapoutRate' = swapoutRate, hotCoreEvictErr' = hotCoreEvictErr, stagingWarRaceErr' = stagingWarRaceErr,
    dynamicStagingAllocErr' = dynamicStagingAllocErr, zeroUlpDropErr' = zeroUlpDropErr, top1DroppedErr' = top1DroppedErr, spinePrunedErr' = spinePrunedErr, budgetOverflowErr' = budgetOverflowErr,
  }

  action step = any {
    baseStep,
    bugPrefetchEvictsHotCore,
  }
}
