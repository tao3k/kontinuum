// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Negative-Control Suite for Quint Spec #24
// (`multi_choice_cow_fanout.qnt`): proves each safety invariant catches a
// distinct concrete regression bug (7 adversarial mutants + 2 positive tests).

module multi_choice_cow_fanout_adversarial {
  import multi_choice_cow_fanout.* from "./multi_choice_cow_fanout"

  // Positive 1: Full N=4 COW fan-out + independent decode + single-prompt billing.
  run positiveFullFourChoiceLifecycleTest =
    init
      .then(leaderPrefillComplete)
      .then(siblingForkPrefix(1))
      .then(siblingForkPrefix(2))
      .then(siblingForkPrefix(3))
      .then(choiceDecodeStep(0, 4, true, 100))
      .then(choiceEarlyStop(0))
      .then(choiceDecodeStep(1, 5, true, -50))
      .then(choiceEarlyStop(1))
      .then(choiceEarlyStop(2))
      .then(choiceEarlyStop(3))
      .then(parentComplete)
      .expect(invAll and parentStatus == "done" and liveSlabCount(slabRef) == 0)

  // Positive 2: Mid-fan-out OOM with 1 forked sibling & 2 pending + pinned snapshot drains cleanly.
  run positiveMidFanoutOomDrainTest =
    init
      .then(leaderPrefillComplete)
      .then(siblingForkPrefix(1))
      .then(choiceDecodeStep(0, 4, true, 0))
      .then(parentFaultDrain("oom"))
      .expect(invAll and parentStatus == "oom" and liveSlabCount(slabRef) == 0)

  // Mutant 1: Eager prompt duplication allocates decode slab 4 as prompt copy -> invZeroCopyPromptSharing fails.
  run mutant1EagerPromptDupTest =
    init
      .then(leaderPrefillComplete)
      .then(all {
        choicePromptSlabs' = choicePromptSlabs.set(1, Set(4, 5, 6)),
        choiceState' = choiceState.set(1, "decoding"),
        slabRef' = slabRef.set(4, 1).set(5, 1).set(6, 1),
        parentStatus' = parentStatus, fanoutSnapshotPinned' = fanoutSnapshotPinned,
        unforkedCount' = 2, choiceDecodeSlabs' = choiceDecodeSlabs,
        choiceTokens' = choiceTokens, choiceSeed' = choiceSeed,
        promptTokensBilled' = promptTokensBilled,
        dfaMaskBypassViolations' = dfaMaskBypassViolations,
        emittedIndices' = emittedIndices,
      })
      .expect(not(invZeroCopyPromptSharing) and not(invAll))

  // Mutant 2: Forget to unpin fanout snapshot on OOM drain -> invTerminalZeroLeak fails.
  run mutant2LeakedFanoutSnapshotOnOomTest =
    init
      .then(leaderPrefillComplete)
      .then(siblingForkPrefix(1))
      .then(all {
        parentStatus' = "oom",
        fanoutSnapshotPinned' = true,
        unforkedCount' = 0,
        choiceState' = CHOICES.mapBy(_ => "oom"),
        choicePromptSlabs' = CHOICES.mapBy(_ => Set()),
        choiceDecodeSlabs' = CHOICES.mapBy(_ => Set()),
        choiceTokens' = choiceTokens, choiceSeed' = choiceSeed,
        slabRef' = ALL_SLABS.mapBy(b => if (b.in(PROMPT_SLABS)) 1 else 0),
        promptTokensBilled' = 0,
        dfaMaskBypassViolations' = 0,
        emittedIndices' = emittedIndices,
      })
      .expect(not(invTerminalZeroLeak) and not(invAll))

  // Mutant 3: Refcount drift (forget decrement on early stop) -> invExactSlabRefConservation fails.
  run mutant3SlabRefcountDriftTest =
    init
      .then(leaderPrefillComplete)
      .then(siblingForkPrefix(1))
      .then(all {
        choiceState' = choiceState.set(1, "done"),
        choicePromptSlabs' = choicePromptSlabs.set(1, Set()),
        slabRef' = slabRef, // BUG: failed to decrement prompt slab refcounts
        parentStatus' = parentStatus, fanoutSnapshotPinned' = fanoutSnapshotPinned,
        unforkedCount' = unforkedCount, choiceDecodeSlabs' = choiceDecodeSlabs,
        choiceTokens' = choiceTokens, choiceSeed' = choiceSeed,
        promptTokensBilled' = promptTokensBilled,
        dfaMaskBypassViolations' = dfaMaskBypassViolations,
        emittedIndices' = emittedIndices.union(Set(1)),
      })
      .expect(not(invExactSlabRefConservation) and not(invAll))

  // Mutant 4: Duplicate sub-seed between choice 0 and choice 1 -> invSubSeedBijectionAndCompat fails.
  run mutant4DuplicateChoiceSeedTest =
    init
      .then(all {
        choiceSeed' = choiceSeed.set(1, BASE_SEED),
        parentStatus' = parentStatus, fanoutSnapshotPinned' = fanoutSnapshotPinned,
        unforkedCount' = unforkedCount, choiceState' = choiceState,
        choicePromptSlabs' = choicePromptSlabs, choiceDecodeSlabs' = choiceDecodeSlabs,
        choiceTokens' = choiceTokens, slabRef' = slabRef,
        promptTokensBilled' = promptTokensBilled,
        dfaMaskBypassViolations' = dfaMaskBypassViolations,
        emittedIndices' = emittedIndices,
      })
      .expect(not(invSubSeedBijectionAndCompat) and not(invAll))

  // Mutant 5: +100 logit_bias overrides forbidden Byte-DFA token -> invDfaDominatesLogitBias fails.
  run mutant5LogitBiasBypassesDfaTest =
    init
      .then(leaderPrefillComplete)
      .then(all {
        dfaMaskBypassViolations' = 1,
        parentStatus' = parentStatus, fanoutSnapshotPinned' = fanoutSnapshotPinned,
        unforkedCount' = unforkedCount, choiceState' = choiceState,
        choicePromptSlabs' = choicePromptSlabs, choiceDecodeSlabs' = choiceDecodeSlabs,
        choiceTokens' = choiceTokens, choiceSeed' = choiceSeed, slabRef' = slabRef,
        promptTokensBilled' = promptTokensBilled, emittedIndices' = emittedIndices,
      })
      .expect(not(invDfaDominatesLogitBias) and not(invAll))

  // Mutant 6: Parent cancels but leaves pending sibling orphaned -> invNoOrphanedSiblings fails.
  run mutant6OrphanedPendingSiblingTest =
    init
      .then(all {
        parentStatus' = "cancelled",
        choiceState' = choiceState.set(0, "cancelled"), // siblings 1..3 left "pending"
        choicePromptSlabs' = CHOICES.mapBy(_ => Set()),
        choiceDecodeSlabs' = CHOICES.mapBy(_ => Set()),
        slabRef' = ALL_SLABS.mapBy(_ => 0),
        fanoutSnapshotPinned' = false, unforkedCount' = 3,
        choiceTokens' = choiceTokens, choiceSeed' = choiceSeed,
        promptTokensBilled' = 0, dfaMaskBypassViolations' = 0,
        emittedIndices' = emittedIndices,
      })
      .expect(not(invNoOrphanedSiblings) and not(invAll))

  // Mutant 7: Double-bill prompt_tokens as N * PROMPT_BLOCKS or drop choice 3 -> billing/coverage fails.
  run mutant7PromptOverbillingAndMissingIndexTest =
    init
      .then(leaderPrefillComplete)
      .then(siblingForkPrefix(1))
      .then(siblingForkPrefix(2))
      .then(siblingForkPrefix(3))
      .then(choiceEarlyStop(0))
      .then(choiceEarlyStop(1))
      .then(choiceEarlyStop(2))
      .then(choiceEarlyStop(3))
      .then(all {
        parentStatus' = "done",
        promptTokensBilled' = 4 * PROMPT_BLOCKS,
        emittedIndices' = Set(0, 1, 2),
        fanoutSnapshotPinned' = false, unforkedCount' = 0,
        choiceState' = choiceState, choicePromptSlabs' = choicePromptSlabs,
        choiceDecodeSlabs' = choiceDecodeSlabs, choiceTokens' = choiceTokens,
        choiceSeed' = choiceSeed, slabRef' = slabRef,
        dfaMaskBypassViolations' = 0,
      })
      .expect(not(invUsageSinglePromptCount) and not(invCompleteIndexCoverage) and not(invAll))
}
