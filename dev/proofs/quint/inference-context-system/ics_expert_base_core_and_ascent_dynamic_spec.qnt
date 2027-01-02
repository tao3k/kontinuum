// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsExpertBaseCoreAndAscentDynamicSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_expert_base_core_and_ascent_dynamic_base {
  var liveEpoch: int
  var capPerLayer: int
  var baseCoreCap: int
  var baseWiredSlots: int
  var dynamicLiveSlots: int
  var activeOverlays: int
  var completedEpoch: int
  var maxMutatedGpuEpoch: int
  var explicitRemoves: int
  var freeFills: int
  var blindWiringSlices: int
  var baseStarveErr: int
  var floorRemoveErr: int
  var inflightRemoveErr: int
  var defeatedSemanticErr: int
  var sedimentMismatchErr: int
  var adaptiveOverCapErr: int
  var sameCutChurnErr: int
  var blindWiringErr: int

  action init = all {
    liveEpoch' = 1,
    capPerLayer' = 29,
    baseCoreCap' = 12,
    baseWiredSlots' = 0,
    dynamicLiveSlots' = 0,
    activeOverlays' = 0,
    completedEpoch' = 1,
    maxMutatedGpuEpoch' = 0,
    explicitRemoves' = 0,
    freeFills' = 0,
    blindWiringSlices' = 0,
    baseStarveErr' = 0,
    floorRemoveErr' = 0,
    inflightRemoveErr' = 0,
    defeatedSemanticErr' = 0,
    sedimentMismatchErr' = 0,
    adaptiveOverCapErr' = 0,
    sameCutChurnErr' = 0,
    blindWiringErr' = 0,
  }

  action warmBaseCoreProfile: bool = all {
    (baseWiredSlots < baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) < capPerLayer),
    baseWiredSlots' = (baseWiredSlots + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays, completedEpoch' = completedEpoch,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr,
    inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action expandPooOverlayFreeFill: bool = all {
    ((baseWiredSlots + dynamicLiveSlots) < capPerLayer),
    dynamicLiveSlots' = (dynamicLiveSlots + 1),
    activeOverlays' = (activeOverlays + 1),
    freeFills' = (freeFills + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch,
    explicitRemoves' = explicitRemoves, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr,
    sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action expandPooOverlayAdaptiveSwap: bool = all {
    (0 < dynamicLiveSlots),
    maxMutatedGpuEpoch' = completedEpoch,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr,
    inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action removePooOverlayAscentUnbind: bool = all {
    (0 < dynamicLiveSlots),
    dynamicLiveSlots' = (dynamicLiveSlots - 1),
    activeOverlays' = (if ((0 < activeOverlays)) (activeOverlays - 1) else 0),
    maxMutatedGpuEpoch' = completedEpoch,
    explicitRemoves' = (explicitRemoves + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch, freeFills' = freeFills,
    blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr,
    adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action semanticNeighborColdTrigger: bool = all {
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr,
    blindWiringErr' = blindWiringErr,
  }

  action loadSignedSediment: bool = all {
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr,
    blindWiringErr' = blindWiringErr,
  }

  action completeGpuEpoch: bool = all {
    completedEpoch' = (completedEpoch + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr,
    inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action bumpCorpusEpochFlush: bool = all {
    liveEpoch' = (liveEpoch + 1),
    dynamicLiveSlots' = 0,
    activeOverlays' = 0,
    maxMutatedGpuEpoch' = completedEpoch,
    capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills,
    blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr,
    adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action baseStep = any {
    warmBaseCoreProfile,
    expandPooOverlayFreeFill,
    expandPooOverlayAdaptiveSwap,
    removePooOverlayAscentUnbind,
    semanticNeighborColdTrigger,
    loadSignedSediment,
    completeGpuEpoch,
    bumpCorpusEpochFlush,
  }

  val nd11BaseCoreUmaAndEpochInv = and {
    (baseCoreCap <= capPerLayer),
    (baseWiredSlots <= baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) <= capPerLayer),
    (maxMutatedGpuEpoch <= completedEpoch),
    (blindWiringSlices == 0)
  }
  val zeroNd11FaultsInv = and {
    (baseStarveErr == 0),
    (floorRemoveErr == 0),
    (inflightRemoveErr == 0),
    (defeatedSemanticErr == 0),
    (sedimentMismatchErr == 0),
    (adaptiveOverCapErr == 0),
    (sameCutChurnErr == 0),
    (blindWiringErr == 0)
  }

  val invAll = all {
    nd11BaseCoreUmaAndEpochInv,
    zeroNd11FaultsInv,
  }
}

module ics_expert_base_core_and_ascent_dynamic_spec {
  import ics_expert_base_core_and_ascent_dynamic_base.*
  export ics_expert_base_core_and_ascent_dynamic_base.*

  action step = baseStep

  run nd11BaseCoreWarmExpandRemoveRun =
    init
      .then(warmBaseCoreProfile)
      .then(expandPooOverlayFreeFill)
      .then(completeGpuEpoch)
      .then(expandPooOverlayAdaptiveSwap)
      .then(removePooOverlayAscentUnbind)
      .then(semanticNeighborColdTrigger)
      .then(loadSignedSediment)
      .then(bumpCorpusEpochFlush)
      .expect(and {
    (baseCoreCap <= capPerLayer),
    (baseWiredSlots <= baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) <= capPerLayer),
    (maxMutatedGpuEpoch <= completedEpoch),
    (blindWiringSlices == 0),
    (baseStarveErr == 0),
    (floorRemoveErr == 0),
    (inflightRemoveErr == 0),
    (defeatedSemanticErr == 0),
    (sedimentMismatchErr == 0),
    (adaptiveOverCapErr == 0),
    (sameCutChurnErr == 0),
    (blindWiringErr == 0)
  })
}

module neg1_nd11_base_core_starve {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackBaseCoreStarve: bool = all {
    baseStarveErr' = 1,
    baseCoreCap' = (capPerLayer + 4),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays, completedEpoch' = completedEpoch,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr,
    defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackBaseCoreStarve,
  }
}

module neg2_nd11_floor_slot_remove {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackRemoveFloorSlot: bool = all {
    floorRemoveErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackRemoveFloorSlot,
  }
}

module neg3_nd11_inflight_slot_remove {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackRemoveInflightSlot: bool = all {
    inflightRemoveErr' = 1,
    maxMutatedGpuEpoch' = (completedEpoch + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr,
    defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackRemoveInflightSlot,
  }
}

module neg4_nd11_defeated_semantic_neighbor {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackDefeatedSemanticEdge: bool = all {
    defeatedSemanticErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackDefeatedSemanticEdge,
  }
}

module neg5_nd11_sediment_mismatch {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackSedimentDigestOrTenantMismatch: bool = all {
    sedimentMismatchErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackSedimentDigestOrTenantMismatch,
  }
}

module neg6_nd11_adaptive_over_cap {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackAdaptiveOverCap: bool = all {
    adaptiveOverCapErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, sameCutChurnErr' = sameCutChurnErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackAdaptiveOverCap,
  }
}

module neg7_nd11_same_cut_churn {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackSameCutChurn: bool = all {
    sameCutChurnErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, blindWiringSlices' = blindWiringSlices, baseStarveErr' = baseStarveErr,
    floorRemoveErr' = floorRemoveErr, inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, blindWiringErr' = blindWiringErr,
  }

  action step = any {
    baseStep,
    attackSameCutChurn,
  }
}

module neg8_nd11_blind_linear_wiring {
  import ics_expert_base_core_and_ascent_dynamic_base.*

  action attackBlindLinearWiring: bool = all {
    blindWiringErr' = 1,
    blindWiringSlices' = 64,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, activeOverlays' = activeOverlays,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, explicitRemoves' = explicitRemoves, freeFills' = freeFills, baseStarveErr' = baseStarveErr, floorRemoveErr' = floorRemoveErr,
    inflightRemoveErr' = inflightRemoveErr, defeatedSemanticErr' = defeatedSemanticErr, sedimentMismatchErr' = sedimentMismatchErr, adaptiveOverCapErr' = adaptiveOverCapErr, sameCutChurnErr' = sameCutChurnErr,
  }

  action step = any {
    baseStep,
    attackBlindLinearWiring,
  }
}
