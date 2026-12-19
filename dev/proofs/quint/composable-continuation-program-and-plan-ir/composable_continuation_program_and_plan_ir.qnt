// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Architecture Contract
// (`Kontinuum.Architecture.ComposableContinuationProgramAndPlanIr`):
//   Models the four global architectural invariants of Kontinuum's leap charter:
//     1. Atomic 6-tuple BranchState rollback & fork coherence across Hybrid-SSM,
//        KV, Byte-DFA, RNG, committed output, and linear external effects.
//     2. Bounded non-Turing-complete Kontinuum Program IR budgets & `race-verified`
//        zero-leak sibling cancellation.
//     3. Unbounded Scheme `Plan Bytecode` (`kont_plan_op_t[]`) fail-closed
//        `Audit0ULP` custody (including Layer-4 external providers) & static
//        scratch-slot non-aliasing coloring.
//     4. C4 Stratified Spine immunity to dynamic tail edits / Context Compaction
//        and 0-ULP RLVR group rollout (`B=1 == B=N`) COW prefix conservation.

module composable_continuation_program_and_plan_ir {
  // 1. Atomic composable BranchState (KV + SSM + Byte-DFA + RNG + monotonic effects)
  var kvPos: int
  var ssmPos: int
  var dfaState: int
  var rngStep: int
  var ckptPos: int
  var ckptDfa: int
  var ckptRng: int
  var committedOutPos: int
  var extEffectCount: int
  var extEffectReplayed: bool

  // 2. Bounded Program IR & `race-verified` COW conservation
  var maxTokens: int
  var usedTokens: int
  var maxBranches: int
  var activeBranches: int
  var maxRewinds: int
  var usedRewinds: int
  var privSlabsPerBranch: int
  var livePrivSlabs: int

  // 3. Scheme Plan Bytecode custody & static scratch coloring
  var planOpCount: int
  var audit0Ulp: bool
  var planAllOps0UlpSafe: bool
  var planScratchDisjoint: bool
  var untrustedEvalAllowed: bool

  // 4. C4 Stratified Spine & 0-ULP RLVR group rollout
  var c4SpineLen: int
  var c4SpinePreserved: int
  var c4TailLen: int
  var rolloutGroupG: int
  var rolloutPrefixBlocks: int
  var rolloutSavedPrefixBlocks: int
  var rolloutDriftUlp: int

  action init = all {
    kvPos' = 16,
    ssmPos' = 16,
    dfaState' = 2,
    rngStep' = 16,
    ckptPos' = 16,
    ckptDfa' = 2,
    ckptRng' = 16,
    committedOutPos' = 16,
    extEffectCount' = 0,
    extEffectReplayed' = false,
    maxTokens' = 128,
    usedTokens' = 0,
    maxBranches' = 8,
    activeBranches' = 1,
    maxRewinds' = 8,
    usedRewinds' = 0,
    privSlabsPerBranch' = 2,
    livePrivSlabs' = 2,
    planOpCount' = 48,
    audit0Ulp' = true,
    planAllOps0UlpSafe' = true,
    planScratchDisjoint' = true,
    untrustedEvalAllowed' = false,
    c4SpineLen' = 200,
    c4SpinePreserved' = 200,
    c4TailLen' = 32,
    rolloutGroupG' = 16,
    rolloutPrefixBlocks' = 64,
    rolloutSavedPrefixBlocks' = 960,
    rolloutDriftUlp' = 0,
  }

  // Advance tentative generation on all active branches within token budget.
  action decodeStep(stepToks: int): bool = all {
    stepToks >= 1,
    stepToks <= 4,
    activeBranches >= 1,
    usedTokens + stepToks <= maxTokens,
    kvPos' = kvPos + stepToks,
    ssmPos' = ssmPos + stepToks,
    dfaState' = dfaState + 1,
    rngStep' = rngStep + stepToks,
    usedTokens' = usedTokens + stepToks,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Commit validated clause & capture fresh atomic checkpoint + optional linear external effect.
  action commitAndCheckpoint(withLinearEffect: bool): bool = all {
    activeBranches >= 1,
    kvPos >= committedOutPos,
    ckptPos' = kvPos,
    ckptDfa' = dfaState,
    ckptRng' = rngStep,
    committedOutPos' = kvPos,
    extEffectCount' = if (withLinearEffect) extEffectCount + 1 else extEffectCount,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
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

  // Atomic `rewind-with-constraint`: restores KV, SSM, Byte-DFA, and RNG together without
  // replaying committed external effects or retracting committed output.
  action atomicRewind: bool = all {
    activeBranches >= 1,
    usedRewinds < maxRewinds,
    kvPos' = ckptPos,
    ssmPos' = ckptPos,
    dfaState' = ckptDfa,
    rngStep' = ckptRng,
    usedRewinds' = usedRewinds + 1,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    planOpCount' = planOpCount, audit0Ulp' = audit0Ulp,
    planAllOps0UlpSafe' = planAllOps0UlpSafe, planScratchDisjoint' = planScratchDisjoint,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // `fork-k`: O(1) COW fork up to `maxBranches`, allocating private tail slabs per branch.
  action forkBranches(n: int): bool = all {
    n >= 1,
    n <= maxBranches,
    activeBranches == 1,
    activeBranches' = n,
    livePrivSlabs' = n * privSlabsPerBranch,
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

  // `race-verified`: elect 1 winner and atomically cancel all losing branches + reclaim slabs.
  action raceElectWinner: bool = all {
    activeBranches > 1,
    activeBranches' = 1,
    livePrivSlabs' = privSlabsPerBranch,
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

  // Compile unbounded Scheme `Plan Bytecode` (`ops > 32`) with fail-closed `Audit0ULP` check.
  action compilePlanBytecode(ops: int, reqAudit: bool, allOpsSafe: bool): bool = all {
    ops >= 1,
    ops <= 512,
    not(reqAudit) or allOpsSafe,
    planOpCount' = ops,
    audit0Ulp' = reqAudit,
    planAllOps0UlpSafe' = allOpsSafe,
    planScratchDisjoint' = true,
    rolloutDriftUlp' = if (reqAudit) 0 else rolloutDriftUlp,
    kvPos' = kvPos, ssmPos' = ssmPos, dfaState' = dfaState, rngStep' = rngStep,
    ckptPos' = ckptPos, ckptDfa' = ckptDfa, ckptRng' = ckptRng,
    committedOutPos' = committedOutPos, extEffectCount' = extEffectCount,
    extEffectReplayed' = extEffectReplayed,
    maxTokens' = maxTokens, usedTokens' = usedTokens, maxBranches' = maxBranches,
    activeBranches' = activeBranches, maxRewinds' = maxRewinds, usedRewinds' = usedRewinds,
    privSlabsPerBranch' = privSlabsPerBranch, livePrivSlabs' = livePrivSlabs,
    untrustedEvalAllowed' = untrustedEvalAllowed,
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks,
  }

  // C4 dynamic tail edit & Context Compaction (Stratum-0/1 Spine stays 100% preserved).
  action compactC4Tail(newTail: int): bool = all {
    newTail >= 0,
    newTail <= 64,
    c4TailLen' = newTail,
    c4SpinePreserved' = c4SpineLen,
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
    c4SpineLen' = c4SpineLen,
    rolloutGroupG' = rolloutGroupG, rolloutPrefixBlocks' = rolloutPrefixBlocks,
    rolloutSavedPrefixBlocks' = rolloutSavedPrefixBlocks, rolloutDriftUlp' = rolloutDriftUlp,
  }

  // Configure RLVR group rollout (`G in {1, 4, 16, 32}`) preserving exact COW prefix savings.
  action configureRolloutGroup(g: int, pBlks: int): bool = all {
    g >= 1,
    g <= 64,
    pBlks >= 1,
    pBlks <= 128,
    rolloutGroupG' = g,
    rolloutPrefixBlocks' = pBlks,
    rolloutSavedPrefixBlocks' = (g - 1) * pBlks,
    rolloutDriftUlp' = if (audit0Ulp) 0 else rolloutDriftUlp,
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
    c4SpineLen' = c4SpineLen, c4SpinePreserved' = c4SpinePreserved, c4TailLen' = c4TailLen,
  }

  action step = any {
    decodeStep(1),
    decodeStep(4),
    commitAndCheckpoint(false),
    commitAndCheckpoint(true),
    atomicRewind,
    forkBranches(4),
    forkBranches(8),
    raceElectWinner,
    compilePlanBytecode(64, true, true),
    compilePlanBytecode(128, false, false),
    compactC4Tail(8),
    compactC4Tail(24),
    configureRolloutGroup(16, 64),
    configureRolloutGroup(32, 32),
  }

  // Invariant 1: Atomic 6-tuple BranchState coherence & linear external effect safety.
  val invAtomicBranchStateCoherence: bool = and {
    kvPos == ssmPos,
    committedOutPos <= kvPos,
    committedOutPos <= ckptPos,
    not(extEffectReplayed),
    extEffectCount >= 0,
  }

  // Invariant 2: Bounded Program IR budgets, sandbox isolation & zero-leak COW conservation.
  val invProgramBudgetAndLinearEffectSafety: bool = and {
    usedTokens <= maxTokens,
    activeBranches >= 1,
    activeBranches <= maxBranches,
    usedRewinds <= maxRewinds,
    livePrivSlabs == activeBranches * privSlabsPerBranch,
    not(untrustedEvalAllowed),
  }

  // Invariant 3: Unbounded Scheme Plan Bytecode Audit0ULP custody & static scratch disjointness.
  val invPlanBytecodeCustodyAndScratchSafety: bool = and {
    planOpCount >= 1,
    audit0Ulp implies planAllOps0UlpSafe,
    planScratchDisjoint,
  }

  // Invariant 4: C4 Stratified Spine immunity & 0-ULP RLVR COW rollout conservation.
  val invC4SpineAndZeroUlpRollout: bool = and {
    c4SpinePreserved == c4SpineLen,
    c4SpinePreserved > 0,
    rolloutSavedPrefixBlocks + rolloutPrefixBlocks == rolloutGroupG * rolloutPrefixBlocks,
    audit0Ulp implies (rolloutDriftUlp == 0),
  }

  val invAll: bool = and {
    invAtomicBranchStateCoherence,
    invProgramBudgetAndLinearEffectSafety,
    invPlanBytecodeCustodyAndScratchSafety,
    invC4SpineAndZeroUlpRollout,
  }
}
