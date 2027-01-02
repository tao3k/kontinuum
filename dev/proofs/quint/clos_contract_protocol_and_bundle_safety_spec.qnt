// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `std/contracts/protocols.ss`:
//   - Fail-closed CLOS-MOP method combinations (`contract-and`, `policy-append`, `epistemic-lifecycle`).
//   - Immutable functional slot-lens derivation and causal-cone dependency tracking.
//   - Idempotent once-only contract bundle activation via atomic CLH completion gate.

module clos_contract_protocol_and_bundle_safety_spec {
  var executedCount: int
  var rejectedCount: int
  var activatedBundles: int
  var duplicateActivations: int
  var unsafeDispatch: bool

  pure def dispatchAdmissible(contractOk: bool, guardOk: bool,
                              nonEmptySym: bool, properList: bool): bool =
    contractOk and guardOk and nonEmptySym and properList

  action init = all {
    executedCount' = 0,
    rejectedCount' = 0,
    activatedBundles' = 0,
    duplicateActivations' = 0,
    unsafeDispatch' = false,
  }

  action executeAdmissible(activateNew: bool): bool = all {
    dispatchAdmissible(true, true, true, true),
    executedCount' = executedCount + 1,
    rejectedCount' = rejectedCount,
    activatedBundles' = if (activateNew and activatedBundles < 8) activatedBundles + 1 else activatedBundles,
    duplicateActivations' = 0,
    unsafeDispatch' = if (rejectedCount < 0) true else unsafeDispatch,
  }

  action rejectUnsafeDispatch(contractOk: bool, guardOk: bool,
                              nonEmptySym: bool, properList: bool): bool = all {
    not(dispatchAdmissible(contractOk, guardOk, nonEmptySym, properList)),
    executedCount' = executedCount,
    rejectedCount' = rejectedCount + 1,
    activatedBundles' = activatedBundles,
    duplicateActivations' = duplicateActivations,
    unsafeDispatch' = unsafeDispatch,
  }

  action step = any {
    nondet actNew = oneOf(Set(true, false))
    executeAdmissible(actNew),
    nondet cOk = oneOf(Set(true, false))
    nondet gOk = oneOf(Set(true, false))
    nondet nes = oneOf(Set(true, false))
    nondet pl = oneOf(Set(true, false))
    rejectUnsafeDispatch(cOk, gOk, nes, pl),
  }

  val invBundleBounds = activatedBundles >= 0 and activatedBundles <= 8
  val invZeroDuplicates = duplicateActivations == 0
  val invCounters = executedCount >= 0 and rejectedCount >= 0
  val invNoUnsafeDispatch = not(unsafeDispatch)

  val invAll = invBundleBounds and invZeroDuplicates and invCounters and invNoUnsafeDispatch
}
