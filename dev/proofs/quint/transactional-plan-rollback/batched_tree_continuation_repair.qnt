// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Spec & Adversarial Mutants for Batched
// Multi-Branch Shared-Prefix SRFI-226 + Byte-DFA + O(1) COW Tree-Race.

module batched_tree_continuation_repair {
  pure val NUM_BRANCHES: int = 3
  pure val BRANCH_IDS: Set[int] = Set(0, 1, 2)
  pure val MAX_REPAIRS: int = 3
  pure val CKPT_DFA: int = 11
  pure val ROOT_SLABS: int = 4

  var phase: str
  var promptPrefills: int
  var reprefilledPromptTokens: int
  var rootCkptSlabs: int
  var winner: int // -1 = none, else branch id
  var bStatus: int -> str
  var bDfa: int -> int
  var bSuffixLen: int -> int
  var bSlabs: int -> int
  var bRepairs: int -> int

  val treeRepairSafetyInv: bool = and {
    promptPrefills <= 1,
    reprefilledPromptTokens == 0,
    rootCkptSlabs >= 0,
    winner >= -1,
    winner < NUM_BRANCHES,
    BRANCH_IDS.forall(b => and {
      bRepairs.get(b) >= 0,
      bRepairs.get(b) <= MAX_REPAIRS,
      bSlabs.get(b) >= 0,
      (bStatus.get(b) == "cancelled") implies (bSlabs.get(b) == 0),
      (bStatus.get(b) == "active" and bSuffixLen.get(b) == 0) implies
        (bDfa.get(b) == CKPT_DFA and bSlabs.get(b) == 0),
    }),
    (winner >= 0) implies and {
      bStatus.get(winner) == "accepted",
      BRANCH_IDS.forall(b => (b != winner) implies (bStatus.get(b) == "cancelled" and bSlabs.get(b) == 0)),
    },
    (phase == "done") implies and {
      rootCkptSlabs == 0,
      BRANCH_IDS.forall(b => bSlabs.get(b) == 0),
    },
  }

  action init: bool = all {
    phase' = "idle",
    promptPrefills' = 0,
    reprefilledPromptTokens' = 0,
    rootCkptSlabs' = 0,
    winner' = -1,
    bStatus' = BRANCH_IDS.mapBy(_ => "idle"),
    bDfa' = BRANCH_IDS.mapBy(_ => 0),
    bSuffixLen' = BRANCH_IDS.mapBy(_ => 0),
    bSlabs' = BRANCH_IDS.mapBy(_ => 0),
    bRepairs' = BRANCH_IDS.mapBy(_ => 0),
  }

  action prefillOnceAndForkBranches: bool = all {
    phase == "idle",
    phase' = "racing",
    promptPrefills' = 1,
    reprefilledPromptTokens' = 0,
    rootCkptSlabs' = ROOT_SLABS,
    winner' = -1,
    bStatus' = BRANCH_IDS.mapBy(_ => "active"),
    bDfa' = BRANCH_IDS.mapBy(_ => CKPT_DFA),
    bSuffixLen' = BRANCH_IDS.mapBy(_ => 0),
    bSlabs' = BRANCH_IDS.mapBy(_ => 0),
    bRepairs' = BRANCH_IDS.mapBy(_ => 0),
  }

  // Batched wave step advances every active branch simultaneously.
  action batchedDecodeWave(nextDfa: int, allocSlab: int): bool = all {
    phase == "racing",
    winner == -1,
    nextDfa >= 0,
    allocSlab >= 0,
    allocSlab <= 1,
    BRANCH_IDS.exists(b => bStatus.get(b) == "active" and bSuffixLen.get(b) < 6),
    phase' = "racing",
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = winner,
    bStatus' = bStatus,
    bDfa' = BRANCH_IDS.mapBy(b =>
      if (bStatus.get(b) == "active" and bSuffixLen.get(b) < 6) nextDfa else bDfa.get(b)),
    bSuffixLen' = BRANCH_IDS.mapBy(b =>
      if (bStatus.get(b) == "active" and bSuffixLen.get(b) < 6) bSuffixLen.get(b) + 1 else bSuffixLen.get(b)),
    bSlabs' = BRANCH_IDS.mapBy(b =>
      if (bStatus.get(b) == "active" and bSuffixLen.get(b) < 6) bSlabs.get(b) + allocSlab else bSlabs.get(b)),
    bRepairs' = bRepairs,
  }

  // Isolated per-branch SRFI-226 abort + O(1) COW rewind: siblings untouched!
  action continuationAbortSingleBranch(target: int): bool = all {
    phase == "racing",
    winner == -1,
    BRANCH_IDS.contains(target),
    bStatus.get(target) == "active",
    bSuffixLen.get(target) > 0,
    bRepairs.get(target) < MAX_REPAIRS,
    phase' = "racing",
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = winner,
    bStatus' = bStatus,
    bDfa' = bDfa.set(target, CKPT_DFA),
    bSuffixLen' = bSuffixLen.set(target, 0),
    bSlabs' = bSlabs.set(target, 0),
    bRepairs' = bRepairs.set(target, bRepairs.get(target) + 1),
  }

  // SRFI-230 atomic CAS winner claim -> prunes all losing siblings immediately!
  action atomicCasClaimWinner(w: int): bool = all {
    phase == "racing",
    winner == -1,
    BRANCH_IDS.contains(w),
    bStatus.get(w) == "active",
    bSuffixLen.get(w) > 0,
    phase' = "racing",
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = w,
    bStatus' = BRANCH_IDS.mapBy(b => if (b == w) "accepted" else "cancelled"),
    bDfa' = bDfa,
    bSuffixLen' = bSuffixLen,
    bSlabs' = BRANCH_IDS.mapBy(_ => 0),
    bRepairs' = bRepairs,
  }

  action finishAndReleaseRoot: bool = all {
    phase == "racing",
    phase' = "done",
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = 0,
    winner' = winner,
    bStatus' = bStatus,
    bDfa' = bDfa,
    bSuffixLen' = bSuffixLen,
    bSlabs' = BRANCH_IDS.mapBy(_ => 0),
    bRepairs' = bRepairs,
  }

  action stutter: bool = all {
    phase' = phase,
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = winner,
    bStatus' = bStatus,
    bDfa' = bDfa,
    bSuffixLen' = bSuffixLen,
    bSlabs' = bSlabs,
    bRepairs' = bRepairs,
  }

  // Adversarial Mutant 1: Rewinds branch 0 but leaks loser slabs on winner claim.
  action leakedLoserSlabOnWinMutant(w: int): bool = all {
    phase == "racing",
    winner == -1,
    BRANCH_IDS.contains(w),
    bStatus.get(w) == "active",
    BRANCH_IDS.exists(b => b != w and bSlabs.get(b) > 0),
    phase' = "racing",
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = w,
    bStatus' = BRANCH_IDS.mapBy(b => if (b == w) "accepted" else "cancelled"),
    bDfa' = bDfa,
    bSuffixLen' = bSuffixLen,
    bSlabs' = bSlabs, // BUG: failed to reclaim losing branches' COW slabs!
    bRepairs' = bRepairs,
  }

  // Adversarial Mutant 2: Re-prefills prompt on branch abort instead of O(1) COW fork.
  action reprefillOnBranchAbortMutant(target: int): bool = all {
    phase == "racing",
    winner == -1,
    BRANCH_IDS.contains(target),
    bStatus.get(target) == "active",
    bSuffixLen.get(target) > 0,
    bRepairs.get(target) < MAX_REPAIRS,
    phase' = "racing",
    promptPrefills' = promptPrefills + 1, // BUG: wasted prompt re-prefill!
    reprefilledPromptTokens' = reprefilledPromptTokens + 32,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = winner,
    bStatus' = bStatus,
    bDfa' = bDfa.set(target, CKPT_DFA),
    bSuffixLen' = bSuffixLen.set(target, 0),
    bSlabs' = bSlabs.set(target, 0),
    bRepairs' = bRepairs.set(target, bRepairs.get(target) + 1),
  }

  // Adversarial Mutant 3: Winner claim overwrites an already-accepted winner.
  action doubleWinnerOverwriteMutant(other: int): bool = all {
    phase == "racing",
    winner >= 0,
    BRANCH_IDS.contains(other),
    other != winner,
    phase' = "racing",
    promptPrefills' = promptPrefills,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    rootCkptSlabs' = rootCkptSlabs,
    winner' = other, // BUG: violates unique CAS winner (other is cancelled)!
    bStatus' = bStatus,
    bDfa' = bDfa,
    bSuffixLen' = bSuffixLen,
    bSlabs' = bSlabs,
    bRepairs' = bRepairs,
  }

  action step: bool = any {
    prefillOnceAndForkBranches,
    nondet d = oneOf(Set(12, 13, 14))
    nondet a = oneOf(Set(0, 1))
    batchedDecodeWave(d, a),
    nondet t = oneOf(BRANCH_IDS)
    continuationAbortSingleBranch(t),
    nondet w = oneOf(BRANCH_IDS)
    atomicCasClaimWinner(w),
    finishAndReleaseRoot,
    stutter,
  }

  run batchedTreeRaceAndIsolatedAbortTest = {
    init
      .then(prefillOnceAndForkBranches)
      .then(batchedDecodeWave(12, 1))
      .then(batchedDecodeWave(13, 1))
      // Branch 0 aborts via SRFI-226; siblings 1 & 2 stay untouched at suffixLen=2, dfa=13!
      .then(continuationAbortSingleBranch(0))
      .expect(and {
        treeRepairSafetyInv,
        bDfa.get(0) == CKPT_DFA,
        bSlabs.get(0) == 0,
        bDfa.get(1) == 13,
        bSuffixLen.get(1) == 2,
        bSlabs.get(1) == 2,
        bDfa.get(2) == 13,
      })
      .then(batchedDecodeWave(14, 1))
      .then(atomicCasClaimWinner(1))
      .expect(treeRepairSafetyInv and winner == 1 and bSlabs.get(0) == 0 and bSlabs.get(2) == 0)
      .then(finishAndReleaseRoot)
      .expect(treeRepairSafetyInv and rootCkptSlabs == 0 and promptPrefills == 1 and reprefilledPromptTokens == 0)
  }

  run leakedLoserSlabOnWinMutantCaughtTest = {
    init
      .then(prefillOnceAndForkBranches)
      .then(batchedDecodeWave(12, 1))
      .then(leakedLoserSlabOnWinMutant(1))
      .expect(not(treeRepairSafetyInv))
  }

  run reprefillOnBranchAbortMutantCaughtTest = {
    init
      .then(prefillOnceAndForkBranches)
      .then(batchedDecodeWave(12, 1))
      .then(reprefillOnBranchAbortMutant(0))
      .expect(not(treeRepairSafetyInv))
  }

  run doubleWinnerOverwriteMutantCaughtTest = {
    init
      .then(prefillOnceAndForkBranches)
      .then(batchedDecodeWave(12, 1))
      .then(atomicCasClaimWinner(0))
      .then(doubleWinnerOverwriteMutant(1))
      .expect(not(treeRepairSafetyInv))
  }
}
