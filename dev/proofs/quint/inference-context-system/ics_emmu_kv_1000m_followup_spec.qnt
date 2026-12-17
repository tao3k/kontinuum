// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEmmuKv1000mFollowUpSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_emmu_kv_1000m_followup_base {
  var bosLen: int
  var strippedLeading: int
  var promptFramed: int
  var storedTenantTag: int
  var activeTenantTag: int
  var storedEpoch: int
  var liveEpoch: int
  var virtualCorpusToks: int
  var cutLen: int
  var livePos: int
  var maxPhysSeq: int
  var localConeClosed: int
  var allocBundles: int
  var liveBundles: int
  var freedBundles: int
  var followUpTurn: int
  var liveMtmpId: int
  var sbMtmpId: int
  var actualLayerCap: int
  var layerScanCap: int
  var bosStripErr: int
  var unframedErr: int
  var staleEpochErr: int
  var crossTenantErr: int
  var virtOverflowErr: int
  var unclosedConeErr: int
  var kvOverflowErr: int
  var zombieBranchErr: int
  var sbUafErr: int
  var layerCapOobErr: int

  action init = all {
    bosLen' = 0,
    strippedLeading' = 0,
    promptFramed' = 1,
    storedTenantTag' = 7,
    activeTenantTag' = 7,
    storedEpoch' = 1,
    liveEpoch' = 1,
    virtualCorpusToks' = 1000000000,
    cutLen' = 128,
    livePos' = 128,
    maxPhysSeq' = 2048,
    localConeClosed' = 1,
    allocBundles' = 1,
    liveBundles' = 1,
    freedBundles' = 0,
    followUpTurn' = 0,
    liveMtmpId' = 5,
    sbMtmpId' = 5,
    actualLayerCap' = 56,
    layerScanCap' = 56,
    bosStripErr' = 0,
    unframedErr' = 0,
    staleEpochErr' = 0,
    crossTenantErr' = 0,
    virtOverflowErr' = 0,
    unclosedConeErr' = 0,
    kvOverflowErr' = 0,
    zombieBranchErr' = 0,
    sbUafErr' = 0,
    layerCapOobErr' = 0,
  }

  action frameQueryBosExact: bool = all {
    promptFramed' = 1,
    strippedLeading' = bosLen,
    bosLen' = bosLen, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch, liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks,
    cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles, liveBundles' = liveBundles,
    freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action mount1000mCausalCut: bool = all {
    (256 <= maxPhysSeq),
    cutLen' = 256,
    livePos' = 256,
    storedEpoch' = liveEpoch,
    storedTenantTag' = activeTenantTag,
    allocBundles' = (allocBundles + 1),
    liveBundles' = (liveBundles + 1),
    followUpTurn' = 1,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, activeTenantTag' = activeTenantTag, liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks,
    maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, freedBundles' = freedBundles, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr,
    unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action liveAppendFollowUp: bool = all {
    ((livePos + 48) <= maxPhysSeq),
    livePos' = (livePos + 48),
    followUpTurn' = (followUpTurn + 1),
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action ceilingRollbackToCut: bool = all {
    livePos' = cutLen,
    followUpTurn' = 0,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action monotoneCommitPreserveCache: bool = all {
    virtualCorpusToks' = (virtualCorpusToks + 64),
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr,
    unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action selectiveDredEvictOne: bool = all {
    (0 < liveBundles),
    liveEpoch' = (liveEpoch + 1),
    storedEpoch' = (liveEpoch + 1),
    liveBundles' = (liveBundles - 1),
    freedBundles' = (freedBundles + 1),
    livePos' = cutLen,
    followUpTurn' = 0,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, virtualCorpusToks' = virtualCorpusToks,
    cutLen' = cutLen, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId,
    actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr,
    virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action growMoeTmpAndReKeySbCache: bool = all {
    liveMtmpId' = (liveMtmpId + 1),
    sbMtmpId' = (liveMtmpId + 1),
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed,
    allocBundles' = allocBundles, liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action rebalanceShrinkLayerCap: bool = all {
    (16 < actualLayerCap),
    actualLayerCap' = (actualLayerCap - 4),
    layerScanCap' = (actualLayerCap - 4),
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed,
    allocBundles' = allocBundles, liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action baseStep = any {
    frameQueryBosExact,
    mount1000mCausalCut,
    liveAppendFollowUp,
    ceilingRollbackToCut,
    monotoneCommitPreserveCache,
    selectiveDredEvictOne,
    growMoeTmpAndReKeySbCache,
    rebalanceShrinkLayerCap,
  }

  val emmuKv1000mFollowUpSafetyInv = and {
    (promptFramed == 1),
    (strippedLeading <= bosLen),
    (storedTenantTag == activeTenantTag),
    (storedEpoch == liveEpoch),
    (cutLen <= livePos),
    (livePos <= maxPhysSeq),
    (localConeClosed == 1),
    ((liveBundles + freedBundles) == allocBundles),
    (sbMtmpId == liveMtmpId),
    (layerScanCap <= actualLayerCap)
  }
  val zeroEmmuKv1000mFollowUpFaultsInv = and {
    (bosStripErr == 0),
    (unframedErr == 0),
    (staleEpochErr == 0),
    (crossTenantErr == 0),
    (virtOverflowErr == 0),
    (unclosedConeErr == 0),
    (kvOverflowErr == 0),
    (zombieBranchErr == 0),
    (sbUafErr == 0),
    (layerCapOobErr == 0)
  }

  val invAll = all {
    emmuKv1000mFollowUpSafetyInv,
    zeroEmmuKv1000mFollowUpFaultsInv,
  }
}

module ics_emmu_kv_1000m_followup_spec {
  import ics_emmu_kv_1000m_followup_base.*
  export ics_emmu_kv_1000m_followup_base.*

  action step = baseStep

  run emmuKv1000mFollowUpLifecycleRun =
    init
      .then(frameQueryBosExact)
      .then(mount1000mCausalCut)
      .then(liveAppendFollowUp)
      .then(liveAppendFollowUp)
      .then(monotoneCommitPreserveCache)
      .then(selectiveDredEvictOne)
      .expect(and {
    (promptFramed == 1),
    (strippedLeading <= bosLen),
    (storedTenantTag == activeTenantTag),
    (storedEpoch == liveEpoch),
    (cutLen <= livePos),
    (livePos <= maxPhysSeq),
    (localConeClosed == 1),
    ((liveBundles + freedBundles) == allocBundles),
    (bosStripErr == 0),
    (unframedErr == 0),
    (staleEpochErr == 0),
    (crossTenantErr == 0),
    (virtOverflowErr == 0),
    (unclosedConeErr == 0),
    (kvOverflowErr == 0),
    (zombieBranchErr == 0),
    (sbMtmpId == liveMtmpId),
    (layerScanCap <= actualLayerCap),
    (sbUafErr == 0),
    (layerCapOobErr == 0)
  })
}

module neg1_blind_cdr_strips_im_start {
  import ics_emmu_kv_1000m_followup_base.*

  action attackBlindCdrStrip: bool = all {
    bosStripErr' = 1,
    bosLen' = 0,
    strippedLeading' = 1,
    promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch, liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks,
    cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles, liveBundles' = liveBundles,
    freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr,
    zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackBlindCdrStrip,
  }
}

module neg2_unframed_gemma4_prompt {
  import ics_emmu_kv_1000m_followup_base.*

  action attackUnframedPrompt: bool = all {
    unframedErr' = 1,
    promptFramed' = 0,
    bosLen' = bosLen, strippedLeading' = strippedLeading, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch, liveEpoch' = liveEpoch,
    virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackUnframedPrompt,
  }
}

module neg3_stale_epoch_fast_hit {
  import ics_emmu_kv_1000m_followup_base.*

  action attackStaleEpochHit: bool = all {
    staleEpochErr' = 1,
    storedEpoch' = 1,
    liveEpoch' = 2,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, virtualCorpusToks' = virtualCorpusToks,
    cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles, liveBundles' = liveBundles,
    freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr,
    zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackStaleEpochHit,
  }
}

module neg4_cross_tenant_branch_leak {
  import ics_emmu_kv_1000m_followup_base.*

  action attackCrossTenantLeak: bool = all {
    crossTenantErr' = 1,
    storedTenantTag' = 7,
    activeTenantTag' = 9,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedEpoch' = storedEpoch, liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks,
    cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles, liveBundles' = liveBundles,
    freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr,
    zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantLeak,
  }
}

module neg5_raw_1000m_virt_offset_overflow {
  import ics_emmu_kv_1000m_followup_base.*

  action attackRawVirtOffset: bool = all {
    virtOverflowErr' = 1,
    livePos' = 500000000,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackRawVirtOffset,
  }
}

module neg6_unclosed_local_dred_cone {
  import ics_emmu_kv_1000m_followup_base.*

  action attackUnclosedCone: bool = all {
    unclosedConeErr' = 1,
    localConeClosed' = 0,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackUnclosedCone,
  }
}

module neg7_live_append_overflows_kv {
  import ics_emmu_kv_1000m_followup_base.*

  action attackLiveAppendOverflow: bool = all {
    kvOverflowErr' = 1,
    livePos' = (maxPhysSeq + 64),
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed, allocBundles' = allocBundles,
    liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr,
    unclosedConeErr' = unclosedConeErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackLiveAppendOverflow,
  }
}

module neg8_zombie_branch_retained {
  import ics_emmu_kv_1000m_followup_base.*

  action attackZombieBranch: bool = all {
    zombieBranchErr' = 1,
    liveBundles' = (allocBundles + 1),
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed,
    allocBundles' = allocBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId, actualLayerCap' = actualLayerCap,
    layerScanCap' = layerScanCap, bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr,
    unclosedConeErr' = unclosedConeErr, kvOverflowErr' = kvOverflowErr, sbUafErr' = sbUafErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackZombieBranch,
  }
}

module neg9_stale_sb_mtmp_uaf_overwrite {
  import ics_emmu_kv_1000m_followup_base.*

  action attackStaleSbMtmpUaf: bool = all {
    sbUafErr' = 1,
    liveMtmpId' = 207,
    sbMtmpId' = 5,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed,
    allocBundles' = allocBundles, liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, actualLayerCap' = actualLayerCap, layerScanCap' = layerScanCap,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, layerCapOobErr' = layerCapOobErr,
  }

  action step = any {
    baseStep,
    attackStaleSbMtmpUaf,
  }
}

module neg10_uniform_cap_oob_after_shrink {
  import ics_emmu_kv_1000m_followup_base.*

  action attackUniformCapOob: bool = all {
    layerCapOobErr' = 1,
    actualLayerCap' = 45,
    layerScanCap' = 56,
    bosLen' = bosLen, strippedLeading' = strippedLeading, promptFramed' = promptFramed, storedTenantTag' = storedTenantTag, activeTenantTag' = activeTenantTag, storedEpoch' = storedEpoch,
    liveEpoch' = liveEpoch, virtualCorpusToks' = virtualCorpusToks, cutLen' = cutLen, livePos' = livePos, maxPhysSeq' = maxPhysSeq, localConeClosed' = localConeClosed,
    allocBundles' = allocBundles, liveBundles' = liveBundles, freedBundles' = freedBundles, followUpTurn' = followUpTurn, liveMtmpId' = liveMtmpId, sbMtmpId' = sbMtmpId,
    bosStripErr' = bosStripErr, unframedErr' = unframedErr, staleEpochErr' = staleEpochErr, crossTenantErr' = crossTenantErr, virtOverflowErr' = virtOverflowErr, unclosedConeErr' = unclosedConeErr,
    kvOverflowErr' = kvOverflowErr, zombieBranchErr' = zombieBranchErr, sbUafErr' = sbUafErr,
  }

  action step = any {
    baseStep,
    attackUniformCapOob,
  }
}
