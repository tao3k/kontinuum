// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgGqlHoloMconeMultiWaveSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_org_gql_holo_mcone_multiwave_base {
  pure val MAX_DENSE_LANES = 16
  pure val MAX_GDN_LANES = 8
  pure val GDN_SLOT_CAP = 8

  var activeTenant: int
  var plane0Owner: int
  var slcCleared: bool
  var gdnSlotsUsed: int
  var waveDepth: int
  var lastWaveWidth: int
  var spineIntact: bool
  var plane0LeakErr: int
  var gdnSwapAliasErr: int
  var causalHandoffErr: int
  var spineDropErr: int
  var gdnSlotOverflowErr: int

  action init = all {
    activeTenant' = 1,
    plane0Owner' = 0,
    slcCleared' = true,
    gdnSlotsUsed' = 0,
    waveDepth' = 0,
    lastWaveWidth' = 8,
    spineIntact' = true,
    plane0LeakErr' = 0,
    gdnSwapAliasErr' = 0,
    causalHandoffErr' = 0,
    spineDropErr' = 0,
    gdnSlotOverflowErr' = 0,
  }

  action actMountGdnPrefixChain: bool = all {
    (gdnSlotsUsed <= 3),
    gdnSlotsUsed' = 3,
    gdnSlotOverflowErr' = gdnSlotOverflowErr,
    activeTenant' = activeTenant, plane0Owner' = plane0Owner, slcCleared' = slcCleared, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact,
    plane0LeakErr' = plane0LeakErr, gdnSwapAliasErr' = gdnSwapAliasErr, causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr,
  }

  action actRejectGdnSiblingSwap: bool = all {
    (gdnSwapAliasErr == 0),
    gdnSlotsUsed' = 1,
    gdnSwapAliasErr' = gdnSwapAliasErr,
    activeTenant' = activeTenant, plane0Owner' = plane0Owner, slcCleared' = slcCleared, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact,
    plane0LeakErr' = plane0LeakErr, causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action actDistillTapWriteBack: bool = all {
    spineIntact,
    plane0Owner' = activeTenant,
    slcCleared' = false,
    activeTenant' = activeTenant, gdnSlotsUsed' = gdnSlotsUsed, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact, plane0LeakErr' = plane0LeakErr,
    gdnSwapAliasErr' = gdnSwapAliasErr, causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action actSwitchTenantFailClosedClear: bool = all {
    (activeTenant == 1),
    activeTenant' = 2,
    plane0Owner' = 0,
    slcCleared' = true,
    gdnSlotsUsed' = gdnSlotsUsed, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact, plane0LeakErr' = plane0LeakErr, gdnSwapAliasErr' = gdnSwapAliasErr,
    causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action actSwitchBackTenant1Warm: bool = all {
    (activeTenant == 2),
    activeTenant' = 1,
    plane0Owner' = 1,
    slcCleared' = true,
    gdnSlotsUsed' = gdnSlotsUsed, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact, plane0LeakErr' = plane0LeakErr, gdnSwapAliasErr' = gdnSwapAliasErr,
    causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action actDispatchCausalWave1: bool = all {
    (waveDepth < 4),
    waveDepth' = (waveDepth + 1),
    lastWaveWidth' = 16,
    causalHandoffErr' = causalHandoffErr,
    activeTenant' = activeTenant, plane0Owner' = plane0Owner, slcCleared' = slcCleared, gdnSlotsUsed' = gdnSlotsUsed, spineIntact' = spineIntact, plane0LeakErr' = plane0LeakErr,
    gdnSwapAliasErr' = gdnSwapAliasErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action baseStep = any {
    actMountGdnPrefixChain,
    actRejectGdnSiblingSwap,
    actDistillTapWriteBack,
    actSwitchTenantFailClosedClear,
    actSwitchBackTenant1Warm,
    actDispatchCausalWave1,
  }

  val invPlane0TenantFence = ((plane0Owner == 0) or (plane0Owner == activeTenant))
  val invPlane0ZeroLeak = (plane0LeakErr == 0)
  val invGdnNonCommutativeSafe = (gdnSwapAliasErr == 0)
  val invGdnSlotPoolBounded = ((gdnSlotsUsed <= 3) and (gdnSlotOverflowErr == 0))
  val invCausalHandoffPastOnly = (causalHandoffErr == 0)
  val invSpineZeroUlpExact = (spineIntact and (spineDropErr == 0))
  val invWaveWidthBounded = (lastWaveWidth <= 16)

  val invAll = all {
    invPlane0TenantFence,
    invPlane0ZeroLeak,
    invGdnNonCommutativeSafe,
    invGdnSlotPoolBounded,
    invCausalHandoffPastOnly,
    invSpineZeroUlpExact,
    invWaveWidthBounded,
  }
}

module ics_org_gql_holo_mcone_multiwave_spec {
  import ics_org_gql_holo_mcone_multiwave_base.*
  export ics_org_gql_holo_mcone_multiwave_base.*

  action step = baseStep

  run closedLoopMultiWaveTenantAndGdnRun =
    init
      .then(actMountGdnPrefixChain)
      .expect(and {
    (gdnSlotsUsed == 3),
    invAll
  })
      .then(actDistillTapWriteBack)
      .expect(and {
    (plane0Owner == 1),
    invAll
  })
      .then(actDispatchCausalWave1)
      .expect(and {
    (waveDepth == 1),
    (lastWaveWidth == 16),
    invAll
  })
      .then(actSwitchTenantFailClosedClear)
      .expect(and {
    (activeTenant == 2),
    (plane0Owner == 0),
    slcCleared,
    invAll
  })
      .then(actRejectGdnSiblingSwap)
      .expect(and {
    (gdnSlotsUsed == 1),
    (gdnSwapAliasErr == 0),
    invAll
  })
}

module neg1_cross_tenant_plane0_bleed {
  import ics_org_gql_holo_mcone_multiwave_base.*

  action buggySwitchTenantKeepsPlane0: bool = all {
    (activeTenant == 1),
    activeTenant' = 2,
    plane0Owner' = 1,
    plane0LeakErr' = (plane0LeakErr + 1),
    slcCleared' = slcCleared, gdnSlotsUsed' = gdnSlotsUsed, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact, gdnSwapAliasErr' = gdnSwapAliasErr,
    causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action step = any {
    baseStep,
    buggySwitchTenantKeepsPlane0,
  }
}

module neg2_gdn_swap_false_hit {
  import ics_org_gql_holo_mcone_multiwave_base.*

  action buggyCommutativeGdnLookup: bool = all {
    (gdnSwapAliasErr == 0),
    gdnSwapAliasErr' = (gdnSwapAliasErr + 1),
    activeTenant' = activeTenant, plane0Owner' = plane0Owner, slcCleared' = slcCleared, gdnSlotsUsed' = gdnSlotsUsed, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth,
    spineIntact' = spineIntact, plane0LeakErr' = plane0LeakErr, causalHandoffErr' = causalHandoffErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action step = any {
    baseStep,
    buggyCommutativeGdnLookup,
  }
}

module neg3_out_of_order_causal_handoff {
  import ics_org_gql_holo_mcone_multiwave_base.*

  action buggyInjectUnverifiedFutureSibling: bool = all {
    (waveDepth < 4),
    waveDepth' = (waveDepth + 1),
    causalHandoffErr' = (causalHandoffErr + 1),
    activeTenant' = activeTenant, plane0Owner' = plane0Owner, slcCleared' = slcCleared, gdnSlotsUsed' = gdnSlotsUsed, lastWaveWidth' = lastWaveWidth, spineIntact' = spineIntact,
    plane0LeakErr' = plane0LeakErr, gdnSwapAliasErr' = gdnSwapAliasErr, spineDropErr' = spineDropErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action step = any {
    baseStep,
    buggyInjectUnverifiedFutureSibling,
  }
}

module neg4_spine_dropped_by_corouter {
  import ics_org_gql_holo_mcone_multiwave_base.*

  action buggyPruneSpineExpert: bool = all {
    spineIntact,
    spineIntact' = false,
    spineDropErr' = (spineDropErr + 1),
    activeTenant' = activeTenant, plane0Owner' = plane0Owner, slcCleared' = slcCleared, gdnSlotsUsed' = gdnSlotsUsed, waveDepth' = waveDepth, lastWaveWidth' = lastWaveWidth,
    plane0LeakErr' = plane0LeakErr, gdnSwapAliasErr' = gdnSwapAliasErr, causalHandoffErr' = causalHandoffErr, gdnSlotOverflowErr' = gdnSlotOverflowErr,
  }

  action step = any {
    baseStep,
    buggyPruneSpineExpert,
  }
}
