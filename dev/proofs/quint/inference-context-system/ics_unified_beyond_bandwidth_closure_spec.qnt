// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsUnifiedBeyondBandwidthClosureSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_unified_beyond_bandwidth_closure_base {
  var closureGen: int
  var fanoutsCompleted: int
  var coldHydrationsSeeded: int
  var beyondBandwidthWaves: int
  var coldFloorB1Waves: int
  var staleDrafterZombieErr: int
  var staleSuper32AnchorErr: int
  var crossModelAccelLeakErr: int
  var unseededColdHydrationErr: int
  var unconfinedMoeOrCycleErr: int
  var maxwellColdWideWaveErr: int

  action init = all {
    closureGen' = 0,
    fanoutsCompleted' = 0,
    coldHydrationsSeeded' = 0,
    beyondBandwidthWaves' = 0,
    coldFloorB1Waves' = 0,
    staleDrafterZombieErr' = 0,
    staleSuper32AnchorErr' = 0,
    crossModelAccelLeakErr' = 0,
    unseededColdHydrationErr' = 0,
    unconfinedMoeOrCycleErr' = 0,
    maxwellColdWideWaveErr' = 0,
  }

  action actAdvanceDefeatAndAtomicFanOut: bool = all {
    (closureGen < 8),
    closureGen' = (closureGen + 1),
    fanoutsCompleted' = (fanoutsCompleted + 1),
    coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr, staleSuper32AnchorErr' = staleSuper32AnchorErr, crossModelAccelLeakErr' = crossModelAccelLeakErr,
    unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action actSelectiveColdHydrateAndSeedDrafter: bool = all {
    (fanoutsCompleted > 0),
    (coldHydrationsSeeded < 8),
    coldHydrationsSeeded' = (coldHydrationsSeeded + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr, staleSuper32AnchorErr' = staleSuper32AnchorErr,
    crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action actExecuteBeyondBandwidthGroundedOrMcone: bool = all {
    (coldHydrationsSeeded > 0),
    (beyondBandwidthWaves < 16),
    beyondBandwidthWaves' = (beyondBandwidthWaves + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr, staleSuper32AnchorErr' = staleSuper32AnchorErr,
    crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action actExecuteCrossModelFenceRejectForeign: bool = all {
    (coldHydrationsSeeded > 0),
    (coldHydrationsSeeded < 8),
    coldHydrationsSeeded' = (coldHydrationsSeeded + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr, staleSuper32AnchorErr' = staleSuper32AnchorErr,
    crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action actThrottleIrreducibleColdFloorB1: bool = all {
    (coldFloorB1Waves < 8),
    coldFloorB1Waves' = (coldFloorB1Waves + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, staleDrafterZombieErr' = staleDrafterZombieErr, staleSuper32AnchorErr' = staleSuper32AnchorErr,
    crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action baseStep = any {
    actAdvanceDefeatAndAtomicFanOut,
    actSelectiveColdHydrateAndSeedDrafter,
    actExecuteBeyondBandwidthGroundedOrMcone,
    actExecuteCrossModelFenceRejectForeign,
    actThrottleIrreducibleColdFloorB1,
  }

  val invLaw16ZeroZombieAndEpochCoherent = (staleDrafterZombieErr == 0)
  val invLaw16ZeroDefeatedSuper32Anchor = (staleSuper32AnchorErr == 0)
  val invLaw16ZeroCrossModelAccelLeak = (crossModelAccelLeakErr == 0)
  val invLaw16ZeroUnseededColdHydration = (unseededColdHydrationErr == 0)
  val invLaw16ZeroUnconfinedMoeOrCycle = (unconfinedMoeOrCycleErr == 0)
  val invLaw16ZeroMaxwellColdWideWave = (maxwellColdWideWaveErr == 0)
  val invLaw16UnifiedBeyondBandwidthSafety = and {
    (closureGen >= 0),
    (fanoutsCompleted >= 0),
    (coldHydrationsSeeded >= 0),
    (beyondBandwidthWaves >= 0)
  }

  val invAll = all {
    invLaw16ZeroZombieAndEpochCoherent,
    invLaw16ZeroDefeatedSuper32Anchor,
    invLaw16ZeroCrossModelAccelLeak,
    invLaw16ZeroUnseededColdHydration,
    invLaw16ZeroUnconfinedMoeOrCycle,
    invLaw16ZeroMaxwellColdWideWave,
    invLaw16UnifiedBeyondBandwidthSafety,
  }
}

module ics_unified_beyond_bandwidth_closure_spec {
  import ics_unified_beyond_bandwidth_closure_base.*
  export ics_unified_beyond_bandwidth_closure_base.*

  action step = baseStep

  run positiveUnifiedBeyondBandwidthClosureTest =
    init
      .then(actAdvanceDefeatAndAtomicFanOut)
      .expect(and {
    (closureGen == 1),
    (fanoutsCompleted == 1),
    invAll
  })
      .then(actSelectiveColdHydrateAndSeedDrafter)
      .expect(and {
    (coldHydrationsSeeded == 1),
    invAll
  })
      .then(actExecuteBeyondBandwidthGroundedOrMcone)
      .expect(and {
    (beyondBandwidthWaves == 1),
    invAll
  })
      .then(actExecuteCrossModelFenceRejectForeign)
      .expect(and {
    (coldHydrationsSeeded == 2),
    invAll
  })
      .then(actThrottleIrreducibleColdFloorB1)
      .expect(and {
    (coldFloorB1Waves == 1),
    invAll
  })
}

module neg1_stale_drafter_zombie_after_defeat {
  import ics_unified_beyond_bandwidth_closure_base.*

  action buggySkipDrafterPurgeAfterDefeat: bool = all {
    (staleDrafterZombieErr == 0),
    staleDrafterZombieErr' = (staleDrafterZombieErr + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleSuper32AnchorErr' = staleSuper32AnchorErr,
    crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action step = any {
    baseStep,
    buggySkipDrafterPurgeAfterDefeat,
  }
}

module neg2_stale_super32_defeated_anchor_pin {
  import ics_unified_beyond_bandwidth_closure_base.*

  action buggyKeepDefeatedOrgAnchorPinnedInSuper32: bool = all {
    (staleSuper32AnchorErr == 0),
    staleSuper32AnchorErr' = (staleSuper32AnchorErr + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr,
    crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action step = any {
    baseStep,
    buggyKeepDefeatedOrgAnchorPinnedInSuper32,
  }
}

module neg3_cross_model_traj_or_hologram_leak {
  import ics_unified_beyond_bandwidth_closure_base.*

  action buggyAdmitForeignModelTrajOrMoeHologram: bool = all {
    (crossModelAccelLeakErr == 0),
    crossModelAccelLeakErr' = (crossModelAccelLeakErr + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr,
    staleSuper32AnchorErr' = staleSuper32AnchorErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action step = any {
    baseStep,
    buggyAdmitForeignModelTrajOrMoeHologram,
  }
}

module neg4_cold_hydration_without_drafter_seed {
  import ics_unified_beyond_bandwidth_closure_base.*

  action buggyHydrateKontgarWithoutSeedingContextDrafter: bool = all {
    (unseededColdHydrationErr == 0),
    unseededColdHydrationErr' = (unseededColdHydrationErr + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr,
    staleSuper32AnchorErr' = staleSuper32AnchorErr, crossModelAccelLeakErr' = crossModelAccelLeakErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action step = any {
    baseStep,
    buggyHydrateKontgarWithoutSeedingContextDrafter,
  }
}

module neg5_mcone_moe_without_holo_or_cycle {
  import ics_unified_beyond_bandwidth_closure_base.*

  action buggyDispatchUnconfinedMoeMconeOrCyclicDag: bool = all {
    (unconfinedMoeOrCycleErr == 0),
    unconfinedMoeOrCycleErr' = (unconfinedMoeOrCycleErr + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr,
    staleSuper32AnchorErr' = staleSuper32AnchorErr, crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, maxwellColdWideWaveErr' = maxwellColdWideWaveErr,
  }

  action step = any {
    baseStep,
    buggyDispatchUnconfinedMoeMconeOrCyclicDag,
  }
}

module neg6_force_wide_wave_on_cold_shannon_floor {
  import ics_unified_beyond_bandwidth_closure_base.*

  action buggyForceSpeculativeWideWaveOnColdProse: bool = all {
    (maxwellColdWideWaveErr == 0),
    maxwellColdWideWaveErr' = (maxwellColdWideWaveErr + 1),
    closureGen' = closureGen, fanoutsCompleted' = fanoutsCompleted, coldHydrationsSeeded' = coldHydrationsSeeded, beyondBandwidthWaves' = beyondBandwidthWaves, coldFloorB1Waves' = coldFloorB1Waves, staleDrafterZombieErr' = staleDrafterZombieErr,
    staleSuper32AnchorErr' = staleSuper32AnchorErr, crossModelAccelLeakErr' = crossModelAccelLeakErr, unseededColdHydrationErr' = unseededColdHydrationErr, unconfinedMoeOrCycleErr' = unconfinedMoeOrCycleErr,
  }

  action step = any {
    baseStep,
    buggyForceSpeculativeWideWaveOnColdProse,
  }
}
