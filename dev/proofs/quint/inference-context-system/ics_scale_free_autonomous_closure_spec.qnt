// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsScaleFreeAutonomousClosureSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_scale_free_autonomous_closure_base {
  var closureGen: int
  var selectiveColdBoots: int
  var focalCutSwaps: int
  var dualSensorWaves: int
  var orgDagMconeWaves: int
  var fullManifestReadErr: int
  var focalSwapZombieErr: int
  var globalLayerFloorBreachErr: int
  var spikeLagOrRecompileErr: int
  var defeatedOrgHoleOrAnchorErr: int
  var cyclicOrgDagAdmitErr: int

  action init = all {
    closureGen' = 0,
    selectiveColdBoots' = 0,
    focalCutSwaps' = 0,
    dualSensorWaves' = 0,
    orgDagMconeWaves' = 0,
    fullManifestReadErr' = 0,
    focalSwapZombieErr' = 0,
    globalLayerFloorBreachErr' = 0,
    spikeLagOrRecompileErr' = 0,
    defeatedOrgHoleOrAnchorErr' = 0,
    cyclicOrgDagAdmitErr' = 0,
  }

  action actSelectiveColdBootFromHead: bool = all {
    (selectiveColdBoots < 8),
    selectiveColdBoots' = (selectiveColdBoots + 1),
    closureGen' = closureGen, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr, focalSwapZombieErr' = focalSwapZombieErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action actSwapFocalCutOnDemand: bool = all {
    (selectiveColdBoots > 0),
    (focalCutSwaps < 8),
    focalCutSwaps' = (focalCutSwaps + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr, focalSwapZombieErr' = focalSwapZombieErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action actObserveDualSensorEntropyWave: bool = all {
    (selectiveColdBoots > 0),
    (dualSensorWaves < 16),
    dualSensorWaves' = (dualSensorWaves + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr, focalSwapZombieErr' = focalSwapZombieErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action actAdvanceDefeatAndFenceOrgDag: bool = all {
    (closureGen < 8),
    closureGen' = (closureGen + 1),
    selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr, focalSwapZombieErr' = focalSwapZombieErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action actExecuteDefeatFencedOrgDagMcone: bool = all {
    (selectiveColdBoots > 0),
    (orgDagMconeWaves < 16),
    orgDagMconeWaves' = (orgDagMconeWaves + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, fullManifestReadErr' = fullManifestReadErr, focalSwapZombieErr' = focalSwapZombieErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action baseStep = any {
    actSelectiveColdBootFromHead,
    actSwapFocalCutOnDemand,
    actObserveDualSensorEntropyWave,
    actAdvanceDefeatAndFenceOrgDag,
    actExecuteDefeatFencedOrgDagMcone,
  }

  val invLaw17ZeroFullManifestRead = (fullManifestReadErr == 0)
  val invLaw17ZeroFocalSwapZombie = (focalSwapZombieErr == 0)
  val invLaw17GlobalLayerUnionBoundFloor = (globalLayerFloorBreachErr == 0)
  val invLaw17ZeroSpikeLagOrTapeRecompile = (spikeLagOrRecompileErr == 0)
  val invLaw17ZeroDefeatedOrgHoleOrAnchor = (defeatedOrgHoleOrAnchorErr == 0)
  val invLaw17ZeroCyclicOrgDagAdmit = (cyclicOrgDagAdmitErr == 0)
  val invLaw17ScaleFreeAutonomousSafety = and {
    (closureGen >= 0),
    (selectiveColdBoots >= 0),
    (focalCutSwaps >= 0),
    (dualSensorWaves >= 0),
    (orgDagMconeWaves >= 0)
  }

  val invAll = all {
    invLaw17ZeroFullManifestRead,
    invLaw17ZeroFocalSwapZombie,
    invLaw17GlobalLayerUnionBoundFloor,
    invLaw17ZeroSpikeLagOrTapeRecompile,
    invLaw17ZeroDefeatedOrgHoleOrAnchor,
    invLaw17ZeroCyclicOrgDagAdmit,
    invLaw17ScaleFreeAutonomousSafety,
  }
}

module ics_scale_free_autonomous_closure_spec {
  import ics_scale_free_autonomous_closure_base.*
  export ics_scale_free_autonomous_closure_base.*

  action step = baseStep

  run positiveScaleFreeAutonomousClosureTest =
    init
      .then(actSelectiveColdBootFromHead)
      .expect(and {
    (selectiveColdBoots == 1),
    invAll
  })
      .then(actObserveDualSensorEntropyWave)
      .expect(and {
    (dualSensorWaves == 1),
    invAll
  })
      .then(actAdvanceDefeatAndFenceOrgDag)
      .expect(and {
    (closureGen == 1),
    invAll
  })
      .then(actSwapFocalCutOnDemand)
      .expect(and {
    (focalCutSwaps == 1),
    invAll
  })
      .then(actExecuteDefeatFencedOrgDagMcone)
      .expect(and {
    (orgDagMconeWaves == 1),
    invAll
  })
}

module neg1_full_manifest_deser_on_cold_boot {
  import ics_scale_free_autonomous_closure_base.*

  action buggyDeserializeFullManifestOn500kColdBoot: bool = all {
    (fullManifestReadErr == 0),
    fullManifestReadErr' = (fullManifestReadErr + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, focalSwapZombieErr' = focalSwapZombieErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action step = any {
    baseStep,
    buggyDeserializeFullManifestOn500kColdBoot,
  }
}

module neg2_focal_swap_resurrects_defeated_zombie {
  import ics_scale_free_autonomous_closure_base.*

  action buggyResurrectDefeatedNodeOnFocalCutSwap: bool = all {
    (focalSwapZombieErr == 0),
    focalSwapZombieErr' = (focalSwapZombieErr + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr,
    globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action step = any {
    baseStep,
    buggyResurrectDefeatedNodeOnFocalCutSwap,
  }
}

module neg3_few_global_layers_relaxed_below_argmax {
  import ics_scale_free_autonomous_closure_base.*

  action buggyRelaxGemma4BelowArgmaxInvariantFloor: bool = all {
    (globalLayerFloorBreachErr == 0),
    globalLayerFloorBreachErr' = (globalLayerFloorBreachErr + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr,
    focalSwapZombieErr' = focalSwapZombieErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action step = any {
    baseStep,
    buggyRelaxGemma4BelowArgmaxInvariantFloor,
  }
}

module neg4_entropy_spike_lag_or_cpu_tape_recompile {
  import ics_scale_free_autonomous_closure_base.*

  action buggyDelayTighteningOnSpikeOrRecompileTape: bool = all {
    (spikeLagOrRecompileErr == 0),
    spikeLagOrRecompileErr' = (spikeLagOrRecompileErr + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr,
    focalSwapZombieErr' = focalSwapZombieErr, globalLayerFloorBreachErr' = globalLayerFloorBreachErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action step = any {
    baseStep,
    buggyDelayTighteningOnSpikeOrRecompileTape,
  }
}

module neg5_defeated_org_section_in_mcone_or_super32 {
  import ics_scale_free_autonomous_closure_base.*

  action buggyScheduleDefeatedOrgSectionInMconeOrSuper32: bool = all {
    (defeatedOrgHoleOrAnchorErr == 0),
    defeatedOrgHoleOrAnchorErr' = (defeatedOrgHoleOrAnchorErr + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr,
    focalSwapZombieErr' = focalSwapZombieErr, globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, cyclicOrgDagAdmitErr' = cyclicOrgDagAdmitErr,
  }

  action step = any {
    baseStep,
    buggyScheduleDefeatedOrgSectionInMconeOrSuper32,
  }
}

module neg6_admit_cyclic_org_after_dag {
  import ics_scale_free_autonomous_closure_base.*

  action buggyAdmitCyclicOrgAfterDagWithoutFailClosed: bool = all {
    (cyclicOrgDagAdmitErr == 0),
    cyclicOrgDagAdmitErr' = (cyclicOrgDagAdmitErr + 1),
    closureGen' = closureGen, selectiveColdBoots' = selectiveColdBoots, focalCutSwaps' = focalCutSwaps, dualSensorWaves' = dualSensorWaves, orgDagMconeWaves' = orgDagMconeWaves, fullManifestReadErr' = fullManifestReadErr,
    focalSwapZombieErr' = focalSwapZombieErr, globalLayerFloorBreachErr' = globalLayerFloorBreachErr, spikeLagOrRecompileErr' = spikeLagOrRecompileErr, defeatedOrgHoleOrAnchorErr' = defeatedOrgHoleOrAnchorErr,
  }

  action step = any {
    baseStep,
    buggyAdmitCyclicOrgAfterDagWithoutFailClosed,
  }
}
