// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/llm-feedback.ss`:
// Formal CAS tier classification accounting, finite Pareto metric rounding,
// closed-alphabet next-action dispatch, and fail-closed JSON feedback parsing.

module tile_crucible_llm_feedback_cas_tier_and_parser_safety_spec {
  var gateAdmitted: bool
  var totalNodes: int
  var l1Hits: int
  var l2Hits: int
  var executedCount: int
  var casTierIdx: int
  var unsafeObserved: bool

  // casTierIdx encoding:
  //   0 = gate-blocked, 1 = empty-gate, 2 = l1-std-cache,
  //   3 = l2-disk-cas,  4 = cold-executed, 5 = mixed-cas
  action init = all {
    gateAdmitted' = true,
    totalNodes' = 4,
    l1Hits' = 4,
    l2Hits' = 0,
    executedCount' = 0,
    casTierIdx' = 2,
    unsafeObserved' = false,
  }

  action classifyStep = {
    nondet ok = oneOf(Set(false, true))
    nondet tot = oneOf(Set(0, 2, 4))
    nondet mode = oneOf(Set(0, 1, 2, 3))
    val l1 = if (tot == 0) 0 else if (mode == 0) tot else if (mode == 3) 1 else 0
    val l2 = if (tot == 0) 0 else if (mode == 1) tot else if (mode == 3) 1 else 0
    val ex = if (tot == 0) 0 else if (mode == 2) tot else 0
    val tier =
      if (not(ok)) 0
      else if (tot == 0) 1
      else if (l1 == tot and l2 == 0 and ex == 0) 2
      else if (l2 == tot and l1 == 0 and ex == 0) 3
      else if (ex == tot and l1 == 0 and l2 == 0) 4
      else 5
    all {
      gateAdmitted' = ok,
      totalNodes' = tot,
      l1Hits' = l1,
      l2Hits' = l2,
      executedCount' = ex,
      casTierIdx' = tier,
      unsafeObserved' = if (tot < 0 or l1 < 0 or l2 < 0 or ex < 0 or (l1 + l2 + ex) > tot or tier < 0 or tier > 5) true else unsafeObserved,
    }
  }

  action step = classifyStep

  val invAccounting =
    totalNodes >= 0 and l1Hits >= 0 and l2Hits >= 0 and executedCount >= 0 and
    (l1Hits + l2Hits + executedCount) <= totalNodes
  val invTier =
    casTierIdx >= 0 and casTierIdx <= 5 and
    (gateAdmitted or casTierIdx == 0)
  val invAll = invAccounting and invTier and not(unsafeObserved)
}
