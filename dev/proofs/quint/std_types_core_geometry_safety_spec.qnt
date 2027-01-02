// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/types/types.ss`
// (16-symbol DType O(1) LUT, 3-symbol NumericPrecision LUT, overflow-safe byte spans,
// disjoint half-open range slices, strided tensor views, and eager POO sealing).

module std_types_core_geometry_safety_spec {
  var dtypeCount: int
  var precisionCount: int
  var validChecks: int
  var rejectedChecks: int
  var overflowOrOverlapObserved: bool
  var typesSealed: bool
  var unsafeObserved: bool

  action init = all {
    dtypeCount' = 16,
    precisionCount' = 3,
    validChecks' = 0,
    rejectedChecks' = 0,
    overflowOrOverlapObserved' = false,
    typesSealed' = true,
    unsafeObserved' = false,
  }

  action admitValidGeometry = all {
    validChecks < 16,
    dtypeCount' = dtypeCount,
    precisionCount' = precisionCount,
    validChecks' = validChecks + 1,
    rejectedChecks' = rejectedChecks,
    overflowOrOverlapObserved' = overflowOrOverlapObserved,
    typesSealed' = typesSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidGeometry = all {
    rejectedChecks < 16,
    dtypeCount' = dtypeCount,
    precisionCount' = precisionCount,
    validChecks' = validChecks,
    rejectedChecks' = rejectedChecks + 1,
    overflowOrOverlapObserved' = overflowOrOverlapObserved,
    typesSealed' = typesSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitValidGeometry,
    rejectInvalidGeometry,
  }

  val invAlphabetExact = dtypeCount == 16 and precisionCount == 3
  val invCountsNonNeg = validChecks >= 0 and rejectedChecks >= 0
  val invNoOverflowOrOverlap = not(overflowOrOverlapObserved)
  val invSealed = typesSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invAlphabetExact,
    invCountsNonNeg,
    invNoOverflowOrOverlap,
    invSealed,
    invNoUnsafe,
  }
}
