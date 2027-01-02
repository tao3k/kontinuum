// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOnlineExpertResidencyConvergenceSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_online_expert_residency_convergence_base {
  var baseCap: int
  var capPerLayer: int
  var liveSlots: int
  var baseIntact: int
  var prevTopic: int
  var activeTopic: int
  var shiftArmed: int
  var shiftBoostWaves: int
  var maxSigHashes: int
  var sigHashCount: int
  var maxHandoffSwaps: int
  var handoffSwapsDone: int
  var compEpoch: int
  var nextWaveEpoch: int
  var sameClusterChurnErr: int
  var baseCoreEvictErr: int
  var incomingEvictErr: int
  var inflightWarErr: int
  var handoffOverCapErr: int
  var sigOverflowErr: int
  var crossTenantMatchErr: int
  var zombieContinuityErr: int

  action init = all {
    baseCap' = 10,
    capPerLayer' = 27,
    liveSlots' = 10,
    baseIntact' = 10,
    prevTopic' = 1,
    activeTopic' = 1,
    shiftArmed' = 0,
    shiftBoostWaves' = 0,
    maxSigHashes' = 48,
    sigHashCount' = 8,
    maxHandoffSwaps' = 4,
    handoffSwapsDone' = 0,
    compEpoch' = 1,
    nextWaveEpoch' = 2,
    sameClusterChurnErr' = 0,
    baseCoreEvictErr' = 0,
    incomingEvictErr' = 0,
    inflightWarErr' = 0,
    handoffOverCapErr' = 0,
    sigOverflowErr' = 0,
    crossTenantMatchErr' = 0,
    zombieContinuityErr' = 0,
  }

  action sameClusterFollowUp: bool = all {
    prevTopic' = activeTopic,
    shiftArmed' = 0,
    handoffSwapsDone' = 0,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, activeTopic' = activeTopic, shiftBoostWaves' = shiftBoostWaves,
    maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr,
    baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr,
    zombieContinuityErr' = zombieContinuityErr,
  }

  action crossClusterShiftReclaimAndDecay: bool = all {
    (baseCap <= liveSlots),
    prevTopic' = activeTopic,
    activeTopic' = (activeTopic + 1),
    liveSlots' = (if (((liveSlots - baseCap) >= 4)) (liveSlots - 4) else baseCap),
    shiftArmed' = 1,
    shiftBoostWaves' = 16,
    handoffSwapsDone' = 0,
    baseCap' = baseCap, capPerLayer' = capPerLayer, baseIntact' = baseIntact, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr,
    handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action prefillDecodeHandoffSwap: bool = all {
    (shiftArmed == 1),
    (handoffSwapsDone < maxHandoffSwaps),
    liveSlots' = (if ((liveSlots < capPerLayer)) (liveSlots + 1) else liveSlots),
    handoffSwapsDone' = (handoffSwapsDone + 1),
    baseCap' = baseCap, capPerLayer' = capPerLayer, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic, shiftArmed' = shiftArmed,
    shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr,
    crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action onlineShiftPromote: bool = all {
    (0 < shiftBoostWaves),
    liveSlots' = (if ((liveSlots < capPerLayer)) (liveSlots + 1) else liveSlots),
    shiftBoostWaves' = (shiftBoostWaves - 1),
    baseCap' = baseCap, capPerLayer' = capPerLayer, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic, shiftArmed' = shiftArmed,
    maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr,
    crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action consolidateClusterSignature: bool = all {
    sigHashCount' = (if (((sigHashCount + 4) <= maxSigHashes)) (sigHashCount + 4) else maxSigHashes),
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone, compEpoch' = compEpoch,
    nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr,
    sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action advanceGpuEpoch: bool = all {
    compEpoch' = (compEpoch + 1),
    nextWaveEpoch' = (nextWaveEpoch + 1),
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone,
    sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr,
    crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action baseStep = any {
    sameClusterFollowUp,
    crossClusterShiftReclaimAndDecay,
    prefillDecodeHandoffSwap,
    onlineShiftPromote,
    consolidateClusterSignature,
    advanceGpuEpoch,
  }

  val onlineResidencySafetyInv = and {
    (baseCap <= capPerLayer),
    (baseIntact == baseCap),
    (baseCap <= liveSlots),
    (liveSlots <= capPerLayer),
    (sigHashCount <= maxSigHashes),
    (handoffSwapsDone <= maxHandoffSwaps),
    (compEpoch < nextWaveEpoch)
  }
  val zeroOnlineResidencyFaultsInv = and {
    (sameClusterChurnErr == 0),
    (baseCoreEvictErr == 0),
    (incomingEvictErr == 0),
    (inflightWarErr == 0),
    (handoffOverCapErr == 0),
    (sigOverflowErr == 0),
    (crossTenantMatchErr == 0),
    (zombieContinuityErr == 0)
  }

  val invAll = all {
    onlineResidencySafetyInv,
    zeroOnlineResidencyFaultsInv,
  }
}

module ics_online_expert_residency_convergence_spec {
  import ics_online_expert_residency_convergence_base.*
  export ics_online_expert_residency_convergence_base.*

  action step = baseStep

  run onlineExpertResidencyConvergenceRun =
    init
      .then(crossClusterShiftReclaimAndDecay)
      .then(prefillDecodeHandoffSwap)
      .then(onlineShiftPromote)
      .then(sameClusterFollowUp)
      .then(consolidateClusterSignature)
      .then(advanceGpuEpoch)
      .expect(and {
    (baseCap <= capPerLayer),
    (baseIntact == baseCap),
    (baseCap <= liveSlots),
    (liveSlots <= capPerLayer),
    (sigHashCount <= maxSigHashes),
    (handoffSwapsDone <= maxHandoffSwaps),
    (compEpoch < nextWaveEpoch),
    (sameClusterChurnErr == 0),
    (baseCoreEvictErr == 0),
    (incomingEvictErr == 0),
    (inflightWarErr == 0),
    (handoffOverCapErr == 0),
    (sigOverflowErr == 0),
    (crossTenantMatchErr == 0),
    (zombieContinuityErr == 0)
  })
}

module neg1_same_cluster_self_churn {
  import ics_online_expert_residency_convergence_base.*

  action attackSameClusterSelfEvict: bool = all {
    sameClusterChurnErr' = 1,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr,
    sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackSameClusterSelfEvict,
  }
}

module neg2_base_core_dynamic_evict {
  import ics_online_expert_residency_convergence_base.*

  action attackEvictBaseCoreSlot: bool = all {
    baseCoreEvictErr' = 1,
    baseIntact' = 9,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, prevTopic' = prevTopic, activeTopic' = activeTopic, shiftArmed' = shiftArmed,
    shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone, compEpoch' = compEpoch,
    nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr,
    crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackEvictBaseCoreSlot,
  }
}

module neg3_incoming_cluster_evict {
  import ics_online_expert_residency_convergence_base.*

  action attackEvictIncomingActiveExpert: bool = all {
    incomingEvictErr' = 1,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr,
    sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackEvictIncomingActiveExpert,
  }
}

module neg4_inflight_gpu_slot_overwrite {
  import ics_online_expert_residency_convergence_base.*

  action attackOverwriteInflightGpuSlot: bool = all {
    inflightWarErr' = 1,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, handoffOverCapErr' = handoffOverCapErr,
    sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackOverwriteInflightGpuSlot,
  }
}

module neg5_prefill_handoff_over_cap {
  import ics_online_expert_residency_convergence_base.*

  action attackPrefillHandoffOverCap: bool = all {
    handoffOverCapErr' = 1,
    handoffSwapsDone' = 5,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, compEpoch' = compEpoch,
    nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, sigOverflowErr' = sigOverflowErr,
    crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackPrefillHandoffOverCap,
  }
}

module neg6_cluster_sig_overflow {
  import ics_online_expert_residency_convergence_base.*

  action attackClusterSigOverflow: bool = all {
    sigOverflowErr' = 1,
    sigHashCount' = 64,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone, compEpoch' = compEpoch,
    nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr, handoffOverCapErr' = handoffOverCapErr,
    crossTenantMatchErr' = crossTenantMatchErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackClusterSigOverflow,
  }
}

module neg7_cross_tenant_continuity {
  import ics_online_expert_residency_convergence_base.*

  action attackCrossTenantContinuity: bool = all {
    crossTenantMatchErr' = 1,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr,
    handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr, zombieContinuityErr' = zombieContinuityErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantContinuity,
  }
}

module neg8_zombie_continuity_recall {
  import ics_online_expert_residency_convergence_base.*

  action attackZombieContinuityRecall: bool = all {
    zombieContinuityErr' = 1,
    baseCap' = baseCap, capPerLayer' = capPerLayer, liveSlots' = liveSlots, baseIntact' = baseIntact, prevTopic' = prevTopic, activeTopic' = activeTopic,
    shiftArmed' = shiftArmed, shiftBoostWaves' = shiftBoostWaves, maxSigHashes' = maxSigHashes, sigHashCount' = sigHashCount, maxHandoffSwaps' = maxHandoffSwaps, handoffSwapsDone' = handoffSwapsDone,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, sameClusterChurnErr' = sameClusterChurnErr, baseCoreEvictErr' = baseCoreEvictErr, incomingEvictErr' = incomingEvictErr, inflightWarErr' = inflightWarErr,
    handoffOverCapErr' = handoffOverCapErr, sigOverflowErr' = sigOverflowErr, crossTenantMatchErr' = crossTenantMatchErr,
  }

  action step = any {
    baseStep,
    attackZombieContinuityRecall,
  }
}
