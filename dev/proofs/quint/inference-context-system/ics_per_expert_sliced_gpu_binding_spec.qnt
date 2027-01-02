// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPerExpertSlicedGpuBindingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_per_expert_sliced_gpu_binding_base {
  var nLayers: int
  var nExperts: int
  var topK: int
  var capPerLayer: int
  var wholeFileChunksBound: int
  var monolithicExpsBound: int
  var liveResidentSlices: int
  var quarantinedSlices: int
  var submitEpoch: int
  var completedEpoch: int
  var inFlightTickets: int
  var wiredMb: int
  var wiredCapMb: int
  var coarseChunkErr: int
  var monolithicExpsErr: int
  var capBelowTopkErr: int
  var capAboveBurstErr: int
  var prematurePurgeErr: int
  var unalignedOffsetErr: int
  var coldOverflowErr: int

  action init = all {
    nLayers' = 30,
    nExperts' = 128,
    topK' = 8,
    capPerLayer' = 24,
    wholeFileChunksBound' = 0,
    monolithicExpsBound' = 0,
    liveResidentSlices' = 0,
    quarantinedSlices' = 0,
    submitEpoch' = 0,
    completedEpoch' = 0,
    inFlightTickets' = 0,
    wiredMb' = 1804,
    wiredCapMb' = 4901,
    coarseChunkErr' = 0,
    monolithicExpsErr' = 0,
    capBelowTopkErr' = 0,
    capAboveBurstErr' = 0,
    prematurePurgeErr' = 0,
    unalignedOffsetErr' = 0,
    coldOverflowErr' = 0,
  }

  action bindDenseDedicated: bool = all {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    wholeFileChunksBound' = 0,
    monolithicExpsBound' = 0,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, liveResidentSlices' = liveResidentSlices, quarantinedSlices' = quarantinedSlices,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr,
    monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action bindActiveExpertsDecode: bool = all {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (liveResidentSlices <= 712),
    (wiredMb <= 4875),
    (submitEpoch < 64),
    liveResidentSlices' = (liveResidentSlices + 8),
    wiredMb' = (wiredMb + 26),
    submitEpoch' = (submitEpoch + 1),
    inFlightTickets' = (inFlightTickets + 1),
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    quarantinedSlices' = quarantinedSlices, completedEpoch' = completedEpoch, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr,
    capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action retireEvictedSliceInflight: bool = all {
    (inFlightTickets >= 1),
    (liveResidentSlices >= 8),
    (wiredMb >= 26),
    liveResidentSlices' = (liveResidentSlices - 8),
    quarantinedSlices' = (quarantinedSlices + 8),
    wiredMb' = (wiredMb - 26),
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr,
    capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action completeTicketAndDrain: bool = all {
    (inFlightTickets >= 1),
    (completedEpoch < submitEpoch),
    completedEpoch' = submitEpoch,
    inFlightTickets' = 0,
    quarantinedSlices' = 0,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    liveResidentSlices' = liveResidentSlices, submitEpoch' = submitEpoch, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr,
    capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action runPrefillMicroWave: bool = all {
    (inFlightTickets == 0),
    (liveResidentSlices <= 720),
    (wiredMb <= wiredCapMb),
    (submitEpoch < 64),
    submitEpoch' = (submitEpoch + 1),
    completedEpoch' = (submitEpoch + 1),
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    liveResidentSlices' = liveResidentSlices, quarantinedSlices' = quarantinedSlices, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr,
    monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action closeSessionReleaseAll: bool = all {
    (inFlightTickets == 0),
    liveResidentSlices' = 0,
    quarantinedSlices' = 0,
    wiredMb' = 0,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr,
    capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action baseStep = any {
    bindDenseDedicated,
    bindActiveExpertsDecode,
    retireEvictedSliceInflight,
    completeTicketAndDrain,
    runPrefillMicroWave,
    closeSessionReleaseAll,
  }

  val perExpertSlicedWiredAndEpochInv = and {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (topK <= capPerLayer),
    (capPerLayer <= 24),
    (liveResidentSlices <= 720),
    (completedEpoch <= submitEpoch),
    (wiredMb <= wiredCapMb)
  }
  val zeroPerExpertSlicedFaultsInv = and {
    (coarseChunkErr == 0),
    (monolithicExpsErr == 0),
    (capBelowTopkErr == 0),
    (capAboveBurstErr == 0),
    (prematurePurgeErr == 0),
    (unalignedOffsetErr == 0),
    (coldOverflowErr == 0)
  }

  val invAll = all {
    perExpertSlicedWiredAndEpochInv,
    zeroPerExpertSlicedFaultsInv,
  }
}

module ics_per_expert_sliced_gpu_binding_spec {
  import ics_per_expert_sliced_gpu_binding_base.*
  export ics_per_expert_sliced_gpu_binding_base.*

  action step = baseStep

  run happyPathPerExpertSlicedWiredCollapseRun =
    init
      .then(bindDenseDedicated)
      .then(bindActiveExpertsDecode)
      .then(retireEvictedSliceInflight)
      .then(completeTicketAndDrain)
      .then(runPrefillMicroWave)
      .then(closeSessionReleaseAll)
      .expect(and {
    (wholeFileChunksBound == 0),
    (monolithicExpsBound == 0),
    (liveResidentSlices == 0),
    (quarantinedSlices == 0),
    (wiredMb <= wiredCapMb),
    (coarseChunkErr == 0),
    (monolithicExpsErr == 0),
    (capBelowTopkErr == 0),
    (capAboveBurstErr == 0),
    (prematurePurgeErr == 0),
    (unalignedOffsetErr == 0),
    (coldOverflowErr == 0)
  })
}

module neg1_coarse_256mb_chunk_leaks_cold_experts {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugBindDenseTensorInsideCoarse256MbChunk: bool = all {
    (coarseChunkErr == 0),
    coarseChunkErr' = 1,
    wholeFileChunksBound' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, monolithicExpsBound' = monolithicExpsBound, liveResidentSlices' = liveResidentSlices,
    quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb,
    monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action step = any {
    baseStep,
    bugBindDenseTensorInsideCoarse256MbChunk,
  }
}

module neg2_monolithic_exps_bound_with_sliced_cert {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugBindMonolithicExpsTensorWhileClaimingSliced: bool = all {
    (monolithicExpsErr == 0),
    monolithicExpsErr' = 1,
    monolithicExpsBound' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, liveResidentSlices' = liveResidentSlices,
    quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb,
    coarseChunkErr' = coarseChunkErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action step = any {
    baseStep,
    bugBindMonolithicExpsTensorWhileClaimingSliced,
  }
}

module neg3_cap_below_topk_causes_thrash {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugSetPerLayerCapBelowTopK: bool = all {
    (capBelowTopkErr == 0),
    capBelowTopkErr' = 1,
    capPerLayer' = 7,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound, liveResidentSlices' = liveResidentSlices,
    quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb,
    coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action step = any {
    baseStep,
    bugSetPerLayerCapBelowTopK,
  }
}

module neg4_cap_above_3k_burst_ceiling {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugSetPerLayerCapAboveThreeTimesTopK: bool = all {
    (capAboveBurstErr == 0),
    capAboveBurstErr' = 1,
    capPerLayer' = 32,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound, liveResidentSlices' = liveResidentSlices,
    quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb, wiredCapMb' = wiredCapMb,
    coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr, coldOverflowErr' = coldOverflowErr,
  }

  action step = any {
    baseStep,
    bugSetPerLayerCapAboveThreeTimesTopK,
  }
}

module neg5_premature_inflight_slice_purge_uaf {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugPurgeSliceBeforeCommandBufferCompletes: bool = all {
    (prematurePurgeErr == 0),
    prematurePurgeErr' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    liveResidentSlices' = liveResidentSlices, quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb,
    wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, unalignedOffsetErr' = unalignedOffsetErr,
    coldOverflowErr' = coldOverflowErr,
  }

  action step = any {
    baseStep,
    bugPurgeSliceBeforeCommandBufferCompletes,
  }
}

module neg6_unaligned_nocopy_slice_drops_rel_offset {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugBindExpertSliceWithoutRelativePageOffset: bool = all {
    (unalignedOffsetErr == 0),
    unalignedOffsetErr' = 1,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    liveResidentSlices' = liveResidentSlices, quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredMb' = wiredMb,
    wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr, monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr,
    coldOverflowErr' = coldOverflowErr,
  }

  action step = any {
    baseStep,
    bugBindExpertSliceWithoutRelativePageOffset,
  }
}

module neg7_cold_prefill_overflow_unreleased_wired_creep {
  import ics_per_expert_sliced_gpu_binding_base.*

  action bugRetainAll128PrefillExpertsAcrossLayers: bool = all {
    (coldOverflowErr == 0),
    coldOverflowErr' = 1,
    liveResidentSlices' = 3840,
    wiredMb' = 14722,
    nLayers' = nLayers, nExperts' = nExperts, topK' = topK, capPerLayer' = capPerLayer, wholeFileChunksBound' = wholeFileChunksBound, monolithicExpsBound' = monolithicExpsBound,
    quarantinedSlices' = quarantinedSlices, submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, inFlightTickets' = inFlightTickets, wiredCapMb' = wiredCapMb, coarseChunkErr' = coarseChunkErr,
    monolithicExpsErr' = monolithicExpsErr, capBelowTopkErr' = capBelowTopkErr, capAboveBurstErr' = capAboveBurstErr, prematurePurgeErr' = prematurePurgeErr, unalignedOffsetErr' = unalignedOffsetErr,
  }

  action step = any {
    baseStep,
    bugRetainAll128PrefillExpertsAcrossLayers,
  }
}
