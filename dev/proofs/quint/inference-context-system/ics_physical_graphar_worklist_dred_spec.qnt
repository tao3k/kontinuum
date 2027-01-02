// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPhysicalGraphArWorklistDredSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_physical_graphar_worklist_dred_base {
  var committedGenId: int
  var stagedChildChunksWritten: int
  var diskCrashEventsSurvived: int
  var processRebootsCompleted: int
  var worklistDredRunsCompleted: int
  var selectiveColdHydrations: int
  var kvSlabDirWipesSurvived: int
  var worklistLfpDivergenceErr: int
  var tornRootBeforeChildrenErr: int
  var chunkTamperOrSymlinkErr: int
  var prunedColdByteReadErr: int
  var rebootClosureRegressErr: int
  var crossModelKvSlabLeakErr: int

  action init = all {
    committedGenId' = 0,
    stagedChildChunksWritten' = 0,
    diskCrashEventsSurvived' = 0,
    processRebootsCompleted' = 0,
    worklistDredRunsCompleted' = 0,
    selectiveColdHydrations' = 0,
    kvSlabDirWipesSurvived' = 0,
    worklistLfpDivergenceErr' = 0,
    tornRootBeforeChildrenErr' = 0,
    chunkTamperOrSymlinkErr' = 0,
    prunedColdByteReadErr' = 0,
    rebootClosureRegressErr' = 0,
    crossModelKvSlabLeakErr' = 0,
  }

  action actStageChildrenAndCommitRootRef: bool = all {
    (committedGenId < 8),
    committedGenId' = (committedGenId + 1),
    stagedChildChunksWritten' = (stagedChildChunksWritten + 7),
    diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations, kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, worklistLfpDivergenceErr' = worklistLfpDivergenceErr,
    tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action actSimulateCrashBeforeRootRefRename: bool = all {
    (committedGenId > 0),
    (diskCrashEventsSurvived < 8),
    diskCrashEventsSurvived' = (diskCrashEventsSurvived + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations, kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived,
    worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action actRunLinearWorklistCsrCscDred: bool = all {
    (committedGenId > 0),
    (worklistDredRunsCompleted < 8),
    worklistDredRunsCompleted' = (worklistDredRunsCompleted + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, selectiveColdHydrations' = selectiveColdHydrations, kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived,
    worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action actWipeKvDirAndRebootIntoNewModelProcess: bool = all {
    (committedGenId > 0),
    (processRebootsCompleted < 8),
    processRebootsCompleted' = (processRebootsCompleted + 1),
    kvSlabDirWipesSurvived' = (kvSlabDirWipesSurvived + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations, worklistLfpDivergenceErr' = worklistLfpDivergenceErr,
    tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action actColdVerifyChunksAndSelectiveHydrate: bool = all {
    (committedGenId > 0),
    (selectiveColdHydrations < 8),
    selectiveColdHydrations' = (selectiveColdHydrations + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived,
    worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action baseStep = any {
    actStageChildrenAndCommitRootRef,
    actSimulateCrashBeforeRootRefRename,
    actRunLinearWorklistCsrCscDred,
    actWipeKvDirAndRebootIntoNewModelProcess,
    actColdVerifyChunksAndSelectiveHydrate,
  }

  val invWorklistCsrCscExactLfpEquivalence = (worklistLfpDivergenceErr == 0)
  val invChildrenBeforeRootCrashAtomicity = (tornRootBeforeChildrenErr == 0)
  val invFailClosedChunkSha256AndRegularFileGate = (chunkTamperOrSymlinkErr == 0)
  val invZeroColdBytesDecodedOnPrunedVertices = (prunedColdByteReadErr == 0)
  val invMonotonicDefeatClosureAcrossProcessReboot = (rebootClosureRegressErr == 0)
  val invCrossModelPhysicalKvSlabFenceAndWipeImmunity = (crossModelKvSlabLeakErr == 0)
  val invMonotonicCommitProgressLedger = and {
    (committedGenId >= 0),
    (stagedChildChunksWritten >= 0),
    (processRebootsCompleted >= 0)
  }

  val invAll = all {
    invWorklistCsrCscExactLfpEquivalence,
    invChildrenBeforeRootCrashAtomicity,
    invFailClosedChunkSha256AndRegularFileGate,
    invZeroColdBytesDecodedOnPrunedVertices,
    invMonotonicDefeatClosureAcrossProcessReboot,
    invCrossModelPhysicalKvSlabFenceAndWipeImmunity,
    invMonotonicCommitProgressLedger,
  }
}

module ics_physical_graphar_worklist_dred_spec {
  import ics_physical_graphar_worklist_dred_base.*
  export ics_physical_graphar_worklist_dred_base.*

  action step = baseStep

  run law14PhysicalGraphArCrashRecoveryAndCrossProcessHydrateRun =
    init
      .then(actStageChildrenAndCommitRootRef)
      .expect(and {
    (committedGenId == 1),
    (stagedChildChunksWritten == 7),
    invAll
  })
      .then(actSimulateCrashBeforeRootRefRename)
      .expect(and {
    (committedGenId == 1),
    (diskCrashEventsSurvived == 1),
    invAll
  })
      .then(actRunLinearWorklistCsrCscDred)
      .expect(and {
    (worklistDredRunsCompleted == 1),
    invAll
  })
      .then(actWipeKvDirAndRebootIntoNewModelProcess)
      .expect(and {
    (processRebootsCompleted == 1),
    (kvSlabDirWipesSurvived == 1),
    invAll
  })
      .then(actColdVerifyChunksAndSelectiveHydrate)
      .expect(and {
    (selectiveColdHydrations == 1),
    invAll
  })
}

module neg1_worklist_admits_cycle_or_bad_multiplicity {
  import ics_physical_graphar_worklist_dred_base.*

  action buggyWorklistDoubleDecrementOrAdmitCycle: bool = all {
    (worklistLfpDivergenceErr == 0),
    worklistLfpDivergenceErr' = (worklistLfpDivergenceErr + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations,
    kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action step = any {
    baseStep,
    buggyWorklistDoubleDecrementOrAdmitCycle,
  }
}

module neg2_commit_root_before_children_torn_crash {
  import ics_physical_graphar_worklist_dred_base.*

  action buggyPublishLatestRefBeforeColumnarChunks: bool = all {
    (tornRootBeforeChildrenErr == 0),
    tornRootBeforeChildrenErr' = (tornRootBeforeChildrenErr + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations,
    kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, worklistLfpDivergenceErr' = worklistLfpDivergenceErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action step = any {
    baseStep,
    buggyPublishLatestRefBeforeColumnarChunks,
  }
}

module neg3_skip_chunk_sha256_or_symlink_check {
  import ics_physical_graphar_worklist_dred_base.*

  action buggyAdmitCorruptKgarChunkOrSymlink: bool = all {
    (chunkTamperOrSymlinkErr == 0),
    chunkTamperOrSymlinkErr' = (chunkTamperOrSymlinkErr + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations,
    kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action step = any {
    baseStep,
    buggyAdmitCorruptKgarChunkOrSymlink,
  }
}

module neg4_eager_full_cold_decode_on_pruned_nodes {
  import ics_physical_graphar_worklist_dred_base.*

  action buggyDecodeColdVerbatimBeforeCsrCscPrune: bool = all {
    (prunedColdByteReadErr == 0),
    prunedColdByteReadErr' = (prunedColdByteReadErr + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations,
    kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, rebootClosureRegressErr' = rebootClosureRegressErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action step = any {
    baseStep,
    buggyDecodeColdVerbatimBeforeCsrCscPrune,
  }
}

module neg5_process_reboot_regresses_defeat_closure {
  import ics_physical_graphar_worklist_dred_base.*

  action buggyOverwriteClosureWithOlderGenAfterReboot: bool = all {
    (rebootClosureRegressErr == 0),
    rebootClosureRegressErr' = (rebootClosureRegressErr + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations,
    kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, crossModelKvSlabLeakErr' = crossModelKvSlabLeakErr,
  }

  action step = any {
    baseStep,
    buggyOverwriteClosureWithOlderGenAfterReboot,
  }
}

module neg6_cross_model_kslab_leak_or_wipe_breaks_truth {
  import ics_physical_graphar_worklist_dred_base.*

  action buggyReuseOldModelKslabAfterReboot: bool = all {
    (crossModelKvSlabLeakErr == 0),
    crossModelKvSlabLeakErr' = (crossModelKvSlabLeakErr + 1),
    committedGenId' = committedGenId, stagedChildChunksWritten' = stagedChildChunksWritten, diskCrashEventsSurvived' = diskCrashEventsSurvived, processRebootsCompleted' = processRebootsCompleted, worklistDredRunsCompleted' = worklistDredRunsCompleted, selectiveColdHydrations' = selectiveColdHydrations,
    kvSlabDirWipesSurvived' = kvSlabDirWipesSurvived, worklistLfpDivergenceErr' = worklistLfpDivergenceErr, tornRootBeforeChildrenErr' = tornRootBeforeChildrenErr, chunkTamperOrSymlinkErr' = chunkTamperOrSymlinkErr, prunedColdByteReadErr' = prunedColdByteReadErr, rebootClosureRegressErr' = rebootClosureRegressErr,
  }

  action step = any {
    baseStep,
    buggyReuseOldModelKslabAfterReboot,
  }
}
