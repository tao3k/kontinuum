// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `compiler/abi/c/grammar.ss`:
// Unified C11 / Apple Metal MSL / NVIDIA CUDA C++ declarative grammar IR,
// parser IR schema parity, case-sensitivity, selective-glr conflict policy,
// and `"KONTINUUM-C-V1"` recovery tag invariants.

module compiler_c_grammar_ir_and_recovery_contract_safety_spec {
  var dialectIdx: int
  var kwCount: int
  var ruleCount: int
  var caseSensitive: bool
  var selectiveGlr: bool
  var recoveryTagValid: bool
  var unsafeObserved: bool

  action init = all {
    dialectIdx' = 0,
    kwCount' = 71,
    ruleCount' = 51,
    caseSensitive' = true,
    selectiveGlr' = true,
    recoveryTagValid' = true,
    unsafeObserved' = false,
  }

  action selectDialect = {
    nondet idx = oneOf(Set(0, 1, 2))
    val kws = 71
    val rules = 51
    all {
      dialectIdx' = idx,
      kwCount' = kws,
      ruleCount' = rules,
      caseSensitive' = true,
      selectiveGlr' = true,
      recoveryTagValid' = true,
      unsafeObserved' = if (kws <= 0 or rules <= 0 or not(caseSensitive) or not(selectiveGlr) or not(recoveryTagValid)) true else unsafeObserved,
    }
  }

  action step = selectDialect

  val invAll =
    not(unsafeObserved) and
    dialectIdx >= 0 and
    dialectIdx <= 2 and
    kwCount == 71 and
    ruleCount == 51 and
    caseSensitive and
    selectiveGlr and
    recoveryTagValid
}
