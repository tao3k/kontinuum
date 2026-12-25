// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDirectLiveFusedMountCausalFanoutSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_direct_live_fused_mount_causal_fanout_base {
  var activeUmaUnits: int
  var maxUmaUnits: int
  var stageCapUnits: int
  var maxStageUnits: int
  var allocatedGpuUnits: int
  var freedGpuUnits: int
  var speculativeGpuUnits: int
  var fanoutPoolCount: int
  var maxFanoutK: int
  var activePrefetchHostUnits: int
  var maxPrefetchHostUnits: int
  var directLiveMounts1Cb: int
  var dualTargetMounts1Cb: int
  var diamondBranchHitsZeroIo: int
  var surgicalDefeatEvicts: int
  var epochFencePurges: int
  var liveDirty: int
  var fgDiskReadUnitsOnHit: int
  var directLiveNoDiskErr: int
  var pf1cSkippedErr: int
  var dirtyGdnReuseErr: int
  var defeatedPromoteErr: int
  var staleOrForeignErr: int

  action init = all {
    activeUmaUnits' = 0,
    maxUmaUnits' = 2,
    stageCapUnits' = 0,
    maxStageUnits' = 1,
    allocatedGpuUnits' = 0,
    freedGpuUnits' = 0,
    speculativeGpuUnits' = 0,
    fanoutPoolCount' = 0,
    maxFanoutK' = 3,
    activePrefetchHostUnits' = 0,
    maxPrefetchHostUnits' = 3,
    directLiveMounts1Cb' = 0,
    dualTargetMounts1Cb' = 0,
    diamondBranchHitsZeroIo' = 0,
    surgicalDefeatEvicts' = 0,
    epochFencePurges' = 0,
    liveDirty' = 0,
    fgDiskReadUnitsOnHit' = 0,
    directLiveNoDiskErr' = 0,
    pf1cSkippedErr' = 0,
    dirtyGdnReuseErr' = 0,
    defeatedPromoteErr' = 0,
    staleOrForeignErr' = 0,
  }

  action admitFanoutBranch: bool = all {
    (fanoutPoolCount < maxFanoutK),
    (activePrefetchHostUnits < maxPrefetchHostUnits),
    fanoutPoolCount' = (fanoutPoolCount + 1),
    activePrefetchHostUnits' = (activePrefetchHostUnits + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb, dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo,
    surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr,
    dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action surgicalDefeatOneBranch: bool = all {
    (fanoutPoolCount >= 1),
    fanoutPoolCount' = (fanoutPoolCount - 1),
    activePrefetchHostUnits' = (activePrefetchHostUnits - 1),
    surgicalDefeatEvicts' = (surgicalDefeatEvicts + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb, dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo,
    epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr,
    defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action promoteDirectLiveFirstStage: bool = all {
    (fanoutPoolCount >= 1),
    (stageCapUnits == 0),
    (maxStageUnits >= 1),
    stageCapUnits' = 1,
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    fanoutPoolCount' = (fanoutPoolCount - 1),
    activePrefetchHostUnits' = (activePrefetchHostUnits - 1),
    directLiveMounts1Cb' = (directLiveMounts1Cb + 1),
    diamondBranchHitsZeroIo' = (diamondBranchHitsZeroIo + 1),
    liveDirty' = 0,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK,
    maxPrefetchHostUnits' = maxPrefetchHostUnits, dualTargetMounts1Cb' = dualTargetMounts1Cb, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr,
    pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action promoteDirectLiveReuseStage: bool = all {
    (fanoutPoolCount >= 1),
    (stageCapUnits >= 1),
    fanoutPoolCount' = (fanoutPoolCount - 1),
    activePrefetchHostUnits' = (activePrefetchHostUnits - 1),
    directLiveMounts1Cb' = (directLiveMounts1Cb + 1),
    diamondBranchHitsZeroIo' = (diamondBranchHitsZeroIo + 1),
    liveDirty' = 0,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK, maxPrefetchHostUnits' = maxPrefetchHostUnits, dualTargetMounts1Cb' = dualTargetMounts1Cb, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges,
    fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action promoteDualTargetReuseStage: bool = all {
    (fanoutPoolCount >= 1),
    (stageCapUnits >= 1),
    (activeUmaUnits < maxUmaUnits),
    activeUmaUnits' = (activeUmaUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    fanoutPoolCount' = (fanoutPoolCount - 1),
    activePrefetchHostUnits' = (activePrefetchHostUnits - 1),
    dualTargetMounts1Cb' = (dualTargetMounts1Cb + 1),
    diamondBranchHitsZeroIo' = (diamondBranchHitsZeroIo + 1),
    liveDirty' = 0,
    maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK,
    maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr,
    pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action executeDecodeMarkDirty: bool = all {
    (liveDirty == 0),
    liveDirty' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb,
    dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr,
    pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action bumpEpochFencePurgePool: bool = all {
    (epochFencePurges < 8),
    fanoutPoolCount' = 0,
    activePrefetchHostUnits' = 0,
    epochFencePurges' = (epochFencePurges + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb, dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo,
    surgicalDefeatEvicts' = surgicalDefeatEvicts, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr,
    defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action releaseAllZeroLeak: bool = all {
    activeUmaUnits' = 0,
    stageCapUnits' = 0,
    freedGpuUnits' = ((freedGpuUnits + activeUmaUnits) + stageCapUnits),
    fanoutPoolCount' = 0,
    activePrefetchHostUnits' = 0,
    liveDirty' = 0,
    maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxFanoutK' = maxFanoutK, maxPrefetchHostUnits' = maxPrefetchHostUnits,
    directLiveMounts1Cb' = directLiveMounts1Cb, dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action baseStep = any {
    admitFanoutBranch,
    surgicalDefeatOneBranch,
    promoteDirectLiveFirstStage,
    promoteDirectLiveReuseStage,
    promoteDualTargetReuseStage,
    executeDecodeMarkDirty,
    bumpEpochFencePurgePool,
    releaseAllZeroLeak,
  }

  val invUmaCapBounded = (activeUmaUnits <= maxUmaUnits)
  val invStageCapBounded = (stageCapUnits <= maxStageUnits)
  val invGpuConservation = (allocatedGpuUnits == ((activeUmaUnits + stageCapUnits) + freedGpuUnits))
  val invSpeculativeGpuZero = (speculativeGpuUnits == 0)
  val invFanoutKBounded = (fanoutPoolCount <= maxFanoutK)
  val invPrefetchHostBounded = and {
    (activePrefetchHostUnits == fanoutPoolCount),
    (activePrefetchHostUnits <= maxPrefetchHostUnits)
  }
  val invZeroFgDiskOnHit = (fgDiskReadUnitsOnHit == 0)
  val invNoDirectLiveWithoutDisk = (directLiveNoDiskErr == 0)
  val invNoPf1cSkipped = (pf1cSkippedErr == 0)
  val invNoDirtyGdnReuse = (dirtyGdnReuseErr == 0)
  val invNoDefeatedBranchPromote = (defeatedPromoteErr == 0)
  val invNoStaleOrForeignPromote = (staleOrForeignErr == 0)

  val invAll = all {
    invUmaCapBounded,
    invStageCapBounded,
    invGpuConservation,
    invSpeculativeGpuZero,
    invFanoutKBounded,
    invPrefetchHostBounded,
    invZeroFgDiskOnHit,
    invNoDirectLiveWithoutDisk,
    invNoPf1cSkipped,
    invNoDirtyGdnReuse,
    invNoDefeatedBranchPromote,
    invNoStaleOrForeignPromote,
  }
}

module ics_direct_live_fused_mount_causal_fanout_spec {
  import ics_direct_live_fused_mount_causal_fanout_base.*
  export ics_direct_live_fused_mount_causal_fanout_base.*

  action step = baseStep

  run causalDiamondDualBranchDirectLiveAndZeroLeakTest =
    init
      .then(admitFanoutBranch)
      .then(admitFanoutBranch)
      .then(promoteDirectLiveFirstStage)
      .then(executeDecodeMarkDirty)
      .then(promoteDirectLiveReuseStage)
      .then(executeDecodeMarkDirty)
      .then(admitFanoutBranch)
      .then(admitFanoutBranch)
      .then(surgicalDefeatOneBranch)
      .then(promoteDualTargetReuseStage)
      .then(bumpEpochFencePurgePool)
      .then(releaseAllZeroLeak)
      .expect(and {
    (directLiveMounts1Cb == 2),
    (dualTargetMounts1Cb == 1),
    (diamondBranchHitsZeroIo == 3),
    (surgicalDefeatEvicts == 1),
    (fgDiskReadUnitsOnHit == 0),
    (speculativeGpuUnits == 0),
    (activeUmaUnits == 0),
    (stageCapUnits == 0),
    (activePrefetchHostUnits == 0),
    (allocatedGpuUnits == freedGpuUnits),
    invAll
  })
}

module neg1_direct_live_without_disk_backing_loses_state {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugDirectLiveMountWithoutKontslbBacking: bool = all {
    (directLiveNoDiskErr == 0),
    directLiveNoDiskErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb,
    dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action step = any {
    baseStep,
    bugDirectLiveMountWithoutKontslbBacking,
  }
}

module neg2_direct_live_skips_pf1c_invalidation {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugSkipPf1cEnvelopeInvalidationAfterMount: bool = all {
    (pf1cSkippedErr == 0),
    pf1cSkippedErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb,
    dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    directLiveNoDiskErr' = directLiveNoDiskErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action step = any {
    baseStep,
    bugSkipPf1cEnvelopeInvalidationAfterMount,
  }
}

module neg3_direct_live_dirty_gdn_reused_without_remount {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugReuseDirtyLiveGdnStateAfterDecode: bool = all {
    (dirtyGdnReuseErr == 0),
    dirtyGdnReuseErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb,
    dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action step = any {
    baseStep,
    bugReuseDirtyLiveGdnStateAfterDecode,
  }
}

module neg4_fanout_pool_overflows_host_budget_or_allocates_gpu {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugFanoutAllocatesSpeculativeGpuBuffer: bool = all {
    (speculativeGpuUnits == 0),
    speculativeGpuUnits' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb, dualTargetMounts1Cb' = dualTargetMounts1Cb,
    diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr,
    pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action step = any {
    baseStep,
    bugFanoutAllocatesSpeculativeGpuBuffer,
  }
}

module neg5_defeated_branch_promoted_as_zombie {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugPromoteDefeatedDiamondBranch: bool = all {
    (defeatedPromoteErr == 0),
    defeatedPromoteErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb,
    dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action step = any {
    baseStep,
    bugPromoteDefeatedDiamondBranch,
  }
}

module neg6_stale_epoch_or_foreign_branch_promoted_direct_live {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugPromoteStaleEpochOrForeignBranch: bool = all {
    (staleOrForeignErr == 0),
    staleOrForeignErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb,
    dualTargetMounts1Cb' = dualTargetMounts1Cb, diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    directLiveNoDiskErr' = directLiveNoDiskErr, pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr,
  }

  action step = any {
    baseStep,
    bugPromoteStaleEpochOrForeignBranch,
  }
}

module neg7_reusable_staging_buffer_leaked_on_teardown {
  import ics_direct_live_fused_mount_causal_fanout_base.*

  action bugReleaseWithoutFreeingReusableStageBuffer: bool = all {
    (stageCapUnits >= 1),
    stageCapUnits' = 0,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    fanoutPoolCount' = fanoutPoolCount, maxFanoutK' = maxFanoutK, activePrefetchHostUnits' = activePrefetchHostUnits, maxPrefetchHostUnits' = maxPrefetchHostUnits, directLiveMounts1Cb' = directLiveMounts1Cb, dualTargetMounts1Cb' = dualTargetMounts1Cb,
    diamondBranchHitsZeroIo' = diamondBranchHitsZeroIo, surgicalDefeatEvicts' = surgicalDefeatEvicts, epochFencePurges' = epochFencePurges, liveDirty' = liveDirty, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, directLiveNoDiskErr' = directLiveNoDiskErr,
    pf1cSkippedErr' = pf1cSkippedErr, dirtyGdnReuseErr' = dirtyGdnReuseErr, defeatedPromoteErr' = defeatedPromoteErr, staleOrForeignErr' = staleOrForeignErr,
  }

  action step = any {
    baseStep,
    bugReleaseWithoutFreeingReusableStageBuffer,
  }
}
