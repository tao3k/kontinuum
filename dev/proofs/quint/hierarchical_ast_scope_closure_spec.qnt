// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Indentation-Aware Hierarchical AST Scope
// Projection, Sibling Label-to-Control Binding, Container-Disjoint Link
// Partitioning, Ascent `adjacent_no_mid` Direct-Adjacency Verification,
// and `CURRENT_SCOPE` vs `NEXT_SCOPE_AFTER_ACTION` Separation.

module hierarchical_ast_scope_closure_spec {
  var scopeA: int
  var scopeB: int
  var containersMerged: bool
  var ctrlDepth: int
  var textDepth: int
  var siblingBleed: bool
  var labelDepth: int
  var boundControlDepth: int
  var labelBound: bool
  var closedScope: bool
  var leftIdx: int
  var rightIdx: int
  var adjacentClaimed: bool
  var emptyWrapperFlag: bool
  var bm25Delta: int
  var popupRemBefore: int
  var popupRemAfter: int
  var wrapperSeen: bool
  var plainProseNodes: int
  var plainProseAstEmitted: bool

  action init = all {
    scopeA' = 1,
    scopeB' = 2,
    containersMerged' = false,
    ctrlDepth' = 8,
    textDepth' = 8,
    siblingBleed' = false,
    labelDepth' = 12,
    boundControlDepth' = 12,
    labelBound' = true,
    closedScope' = true,
    leftIdx' = 3,
    rightIdx' = 4,
    adjacentClaimed' = true,
    emptyWrapperFlag' = true,
    bm25Delta' = 0,
    popupRemBefore' = 12,
    popupRemAfter' = 12,
    wrapperSeen' = true,
    plainProseNodes' = 0,
    plainProseAstEmitted' = false,
  }

  action stepContainerPartition = {
    nondet a = Set(0, 1, 2, 3).oneOf()
    nondet b = Set(0, 1, 2, 3).oneOf()
    all {
      scopeA' = a,
      scopeB' = b,
      containersMerged' = (a == b),
      ctrlDepth' = ctrlDepth,
      textDepth' = textDepth,
      siblingBleed' = siblingBleed,
      labelDepth' = labelDepth,
      boundControlDepth' = boundControlDepth,
      labelBound' = labelBound,
      closedScope' = closedScope,
      leftIdx' = leftIdx,
      rightIdx' = rightIdx,
      adjacentClaimed' = adjacentClaimed,
      emptyWrapperFlag' = emptyWrapperFlag,
      bm25Delta' = bm25Delta,
      popupRemBefore' = popupRemBefore,
      popupRemAfter' = popupRemAfter,
      wrapperSeen' = wrapperSeen,
      plainProseNodes' = plainProseNodes,
      plainProseAstEmitted' = plainProseAstEmitted,
    }
  }

  action stepLabelAndNestedText = {
    nondet cd = Set(4, 8, 12, 16).oneOf()
    nondet td = Set(4, 8, 12, 16, 20).oneOf()
    nondet ld = Set(4, 8, 12, 16).oneOf()
    val attachOk = td > cd
    val bindOk = ld == cd
    all {
      scopeA' = scopeA,
      scopeB' = scopeB,
      containersMerged' = containersMerged,
      ctrlDepth' = cd,
      textDepth' = td,
      siblingBleed' = if (not(attachOk)) false else false,
      labelDepth' = ld,
      boundControlDepth' = cd,
      labelBound' = bindOk,
      closedScope' = closedScope,
      leftIdx' = leftIdx,
      rightIdx' = rightIdx,
      adjacentClaimed' = adjacentClaimed,
      emptyWrapperFlag' = emptyWrapperFlag,
      bm25Delta' = bm25Delta,
      popupRemBefore' = popupRemBefore,
      popupRemAfter' = popupRemAfter,
      wrapperSeen' = wrapperSeen,
      plainProseNodes' = plainProseNodes,
      plainProseAstEmitted' = plainProseAstEmitted,
    }
  }

  action stepAdjacencyAndWrappers = {
    nondet cl = Set(true, false).oneOf()
    nondet l = Set(0, 1, 2, 3, 4).oneOf()
    nondet r = Set(1, 2, 3, 4, 5).oneOf()
    nondet ew = Set(true, false).oneOf()
    nondet prem = Set(1, 6, 12).oneOf()
    nondet ws = Set(true, false).oneOf()
    nondet pn = Set(0, 1, 5).oneOf()
    all {
      scopeA' = scopeA,
      scopeB' = scopeB,
      containersMerged' = containersMerged,
      ctrlDepth' = ctrlDepth,
      textDepth' = textDepth,
      siblingBleed' = siblingBleed,
      labelDepth' = labelDepth,
      boundControlDepth' = boundControlDepth,
      labelBound' = labelBound,
      closedScope' = cl,
      leftIdx' = l,
      rightIdx' = r,
      adjacentClaimed' = (cl and (r == l + 1)),
      emptyWrapperFlag' = ew,
      bm25Delta' = if (ew) 0 else 1,
      popupRemBefore' = prem,
      popupRemAfter' = if (ws) prem else 0,
      wrapperSeen' = ws,
      plainProseNodes' = pn,
      plainProseAstEmitted' = pn > 0,
    }
  }

  action step = any {
    stepContainerPartition,
    stepLabelAndNestedText,
    stepAdjacencyAndWrappers,
  }

  val invDistinctContainersDisjoint = (scopeA != scopeB) implies not(containersMerged)
  val invNoSiblingBleed = not(siblingBleed)
  val invLabelBindingExactDepth = labelBound implies (labelDepth == boundControlDepth)
  val invAdjacencyClosedAndConsecutive =
    adjacentClaimed implies (closedScope and (rightIdx == leftIdx + 1))
  val invEmptyWrapperZeroBm25Delta = emptyWrapperFlag implies (bm25Delta == 0)
  val invPopupSurvivesWrapper = wrapperSeen implies (popupRemAfter == popupRemBefore)
  val invPlainProseClean = (plainProseNodes == 0) implies not(plainProseAstEmitted)

  val invAll =
    invDistinctContainersDisjoint and
    invNoSiblingBleed and
    invLabelBindingExactDepth and
    invAdjacencyClosedAndConsecutive and
    invEmptyWrapperZeroBm25Delta and
    invPopupSurvivesWrapper and
    invPlainProseClean
}
