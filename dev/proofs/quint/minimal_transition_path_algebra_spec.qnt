// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Stage 10 Minimal Causal State-Transition Path
// Quotient Algebra, Closed W3C-ARIA Option-Set Exclusion, and Exact Scope Cardinality.

module minimal_transition_path_algebra_spec {
  var rawLen: int
  var qLen: int
  var qqLen: int
  var rawEdges: int
  var qEdges: int
  var scopeCount: int
  var pageTotal: int
  var closedOptsSize: int
  var targetInOpts: bool
  var refutedUnachievable: bool

  action init = all {
    rawLen' = 7,
    qLen' = 3,
    qqLen' = 3,
    rawEdges' = 2,
    qEdges' = 2,
    scopeCount' = 1,
    pageTotal' = 34,
    closedOptsSize' = 3,
    targetInOpts' = false,
    refutedUnachievable' = true,
  }

  action stepPathQuotient = {
    nondet edges = Set(0, 1, 2, 3, 4).oneOf()
    nondet muts = Set(0, 1, 2, 3).oneOf()
    nondet noops = Set(0, 1, 2, 4, 6).oneOf()
    val kept = edges + muts
    all {
      rawLen' = kept + noops,
      qLen' = kept,
      qqLen' = kept,
      rawEdges' = edges,
      qEdges' = edges,
      scopeCount' = scopeCount,
      pageTotal' = pageTotal,
      closedOptsSize' = closedOptsSize,
      targetInOpts' = targetInOpts,
      refutedUnachievable' = refutedUnachievable,
    }
  }

  action stepScopeAndClosedOpts = {
    nondet sc = Set(1, 2, 5, 10).oneOf()
    nondet other = Set(0, 4, 20, 33).oneOf()
    nondet k = Set(2, 3, 5, 8).oneOf()
    nondet mem = Set(true, false).oneOf()
    all {
      rawLen' = rawLen,
      qLen' = qLen,
      qqLen' = qqLen,
      rawEdges' = rawEdges,
      qEdges' = qEdges,
      scopeCount' = sc,
      pageTotal' = sc + other,
      closedOptsSize' = k,
      targetInOpts' = mem,
      refutedUnachievable' = not(mem),
    }
  }

  action step = any {
    stepPathQuotient,
    stepScopeAndClosedOpts,
  }

  val invLengthMonotone = qLen <= rawLen
  val invIdempotent = qqLen == qLen
  val invAnchorEdgesConserved = qEdges == rawEdges
  val invScopeBounded = scopeCount <= pageTotal
  val invClosedOptionSound = refutedUnachievable == not(targetInOpts)

  val invAll =
    invLengthMonotone and
    invIdempotent and
    invAnchorEdgesConserved and
    invScopeBounded and
    invClosedOptionSound
}
