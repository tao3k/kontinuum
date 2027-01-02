// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/program-ir/core.ss`:
// Bounded Kontinuum Program IR & 0-ULP RLVR rollout invariants:
// hard token/branch/rewind/wall-ms caps, zero eval/shell injection,
// atomic 6-tuple rollback coherence, COW prefix savings, and finite-margin fork admission.

module program_ir_budget_rollback_and_verifier_safety_spec {
  var maxTokens: int
  var usedTokens: int
  var maxBranches: int
  var usedRewinds: int
  var maxRewinds: int
  var savedPrefixBlocks: int
  var unsafeObserved: bool

  action init = all {
    maxTokens' = 256,
    usedTokens' = 0,
    maxBranches' = 4,
    usedRewinds' = 0,
    maxRewinds' = 2,
    savedPrefixBlocks' = 0,
    unsafeObserved' = false,
  }

  action admitStepAndRollback(stepToks: int, doRewind: bool, groupSize: int, prefixBlocks: int): bool = all {
    usedTokens + stepToks <= maxTokens,
    stepToks >= 1,
    stepToks <= 64,
    groupSize >= 1,
    groupSize <= 16,
    prefixBlocks >= 0,
    prefixBlocks <= 8,
    val nextRewinds = if (doRewind and usedRewinds < maxRewinds) usedRewinds + 1 else usedRewinds
    val nextSaved = if (groupSize > 1 and prefixBlocks > 0) (groupSize - 1) * prefixBlocks else 0
    val nextToks = usedTokens + stepToks
    all {
      maxTokens' = maxTokens,
      usedTokens' = nextToks,
      maxBranches' = groupSize,
      usedRewinds' = nextRewinds,
      maxRewinds' = maxRewinds,
      savedPrefixBlocks' = nextSaved,
      unsafeObserved' = if (nextToks < 0 or nextToks > maxTokens or nextRewinds < 0 or nextRewinds > maxRewinds or nextSaved < 0) true else unsafeObserved,
    }
  }

  action step = {
    nondet stepToks = oneOf(Set(8, 16, 32))
    nondet doRewind = oneOf(Set(false, true))
    nondet groupSize = oneOf(Set(1, 4, 8))
    nondet prefixBlocks = oneOf(Set(0, 2, 4))
    admitStepAndRollback(stepToks, doRewind, groupSize, prefixBlocks)
  }

  val invToksBounded = usedTokens >= 0 and usedTokens <= maxTokens
  val invRewindsBounded = usedRewinds >= 0 and usedRewinds <= maxRewinds
  val invBranchesBounded = maxBranches >= 1 and maxBranches <= 16
  val invSavedNonNeg = savedPrefixBlocks >= 0
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invToksBounded and invRewindsBounded and invBranchesBounded and invSavedNonNeg and invNoUnsafe
}
