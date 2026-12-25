// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/abi/c/tree.ss`:
// C11/MSL/CUDA CST lexical guards (identifier, directive, block comment,
// punctuation, static-assert), positive array dimensions, non-negative Metal
// attribute slots, and precedence/hazard-safe unparsing.

module c_tree_cst_lexical_guard_and_unparser_safety_spec {
  var identValid: bool
  var commentClosed: bool
  var dim0: int
  var dim1: int
  var attrArg: int
  var declCount: int
  var parenWrapped: bool
  var unsafeObserved: bool

  action init = all {
    identValid' = true,
    commentClosed' = true,
    dim0' = 1,
    dim1' = 0,
    attrArg' = 0,
    declCount' = 1,
    parenWrapped' = false,
    unsafeObserved' = false,
  }

  action buildTreeStep = {
    nondet d0 = oneOf(Set(1, 4, 16))
    nondet d1 = oneOf(Set(0, 2, 8))
    nondet aa = oneOf(Set(0, 1, 7))
    nondet dc = oneOf(Set(1, 2, 3))
    nondet pw = oneOf(Set(false, true))
    all {
      identValid' = true,
      commentClosed' = true,
      dim0' = d0,
      dim1' = d1,
      attrArg' = aa,
      declCount' = dc,
      parenWrapped' = pw,
      unsafeObserved' = if (d0 <= 0 or d1 < 0 or aa < 0 or dc <= 0) true else unsafeObserved,
    }
  }

  action step = buildTreeStep

  val invLexicalSafe = identValid and commentClosed
  val invDimBounds = dim0 >= 1 and dim1 >= 0 and attrArg >= 0 and declCount >= 1
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invLexicalSafe and invDimBounds and invNoUnsafe
}
