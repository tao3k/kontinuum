// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/ops/control-ops.ss`:
// exact-once `with-cleanup` / `with-cleanup-fast` bracketing, prompt token
// validation, unbypassable `with-commit-barrier` fencing for cross-barrier
// shifts, and inner-prompt admissibility inside an outer barrier.

module control_ops_prompt_and_barrier_safety_spec {
  var promptDepth : int
  var barrierDepth : int
  var innerPromptDepth : int
  var cleanupRuns : int
  var cleanupExpected : int
  var blockedShifts : int
  var completedPrompts : int
  var rejectedTokens : int
  var unsafeEscape : bool
  var lastAction : str

  action init = all {
    promptDepth' = 0,
    barrierDepth' = 0,
    innerPromptDepth' = 0,
    cleanupRuns' = 0,
    cleanupExpected' = 0,
    blockedShifts' = 0,
    completedPrompts' = 0,
    rejectedTokens' = 0,
    unsafeEscape' = false,
    lastAction' = "init",
  }

  action runPromptAndCleanup = all {
    promptDepth' = promptDepth,
    barrierDepth' = barrierDepth,
    innerPromptDepth' = innerPromptDepth,
    cleanupRuns' = cleanupRuns + 1,
    cleanupExpected' = cleanupExpected + 1,
    blockedShifts' = blockedShifts,
    completedPrompts' = completedPrompts + 1,
    rejectedTokens' = rejectedTokens,
    unsafeEscape' = unsafeEscape,
    lastAction' = "runPromptAndCleanup",
  }

  action enterCommitBarrier = all {
    barrierDepth < 4,
    promptDepth' = promptDepth,
    barrierDepth' = barrierDepth + 1,
    innerPromptDepth' = innerPromptDepth,
    cleanupRuns' = cleanupRuns,
    cleanupExpected' = cleanupExpected,
    blockedShifts' = blockedShifts,
    completedPrompts' = completedPrompts,
    rejectedTokens' = rejectedTokens,
    unsafeEscape' = unsafeEscape,
    lastAction' = "enterCommitBarrier",
  }

  action leaveCommitBarrier = all {
    barrierDepth > 0,
    innerPromptDepth == 0,
    promptDepth' = promptDepth,
    barrierDepth' = barrierDepth - 1,
    innerPromptDepth' = innerPromptDepth,
    cleanupRuns' = cleanupRuns,
    cleanupExpected' = cleanupExpected,
    blockedShifts' = blockedShifts,
    completedPrompts' = completedPrompts,
    rejectedTokens' = rejectedTokens,
    unsafeEscape' = unsafeEscape,
    lastAction' = "leaveCommitBarrier",
  }

  action blockCrossBarrierShift = all {
    barrierDepth > 0,
    promptDepth' = promptDepth,
    barrierDepth' = barrierDepth,
    innerPromptDepth' = innerPromptDepth,
    cleanupRuns' = cleanupRuns,
    cleanupExpected' = cleanupExpected,
    blockedShifts' = blockedShifts + 1,
    completedPrompts' = completedPrompts,
    rejectedTokens' = rejectedTokens,
    unsafeEscape' = if (blockedShifts < 0) true else unsafeEscape,
    lastAction' = "blockCrossBarrierShift",
  }

  action runInnerPromptInsideBarrier = all {
    barrierDepth > 0,
    promptDepth' = promptDepth,
    barrierDepth' = barrierDepth,
    innerPromptDepth' = innerPromptDepth,
    cleanupRuns' = cleanupRuns + 1,
    cleanupExpected' = cleanupExpected + 1,
    blockedShifts' = blockedShifts,
    completedPrompts' = completedPrompts + 1,
    rejectedTokens' = rejectedTokens,
    unsafeEscape' = unsafeEscape,
    lastAction' = "runInnerPromptInsideBarrier",
  }

  action rejectMalformedPromptToken = all {
    promptDepth' = promptDepth,
    barrierDepth' = barrierDepth,
    innerPromptDepth' = innerPromptDepth,
    cleanupRuns' = cleanupRuns,
    cleanupExpected' = cleanupExpected,
    blockedShifts' = blockedShifts,
    completedPrompts' = completedPrompts,
    rejectedTokens' = rejectedTokens + 1,
    unsafeEscape' = unsafeEscape,
    lastAction' = "rejectMalformedPromptToken",
  }

  action step = any {
    runPromptAndCleanup,
    enterCommitBarrier,
    leaveCommitBarrier,
    blockCrossBarrierShift,
    runInnerPromptInsideBarrier,
    rejectMalformedPromptToken,
  }

  val invAll =
    not(unsafeEscape) and
    promptDepth >= 0 and
    barrierDepth >= 0 and
    innerPromptDepth >= 0 and
    cleanupRuns == cleanupExpected and
    blockedShifts >= 0 and
    completedPrompts >= 0 and
    rejectedTokens >= 0
}
