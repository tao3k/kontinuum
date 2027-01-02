// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsBaseSingleStreamBpatDraftSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_base_single_stream_bpat_draft_base {
  var runwayWavesCompleted: int
  var epistemicTreeWavesAdmitted: int
  var verifiedTokensCommitted: int
  var prunerContextSeedsApplied: int
  var maxwellFallbacksTriggered: int
  var nonCanonicalReduceErr: int
  var sramOrAliasFusionErr: int
  var zombieOrForeignDraftErr: int
  var treeCapOrDupSiblingErr: int
  var unverifiedKvSpliceErr: int
  var crossModelTrajLeakErr: int

  action init = all {
    runwayWavesCompleted' = 0,
    epistemicTreeWavesAdmitted' = 0,
    verifiedTokensCommitted' = 0,
    prunerContextSeedsApplied' = 0,
    maxwellFallbacksTriggered' = 0,
    nonCanonicalReduceErr' = 0,
    sramOrAliasFusionErr' = 0,
    zombieOrForeignDraftErr' = 0,
    treeCapOrDupSiblingErr' = 0,
    unverifiedKvSpliceErr' = 0,
    crossModelTrajLeakErr' = 0,
  }

  action actExecuteExpertParallelB1Runway: bool = all {
    (runwayWavesCompleted < 8),
    runwayWavesCompleted' = (runwayWavesCompleted + 1),
    verifiedTokensCommitted' = (verifiedTokensCommitted + 1),
    epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr, sramOrAliasFusionErr' = sramOrAliasFusionErr, zombieOrForeignDraftErr' = zombieOrForeignDraftErr,
    treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action actIndexDefeatFencedCausalCutDrafts: bool = all {
    (prunerContextSeedsApplied < 8),
    prunerContextSeedsApplied' = (prunerContextSeedsApplied + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr, sramOrAliasFusionErr' = sramOrAliasFusionErr,
    zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action actAdmitAndVerifyEpistemicDraftWave: bool = all {
    (prunerContextSeedsApplied > 0),
    (epistemicTreeWavesAdmitted < 8),
    epistemicTreeWavesAdmitted' = (epistemicTreeWavesAdmitted + 1),
    verifiedTokensCommitted' = (verifiedTokensCommitted + 4),
    runwayWavesCompleted' = runwayWavesCompleted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr, sramOrAliasFusionErr' = sramOrAliasFusionErr, zombieOrForeignDraftErr' = zombieOrForeignDraftErr,
    treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action actThrottleMaxwellDemonToB1Runway: bool = all {
    (runwayWavesCompleted > 0),
    (maxwellFallbacksTriggered < 8),
    maxwellFallbacksTriggered' = (maxwellFallbacksTriggered + 1),
    runwayWavesCompleted' = (runwayWavesCompleted + 1),
    verifiedTokensCommitted' = (verifiedTokensCommitted + 1),
    epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, nonCanonicalReduceErr' = nonCanonicalReduceErr, sramOrAliasFusionErr' = sramOrAliasFusionErr, zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr,
    unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action actSwitchModelFenceRejectForeignTraj: bool = all {
    (verifiedTokensCommitted > 0),
    (runwayWavesCompleted < 8),
    runwayWavesCompleted' = (runwayWavesCompleted + 1),
    epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr, sramOrAliasFusionErr' = sramOrAliasFusionErr,
    zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action baseStep = any {
    actExecuteExpertParallelB1Runway,
    actIndexDefeatFencedCausalCutDrafts,
    actAdmitAndVerifyEpistemicDraftWave,
    actThrottleMaxwellDemonToB1Runway,
    actSwitchModelFenceRejectForeignTraj,
  }

  val invCanonicalOrderedExpertReduceZeroUlp = (nonCanonicalReduceErr == 0)
  val invSramAndDeadScratchRmsNormGluFusion = (sramOrAliasFusionErr == 0)
  val invDefeatFencedZeroZombieOrForeignDrafts = (zombieOrForeignDraftErr == 0)
  val invZeroBlitTreeCapAndNoDupSibling = (treeCapOrDupSiblingErr == 0)
  val invZeroUnverifiedKvSplices = (unverifiedKvSpliceErr == 0)
  val invCrossModelTrajectoryFingerprintFence = (crossModelTrajLeakErr == 0)
  val invMonotonicBpatCommitProgress = and {
    (runwayWavesCompleted >= 0),
    (epistemicTreeWavesAdmitted >= 0),
    (verifiedTokensCommitted >= 0)
  }

  val invAll = all {
    invCanonicalOrderedExpertReduceZeroUlp,
    invSramAndDeadScratchRmsNormGluFusion,
    invDefeatFencedZeroZombieOrForeignDrafts,
    invZeroBlitTreeCapAndNoDupSibling,
    invZeroUnverifiedKvSplices,
    invCrossModelTrajectoryFingerprintFence,
    invMonotonicBpatCommitProgress,
  }
}

module ics_base_single_stream_bpat_draft_spec {
  import ics_base_single_stream_bpat_draft_base.*
  export ics_base_single_stream_bpat_draft_base.*

  action step = baseStep

  run law15BaseK1RunwayAndEpistemicDraftRun =
    init
      .then(actIndexDefeatFencedCausalCutDrafts)
      .expect(and {
    (prunerContextSeedsApplied == 1),
    invAll
  })
      .then(actExecuteExpertParallelB1Runway)
      .expect(and {
    (runwayWavesCompleted == 1),
    (verifiedTokensCommitted == 1),
    invAll
  })
      .then(actAdmitAndVerifyEpistemicDraftWave)
      .expect(and {
    (epistemicTreeWavesAdmitted == 1),
    (verifiedTokensCommitted == 5),
    invAll
  })
      .then(actThrottleMaxwellDemonToB1Runway)
      .expect(and {
    (maxwellFallbacksTriggered == 1),
    (verifiedTokensCommitted == 6),
    invAll
  })
      .then(actSwitchModelFenceRejectForeignTraj)
      .expect(and {
    (runwayWavesCompleted == 3),
    invAll
  })
}

module neg1_non_canonical_moe_warp_reduce {
  import ics_base_single_stream_bpat_draft_base.*

  action buggyReverseWarpReduceOrder: bool = all {
    (nonCanonicalReduceErr == 0),
    nonCanonicalReduceErr' = (nonCanonicalReduceErr + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, sramOrAliasFusionErr' = sramOrAliasFusionErr,
    zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action step = any {
    baseStep,
    buggyReverseWarpReduceOrder,
  }
}

module neg2_sram_overflow_or_live_xnorm_alias {
  import ics_base_single_stream_bpat_draft_base.*

  action buggyFuseOversizedOrLiveXnormGlu: bool = all {
    (sramOrAliasFusionErr == 0),
    sramOrAliasFusionErr' = (sramOrAliasFusionErr + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr,
    zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action step = any {
    baseStep,
    buggyFuseOversizedOrLiveXnormGlu,
  }
}

module neg3_index_defeated_or_foreign_node_draft {
  import ics_base_single_stream_bpat_draft_base.*

  action buggyIndexZombieOrForeignTenantIntoDrafter: bool = all {
    (zombieOrForeignDraftErr == 0),
    zombieOrForeignDraftErr' = (zombieOrForeignDraftErr + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr,
    sramOrAliasFusionErr' = sramOrAliasFusionErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action step = any {
    baseStep,
    buggyIndexZombieOrForeignTenantIntoDrafter,
  }
}

module neg4_exceed_hwcap_or_dup_sibling {
  import ics_base_single_stream_bpat_draft_base.*

  action buggyEmitOversizedOrDuplicateSiblingTree: bool = all {
    (treeCapOrDupSiblingErr == 0),
    treeCapOrDupSiblingErr' = (treeCapOrDupSiblingErr + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr,
    sramOrAliasFusionErr' = sramOrAliasFusionErr, zombieOrForeignDraftErr' = zombieOrForeignDraftErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action step = any {
    baseStep,
    buggyEmitOversizedOrDuplicateSiblingTree,
  }
}

module neg5_splice_unverified_draft_into_kv {
  import ics_base_single_stream_bpat_draft_base.*

  action buggySpliceUnverifiedContextTokensToEmmuKv: bool = all {
    (unverifiedKvSpliceErr == 0),
    unverifiedKvSpliceErr' = (unverifiedKvSpliceErr + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr,
    sramOrAliasFusionErr' = sramOrAliasFusionErr, zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, crossModelTrajLeakErr' = crossModelTrajLeakErr,
  }

  action step = any {
    baseStep,
    buggySpliceUnverifiedContextTokensToEmmuKv,
  }
}

module neg6_replay_foreign_model_traj_ids {
  import ics_base_single_stream_bpat_draft_base.*

  action buggyAdmitForeignTokenizerTrajCartridge: bool = all {
    (crossModelTrajLeakErr == 0),
    crossModelTrajLeakErr' = (crossModelTrajLeakErr + 1),
    runwayWavesCompleted' = runwayWavesCompleted, epistemicTreeWavesAdmitted' = epistemicTreeWavesAdmitted, verifiedTokensCommitted' = verifiedTokensCommitted, prunerContextSeedsApplied' = prunerContextSeedsApplied, maxwellFallbacksTriggered' = maxwellFallbacksTriggered, nonCanonicalReduceErr' = nonCanonicalReduceErr,
    sramOrAliasFusionErr' = sramOrAliasFusionErr, zombieOrForeignDraftErr' = zombieOrForeignDraftErr, treeCapOrDupSiblingErr' = treeCapOrDupSiblingErr, unverifiedKvSpliceErr' = unverifiedKvSpliceErr,
  }

  action step = any {
    baseStep,
    buggyAdmitForeignTokenizerTrajCartridge,
  }
}
