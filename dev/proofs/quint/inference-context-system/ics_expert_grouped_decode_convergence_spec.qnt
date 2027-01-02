// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsExpertGroupedDecodeConvergenceSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_expert_grouped_decode_convergence_base {
  var activePairs: int
  var emittedPairs: int
  var groupedWeightReads: int
  var maxTileLen: int
  var decodeHotSlots: int
  var envCap: int
  var submitEpoch: int
  var completedEpoch: int
  var localActiveCarts: int
  var gossipExportedCarts: int
  var dupPairErr: int
  var unorderedReduceErr: int
  var tileOverflowErr: int
  var prefillEvictDecErr: int
  var zombieFactErr: int
  var shallowShadowErr: int
  var postEosJunkErr: int
  var lowKGossipLeakErr: int

  action init = all {
    activePairs' = 0,
    emittedPairs' = 0,
    groupedWeightReads' = 0,
    maxTileLen' = 0,
    decodeHotSlots' = 0,
    envCap' = 48,
    submitEpoch' = 0,
    completedEpoch' = 0,
    localActiveCarts' = 0,
    gossipExportedCarts' = 0,
    dupPairErr' = 0,
    unorderedReduceErr' = 0,
    tileOverflowErr' = 0,
    prefillEvictDecErr' = 0,
    zombieFactErr' = 0,
    shallowShadowErr' = 0,
    postEosJunkErr' = 0,
    lowKGossipLeakErr' = 0,
  }

  action groupedDecodeWave: bool = all {
    (completedEpoch <= submitEpoch),
    (decodeHotSlots < envCap),
    activePairs' = 64,
    emittedPairs' = 64,
    groupedWeightReads' = 22,
    maxTileLen' = 4,
    decodeHotSlots' = (decodeHotSlots + 1),
    submitEpoch' = (submitEpoch + 1),
    envCap' = envCap, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action groupedPrefillWave: bool = all {
    (completedEpoch <= submitEpoch),
    activePairs' = 128,
    emittedPairs' = 128,
    groupedWeightReads' = 32,
    maxTileLen' = 8,
    submitEpoch' = (submitEpoch + 1),
    decodeHotSlots' = decodeHotSlots, envCap' = envCap, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr,
    unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr,
    lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action ageHotCoreFreqs: bool = all {
    (decodeHotSlots <= envCap),
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action factSkeletonMidPhraseWave: bool = all {
    (zombieFactErr == 0),
    activePairs' = 64,
    emittedPairs' = 64,
    groupedWeightReads' = 24,
    maxTileLen' = 4,
    submitEpoch' = (submitEpoch + 1),
    decodeHotSlots' = decodeHotSlots, envCap' = envCap, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr,
    unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr,
    lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action antiShadowFactWins: bool = all {
    (shallowShadowErr == 0),
    activePairs' = 64,
    emittedPairs' = 64,
    groupedWeightReads' = 24,
    maxTileLen' = 4,
    submitEpoch' = (submitEpoch + 1),
    decodeHotSlots' = decodeHotSlots, envCap' = envCap, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr,
    unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr,
    lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action eosTruncatedTailWave: bool = all {
    (postEosJunkErr == 0),
    activePairs' = 24,
    emittedPairs' = 24,
    groupedWeightReads' = 14,
    maxTileLen' = 3,
    submitEpoch' = (submitEpoch + 1),
    decodeHotSlots' = decodeHotSlots, envCap' = envCap, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr,
    unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr,
    lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action localPromoteDeterministic: bool = all {
    localActiveCarts' = (localActiveCarts + 1),
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr,
    prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action gossipExportKAnon: bool = all {
    (localActiveCarts >= 1),
    gossipExportedCarts' = (gossipExportedCarts + 1),
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr,
    prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action completeGpuEpoch: bool = all {
    (completedEpoch < submitEpoch),
    completedEpoch' = submitEpoch,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr,
    prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action baseStep = any {
    groupedDecodeWave,
    groupedPrefillWave,
    ageHotCoreFreqs,
    factSkeletonMidPhraseWave,
    antiShadowFactWins,
    eosTruncatedTailWave,
    localPromoteDeterministic,
    gossipExportKAnon,
    completeGpuEpoch,
  }

  val egGroupedTilingAndResidencyInv = and {
    (emittedPairs == activePairs),
    (groupedWeightReads <= activePairs),
    (maxTileLen <= 8),
    (decodeHotSlots <= envCap),
    (completedEpoch <= submitEpoch)
  }
  val zeroEgFaultsInv = and {
    (dupPairErr == 0),
    (unorderedReduceErr == 0),
    (tileOverflowErr == 0),
    (prefillEvictDecErr == 0),
    (zombieFactErr == 0),
    (shallowShadowErr == 0),
    (postEosJunkErr == 0),
    (lowKGossipLeakErr == 0)
  }

  val invAll = all {
    egGroupedTilingAndResidencyInv,
    zeroEgFaultsInv,
  }
}

module ics_expert_grouped_decode_convergence_spec {
  import ics_expert_grouped_decode_convergence_base.*
  export ics_expert_grouped_decode_convergence_base.*

  action step = baseStep

  run happyPathExpertGroupedDecodeConvergenceRun =
    init
      .then(groupedPrefillWave)
      .then(completeGpuEpoch)
      .then(groupedDecodeWave)
      .then(completeGpuEpoch)
      .then(ageHotCoreFreqs)
      .then(factSkeletonMidPhraseWave)
      .then(completeGpuEpoch)
      .then(antiShadowFactWins)
      .then(completeGpuEpoch)
      .then(eosTruncatedTailWave)
      .then(completeGpuEpoch)
      .then(localPromoteDeterministic)
      .then(gossipExportKAnon)
      .expect(and {
    (emittedPairs == activePairs),
    (groupedWeightReads <= activePairs),
    (maxTileLen <= 8),
    (decodeHotSlots <= envCap),
    (completedEpoch == submitEpoch),
    (dupPairErr == 0),
    (unorderedReduceErr == 0),
    (tileOverflowErr == 0),
    (prefillEvictDecErr == 0),
    (zombieFactErr == 0),
    (shallowShadowErr == 0),
    (postEosJunkErr == 0),
    (lowKGossipLeakErr == 0)
  })
}

module neg1_duplicate_pair_write {
  import ics_expert_grouped_decode_convergence_base.*

  action attackDuplicatePairWrite: bool = all {
    dupPairErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, unorderedReduceErr' = unorderedReduceErr, tileOverflowErr' = tileOverflowErr,
    prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackDuplicatePairWrite,
  }
}

module neg2_unordered_k_reduce {
  import ics_expert_grouped_decode_convergence_base.*

  action attackUnorderedKReduce: bool = all {
    unorderedReduceErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, tileOverflowErr' = tileOverflowErr,
    prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackUnorderedKReduce,
  }
}

module neg3_tile_overflow {
  import ics_expert_grouped_decode_convergence_base.*

  action attackTileOverflow: bool = all {
    tileOverflowErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackTileOverflow,
  }
}

module neg4_prefill_evicts_decode_hot {
  import ics_expert_grouped_decode_convergence_base.*

  action attackPrefillEvictsDecodeHot: bool = all {
    prefillEvictDecErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackPrefillEvictsDecodeHot,
  }
}

module neg5_zombie_fact_skeleton {
  import ics_expert_grouped_decode_convergence_base.*

  action attackZombieFactSkeleton: bool = all {
    zombieFactErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackZombieFactSkeleton,
  }
}

module neg6_shallow_suffix_shadows_fact {
  import ics_expert_grouped_decode_convergence_base.*

  action attackShallowSuffixShadowsFact: bool = all {
    shallowShadowErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, postEosJunkErr' = postEosJunkErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackShallowSuffixShadowsFact,
  }
}

module neg7_post_eos_junk_tail {
  import ics_expert_grouped_decode_convergence_base.*

  action attackPostEosJunkTail: bool = all {
    postEosJunkErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, lowKGossipLeakErr' = lowKGossipLeakErr,
  }

  action step = any {
    baseStep,
    attackPostEosJunkTail,
  }
}

module neg8_low_k_gossip_leak {
  import ics_expert_grouped_decode_convergence_base.*

  action attackLowKGossipLeak: bool = all {
    lowKGossipLeakErr' = 1,
    activePairs' = activePairs, emittedPairs' = emittedPairs, groupedWeightReads' = groupedWeightReads, maxTileLen' = maxTileLen, decodeHotSlots' = decodeHotSlots, envCap' = envCap,
    submitEpoch' = submitEpoch, completedEpoch' = completedEpoch, localActiveCarts' = localActiveCarts, gossipExportedCarts' = gossipExportedCarts, dupPairErr' = dupPairErr, unorderedReduceErr' = unorderedReduceErr,
    tileOverflowErr' = tileOverflowErr, prefillEvictDecErr' = prefillEvictDecErr, zombieFactErr' = zombieFactErr, shallowShadowErr' = shallowShadowErr, postEosJunkErr' = postEosJunkErr,
  }

  action step = any {
    baseStep,
    attackLowKGossipLeak,
  }
}
