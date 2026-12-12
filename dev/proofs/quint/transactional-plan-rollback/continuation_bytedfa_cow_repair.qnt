// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Spec & Adversarial Mutants for Live SRFI-226
// Delimited Continuation + Byte-DFA + O(1) COW KV Branch Semantic Repair.

module continuation_bytedfa_cow_repair {
  pure val MAX_REPAIRS: int = 3
  pure val INITIAL_PREFIX_HASH: int = 9001
  pure val CKPT_DFA_STATE: int = 2
  pure val CKPT_SLABS: int = 4

  var phase: str
  var reprefilledPromptTokens: int
  var clientResubmits: int
  var verifiedPrefixHash: int
  var dfaState: int
  var ckptDfaState: int
  var suffixLen: int
  var ckptSlabs: int
  var branchSlabs: int
  var repairsUsed: int
  var bannedToks: Set[int]

  val repairSafetyInv: bool = and {
    reprefilledPromptTokens == 0,
    clientResubmits == 0,
    verifiedPrefixHash == INITIAL_PREFIX_HASH,
    repairsUsed >= 0,
    repairsUsed <= MAX_REPAIRS,
    bannedToks.size() == repairsUsed,
    ckptSlabs >= 0,
    branchSlabs >= 0,
    (phase == "done") implies (ckptSlabs == 0 and branchSlabs == 0),
    (phase == "decoding" and suffixLen == 0) implies
      (dfaState == ckptDfaState and branchSlabs == 0),
  }

  action init: bool = all {
    phase' = "idle",
    reprefilledPromptTokens' = 0,
    clientResubmits' = 0,
    verifiedPrefixHash' = INITIAL_PREFIX_HASH,
    dfaState' = 0,
    ckptDfaState' = 0,
    suffixLen' = 0,
    ckptSlabs' = 0,
    branchSlabs' = 0,
    repairsUsed' = 0,
    bannedToks' = Set(),
  }

  action prefillAndCheckpoint: bool = all {
    phase == "idle",
    phase' = "decoding",
    reprefilledPromptTokens' = 0,
    clientResubmits' = 0,
    verifiedPrefixHash' = INITIAL_PREFIX_HASH,
    dfaState' = CKPT_DFA_STATE,
    ckptDfaState' = CKPT_DFA_STATE,
    suffixLen' = 0,
    ckptSlabs' = CKPT_SLABS,
    branchSlabs' = 0,
    repairsUsed' = 0,
    bannedToks' = Set(),
  }

  action decodeSpeculativeToken(nextDfa: int, allocSlab: int): bool = all {
    phase == "decoding",
    suffixLen < 8,
    nextDfa >= 0,
    allocSlab >= 0,
    allocSlab <= 1,
    phase' = "decoding",
    reprefilledPromptTokens' = reprefilledPromptTokens,
    clientResubmits' = clientResubmits,
    verifiedPrefixHash' = verifiedPrefixHash,
    dfaState' = nextDfa,
    ckptDfaState' = ckptDfaState,
    suffixLen' = suffixLen + 1,
    ckptSlabs' = ckptSlabs,
    branchSlabs' = branchSlabs + allocSlab,
    repairsUsed' = repairsUsed,
    bannedToks' = bannedToks,
  }

  // Real SRFI-226 delimited abort -> O(1) COW KV rewind -> exact Byte-DFA restore -> monotone ban.
  action continuationAbortAndRewind(offendingTok: int): bool = all {
    phase == "decoding",
    suffixLen > 0,
    repairsUsed < MAX_REPAIRS,
    not(bannedToks.contains(offendingTok)),
    phase' = "decoding",
    reprefilledPromptTokens' = reprefilledPromptTokens,
    clientResubmits' = clientResubmits,
    verifiedPrefixHash' = verifiedPrefixHash,
    dfaState' = ckptDfaState,
    ckptDfaState' = ckptDfaState,
    suffixLen' = 0,
    ckptSlabs' = ckptSlabs,
    branchSlabs' = 0,
    repairsUsed' = repairsUsed + 1,
    bannedToks' = bannedToks.union(Set(offendingTok)),
  }

  action finishAndRelease: bool = all {
    phase == "decoding",
    phase' = "done",
    reprefilledPromptTokens' = reprefilledPromptTokens,
    clientResubmits' = clientResubmits,
    verifiedPrefixHash' = verifiedPrefixHash,
    dfaState' = dfaState,
    ckptDfaState' = ckptDfaState,
    suffixLen' = suffixLen,
    ckptSlabs' = 0,
    branchSlabs' = 0,
    repairsUsed' = repairsUsed,
    bannedToks' = bannedToks,
  }

  action stutter: bool = all {
    phase' = phase,
    reprefilledPromptTokens' = reprefilledPromptTokens,
    clientResubmits' = clientResubmits,
    verifiedPrefixHash' = verifiedPrefixHash,
    dfaState' = dfaState,
    ckptDfaState' = ckptDfaState,
    suffixLen' = suffixLen,
    ckptSlabs' = ckptSlabs,
    branchSlabs' = branchSlabs,
    repairsUsed' = repairsUsed,
    bannedToks' = bannedToks,
  }

  // Adversarial Mutant 1: Forgets to release divergent COW branch slabs on SRFI-226 abort.
  action leakedBranchSlabOnAbortMutant(offendingTok: int): bool = all {
    phase == "decoding",
    suffixLen > 0,
    branchSlabs > 0,
    repairsUsed < MAX_REPAIRS,
    not(bannedToks.contains(offendingTok)),
    phase' = "decoding",
    reprefilledPromptTokens' = reprefilledPromptTokens,
    clientResubmits' = clientResubmits,
    verifiedPrefixHash' = verifiedPrefixHash,
    dfaState' = ckptDfaState,
    ckptDfaState' = ckptDfaState,
    suffixLen' = 0,
    ckptSlabs' = ckptSlabs,
    branchSlabs' = branchSlabs, // BUG: leaked divergent branch slabs!
    repairsUsed' = repairsUsed + 1,
    bannedToks' = bannedToks.union(Set(offendingTok)),
  }

  // Adversarial Mutant 2: Rewinds COW KV slabs but forgets to restore Byte-DFA state.
  action staleDfaStateAfterRewindMutant(offendingTok: int): bool = all {
    phase == "decoding",
    suffixLen > 0,
    dfaState != ckptDfaState,
    repairsUsed < MAX_REPAIRS,
    not(bannedToks.contains(offendingTok)),
    phase' = "decoding",
    reprefilledPromptTokens' = reprefilledPromptTokens,
    clientResubmits' = clientResubmits,
    verifiedPrefixHash' = verifiedPrefixHash,
    dfaState' = dfaState, // BUG: stale post-violation DFA state!
    ckptDfaState' = ckptDfaState,
    suffixLen' = 0,
    ckptSlabs' = ckptSlabs,
    branchSlabs' = 0,
    repairsUsed' = repairsUsed + 1,
    bannedToks' = bannedToks.union(Set(offendingTok)),
  }

  action step: bool = any {
    prefillAndCheckpoint,
    nondet d = oneOf(Set(2, 3, 4, 5))
    nondet a = oneOf(Set(0, 1))
    decodeSpeculativeToken(d, a),
    nondet tok = oneOf(Set(101, 202, 303, 404))
    continuationAbortAndRewind(tok),
    finishAndRelease,
    stutter,
  }

  run continuationRepairLifecycleTest = {
    init
      .then(prefillAndCheckpoint)
      .then(decodeSpeculativeToken(4, 1))
      .then(decodeSpeculativeToken(5, 1))
      .then(continuationAbortAndRewind(101))
      .expect(repairSafetyInv and dfaState == CKPT_DFA_STATE and branchSlabs == 0 and repairsUsed == 1)
      .then(decodeSpeculativeToken(3, 1))
      .then(finishAndRelease)
      .expect(repairSafetyInv and ckptSlabs == 0 and branchSlabs == 0 and reprefilledPromptTokens == 0)
  }

  run leakedBranchSlabOnAbortMutantCaughtTest = {
    init
      .then(prefillAndCheckpoint)
      .then(decodeSpeculativeToken(4, 1))
      .then(leakedBranchSlabOnAbortMutant(101))
      .expect(not(repairSafetyInv))
  }

  run staleDfaStateAfterRewindMutantCaughtTest = {
    init
      .then(prefillAndCheckpoint)
      .then(decodeSpeculativeToken(5, 1))
      .then(staleDfaStateAfterRewindMutant(202))
      .expect(not(repairSafetyInv))
  }
}
