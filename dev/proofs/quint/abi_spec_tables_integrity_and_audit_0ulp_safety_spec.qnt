// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for single-source ABI & spec tables integrity and
// Audit0ULP flag-mask admissibility (`compiler/abi/spec-tables.ss`).

module abi_spec_tables_integrity_and_audit_0ulp_safety_spec {
  var flagBit : int
  var require0Ulp : bool
  var fastOnlySet : bool
  var maxW : int
  var stride : int
  var dtypeSlot : int
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    flagBit >= 0 and flagBit <= 31 and
    maxW >= 1 and stride == maxW + 1 and
    dtypeSlot >= 0 and dtypeSlot <= 7 and
    (not(require0Ulp) or not(fastOnlySet))

  action init = all {
    flagBit' = 0,
    require0Ulp' = false,
    fastOnlySet' = false,
    maxW' = 63,
    stride' = 64,
    dtypeSlot' = 0,
    unsafeObserved' = false,
  }

  action validateAbiSpecTablesStep = {
    nondet bp = oneOf(Set(0, 10, 11, 27, 31))
    nondet req0 = oneOf(Set(false, true))
    nondet fast = oneOf(Set(false, true))
    nondet mw = oneOf(Set(15, 31, 63))
    nondet dt = oneOf(Set(0, 3, 6, 7))
    val st = mw + 1
    val fastSafe = if (req0) false else fast
    all {
      flagBit' = bp,
      require0Ulp' = req0,
      fastOnlySet' = fastSafe,
      maxW' = mw,
      stride' = st,
      dtypeSlot' = dt,
      unsafeObserved' = if (bp < 0 or bp > 31 or st != mw + 1 or (req0 and fastSafe)) true else unsafeObserved,
    }
  }

  action step = validateAbiSpecTablesStep
}
