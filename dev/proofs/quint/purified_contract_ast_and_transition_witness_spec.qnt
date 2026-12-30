// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Production Contract Purity, Declarative Structural
// AST Tree Projection, L1 Flow-Precedence Compaction, and State-Transition Witness Invariance.

module purified_contract_ast_and_transition_witness_spec {
  var contractHasBenchWrapper: bool
  var contractHasDomainHint: bool
  var astMatchedNodes: int
  var astSummaryBpe: int
  var astBudgetCap: int
  var l1Budget: int
  var l1HdrBpe: int
  var l1FlowBpe: int
  var l1StepsBpe: int
  var pivotAdmitted: bool
  var pivotHasTransition: bool
  var pivotDistinct: bool
  var pivotFreq: int
  var contrastAdmitted: bool
  var contrastSameAnchor: bool
  var contrastSharedRare: int

  action init = all {
    contractHasBenchWrapper' = false,
    contractHasDomainHint' = false,
    astMatchedNodes' = 0,
    astSummaryBpe' = 0,
    astBudgetCap' = 240,
    l1Budget' = 128,
    l1HdrBpe' = 20,
    l1FlowBpe' = 44,
    l1StepsBpe' = 64,
    pivotAdmitted' = false,
    pivotHasTransition' = false,
    pivotDistinct' = false,
    pivotFreq' = 0,
    contrastAdmitted' = false,
    contrastSameAnchor' = false,
    contrastSharedRare' = 0,
  }

  action stepProseOrAstProjection = {
    nondet nodes = Set(0, 0, 5, 12, 32).oneOf()
    nondet cap = Set(90, 160, 240, 280).oneOf()
    nondet raw = Set(0, 48, 120, 260, 340).oneOf()
    val bpe = if (nodes == 0) 0 else (if (raw <= cap) raw else cap)
    all {
      contractHasBenchWrapper' = false,
      contractHasDomainHint' = false,
      astMatchedNodes' = nodes,
      astSummaryBpe' = bpe,
      astBudgetCap' = cap,
      l1Budget' = l1Budget,
      l1HdrBpe' = l1HdrBpe,
      l1FlowBpe' = l1FlowBpe,
      l1StepsBpe' = l1StepsBpe,
      pivotAdmitted' = pivotAdmitted,
      pivotHasTransition' = pivotHasTransition,
      pivotDistinct' = pivotDistinct,
      pivotFreq' = pivotFreq,
      contrastAdmitted' = contrastAdmitted,
      contrastSameAnchor' = contrastSameAnchor,
      contrastSharedRare' = contrastSharedRare,
    }
  }

  action stepL1FlowBudget = {
    nondet dl1 = Set(96, 128, 160, 200).oneOf()
    nondet hdr = Set(12, 18, 24).oneOf()
    nondet flow = Set(20, 40, 64).oneOf()
    val effFlow = if (flow <= dl1 - hdr) flow else (dl1 - hdr)
    all {
      contractHasBenchWrapper' = false,
      contractHasDomainHint' = false,
      astMatchedNodes' = astMatchedNodes,
      astSummaryBpe' = astSummaryBpe,
      astBudgetCap' = astBudgetCap,
      l1Budget' = dl1,
      l1HdrBpe' = hdr,
      l1FlowBpe' = effFlow,
      l1StepsBpe' = dl1 - hdr - effFlow,
      pivotAdmitted' = pivotAdmitted,
      pivotHasTransition' = pivotHasTransition,
      pivotDistinct' = pivotDistinct,
      pivotFreq' = pivotFreq,
      contrastAdmitted' = contrastAdmitted,
      contrastSameAnchor' = contrastSameAnchor,
      contrastSharedRare' = contrastSharedRare,
    }
  }

  action stepTransitionWitness = {
    nondet hasT = Set(true, false).oneOf()
    nondet dist = Set(true, false).oneOf()
    nondet freq = Set(0, 1, 2, 3).oneOf()
    nondet sameA = Set(true, false).oneOf()
    nondet shRare = Set(0, 1, 2, 3, 4).oneOf()
    all {
      contractHasBenchWrapper' = false,
      contractHasDomainHint' = false,
      astMatchedNodes' = astMatchedNodes,
      astSummaryBpe' = astSummaryBpe,
      astBudgetCap' = astBudgetCap,
      l1Budget' = l1Budget,
      l1HdrBpe' = l1HdrBpe,
      l1FlowBpe' = l1FlowBpe,
      l1StepsBpe' = l1StepsBpe,
      pivotAdmitted' = (hasT and dist and (freq <= 1)),
      pivotHasTransition' = hasT,
      pivotDistinct' = dist,
      pivotFreq' = freq,
      contrastAdmitted' = (hasT and (sameA or (shRare >= 2))),
      contrastSameAnchor' = sameA,
      contrastSharedRare' = shRare,
    }
  }

  action step = any {
    stepProseOrAstProjection,
    stepL1FlowBudget,
    stepTransitionWitness,
  }

  val invProductionContractPure = not(contractHasBenchWrapper) and not(contractHasDomainHint)
  val invProseZeroAstOverhead = (astMatchedNodes == 0) implies (astSummaryBpe == 0)
  val invAstSummaryWithinBudget = astSummaryBpe <= astBudgetCap
  val invL1FlowConserved = (l1HdrBpe + l1FlowBpe + l1StepsBpe == l1Budget) and l1FlowBpe >= 0 and l1StepsBpe >= 0
  val invPivotSound = pivotAdmitted implies (pivotHasTransition and pivotDistinct and pivotFreq <= 1)
  val invContrastSound = contrastAdmitted implies (pivotHasTransition and (contrastSameAnchor or contrastSharedRare >= 2))

  val invAll =
    invProductionContractPure and
    invProseZeroAstOverhead and
    invAstSummaryWithinBudget and
    invL1FlowConserved and
    invPivotSound and
    invContrastSound
}
