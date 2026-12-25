// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module std_testing_types_contract_safety_spec {
  var lhsRank: int
  var rhsRank: int
  var nonVacuousCount: int
  var canonicalOk: bool
  var unsafeObserved: bool

  action init: bool = all {
    lhsRank' = 0,
    rhsRank' = 2,
    nonVacuousCount' = 1,
    canonicalOk' = true,
    unsafeObserved' = false,
  }

  action stepValid(lr: int, rr: int, nv: int, ok: bool): bool = all {
    lr >= 0,
    lr <= 4,
    rr >= lr,
    rr <= 4,
    nv >= 1,
    ok == true,
    lhsRank' = lr,
    rhsRank' = rr,
    nonVacuousCount' = nv,
    canonicalOk' = ok,
    unsafeObserved' = if (lr < 0 or rr > 4 or lr > rr or nv < 1 or not(ok)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(0, 0, 1, true),
    stepValid(0, 1, 2, true),
    stepValid(1, 3, 1, true),
    stepValid(2, 4, 3, true),
  }

  val invAll: bool =
    lhsRank >= 0 and lhsRank <= 4 and
    rhsRank >= lhsRank and rhsRank <= 4 and
    nonVacuousCount >= 1 and
    canonicalOk and
    not(unsafeObserved)
}
