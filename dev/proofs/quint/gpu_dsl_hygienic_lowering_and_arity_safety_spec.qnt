// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for hygienic compile-time GPU DSL lowering and
// zero-arg barrier / positive-dim / unit-kind arity safety (`compiler/abi/gpu-dsl.ss`).

module gpu_dsl_hygienic_lowering_and_arity_safety_spec {
  var unitKindCode : int
  var barrierArgs : int
  var binaryArity : int
  var dimVal : int
  var hdrNonEmpty : bool
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    unitKindCode >= 0 and unitKindCode <= 2 and
    barrierArgs == 0 and
    binaryArity >= 2 and
    dimVal >= 1 and
    hdrNonEmpty

  action init = all {
    unitKindCode' = 0,
    barrierArgs' = 0,
    binaryArity' = 2,
    dimVal' = 16,
    hdrNonEmpty' = true,
    unsafeObserved' = false,
  }

  action validateGpuDslStep = {
    nondet uk = oneOf(Set(0, 1, 2))
    nondet ba = oneOf(Set(2, 3, 4))
    nondet dv = oneOf(Set(1, 16, 64))
    all {
      unitKindCode' = uk,
      barrierArgs' = 0,
      binaryArity' = ba,
      dimVal' = dv,
      hdrNonEmpty' = true,
      unsafeObserved' = if (uk < 0 or uk > 2 or ba < 2 or dv < 1) true else unsafeObserved,
    }
  }

  action step = validateGpuDslStep
}
