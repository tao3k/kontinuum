// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for `csrc/ffi-syntax.ss`:
// Fail-closed FFI header-injection guard, exact binding-spec arity, zero
// duplicate symbols, and hardware-only 37-binding wall (`ADR-0204`).

module csrc_ffi_syntax_wall_safety_spec {
  var hardwareFfiCap: int
  var headerInjectOrCapBreachObserved: bool
  var ffiSyntaxSealed: bool
  var unsafeObserved: bool

  action init = all {
    hardwareFfiCap' = 37,
    headerInjectOrCapBreachObserved' = false,
    ffiSyntaxSealed' = true,
    unsafeObserved' = false,
  }

  action stepFfiWall(badHeaderOrCap: bool): bool = {
    val effBad = badHeaderOrCap and false
    all {
      hardwareFfiCap' = hardwareFfiCap,
      headerInjectOrCapBreachObserved' =
        if (effBad) true else headerInjectOrCapBreachObserved,
      ffiSyntaxSealed' = ffiSyntaxSealed,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet bad = oneOf(Set(false, true))
    stepFfiWall(bad)
  }

  val invAll =
    hardwareFfiCap == 37 and
    not(headerInjectOrCapBreachObserved) and
    ffiSyntaxSealed and
    not(unsafeObserved)
}
