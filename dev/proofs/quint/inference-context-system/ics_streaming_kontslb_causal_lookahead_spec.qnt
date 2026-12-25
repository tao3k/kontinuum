// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsStreamingKontslbCausalLookaheadSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_streaming_kontslb_causal_lookahead_base {
  var streamingReadsCompleted: int
  var streamingHeaderPreReject: int
  var prefetchLaunched: int
  var prefetchReady: int
  var prefetchHitsZeroFgIo: int
  var prefetchMispredictDrops: int
  var prefetchStaleRejects: int
  var activeUmaUnits: int
  var maxUmaUnits: int
  var allocatedGpuUnits: int
  var freedGpuUnits: int
  var speculativeGpuUnits: int
  var activePrefetchHostUnits: int
  var maxPrefetchHostUnits: int
  var fgDiskReadUnitsOnHit: int
  var defeatedPrefetchErr: int
  var staleEpochPromoteErr: int
  var zombiePromoteErr: int
  var crossTenantPromoteErr: int
  var corruptHeaderAllocErr: int

  action init = all {
    streamingReadsCompleted' = 0,
    streamingHeaderPreReject' = 0,
    prefetchLaunched' = 0,
    prefetchReady' = 0,
    prefetchHitsZeroFgIo' = 0,
    prefetchMispredictDrops' = 0,
    prefetchStaleRejects' = 0,
    activeUmaUnits' = 0,
    maxUmaUnits' = 2,
    allocatedGpuUnits' = 0,
    freedGpuUnits' = 0,
    speculativeGpuUnits' = 0,
    activePrefetchHostUnits' = 0,
    maxPrefetchHostUnits' = 1,
    fgDiskReadUnitsOnHit' = 0,
    defeatedPrefetchErr' = 0,
    staleEpochPromoteErr' = 0,
    zombiePromoteErr' = 0,
    crossTenantPromoteErr' = 0,
    corruptHeaderAllocErr' = 0,
  }

  action streamReadHeaderPreReject: bool = all {
    (streamingHeaderPreReject < 8),
    streamingHeaderPreReject' = (streamingHeaderPreReject + 1),
    streamingReadsCompleted' = streamingReadsCompleted, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops, prefetchStaleRejects' = prefetchStaleRejects,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, activePrefetchHostUnits' = activePrefetchHostUnits,
    maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr,
    corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action launchCausalPrefetch: bool = all {
    (prefetchReady == 0),
    (activePrefetchHostUnits < maxPrefetchHostUnits),
    (prefetchLaunched < 16),
    prefetchLaunched' = (prefetchLaunched + 1),
    prefetchReady' = 1,
    activePrefetchHostUnits' = (activePrefetchHostUnits + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops, prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits,
    maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action completeCausalPrefetch: bool = all {
    (prefetchReady == 1),
    prefetchReady' = 2,
    streamingReadsCompleted' = (streamingReadsCompleted + 1),
    streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops, prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits,
    maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits,
    fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action promotePrefetchHitUnderCap: bool = all {
    (prefetchReady == 2),
    (activeUmaUnits < maxUmaUnits),
    (allocatedGpuUnits < 20),
    prefetchReady' = 0,
    activePrefetchHostUnits' = 0,
    activeUmaUnits' = (activeUmaUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    prefetchHitsZeroFgIo' = (prefetchHitsZeroFgIo + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchMispredictDrops' = prefetchMispredictDrops, prefetchStaleRejects' = prefetchStaleRejects, maxUmaUnits' = maxUmaUnits,
    freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr,
    zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action promotePrefetchHitEvictSpill: bool = all {
    (prefetchReady == 2),
    (activeUmaUnits == maxUmaUnits),
    (allocatedGpuUnits < 20),
    prefetchReady' = 0,
    activePrefetchHostUnits' = 0,
    freedGpuUnits' = (freedGpuUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    prefetchHitsZeroFgIo' = (prefetchHitsZeroFgIo + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchMispredictDrops' = prefetchMispredictDrops, prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits,
    maxUmaUnits' = maxUmaUnits, speculativeGpuUnits' = speculativeGpuUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr,
    zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action discardMispredictedPrefetch: bool = all {
    (prefetchReady >= 1),
    prefetchReady' = 0,
    activePrefetchHostUnits' = 0,
    prefetchMispredictDrops' = (prefetchMispredictDrops + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits,
    maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action rejectStaleOrDefeatedPrefetch: bool = all {
    (prefetchReady >= 1),
    prefetchReady' = 0,
    activePrefetchHostUnits' = 0,
    prefetchStaleRejects' = (prefetchStaleRejects + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops, activeUmaUnits' = activeUmaUnits,
    maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action releaseAllZeroLeak: bool = all {
    (activeUmaUnits >= 1),
    activeUmaUnits' = 0,
    freedGpuUnits' = (freedGpuUnits + activeUmaUnits),
    prefetchReady' = 0,
    activePrefetchHostUnits' = 0,
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops, prefetchStaleRejects' = prefetchStaleRejects,
    maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr,
    staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action baseStep = any {
    streamReadHeaderPreReject,
    launchCausalPrefetch,
    completeCausalPrefetch,
    promotePrefetchHitUnderCap,
    promotePrefetchHitEvictSpill,
    discardMispredictedPrefetch,
    rejectStaleOrDefeatedPrefetch,
    releaseAllZeroLeak,
  }

  val invUmaCapBounded = (activeUmaUnits <= maxUmaUnits)
  val invGpuSlabConservation = (allocatedGpuUnits == (activeUmaUnits + freedGpuUnits))
  val invSpeculativeGpuZero = (speculativeGpuUnits == 0)
  val invHostPrefetchBudgetBounded = (activePrefetchHostUnits <= maxPrefetchHostUnits)
  val invZeroFgDiskReadOnHit = (fgDiskReadUnitsOnHit == 0)
  val invNoDefeatedPrefetch = (defeatedPrefetchErr == 0)
  val invNoStaleEpochPromote = (staleEpochPromoteErr == 0)
  val invNoZombiePromote = (zombiePromoteErr == 0)
  val invNoCrossTenantPromote = (crossTenantPromoteErr == 0)
  val invNoCorruptHeaderAlloc = (corruptHeaderAllocErr == 0)

  val invAll = all {
    invUmaCapBounded,
    invGpuSlabConservation,
    invSpeculativeGpuZero,
    invHostPrefetchBudgetBounded,
    invZeroFgDiskReadOnHit,
    invNoDefeatedPrefetch,
    invNoStaleEpochPromote,
    invNoZombiePromote,
    invNoCrossTenantPromote,
    invNoCorruptHeaderAlloc,
  }
}

module ics_streaming_kontslb_causal_lookahead_spec {
  import ics_streaming_kontslb_causal_lookahead_base.*
  export ics_streaming_kontslb_causal_lookahead_base.*

  action step = baseStep

  run endToEndStreamingKontslbAndCausalLookaheadTest =
    init
      .then(streamReadHeaderPreReject)
      .then(launchCausalPrefetch)
      .then(completeCausalPrefetch)
      .then(promotePrefetchHitUnderCap)
      .then(launchCausalPrefetch)
      .then(completeCausalPrefetch)
      .then(promotePrefetchHitUnderCap)
      .then(launchCausalPrefetch)
      .then(completeCausalPrefetch)
      .then(promotePrefetchHitEvictSpill)
      .then(launchCausalPrefetch)
      .then(discardMispredictedPrefetch)
      .then(launchCausalPrefetch)
      .then(completeCausalPrefetch)
      .then(rejectStaleOrDefeatedPrefetch)
      .then(releaseAllZeroLeak)
      .expect(and {
    (prefetchHitsZeroFgIo >= 3),
    (fgDiskReadUnitsOnHit == 0),
    (speculativeGpuUnits == 0),
    (activeUmaUnits == 0),
    (activePrefetchHostUnits == 0),
    (allocatedGpuUnits == freedGpuUnits),
    invAll
  })
}

module neg1_defeated_causal_successor_prefetched {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugPrefetchDefeatedCausalSuccessor: bool = all {
    (defeatedPrefetchErr == 0),
    defeatedPrefetchErr' = 1,
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr,
    corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action step = any {
    baseStep,
    bugPrefetchDefeatedCausalSuccessor,
  }
}

module neg2_speculative_gpu_alloc_breaks_isolation {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugAllocateGpuSpeculativelyInPrefetch: bool = all {
    (speculativeGpuUnits == 0),
    speculativeGpuUnits' = 1,
    activeUmaUnits' = (activeUmaUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, maxUmaUnits' = maxUmaUnits, freedGpuUnits' = freedGpuUnits, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr, corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action step = any {
    baseStep,
    bugAllocateGpuSpeculativelyInPrefetch,
  }
}

module neg3_stale_epoch_prefetch_promoted_without_recheck {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugPromoteStaleEpochPrefetch: bool = all {
    (staleEpochPromoteErr == 0),
    staleEpochPromoteErr' = 1,
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr,
    corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action step = any {
    baseStep,
    bugPromoteStaleEpochPrefetch,
  }
}

module neg4_inflight_dred_defeat_prefetch_resurrects_zombie {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugPromoteDefeatedZombiePrefetch: bool = all {
    (zombiePromoteErr == 0),
    zombiePromoteErr' = 1,
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr,
    corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action step = any {
    baseStep,
    bugPromoteDefeatedZombiePrefetch,
  }
}

module neg5_cross_tenant_or_model_prefetch_promoted {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugPromoteForeignTenantPrefetch: bool = all {
    (crossTenantPromoteErr == 0),
    crossTenantPromoteErr' = 1,
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr,
    corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action step = any {
    baseStep,
    bugPromoteForeignTenantPrefetch,
  }
}

module neg6_misprediction_leaks_prefetch_host_budget {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugMispredictWithoutReclaimingHostSlot: bool = all {
    (activePrefetchHostUnits <= maxPrefetchHostUnits),
    activePrefetchHostUnits' = (maxPrefetchHostUnits + 1),
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr, crossTenantPromoteErr' = crossTenantPromoteErr,
    corruptHeaderAllocErr' = corruptHeaderAllocErr,
  }

  action step = any {
    baseStep,
    bugMispredictWithoutReclaimingHostSlot,
  }
}

module neg7_corrupt_kontslb_header_allocates_payload_buffer {
  import ics_streaming_kontslb_causal_lookahead_base.*

  action bugAllocatePayloadBeforeHeaderValidation: bool = all {
    (corruptHeaderAllocErr == 0),
    corruptHeaderAllocErr' = 1,
    streamingReadsCompleted' = streamingReadsCompleted, streamingHeaderPreReject' = streamingHeaderPreReject, prefetchLaunched' = prefetchLaunched, prefetchReady' = prefetchReady, prefetchHitsZeroFgIo' = prefetchHitsZeroFgIo, prefetchMispredictDrops' = prefetchMispredictDrops,
    prefetchStaleRejects' = prefetchStaleRejects, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, defeatedPrefetchErr' = defeatedPrefetchErr, staleEpochPromoteErr' = staleEpochPromoteErr, zombiePromoteErr' = zombiePromoteErr,
    crossTenantPromoteErr' = crossTenantPromoteErr,
  }

  action step = any {
    baseStep,
    bugAllocatePayloadBeforeHeaderValidation,
  }
}
