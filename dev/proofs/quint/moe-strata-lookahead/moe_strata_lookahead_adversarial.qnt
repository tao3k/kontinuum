// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `moe_strata_lookahead.qnt` (Stage XVIII-2).

module moe_strata_lookahead_adversarial {
  import moe_strata_lookahead.* from "./moe_strata_lookahead"

  // Mutant 1: Evict a Hot expert that is still SRFI-230 pinned by an active GPU wave
  action mutantEvictPinnedExpert = all {
    hotCount' = pinnedHot - 1,
    warmCount' = warmCount + 1,
    pinnedHot' = pinnedHot,
    openEpochs' = openEpochs,
    useAfterEvictObserved' = true,
    budgetOverflowObserved' = budgetOverflowObserved,
    lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
    casLinearizabilityViolated' = casLinearizabilityViolated,
  }

  // Mutant 2: Promote past Hot-VRAM byte budget cap
  action mutantHotBudgetOverflow = all {
    hotCount' = MAX_HOT_SLOTS + 1,
    warmCount' = warmCount,
    pinnedHot' = pinnedHot,
    openEpochs' = openEpochs,
    useAfterEvictObserved' = useAfterEvictObserved,
    budgetOverflowObserved' = true,
    lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
    casLinearizabilityViolated' = casLinearizabilityViolated,
  }

  // Mutant 3: Demote past Warm-RAM byte budget cap
  action mutantWarmBudgetOverflow = all {
    hotCount' = hotCount,
    warmCount' = MAX_WARM_SLOTS + 1,
    pinnedHot' = pinnedHot,
    openEpochs' = openEpochs,
    useAfterEvictObserved' = useAfterEvictObserved,
    budgetOverflowObserved' = true,
    lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
    casLinearizabilityViolated' = casLinearizabilityViolated,
  }

  // Mutant 4: SRFI-230 double-unpin drives atomic pin count negative
  action mutantDoubleUnpinUnderflow = all {
    hotCount' = hotCount,
    warmCount' = warmCount,
    pinnedHot' = -1,
    openEpochs' = openEpochs,
    useAfterEvictObserved' = useAfterEvictObserved,
    budgetOverflowObserved' = budgetOverflowObserved,
    lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
    casLinearizabilityViolated' = true,
  }

  // Mutant 5: Lookahead prefetch fails to reduce cold stalls when hits > 0
  action mutantLookaheadStallRegression = all {
    hotCount' = hotCount,
    warmCount' = warmCount,
    pinnedHot' = pinnedHot,
    openEpochs' = openEpochs,
    useAfterEvictObserved' = useAfterEvictObserved,
    budgetOverflowObserved' = budgetOverflowObserved,
    lookaheadStallDominanceViolated' = true,
    casLinearizabilityViolated' = casLinearizabilityViolated,
  }

  run mutantEvictPinnedExpertTest =
    init.then(actorLookaheadPin(2, 0)).then(mutantEvictPinnedExpert).expect(not(invAll))

  run mutantHotBudgetOverflowTest =
    init.then(mutantHotBudgetOverflow).expect(not(invAll))

  run mutantWarmBudgetOverflowTest =
    init.then(mutantWarmBudgetOverflow).expect(not(invAll))

  run mutantDoubleUnpinUnderflowTest =
    init.then(mutantDoubleUnpinUnderflow).expect(not(invAll))

  run mutantLookaheadStallRegressionTest =
    init.then(actorLookaheadPin(1, 0)).then(mutantLookaheadStallRegression).expect(not(invAll))
}
