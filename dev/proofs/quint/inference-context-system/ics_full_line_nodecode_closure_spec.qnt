// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFullLineNoDecodeClosureSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_full_line_nodecode_closure_base {
  var fusedNodes: int
  var maxFusedNodes: int
  var coldDraftBudget: int
  var admittedFacts: int
  var missStreak: int
  var closedRiskMnats: int
  var maxRiskMnats: int
  var staleInCut: int
  var treeOnGdnErr: int
  var oversizeColdFpvErr: int
  var draftBeforeSpineErr: int
  var styleLeakErr: int
  var defeatedFactErr: int
  var unsafeClosedSetErr: int
  var ungroundedTaxErr: int
  var lmHeadSliceErr: int

  action init = all {
    fusedNodes' = 0,
    maxFusedNodes' = 64,
    coldDraftBudget' = 32,
    admittedFacts' = 2,
    missStreak' = 0,
    closedRiskMnats' = 0,
    maxRiskMnats' = 105,
    staleInCut' = 0,
    treeOnGdnErr' = 0,
    oversizeColdFpvErr' = 0,
    draftBeforeSpineErr' = 0,
    styleLeakErr' = 0,
    defeatedFactErr' = 0,
    unsafeClosedSetErr' = 0,
    ungroundedTaxErr' = 0,
    lmHeadSliceErr' = 0,
  }

  action coldFpvLinearWave: bool = all {
    (maxFusedNodes >= 48),
    (admittedFacts >= 1),
    (missStreak < 2),
    fusedNodes' = 48,
    coldDraftBudget' = 24,
    missStreak' = 0,
    maxFusedNodes' = maxFusedNodes, admittedFacts' = admittedFacts, closedRiskMnats' = closedRiskMnats, maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr,
    oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr,
    lmHeadSliceErr' = lmHeadSliceErr,
  }

  action coldFpvTreeWavePureAttn: bool = all {
    (maxFusedNodes >= 58),
    (admittedFacts >= 1),
    (missStreak < 2),
    fusedNodes' = 58,
    coldDraftBudget' = 34,
    missStreak' = 0,
    maxFusedNodes' = maxFusedNodes, admittedFacts' = admittedFacts, closedRiskMnats' = closedRiskMnats, maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr,
    oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr,
    lmHeadSliceErr' = lmHeadSliceErr,
  }

  action crystallizeStyleTemplate: bool = all {
    (admittedFacts >= 1),
    missStreak' = 0,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, closedRiskMnats' = closedRiskMnats, maxRiskMnats' = maxRiskMnats,
    staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr,
    unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action closedSetShortlistCollapse: bool = all {
    (maxFusedNodes >= 24),
    (staleInCut == 0),
    (maxRiskMnats >= 40),
    fusedNodes' = 24,
    closedRiskMnats' = 40,
    maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut,
    treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr,
    ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action fanoEscapeClosedSet: bool = all {
    (maxFusedNodes >= 24),
    fusedNodes' = 24,
    closedRiskMnats' = 0,
    maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut,
    treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr,
    ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action ungroundedZeroTaxWave: bool = all {
    (maxFusedNodes >= 24),
    fusedNodes' = 24,
    admittedFacts' = 0,
    coldDraftBudget' = 0,
    maxFusedNodes' = maxFusedNodes, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats, maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr,
    oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr,
    lmHeadSliceErr' = lmHeadSliceErr,
  }

  action tripColdMissBreaker: bool = all {
    missStreak' = 2,
    coldDraftBudget' = 0,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, admittedFacts' = admittedFacts, closedRiskMnats' = closedRiskMnats, maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut,
    treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr,
    ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action rearmOnEpochAdvance: bool = all {
    admittedFacts' = 2,
    missStreak' = 0,
    coldDraftBudget' = 32,
    staleInCut' = 0,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, closedRiskMnats' = closedRiskMnats, maxRiskMnats' = maxRiskMnats, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr,
    draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action baseStep = any {
    coldFpvLinearWave,
    coldFpvTreeWavePureAttn,
    crystallizeStyleTemplate,
    closedSetShortlistCollapse,
    fanoEscapeClosedSet,
    ungroundedZeroTaxWave,
    tripColdMissBreaker,
    rearmOnEpochAdvance,
  }

  val ndFusedAndClosedRiskBoundsInv = and {
    (fusedNodes <= maxFusedNodes),
    (closedRiskMnats <= maxRiskMnats)
  }
  val zeroNdFaultsInv = and {
    (treeOnGdnErr == 0),
    (oversizeColdFpvErr == 0),
    (draftBeforeSpineErr == 0),
    (styleLeakErr == 0),
    (defeatedFactErr == 0),
    (unsafeClosedSetErr == 0),
    (ungroundedTaxErr == 0),
    (lmHeadSliceErr == 0)
  }

  val invAll = all {
    ndFusedAndClosedRiskBoundsInv,
    zeroNdFaultsInv,
  }
}

module ics_full_line_nodecode_closure_spec {
  import ics_full_line_nodecode_closure_base.*
  export ics_full_line_nodecode_closure_base.*

  action step = baseStep

  run happyPathFullLineNoDecodeClosureRun =
    init
      .then(coldFpvLinearWave)
      .then(crystallizeStyleTemplate)
      .then(coldFpvTreeWavePureAttn)
      .then(closedSetShortlistCollapse)
      .then(fanoEscapeClosedSet)
      .then(ungroundedZeroTaxWave)
      .then(tripColdMissBreaker)
      .then(rearmOnEpochAdvance)
      .expect(and {
    (fusedNodes <= maxFusedNodes),
    (closedRiskMnats <= maxRiskMnats),
    (treeOnGdnErr == 0),
    (oversizeColdFpvErr == 0),
    (draftBeforeSpineErr == 0),
    (styleLeakErr == 0),
    (defeatedFactErr == 0),
    (unsafeClosedSetErr == 0),
    (ungroundedTaxErr == 0),
    (lmHeadSliceErr == 0)
  })
}

module neg1_tree_cold_fpv_on_gdn {
  import ics_full_line_nodecode_closure_base.*

  action attackTreeColdFpvOnGdn: bool = all {
    treeOnGdnErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr,
    unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackTreeColdFpvOnGdn,
  }
}

module neg2_oversize_cold_fpv {
  import ics_full_line_nodecode_closure_base.*

  action attackOversizeColdFpv: bool = all {
    oversizeColdFpvErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr,
    unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackOversizeColdFpv,
  }
}

module neg3_draft_before_spine {
  import ics_full_line_nodecode_closure_base.*

  action attackDraftBeforeSpine: bool = all {
    draftBeforeSpineErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, styleLeakErr' = styleLeakErr, defeatedFactErr' = defeatedFactErr,
    unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackDraftBeforeSpine,
  }
}

module neg4_style_value_or_tenant_leak {
  import ics_full_line_nodecode_closure_base.*

  action attackStyleValueOrTenantLeak: bool = all {
    styleLeakErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, defeatedFactErr' = defeatedFactErr,
    unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackStyleValueOrTenantLeak,
  }
}

module neg5_defeated_fact_in_cold_fpv {
  import ics_full_line_nodecode_closure_base.*

  action attackDefeatedFactInColdFpv: bool = all {
    defeatedFactErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr,
    unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackDefeatedFactInColdFpv,
  }
}

module neg6_unsafe_closed_set_collapse {
  import ics_full_line_nodecode_closure_base.*

  action attackUnsafeClosedSetCollapse: bool = all {
    unsafeClosedSetErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr,
    defeatedFactErr' = defeatedFactErr, ungroundedTaxErr' = ungroundedTaxErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackUnsafeClosedSetCollapse,
  }
}

module neg7_ungrounded_draft_tax {
  import ics_full_line_nodecode_closure_base.*

  action attackUngroundedDraftTax: bool = all {
    ungroundedTaxErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr,
    defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr, lmHeadSliceErr' = lmHeadSliceErr,
  }

  action step = any {
    baseStep,
    attackUngroundedDraftTax,
  }
}

module neg8_lmhead_slice_skip_spine {
  import ics_full_line_nodecode_closure_base.*

  action attackLmHeadSliceSkipSpine: bool = all {
    lmHeadSliceErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, coldDraftBudget' = coldDraftBudget, admittedFacts' = admittedFacts, missStreak' = missStreak, closedRiskMnats' = closedRiskMnats,
    maxRiskMnats' = maxRiskMnats, staleInCut' = staleInCut, treeOnGdnErr' = treeOnGdnErr, oversizeColdFpvErr' = oversizeColdFpvErr, draftBeforeSpineErr' = draftBeforeSpineErr, styleLeakErr' = styleLeakErr,
    defeatedFactErr' = defeatedFactErr, unsafeClosedSetErr' = unsafeClosedSetErr, ungroundedTaxErr' = ungroundedTaxErr,
  }

  action step = any {
    baseStep,
    attackLmHeadSliceSkipSpine,
  }
}
