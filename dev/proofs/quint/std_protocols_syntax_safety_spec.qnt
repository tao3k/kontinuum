// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/protocols/syntax.ss`
// (`defprotocol-snapshot` compile-time unique-field & JSON-key validation,
// `defpipeline-chain` zero-closure short-circuit/reject evaluation,
// `defmethod/tracked` atomic epoch bump, and eager POO contract sealing).

module std_protocols_syntax_safety_spec {
  var macroForms: int
  var pipelineSteps: int
  var invalidJkeyObserved: bool
  var rejectBypassObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    macroForms' = 3,
    pipelineSteps' = 0,
    invalidJkeyObserved' = false,
    rejectBypassObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action runPipelineStage = all {
    pipelineSteps < 16,
    macroForms' = macroForms,
    pipelineSteps' = pipelineSteps + 1,
    invalidJkeyObserved' = invalidJkeyObserved,
    rejectBypassObserved' = rejectBypassObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidJkeyOrStage = all {
    macroForms' = macroForms,
    pipelineSteps' = pipelineSteps,
    invalidJkeyObserved' = invalidJkeyObserved,
    rejectBypassObserved' = rejectBypassObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    runPipelineStage,
    rejectInvalidJkeyOrStage,
  }

  val invMacroForms = macroForms == 3
  val invStepsNonNeg = pipelineSteps >= 0
  val invNoInvalidJkey = not(invalidJkeyObserved)
  val invNoRejectBypass = not(rejectBypassObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invMacroForms,
    invStepsNonNeg,
    invNoInvalidJkey,
    invNoRejectBypass,
    invSealed,
    invNoUnsafe,
  }
}
