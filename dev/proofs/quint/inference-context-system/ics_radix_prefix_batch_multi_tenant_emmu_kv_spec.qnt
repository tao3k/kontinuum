// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsRadixPrefixBatchMultiTenantEmmuKvSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_radix_prefix_batch_multi_tenant_emmu_kv_base {
  var activeUmaUnits: int
  var maxUmaUnits: int
  var stageCapUnits: int
  var maxStageUnits: int
  var allocatedGpuUnits: int
  var freedGpuUnits: int
  var speculativeGpuUnits: int
  var tenantACachedCones: int
  var tenantBCachedCones: int
  var maxConesPerTenant: int
  var radixBatchesScheduled: int
  var steinerRootsMaterialized: int
  var radixPrefixStitchHits: int
  var tenantAExactHits: int
  var tenantBExactHits: int
  var tenantADredPurges: int
  var crossTenantHitErr: int
  var crossTenantDrafterBleedErr: int
  var crossTenantDefeatCollateral: int
  var batchQueryDropErr: int
  var ropeOrGdnSpliceErr: int
  var defeatedZombieAdmitErr: int

  action init = all {
    activeUmaUnits' = 0,
    maxUmaUnits' = 2,
    stageCapUnits' = 0,
    maxStageUnits' = 1,
    allocatedGpuUnits' = 0,
    freedGpuUnits' = 0,
    speculativeGpuUnits' = 0,
    tenantACachedCones' = 0,
    tenantBCachedCones' = 0,
    maxConesPerTenant' = 6,
    radixBatchesScheduled' = 0,
    steinerRootsMaterialized' = 0,
    radixPrefixStitchHits' = 0,
    tenantAExactHits' = 0,
    tenantBExactHits' = 0,
    tenantADredPurges' = 0,
    crossTenantHitErr' = 0,
    crossTenantDrafterBleedErr' = 0,
    crossTenantDefeatCollateral' = 0,
    batchQueryDropErr' = 0,
    ropeOrGdnSpliceErr' = 0,
    defeatedZombieAdmitErr' = 0,
  }

  action scheduleRadixBatchTenantA: bool = all {
    (radixBatchesScheduled < 8),
    radixBatchesScheduled' = (radixBatchesScheduled + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, steinerRootsMaterialized' = steinerRootsMaterialized, radixPrefixStitchHits' = radixPrefixStitchHits,
    tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action materializeSteinerRootTenantA: bool = all {
    (tenantACachedCones < maxConesPerTenant),
    tenantACachedCones' = (tenantACachedCones + 1),
    steinerRootsMaterialized' = (steinerRootsMaterialized + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits,
    tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr,
    ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action radixPrefixStitchFirstStageTenantA: bool = all {
    (tenantACachedCones >= 1),
    (tenantACachedCones < maxConesPerTenant),
    (stageCapUnits == 0),
    (maxStageUnits >= 1),
    stageCapUnits' = 1,
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    tenantACachedCones' = (tenantACachedCones + 1),
    radixPrefixStitchHits' = (radixPrefixStitchHits + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, tenantBCachedCones' = tenantBCachedCones,
    maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges,
    crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action radixPrefixStitchReuseStageTenantA: bool = all {
    (tenantACachedCones >= 1),
    (tenantACachedCones < maxConesPerTenant),
    (stageCapUnits >= 1),
    tenantACachedCones' = (tenantACachedCones + 1),
    radixPrefixStitchHits' = (radixPrefixStitchHits + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized, tenantAExactHits' = tenantAExactHits,
    tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr,
    ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action materializeConeTenantB: bool = all {
    (tenantBCachedCones < maxConesPerTenant),
    tenantBCachedCones' = (tenantBCachedCones + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized, radixPrefixStitchHits' = radixPrefixStitchHits,
    tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action exactHitReuseStageTenantB: bool = all {
    (tenantBCachedCones >= 1),
    (stageCapUnits >= 1),
    tenantBExactHits' = (tenantBExactHits + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action tenantADredPurgeIsolatingB: bool = all {
    (tenantACachedCones >= 1),
    tenantACachedCones' = (tenantACachedCones - 1),
    tenantADredPurges' = (tenantADredPurges + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized, radixPrefixStitchHits' = radixPrefixStitchHits,
    tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr,
    ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action releaseAllZeroLeak: bool = all {
    activeUmaUnits' = 0,
    stageCapUnits' = 0,
    freedGpuUnits' = ((freedGpuUnits + activeUmaUnits) + stageCapUnits),
    tenantACachedCones' = 0,
    tenantBCachedCones' = 0,
    maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled,
    steinerRootsMaterialized' = steinerRootsMaterialized, radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr,
    crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action baseStep = any {
    scheduleRadixBatchTenantA,
    materializeSteinerRootTenantA,
    radixPrefixStitchFirstStageTenantA,
    radixPrefixStitchReuseStageTenantA,
    materializeConeTenantB,
    exactHitReuseStageTenantB,
    tenantADredPurgeIsolatingB,
    releaseAllZeroLeak,
  }

  val invUmaCapBounded = (activeUmaUnits <= maxUmaUnits)
  val invStageCapBounded = (stageCapUnits <= maxStageUnits)
  val invGpuConservation = (allocatedGpuUnits == ((activeUmaUnits + stageCapUnits) + freedGpuUnits))
  val invSpeculativeGpuZero = (speculativeGpuUnits == 0)
  val invTenantAConesBounded = (tenantACachedCones <= maxConesPerTenant)
  val invTenantBConesBounded = (tenantBCachedCones <= maxConesPerTenant)
  val invZeroCrossTenantSlabHit = (crossTenantHitErr == 0)
  val invZeroCrossTenantDrafterBleed = (crossTenantDrafterBleedErr == 0)
  val invZeroCrossTenantDefeatCollateral = (crossTenantDefeatCollateral == 0)
  val invZeroBatchQueryDrop = (batchQueryDropErr == 0)
  val invZeroRopeOrGdnSpliceError = (ropeOrGdnSpliceErr == 0)
  val invZeroDefeatedZombieAdmit = (defeatedZombieAdmitErr == 0)

  val invAll = all {
    invUmaCapBounded,
    invStageCapBounded,
    invGpuConservation,
    invSpeculativeGpuZero,
    invTenantAConesBounded,
    invTenantBConesBounded,
    invZeroCrossTenantSlabHit,
    invZeroCrossTenantDrafterBleed,
    invZeroCrossTenantDefeatCollateral,
    invZeroBatchQueryDrop,
    invZeroRopeOrGdnSpliceError,
    invZeroDefeatedZombieAdmit,
  }
}

module ics_radix_prefix_batch_multi_tenant_emmu_kv_spec {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*
  export ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action step = baseStep

  run radixBatchMultiTenantIsolationDredAndZeroLeakTest =
    init
      .then(scheduleRadixBatchTenantA)
      .then(materializeSteinerRootTenantA)
      .then(radixPrefixStitchFirstStageTenantA)
      .then(radixPrefixStitchReuseStageTenantA)
      .then(materializeConeTenantB)
      .then(tenantADredPurgeIsolatingB)
      .then(exactHitReuseStageTenantB)
      .then(releaseAllZeroLeak)
      .expect(and {
    (radixBatchesScheduled == 1),
    (steinerRootsMaterialized == 1),
    (radixPrefixStitchHits == 2),
    (tenantBExactHits == 1),
    (tenantADredPurges == 1),
    (crossTenantHitErr == 0),
    (crossTenantDrafterBleedErr == 0),
    (crossTenantDefeatCollateral == 0),
    (batchQueryDropErr == 0),
    (ropeOrGdnSpliceErr == 0),
    (defeatedZombieAdmitErr == 0),
    (activeUmaUnits == 0),
    (stageCapUnits == 0),
    (allocatedGpuUnits == freedGpuUnits),
    invAll
  })
}

module neg1_cross_tenant_prefix_or_slab_hijack {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugReuseForeignTenantSlabAcrossPartition: bool = all {
    (crossTenantHitErr == 0),
    crossTenantHitErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action step = any {
    baseStep,
    bugReuseForeignTenantSlabAcrossPartition,
  }
}

module neg2_cross_tenant_drafter_session_bleed {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugLeakTenantADrafterPromptToTenantB: bool = all {
    (crossTenantDrafterBleedErr == 0),
    crossTenantDrafterBleedErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action step = any {
    baseStep,
    bugLeakTenantADrafterPromptToTenantB,
  }
}

module neg3_cross_tenant_dred_collateral_eviction {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugTenantADredPurgesTenantBIdenticallyNamedCone: bool = all {
    (crossTenantDefeatCollateral == 0),
    crossTenantDefeatCollateral' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action step = any {
    baseStep,
    bugTenantADredPurgesTenantBIdenticallyNamedCone,
  }
}

module neg4_radix_scheduler_drops_batch_query {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugRadixSchedulerDropsLeafQueryFromBatch: bool = all {
    (batchQueryDropErr == 0),
    batchQueryDropErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr,
    crossTenantDefeatCollateral' = crossTenantDefeatCollateral, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action step = any {
    baseStep,
    bugRadixSchedulerDropsLeafQueryFromBatch,
  }
}

module neg5_naive_rope_or_gdn_splice_inside_radix_batch {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugBypassDeltaRecurrenceInsideRadixBatch: bool = all {
    (ropeOrGdnSpliceErr == 0),
    ropeOrGdnSpliceErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr,
    crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action step = any {
    baseStep,
    bugBypassDeltaRecurrenceInsideRadixBatch,
  }
}

module neg6_defeated_constituent_zombie_admitted_in_batch {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugAdmitDefeatedStratumConeInsideRadixBatch: bool = all {
    (defeatedZombieAdmitErr == 0),
    defeatedZombieAdmitErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized,
    radixPrefixStitchHits' = radixPrefixStitchHits, tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr,
    crossTenantDefeatCollateral' = crossTenantDefeatCollateral, batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr,
  }

  action step = any {
    baseStep,
    bugAdmitDefeatedStratumConeInsideRadixBatch,
  }
}

module neg7_multitenant_batch_gpu_or_stage_leak_on_teardown {
  import ics_radix_prefix_batch_multi_tenant_emmu_kv_base.*

  action bugReleaseMultiTenantBatchWithoutFreeingStage: bool = all {
    (stageCapUnits >= 1),
    stageCapUnits' = 0,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    tenantACachedCones' = tenantACachedCones, tenantBCachedCones' = tenantBCachedCones, maxConesPerTenant' = maxConesPerTenant, radixBatchesScheduled' = radixBatchesScheduled, steinerRootsMaterialized' = steinerRootsMaterialized, radixPrefixStitchHits' = radixPrefixStitchHits,
    tenantAExactHits' = tenantAExactHits, tenantBExactHits' = tenantBExactHits, tenantADredPurges' = tenantADredPurges, crossTenantHitErr' = crossTenantHitErr, crossTenantDrafterBleedErr' = crossTenantDrafterBleedErr, crossTenantDefeatCollateral' = crossTenantDefeatCollateral,
    batchQueryDropErr' = batchQueryDropErr, ropeOrGdnSpliceErr' = ropeOrGdnSpliceErr, defeatedZombieAdmitErr' = defeatedZombieAdmitErr,
  }

  action step = any {
    baseStep,
    bugReleaseMultiTenantBatchWithoutFreeingStage,
  }
}
