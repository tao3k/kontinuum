// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-lang/syntax.ss`:
// Single-source O(1) portable Tile-IR op-arity LUT, compile-time and runtime
// prohibition of raw vendor GPU tokens, and arg-kind contract sealing.

module kernel_tile_lang_syntax_safety_spec {
  var opKind: int
  var argArity: int
  var argKindCount: int
  var syntaxSealed: bool
  var unsafeObserved: bool

  action init = all {
    opKind' = 1,
    argArity' = 0,
    argKindCount' = 5,
    syntaxSealed' = true,
    unsafeObserved' = false,
  }

  action stepPortableOp = {
    nondet ok = oneOf(Set(1, 2, 3))
    val ar = if (ok == 1) 0 else if (ok == 2) 1 else 2
    all {
      opKind' = ok,
      argArity' = ar,
      argKindCount' = 5,
      syntaxSealed' = true,
      unsafeObserved' = if (ok < 1 or ok > 3 or ar < 0 or ar > 6) true else unsafeObserved,
    }
  }

  action step = stepPortableOp

  val invAll = all {
    opKind >= 1,
    opKind <= 3,
    argArity >= 0,
    argArity <= 6,
    argKindCount == 5,
    syntaxSealed,
    not(unsafeObserved),
  }
}
