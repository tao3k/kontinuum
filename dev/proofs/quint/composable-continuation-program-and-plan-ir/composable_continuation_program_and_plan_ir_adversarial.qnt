// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `composable_continuation_program_and_plan_ir` (7 negative mutants).

module composable_continuation_program_and_plan_ir_adversarial {
  import composable_continuation_program_and_plan_ir.* from "./composable_continuation_program_and_plan_ir"

  // Mutant 1: Non-atomic partial rollback rewinds KV but leaves Hybrid-SSM pos stale (vLLM #53912/#49210).
  action mutantNonAtomicSsmRollbackDesync = all {
    kvPos' = ckptPos,
    ssmPos' = ssmPos + 3,
    dfaState' = ckptDfa, rngStep' = ckptRng,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Mutant 2: Backtrack replays an already committed linear external tool effect.
  action mutantReplayLinearExternalEffect = all {
    extEffectReplayed' = true,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Mutant 3: `race-verified` winner fails to reclaim cancelled sibling COW slabs.
  action mutantRaceWinnerLeaksSiblingSlabs = all {
    activeBranches' = 1,
    livePrivSlabs' = livePrivSlabs,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Mutant 4: Program IR bypasses hard `maxBranches` / `maxTokens` budget or opens untrusted `eval`.
  action mutantProgramBudgetOrSandboxBypass = all {
    untrustedEvalAllowed' = true,
    usedTokens' = maxTokens + 1,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Mutant 5: Plan Bytecode admits non-0ULP Layer-4 provider op under `Audit0ULP`.
  action mutantPlanAdmitsNon0UlpProviderOp = all {
    audit0Ulp' = true,
    planAllOps0UlpSafe' = false,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Mutant 6: Plan Bytecode static scratch coloring aliases live input slot with dst slot.
  action mutantPlanScratchSlotAliasing = all {
    planScratchDisjoint' = false,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Mutant 7: Context Compaction / dynamic header wipes Stratum-0/1 C4 Spine (SGLang #46591).
  action mutantCompactionWipesC4Spine = all {
    c4SpinePreserved' = 20,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  run cleanCharterTraceTest =
    init
      .then(forkBranches(4))
      .then(decodeStep(4))
      .then(atomicRewind)
      .then(decodeStep(2))
      .then(raceElectWinner)
      .then(commitAndCheckpoint(true))
      .then(compilePlanBytecode(96, true, true))
      .then(compactC4Tail(8))
      .then(configureRolloutGroup(32, 64))
      .expect(invAll)

  run mutant1SsmDesyncCaughtTest =
    init.then(decodeStep(2)).then(mutantNonAtomicSsmRollbackDesync).expect(not(invAll))

  run mutant2LinearEffectReplayCaughtTest =
    init.then(commitAndCheckpoint(true)).then(mutantReplayLinearExternalEffect).expect(not(invAll))

  run mutant3RaceLeakCaughtTest =
    init.then(forkBranches(4)).then(mutantRaceWinnerLeaksSiblingSlabs).expect(not(invAll))

  run mutant4BudgetSandboxBypassCaughtTest =
    init.then(mutantProgramBudgetOrSandboxBypass).expect(not(invAll))

  run mutant5Non0UlpProviderCaughtTest =
    init.then(mutantPlanAdmitsNon0UlpProviderOp).expect(not(invAll))

  run mutant6ScratchAliasingCaughtTest =
    init.then(mutantPlanScratchSlotAliasing).expect(not(invAll))

  run mutant7C4SpineWipeCaughtTest =
    init.then(mutantCompactionWipesC4Spine).expect(not(invAll))
}
