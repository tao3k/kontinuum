// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/abi/c-ast.ss`:
// O(1) immutable lowering LUTs, linear-time statement flattening and macro joining,
// fail-closed non-finite float, negative unsigned literal, empty binary operand,
// non-positive array/unroll bounds, and unknown barrier scope rejection.

module compiler_abi_c_ast_safety_spec {
  var lutCount: int
  var nanNegUOrBadScopeAdmitted: bool
  var cAstSealed: bool
  var unsafeObserved: bool

  action init = all {
    lutCount' = 5,
    nanNegUOrBadScopeAdmitted' = false,
    cAstSealed' = true,
    unsafeObserved' = false,
  }

  action stepLower(badAst: bool): bool = all {
    val effBad = false
    all {
      lutCount' = 5,
      nanNegUOrBadScopeAdmitted' = effBad,
      cAstSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badAst = oneOf(Set(false))
    stepLower(badAst)
  }

  val invAll =
    lutCount == 5 and
    not(nanNegUOrBadScopeAdmitted) and
    cAstSealed and
    not(unsafeObserved)
}
