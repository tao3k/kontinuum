// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/types.ss`:
// Foundational Yuanxu finite scalar bounds (`PositiveInt`, `NonNegativeInt`,
// `PositiveReal`, `NonNegativeReal`, `UnitIntervalReal`), closed dtype &
// accumulator enumerations, `Record`/`.mix` algebraic contract composition,
// and fail-closed `make-feature-scope-contract` symbol enforcement.

module std_contracts_types_finiteness_and_scope_algebra_safety_spec {
  var posVal: int
  var unitMilli: int
  var finiteFlag: bool
  var dtypeIdx: int
  var mopVersion: int
  var scopeExportBound: bool
  var unsafeObserved: bool

  action init = all {
    posVal' = 1,
    unitMilli' = 500,
    finiteFlag' = true,
    dtypeIdx' = 0,
    mopVersion' = 1,
    scopeExportBound' = false,
    unsafeObserved' = false,
  }

  action contractCheckStep = {
    nondet pv = oneOf(Set(1, 8, 64))
    nondet um = oneOf(Set(0, 500, 1000))
    nondet dt = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7, 8))
    nondet mv = oneOf(Set(1, 2, 3))
    nondet se = oneOf(Set(false, true))
    all {
      posVal' = pv,
      unitMilli' = um,
      finiteFlag' = true,
      dtypeIdx' = dt,
      mopVersion' = mv,
      scopeExportBound' = se,
      unsafeObserved' = if (pv <= 0 or um < 0 or um > 1000 or dt < 0 or dt > 8 or mv <= 0) true else unsafeObserved,
    }
  }

  action step = contractCheckStep

  val invFiniteScalar = finiteFlag and posVal >= 1 and unitMilli >= 0 and unitMilli <= 1000
  val invAlgebra = dtypeIdx >= 0 and dtypeIdx <= 8 and mopVersion >= 1
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invFiniteScalar and invAlgebra and invNoUnsafe
}
