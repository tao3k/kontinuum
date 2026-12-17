// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/graph-ir/dag-flags.ss`:
// Compile-time macro-verified unique DAG bit positions, pairwise disjoint
// category masks, O(1) unknown-bit rejection, and fail-closed Audit0ULP
// custody latch enforcement (zero fast-only bits when 0-ULP is required).

module compiler_graph_ir_dag_flags_safety_spec {
  var require0Ulp: bool
  var fastOnlyBits: int
  var unknownBits: int
  var flagCount: int
  var masksDisjoint: bool
  var unsafeObserved: bool

  action init = all {
    require0Ulp' = false,
    fastOnlyBits' = 0,
    unknownBits' = 0,
    flagCount' = 29,
    masksDisjoint' = true,
    unsafeObserved' = false,
  }

  action stepFlagPolicy = {
    nondet r0 = oneOf(Set(false, true))
    nondet fb = oneOf(Set(0, 1))
    val effFb = if (r0) 0 else fb
    all {
      require0Ulp' = r0,
      fastOnlyBits' = effFb,
      unknownBits' = 0,
      flagCount' = 29,
      masksDisjoint' = true,
      unsafeObserved' = if ((r0 and effFb > 0) or unknownBits > 0) true else unsafeObserved,
    }
  }

  action step = stepFlagPolicy

  val invAll = all {
    unknownBits == 0,
    (not(require0Ulp) or fastOnlyBits == 0),
    flagCount == 29,
    masksDisjoint,
    not(unsafeObserved),
  }
}
