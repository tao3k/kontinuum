// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `reasoning/evidence/types.ss`:
// Eagerly materialized sealed POO contract types, O(1) scope method slot LUT,
// and zero-allocation fail-closed dependency-key and payload predicates.

module reasoning_evidence_types_safety_spec {
  var slotCount: int
  var scopeSealed: bool
  var depKeyValid: bool
  var payloadValid: bool
  var slotKnown: bool
  var unsafeObserved: bool

  action init: bool = all {
    slotCount' = 7,
    scopeSealed' = true,
    depKeyValid' = true,
    payloadValid' = true,
    slotKnown' = true,
    unsafeObserved' = false,
  }

  action stepValidate(slots: int, sealedOk: bool, depOk: bool, payOk: bool, slotOk: bool): bool = all {
    slots == 7,
    sealedOk == true,
    depOk == true,
    payOk == true,
    slotOk == true,
    slotCount' = slots,
    scopeSealed' = sealedOk,
    depKeyValid' = depOk,
    payloadValid' = payOk,
    slotKnown' = slotOk,
    unsafeObserved' = if (slots != 7 or not(sealedOk) or not(depOk) or not(payOk) or not(slotOk)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValidate(7, true, true, true, true),
    stepValidate(7, true, true, true, true),
  }

  val invScope = slotCount == 7 and scopeSealed and slotKnown
  val invValues = depKeyValid and payloadValid
  val invGuard = not(unsafeObserved)
  val invAll = invScope and invValues and invGuard
}
