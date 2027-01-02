// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Tier-1 POO CLOS-MOP Quiescent Operator-Catalog
// capability contract, receipt consistency, and blind dispatch guards
// (`std/contracts/quiescent-catalog-capability.ss`).

module quiescent_catalog_capability_contract_and_dispatch_safety_spec {
  var outcomeCode : int
  var admitted : bool
  var toolBit : int
  var jitterPct : int
  var weightsId : int
  var kvTokens : int
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    outcomeCode >= 1 and outcomeCode <= 9 and
    toolBit >= 0 and
    jitterPct >= 0 and jitterPct <= 100 and
    weightsId >= 1 and kvTokens >= 0 and
    ((admitted and outcomeCode <= 4) or (not(admitted) and outcomeCode >= 5))

  action init = all {
    outcomeCode' = 1,
    admitted' = true,
    toolBit' = 0,
    jitterPct' = 0,
    weightsId' = 1,
    kvTokens' = 4096,
    unsafeObserved' = false,
  }

  action dispatchQuiescentCapStep = {
    nondet oc = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 9))
    nondet tb = oneOf(Set(0, 1, 7, 31))
    nondet jp = oneOf(Set(0, 15, 50, 100))
    nondet wid = oneOf(Set(1, 2, 8))
    nondet kvt = oneOf(Set(0, 1024, 4096))
    val adm = oc <= 4
    all {
      outcomeCode' = oc,
      admitted' = adm,
      toolBit' = tb,
      jitterPct' = jp,
      weightsId' = wid,
      kvTokens' = kvt,
      unsafeObserved' = if (oc < 1 or oc > 9 or tb < 0 or jp < 0 or jp > 100 or wid <= 0 or kvt < 0) true else unsafeObserved,
    }
  }

  action step = dispatchQuiescentCapStep
}
