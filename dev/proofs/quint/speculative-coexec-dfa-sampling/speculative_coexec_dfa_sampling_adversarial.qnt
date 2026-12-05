// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Verification Suite for Quint Spec #22
// (`speculative_coexec_dfa_sampling.qnt`).
// Proves every one of the 8 invariants detects concrete regression bugs.

module speculative_coexec_dfa_sampling_adversarial {
  import speculative_coexec_dfa_sampling.* from "./speculative_coexec_dfa_sampling"

  action initDeterministic(sd: int, dOn: bool, sOn: bool, lpOn: bool, startS: int): bool = all {
    seed' = sd,
    dfaOn' = dOn,
    stopOn' = sOn,
    wantLogprobs' = lpOn,
    specTokens' = List(),
    specLogprobs' = List(),
    specStep' = 0,
    specDfaState' = startS,
    specFinished' = false,
    specReason' = "running",
    liveSlabs' = blocksFor(PROMPT_LEN),
    gpuRowsDispatched' = 0,
    refTokens' = List(),
    refLogprobs' = List(),
    refStep' = 0,
    refDfaState' = startS,
    refFinished' = false,
    refReason' = "running",
    illegalDfaDraftViolations' = 0,
    staleMaskViolations' = 0,
    postStopLeakViolations' = 0,
    unsatDispatchViolations' = 0,
  }

  // Mutant 1: Reuse root mask M_0 for draft row 1 instead of stepped M_1 -> caught by invDfaDraftSoundness.
  run mutant1StaleRootMaskTest =
    initDeterministic(1, true, false, false, 0)
      .then(all {
        staleMaskViolations' = 1,
        specTokens' = specTokens, specLogprobs' = specLogprobs, specStep' = specStep,
        specDfaState' = specDfaState, specFinished' = specFinished, specReason' = specReason,
        liveSlabs' = liveSlabs, gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invDfaDraftSoundness) and not(invAll))

  // Mutant 2: Leak rejected draft DFA state into specDfaState -> caught by invBitExactSerialParity.
  run mutant2RejectedDraftDfaLeakTest =
    initDeterministic(1, true, false, false, 0)
      .then(specCoexecWave(1, 2, 0))
      .then(all {
        specDfaState' = if (specDfaState == 1) 2 else 1,
        specTokens' = specTokens, specLogprobs' = specLogprobs, specStep' = specStep,
        specFinished' = specFinished, specReason' = specReason,
        liveSlabs' = liveSlabs, gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invBitExactSerialParity) and not(invAll))

  // Mutant 3: Emit post-stop token y_1 after STOP_TOK y_0 -> caught by invStopZeroLeak.
  run mutant3PostStopTokenLeakTest =
    initDeterministic(1, false, true, false, 0)
      .then(all {
        specTokens' = List(4, 1),
        specStep' = 2,
        specFinished' = true,
        specReason' = "stop",
        specLogprobs' = specLogprobs, specDfaState' = specDfaState,
        liveSlabs' = blocksFor(PROMPT_LEN + 2), gpuRowsDispatched' = 2,
        refTokens' = List(4), refLogprobs' = refLogprobs, refStep' = 1,
        refDfaState' = refDfaState, refFinished' = true, refReason' = "stop",
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invStopZeroLeak) and not(invAll))

  // Mutant 4: Shift SplitMix64 RNG step by (1 + w) on reject instead of committedCount -> caught by invSeedStepMonotone.
  run mutant4RngStepDriftTest =
    initDeterministic(2, false, false, false, 0)
      .then(specCoexecWave(2, 1, 2))
      .then(all {
        specStep' = specStep + 2,
        specTokens' = specTokens, specLogprobs' = specLogprobs,
        specDfaState' = specDfaState, specFinished' = specFinished, specReason' = specReason,
        liveSlabs' = liveSlabs, gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invSeedStepMonotone) and not(invAll))

  // Mutant 5: Drop calibrated logprobs on speculative pass -> caught by invLogprobsExactAlignment.
  run mutant5DroppedLogprobsTest =
    initDeterministic(1, false, false, true, 0)
      .then(specCoexecWave(1, 1, 0))
      .then(all {
        specLogprobs' = List(),
        specTokens' = specTokens, specStep' = specStep,
        specDfaState' = specDfaState, specFinished' = specFinished, specReason' = specReason,
        liveSlabs' = liveSlabs, gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invLogprobsExactAlignment) and not(invAll))

  // Mutant 6: Leak rejected COW scratch KV slab -> caught by invCowSlabConservation.
  run mutant6CowSlabLeakTest =
    initDeterministic(1, true, false, true, 0)
      .then(specCoexecWave(2, 1, 3))
      .then(all {
        liveSlabs' = liveSlabs + 1,
        specTokens' = specTokens, specLogprobs' = specLogprobs, specStep' = specStep,
        specDfaState' = specDfaState, specFinished' = specFinished, specReason' = specReason,
        gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invCowSlabConservation) and not(invAll))

  // Mutant 7: Dispatch GPU row on empty root DFA mask -> caught by invUnsatFailClosed.
  run mutant7UnsatGpuDispatchTest =
    initDeterministic(1, true, false, false, 3)
      .then(specCoexecWave(1, 1, 2))
      .then(all {
        gpuRowsDispatched' = 1,
        specTokens' = specTokens, specLogprobs' = specLogprobs, specStep' = specStep,
        specDfaState' = specDfaState, specFinished' = specFinished, specReason' = specReason,
        liveSlabs' = liveSlabs,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invUnsatFailClosed) and not(invAll))

  // Mutant 8: Dispatch DFA-illegal draft token without pruning -> caught by invDfaDraftSoundness.
  run mutant8IllegalDfaDraftDispatchTest =
    initDeterministic(1, true, false, false, 0)
      .then(all {
        illegalDfaDraftViolations' = 1,
        specTokens' = specTokens, specLogprobs' = specLogprobs, specStep' = specStep,
        specDfaState' = specDfaState, specFinished' = specFinished, specReason' = specReason,
        liveSlabs' = liveSlabs, gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = refTokens, refLogprobs' = refLogprobs, refStep' = refStep,
        refDfaState' = refDfaState, refFinished' = refFinished, refReason' = refReason,
        seed' = seed, dfaOn' = dfaOn, stopOn' = stopOn, wantLogprobs' = wantLogprobs,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      })
      .expect(not(invDfaDraftSoundness) and not(invAll))
}
