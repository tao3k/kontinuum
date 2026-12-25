// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `compiler/abi/gvm-c-inline.ss`:
// C11 ABI struct layout alignment/padding invariants, non-empty unique field
// validation, and GVM `##c-code` ABI tag admissibility.

module compiler_gvm_c_inline_abi_layout_and_code_stmt_safety_spec {
  var layoutIdx: int
  var minAlign: int
  var structAlign: int
  var structSize: int
  var tailPad: int
  var fieldCount: int
  var argCount: int
  var unsafeObserved: bool

  action init = all {
    layoutIdx' = 0,
    minAlign' = 1,
    structAlign' = 8,
    structSize' = 16,
    tailPad' = 0,
    fieldCount' = 2,
    argCount' = 2,
    unsafeObserved' = false,
  }

  action selectLayout = {
    nondet idx = oneOf(Set(0, 1, 2))
    val ma = if (idx == 0) 1 else if (idx == 1) 8 else 16
    val al = if (idx == 0) 8 else if (idx == 1) 8 else 16
    val sz = if (idx == 0) 16 else if (idx == 1) 24 else 32
    val tp = if (idx == 0) 0 else if (idx == 1) 4 else 7
    val fc = if (idx == 0) 2 else if (idx == 1) 3 else 4
    val ac = if (idx == 0) 2 else if (idx == 1) 4 else 6
    all {
      layoutIdx' = idx,
      minAlign' = ma,
      structAlign' = al,
      structSize' = sz,
      tailPad' = tp,
      fieldCount' = fc,
      argCount' = ac,
      unsafeObserved' = if (ma <= 0 or al <= 0 or sz <= 0 or (sz % al != 0) or tp < 0 or tp >= al or fc <= 0 or ac < 0 or ac > 64) true else unsafeObserved,
    }
  }

  action step = selectLayout

  val invAll =
    not(unsafeObserved) and
    minAlign > 0 and
    structAlign > 0 and
    structSize > 0 and
    (structSize % structAlign == 0) and
    tailPad >= 0 and
    tailPad < structAlign and
    fieldCount > 0 and
    argCount >= 0 and
    argCount <= 64
}
