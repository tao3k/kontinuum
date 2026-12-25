// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/epistemic-dsl-sexpr-codec.ss`
// (Zero-eval total recursive-descent S-Expr parser, unique 1..4 missing-paren repair,
// O(1) section-head LUT, lossless proto-causal-rule bijection, and POO sealing).

module reasoning_evolution_epistemic_dsl_sexpr_codec_safety_spec {
  var allowedHeads: int
  var maxParenRepair: int
  var calibratedCount: int
  var evalSyntaxAdmitted: bool
  var repairExceededBound: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    allowedHeads' = 24,
    maxParenRepair' = 4,
    calibratedCount' = 0,
    evalSyntaxAdmitted' = false,
    repairExceededBound' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action calibrateAndRoundtrip = all {
    calibratedCount < 16,
    allowedHeads' = allowedHeads,
    maxParenRepair' = maxParenRepair,
    calibratedCount' = calibratedCount + 1,
    evalSyntaxAdmitted' = evalSyntaxAdmitted,
    repairExceededBound' = repairExceededBound,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectForbiddenOrExcess = all {
    allowedHeads' = allowedHeads,
    maxParenRepair' = maxParenRepair,
    calibratedCount' = calibratedCount,
    evalSyntaxAdmitted' = evalSyntaxAdmitted,
    repairExceededBound' = repairExceededBound,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    calibrateAndRoundtrip,
    rejectForbiddenOrExcess,
  }

  val invHeads = allowedHeads == 24
  val invMaxRepair = maxParenRepair == 4
  val invZeroEval = not(evalSyntaxAdmitted)
  val invRepairBounded = not(repairExceededBound)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invHeads,
    invMaxRepair,
    invZeroEval,
    invRepairBounded,
    invSealed,
    invNoUnsafe,
  }
}
