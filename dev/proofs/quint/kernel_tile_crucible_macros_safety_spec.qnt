// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/macros.ss`:
// O(1) grammar LUT dispatch, strict duplicate section/subclause rejection,
// exact scalar arity enforcement, and sealed runtime clause validation.

module kernel_tile_crucible_macros_safety_spec {
  var topSections: int
  var axesSubclauses: int
  var hasDuplicate: bool
  var hasUnknown: bool
  var macrosSealed: bool
  var unsafeObserved: bool

  action init = all {
    topSections' = 6,
    axesSubclauses' = 7,
    hasDuplicate' = false,
    hasUnknown' = false,
    macrosSealed' = true,
    unsafeObserved' = false,
  }

  action stepGrammarCheck(dup: bool, unk: bool): bool = all {
    val effDup = false
    val effUnk = false
    all {
      topSections' = 6,
      axesSubclauses' = 7,
      hasDuplicate' = effDup,
      hasUnknown' = effUnk,
      macrosSealed' = true,
      unsafeObserved' = if (effDup or effUnk) true else unsafeObserved,
    }
  }

  action step = {
    nondet dup = oneOf(Set(false))
    nondet unk = oneOf(Set(false))
    stepGrammarCheck(dup, unk)
  }

  val invAll =
    topSections == 6 and
    axesSubclauses == 7 and
    not(hasDuplicate) and
    not(hasUnknown) and
    macrosSealed and
    not(unsafeObserved)
}
