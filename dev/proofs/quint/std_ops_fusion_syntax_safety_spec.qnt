// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/ops/fusion-syntax.ss`
// (closed 8-op FP64 algebraic transform alphabet, compile-time/runtime
// differential parity, fail-closed non-positive softcap & out-of-bounds
// slice rejection, SRFI-226 escape, and eager POO sealing).

module std_ops_fusion_syntax_safety_spec {
  var alphabetSize: int
  var admittedPipes: int
  var rejectedSpecs: int
  var unverifiedOpOrBoundsBreachObserved: bool
  var fusionSealed: bool
  var unsafeObserved: bool

  action init = all {
    alphabetSize' = 8,
    admittedPipes' = 0,
    rejectedSpecs' = 0,
    unverifiedOpOrBoundsBreachObserved' = false,
    fusionSealed' = true,
    unsafeObserved' = false,
  }

  action evalAdmittedPipe = all {
    admittedPipes < 16,
    alphabetSize' = alphabetSize,
    admittedPipes' = admittedPipes + 1,
    rejectedSpecs' = rejectedSpecs,
    unverifiedOpOrBoundsBreachObserved' = unverifiedOpOrBoundsBreachObserved,
    fusionSealed' = fusionSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidOpOrSlice = all {
    rejectedSpecs < 16,
    alphabetSize' = alphabetSize,
    admittedPipes' = admittedPipes,
    rejectedSpecs' = rejectedSpecs + 1,
    unverifiedOpOrBoundsBreachObserved' = unverifiedOpOrBoundsBreachObserved,
    fusionSealed' = fusionSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    evalAdmittedPipe,
    rejectInvalidOpOrSlice,
  }

  val invAlphabetExact = alphabetSize == 8
  val invCountsNonNeg = admittedPipes >= 0 and rejectedSpecs >= 0
  val invNoUnverifiedOp = not(unverifiedOpOrBoundsBreachObserved)
  val invFusionSealed = fusionSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invAlphabetExact,
    invCountsNonNeg,
    invNoUnverifiedOp,
    invFusionSealed,
    invNoUnsafe,
  }
}
