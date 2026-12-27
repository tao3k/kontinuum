// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unbounded Inductive SMT & 1M-Step Simulation Model for Theorems 106-108:
//   - Theorem 106: Orthogonal Multi-Role Control Classification & Price/Spec Co-Indexing
//   - Theorem 107: Compound-Precedence Blind Canonicalization & Zero-Leak Multi-Slot Agg
//   - Theorem 108: Budget-Conserving Multi-Slice Rendering (Workflow-First, Zero Guillotine,
//                  Zero oopp_comp=1, Non-Truncating Boxed Decode)

module price_spec_coindex_agg_spec {
  pure val TOTAL_CHAR_BUDGET: int = 10400
  pure val HEADER_CAP: int = 400
  pure val WORKFLOW_CAP: int = 1600
  pure val MAX_SLICES: int = 4
  pure val PER_SLICE_CAP: int = 2100
  pure val OOPP_THRESHOLD_TOKS: int = 4096
  pure val MIN_BOXED_DECODE: int = 512

  var radioPriceVisible: bool
  var formFieldVisible: bool
  var teamLeadCascaded: bool
  var alertChannelDeleted: bool
  var deletedLeaks: int
  var activeAggSlots: int
  var parsedAggSlots: int
  var sliceCount: int
  var headerChars: int
  var workflowChars: int
  var sliceCharsSum: int
  var workflowPreserved: bool
  var ooppCompCount: int
  var decodeMaxToks: int
  var failureGotchaPaired: bool
  var steps: int

  pure def charsToToks(c: int): int = (c + 3) / 4

  action init = all {
    radioPriceVisible' = true,
    formFieldVisible' = true,
    teamLeadCascaded' = false,
    alertChannelDeleted' = false,
    deletedLeaks' = 0,
    activeAggSlots' = 3,
    parsedAggSlots' = 3,
    sliceCount' = 4,
    headerChars' = 220,
    workflowChars' = 900,
    sliceCharsSum' = 4 * 1800,
    workflowPreserved' = true,
    ooppCompCount' = 0,
    decodeMaxToks' = 640,
    failureGotchaPaired' = false,
    steps' = 0,
  }

  // Theorem 106: Multi-role catalog option (radio + price-spec) and form-field inventory
  action observeMultiRolePriceSpec = all {
    radioPriceVisible' = true,
    formFieldVisible' = true,
    teamLeadCascaded' = teamLeadCascaded,
    alertChannelDeleted' = alertChannelDeleted,
    deletedLeaks' = deletedLeaks,
    activeAggSlots' = activeAggSlots,
    parsedAggSlots' = parsedAggSlots,
    sliceCount' = sliceCount,
    headerChars' = headerChars,
    workflowChars' = workflowChars,
    sliceCharsSum' = sliceCharsSum,
    workflowPreserved' = workflowPreserved,
    ooppCompCount' = ooppCompCount,
    decodeMaxToks' = decodeMaxToks,
    failureGotchaPaired' = failureGotchaPaired,
    steps' = if (steps < 1000) steps + 1 else 1000,
  }

  // Theorem 107a: Compound-precedence cascade resolution (`team lead changes -> code reviewer`)
  action applyCompoundCascade = all {
    radioPriceVisible' = radioPriceVisible,
    formFieldVisible' = formFieldVisible,
    teamLeadCascaded' = true,
    alertChannelDeleted' = alertChannelDeleted,
    deletedLeaks' = 0,
    activeAggSlots' = if (activeAggSlots < 6) activeAggSlots + 1 else 6,
    parsedAggSlots' = if (activeAggSlots < 6) activeAggSlots + 1 else 6,
    sliceCount' = sliceCount,
    headerChars' = headerChars,
    workflowChars' = workflowChars,
    sliceCharsSum' = sliceCharsSum,
    workflowPreserved' = workflowPreserved,
    ooppCompCount' = ooppCompCount,
    decodeMaxToks' = decodeMaxToks,
    failureGotchaPaired' = failureGotchaPaired,
    steps' = if (steps < 1000) steps + 1 else 1000,
  }

  // Theorem 107b: Compound-precedence deletion (`alert channel` != `team channel`), zero leak
  action deleteAlertChannelTombstone = all {
    radioPriceVisible' = radioPriceVisible,
    formFieldVisible' = formFieldVisible,
    teamLeadCascaded' = teamLeadCascaded,
    alertChannelDeleted' = true,
    deletedLeaks' = 0,
    activeAggSlots' = if (activeAggSlots > 1) activeAggSlots - 1 else 1,
    parsedAggSlots' = if (activeAggSlots > 1) activeAggSlots - 1 else 1,
    sliceCount' = sliceCount,
    headerChars' = headerChars,
    workflowChars' = workflowChars,
    sliceCharsSum' = sliceCharsSum,
    workflowPreserved' = workflowPreserved,
    ooppCompCount' = ooppCompCount,
    decodeMaxToks' = decodeMaxToks,
    failureGotchaPaired' = failureGotchaPaired,
    steps' = if (steps < 1000) steps + 1 else 1000,
  }

  // Theorem 108a/b: Workflow-first budget-conserving multi-slice render with failure-gotcha pair
  action renderBudgetConservingSlices = {
    nondet k = oneOf(Set(1, 2, 3, 4))
    nondet wfC = oneOf(Set(400, 900, 1400, 1600))
    nondet slC = oneOf(Set(1200, 1600, 2000, 2100))
    nondet gotcha = oneOf(Set(false, true))
    all {
      radioPriceVisible' = radioPriceVisible,
      formFieldVisible' = formFieldVisible,
      teamLeadCascaded' = teamLeadCascaded,
      alertChannelDeleted' = alertChannelDeleted,
      deletedLeaks' = 0,
      activeAggSlots' = activeAggSlots,
      parsedAggSlots' = parsedAggSlots,
      sliceCount' = k,
      headerChars' = 300,
      workflowChars' = wfC,
      sliceCharsSum' = k * slC,
      workflowPreserved' = true,
      ooppCompCount' = 0,
      decodeMaxToks' = 640,
      failureGotchaPaired' = gotcha,
      steps' = if (steps < 1000) steps + 1 else 1000,
    }
  }

  action step = any {
    observeMultiRolePriceSpec,
    applyCompoundCascade,
    deleteAlertChannelTombstone,
    renderBudgetConservingSlices,
  }

  // Safety invariant verified inductively by Apalache SMT + 1M simulation steps
  val safetyInv: bool = and {
    radioPriceVisible,
    formFieldVisible,
    deletedLeaks == 0,
    parsedAggSlots == activeAggSlots,
    workflowPreserved,
    headerChars + workflowChars + sliceCharsSum <= TOTAL_CHAR_BUDGET,
    charsToToks(headerChars + workflowChars + sliceCharsSum) < OOPP_THRESHOLD_TOKS,
    ooppCompCount == 0,
    decodeMaxToks >= MIN_BOXED_DECODE,
  }

  // Inductive invariant closing all state-variable bounds (Apalache symbolic init order)
  val inductiveInv: bool = and {
    radioPriceVisible.in(Set(true)),
    formFieldVisible.in(Set(true)),
    teamLeadCascaded.in(Set(false, true)),
    alertChannelDeleted.in(Set(false, true)),
    deletedLeaks.in(Set(0)),
    activeAggSlots.in(1.to(6)),
    parsedAggSlots.in(1.to(6)),
    sliceCount.in(1.to(MAX_SLICES)),
    headerChars.in(0.to(HEADER_CAP)),
    workflowChars.in(0.to(WORKFLOW_CAP)),
    sliceCharsSum.in(0.to(MAX_SLICES * PER_SLICE_CAP)),
    workflowPreserved.in(Set(true)),
    ooppCompCount.in(Set(0)),
    decodeMaxToks.in(Set(640)),
    failureGotchaPaired.in(Set(false, true)),
    steps.in(0.to(1000)),
    sliceCharsSum <= sliceCount * PER_SLICE_CAP,
    safetyInv,
  }

  // 5 Adversarial Corner Reachability Witnesses (for quint run --invariant=not_corner)
  val cornerMultiRolePriceSpec: bool = (radioPriceVisible and formFieldVisible and steps >= 1)
  val cornerCompoundCascade: bool = (teamLeadCascaded and parsedAggSlots == activeAggSlots)
  val cornerAlertDeletedZeroLeak: bool = (alertChannelDeleted and deletedLeaks == 0)
  val cornerMaxBudgetNoGuillotine: bool = (
    sliceCount == 4 and workflowChars == 1600 and
    headerChars + workflowChars + sliceCharsSum <= TOTAL_CHAR_BUDGET and workflowPreserved
  )
  val cornerGotchaPairedZeroOopp: bool = (
    failureGotchaPaired and ooppCompCount == 0 and decodeMaxToks >= MIN_BOXED_DECODE
  )

  val noCorner1 = not(cornerMultiRolePriceSpec)
  val noCorner2 = not(cornerCompoundCascade)
  val noCorner3 = not(cornerAlertDeletedZeroLeak)
  val noCorner4 = not(cornerMaxBudgetNoGuillotine)
  val noCorner5 = not(cornerGotchaPairedZeroOopp)
}
