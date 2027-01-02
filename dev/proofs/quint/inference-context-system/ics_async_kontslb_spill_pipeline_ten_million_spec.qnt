// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsAsyncKontslbSpillPipelineTenMillionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_async_kontslb_spill_pipeline_ten_million_base {
  var activeUmaUnits: int
  var maxUmaUnits: int
  var stageCapUnits: int
  var maxStageUnits: int
  var allocatedGpuUnits: int
  var freedGpuUnits: int
  var speculativeGpuUnits: int
  var inFlightSpillJobs: int
  var maxInFlightSpillJobs: int
  var inFlightSpillGpuHandles: int
  var promotedParentRamEntries: int
  var committedDiskSpills: int
  var cancelledFenceSpills: int
  var hostRadixDescendantHits: int
  var fgDiskReadUnits: int
  var fgSyncSpillUnits: int
  var tenantAEpoch: int
  var zombieSpillCommitErr: int
  var staleEpochSpillCommitErr: int
  var crossTenantSpillHijackErr: int
  var gpuWorkerHoldErr: int
  var hostQueueOverflowErr: int
  var undrainedTeardownErr: int
  var ropeOrGdnSpliceErr: int

  action init = all {
    activeUmaUnits' = 0,
    maxUmaUnits' = 2,
    stageCapUnits' = 0,
    maxStageUnits' = 1,
    allocatedGpuUnits' = 0,
    freedGpuUnits' = 0,
    speculativeGpuUnits' = 0,
    inFlightSpillJobs' = 0,
    maxInFlightSpillJobs' = 4,
    inFlightSpillGpuHandles' = 0,
    promotedParentRamEntries' = 0,
    committedDiskSpills' = 0,
    cancelledFenceSpills' = 0,
    hostRadixDescendantHits' = 0,
    fgDiskReadUnits' = 0,
    fgSyncSpillUnits' = 0,
    tenantAEpoch' = 1,
    zombieSpillCommitErr' = 0,
    staleEpochSpillCommitErr' = 0,
    crossTenantSpillHijackErr' = 0,
    gpuWorkerHoldErr' = 0,
    hostQueueOverflowErr' = 0,
    undrainedTeardownErr' = 0,
    ropeOrGdnSpliceErr' = 0,
  }

  action promoteParentAndEnqueueAsyncSpill: bool = all {
    (inFlightSpillJobs < maxInFlightSpillJobs),
    inFlightSpillJobs' = (inFlightSpillJobs + 1),
    promotedParentRamEntries' = (promotedParentRamEntries + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, committedDiskSpills' = committedDiskSpills, cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits,
    fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr,
    gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action descendantMountFirstStageZeroDisk: bool = all {
    (promotedParentRamEntries >= 1),
    (stageCapUnits == 0),
    (maxStageUnits >= 1),
    stageCapUnits' = 1,
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    hostRadixDescendantHits' = (hostRadixDescendantHits + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs,
    maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills, cancelledFenceSpills' = cancelledFenceSpills, fgDiskReadUnits' = fgDiskReadUnits,
    fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr,
    hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action descendantMountReuseStageZeroDisk: bool = all {
    (promotedParentRamEntries >= 1),
    (stageCapUnits >= 1),
    hostRadixDescendantHits' = (hostRadixDescendantHits + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills,
    cancelledFenceSpills' = cancelledFenceSpills, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr,
    crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action completeAsyncSpillFenceCommit: bool = all {
    (inFlightSpillJobs >= 1),
    inFlightSpillJobs' = (inFlightSpillJobs - 1),
    committedDiskSpills' = (committedDiskSpills + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits,
    fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr,
    gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action bumpEpochOrDredCancelInFlightSpill: bool = all {
    (inFlightSpillJobs >= 1),
    tenantAEpoch' = (tenantAEpoch + 1),
    inFlightSpillJobs' = (inFlightSpillJobs - 1),
    cancelledFenceSpills' = (cancelledFenceSpills + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills, hostRadixDescendantHits' = hostRadixDescendantHits,
    fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr,
    hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action drainAndReleaseZeroLeak: bool = all {
    (inFlightSpillJobs == 0),
    activeUmaUnits' = 0,
    stageCapUnits' = 0,
    freedGpuUnits' = ((freedGpuUnits + activeUmaUnits) + stageCapUnits),
    promotedParentRamEntries' = 0,
    maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs,
    inFlightSpillGpuHandles' = inFlightSpillGpuHandles, committedDiskSpills' = committedDiskSpills, cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits,
    tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr,
    undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action baseStep = any {
    promoteParentAndEnqueueAsyncSpill,
    descendantMountFirstStageZeroDisk,
    descendantMountReuseStageZeroDisk,
    completeAsyncSpillFenceCommit,
    bumpEpochOrDredCancelInFlightSpill,
    drainAndReleaseZeroLeak,
  }

  val invActiveUmaBounded = (activeUmaUnits <= maxUmaUnits)
  val invStageCapBounded = (stageCapUnits <= maxStageUnits)
  val invGpuZeroLeakAccounting = (allocatedGpuUnits == ((activeUmaUnits + stageCapUnits) + freedGpuUnits))
  val invZeroSpeculativeGpu = (speculativeGpuUnits == 0)
  val invBoundedHostSpillQueue = (inFlightSpillJobs <= maxInFlightSpillJobs)
  val invGpuZeroAsyncWorkers = (inFlightSpillGpuHandles == 0)
  val invZeroForegroundDiskReadsAndSyncSpills = and {
    (fgDiskReadUnits == 0),
    (fgSyncSpillUnits == 0)
  }
  val invZeroAsyncFenceAndIsolationErrors = and {
    (zombieSpillCommitErr == 0),
    (staleEpochSpillCommitErr == 0),
    (crossTenantSpillHijackErr == 0),
    (gpuWorkerHoldErr == 0),
    (hostQueueOverflowErr == 0),
    (undrainedTeardownErr == 0),
    (ropeOrGdnSpliceErr == 0)
  }

  val invAll = all {
    invActiveUmaBounded,
    invStageCapBounded,
    invGpuZeroLeakAccounting,
    invZeroSpeculativeGpu,
    invBoundedHostSpillQueue,
    invGpuZeroAsyncWorkers,
    invZeroForegroundDiskReadsAndSyncSpills,
    invZeroAsyncFenceAndIsolationErrors,
  }
}

module ics_async_kontslb_spill_pipeline_ten_million_spec {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*
  export ics_async_kontslb_spill_pipeline_ten_million_base.*

  action step = baseStep

  run asyncKontslbSpillPipelineParentRamAndZeroLeakTest =
    init
      .then(promoteParentAndEnqueueAsyncSpill)
      .then(descendantMountFirstStageZeroDisk)
      .then(promoteParentAndEnqueueAsyncSpill)
      .then(descendantMountReuseStageZeroDisk)
      .then(completeAsyncSpillFenceCommit)
      .then(bumpEpochOrDredCancelInFlightSpill)
      .then(drainAndReleaseZeroLeak)
      .expect(and {
    (committedDiskSpills == 1),
    (cancelledFenceSpills == 1),
    (hostRadixDescendantHits == 2),
    (inFlightSpillJobs == 0),
    (inFlightSpillGpuHandles == 0),
    (fgDiskReadUnits == 0),
    (fgSyncSpillUnits == 0),
    (zombieSpillCommitErr == 0),
    (staleEpochSpillCommitErr == 0),
    (crossTenantSpillHijackErr == 0),
    (gpuWorkerHoldErr == 0),
    (hostQueueOverflowErr == 0),
    (undrainedTeardownErr == 0),
    (ropeOrGdnSpliceErr == 0),
    (allocatedGpuUnits == freedGpuUnits),
    (stageCapUnits == 0)
  })
}

module neg1_dred_zombie_async_spill_commit {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugCommitInFlightSpillAfterDredDefeat: bool = all {
    (zombieSpillCommitErr == 0),
    zombieSpillCommitErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills,
    cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, staleEpochSpillCommitErr' = staleEpochSpillCommitErr,
    crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugCommitInFlightSpillAfterDredDefeat,
  }
}

module neg2_stale_epoch_async_spill_commit {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugCommitInFlightSpillAfterEpochAdvance: bool = all {
    (staleEpochSpillCommitErr == 0),
    staleEpochSpillCommitErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills,
    cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr,
    crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugCommitInFlightSpillAfterEpochAdvance,
  }
}

module neg3_cross_tenant_async_spill_hijack {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugWriteOrReadForeignTenantAsyncSpillKey: bool = all {
    (crossTenantSpillHijackErr == 0),
    crossTenantSpillHijackErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills,
    cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr,
    staleEpochSpillCommitErr' = staleEpochSpillCommitErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugWriteOrReadForeignTenantAsyncSpillKey,
  }
}

module neg4_gpu_handle_held_by_background_spill_worker {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugPassLiveGpuBundleToAsyncDiskWorker: bool = all {
    (inFlightSpillGpuHandles == 0),
    inFlightSpillGpuHandles' = 1,
    gpuWorkerHoldErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills, cancelledFenceSpills' = cancelledFenceSpills,
    hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr,
    crossTenantSpillHijackErr' = crossTenantSpillHijackErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugPassLiveGpuBundleToAsyncDiskWorker,
  }
}

module neg5_unbounded_host_spill_queue_overflow {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugEnqueueHostSpillBeyondCap: bool = all {
    (hostQueueOverflowErr == 0),
    inFlightSpillJobs' = (maxInFlightSpillJobs + 1),
    hostQueueOverflowErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills, cancelledFenceSpills' = cancelledFenceSpills,
    hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr, staleEpochSpillCommitErr' = staleEpochSpillCommitErr,
    crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, undrainedTeardownErr' = undrainedTeardownErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugEnqueueHostSpillBeyondCap,
  }
}

module neg6_teardown_before_async_spill_drain {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugReleaseHubWhileAsyncSpillsStillInFlight: bool = all {
    (undrainedTeardownErr == 0),
    undrainedTeardownErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills,
    cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr,
    staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugReleaseHubWhileAsyncSpillsStillInFlight,
  }
}

module neg7_raw_rope_or_gdn_splice_bypassing_async_radix_fence {
  import ics_async_kontslb_spill_pipeline_ten_million_base.*

  action bugBypassDeltaRecurrenceInsideAsyncRadixBatch: bool = all {
    (ropeOrGdnSpliceErr == 0),
    ropeOrGdnSpliceErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, inFlightSpillJobs' = inFlightSpillJobs, maxInFlightSpillJobs' = maxInFlightSpillJobs, inFlightSpillGpuHandles' = inFlightSpillGpuHandles, promotedParentRamEntries' = promotedParentRamEntries, committedDiskSpills' = committedDiskSpills,
    cancelledFenceSpills' = cancelledFenceSpills, hostRadixDescendantHits' = hostRadixDescendantHits, fgDiskReadUnits' = fgDiskReadUnits, fgSyncSpillUnits' = fgSyncSpillUnits, tenantAEpoch' = tenantAEpoch, zombieSpillCommitErr' = zombieSpillCommitErr,
    staleEpochSpillCommitErr' = staleEpochSpillCommitErr, crossTenantSpillHijackErr' = crossTenantSpillHijackErr, gpuWorkerHoldErr' = gpuWorkerHoldErr, hostQueueOverflowErr' = hostQueueOverflowErr, undrainedTeardownErr' = undrainedTeardownErr,
  }

  action step = any {
    baseStep,
    bugBypassDeltaRecurrenceInsideAsyncRadixBatch,
  }
}
