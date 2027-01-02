// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XVIII-2 (ADR-0070): Quint Apalache Formal Specification for
// Lock-Free SRFI-230 CAS 3-Tier Speculative Router-Lookahead MoE Strata Cache
// + Supervised Gerbil Actor Lane-A/Lane-B Prefetch Handoff (`moe_strata_lookahead.qnt`).

module moe_strata_lookahead {
  pure val MAX_HOT_SLOTS: int = 4
  pure val MAX_WARM_SLOTS: int = 6
  pure val EXPERT_MB: int = 32
  pure val HOT_CAP_MB: int = MAX_HOT_SLOTS * EXPERT_MB
  pure val WARM_CAP_MB: int = MAX_WARM_SLOTS * EXPERT_MB

  // Per-expert state for 8 experts (tier: 0=Cold, 1=Warm, 2=Hot; pins: SRFI-230 atomic pin count)
  var hotCount: int
  var warmCount: int
  var pinnedHot: int
  var openEpochs: int
  var useAfterEvictObserved: bool
  var budgetOverflowObserved: bool
  var lookaheadStallDominanceViolated: bool
  var casLinearizabilityViolated: bool

  action init = all {
    hotCount' = 0,
    warmCount' = 0,
    pinnedHot' = 0,
    openEpochs' = 0,
    useAfterEvictObserved' = false,
    budgetOverflowObserved' = false,
    lookaheadStallDominanceViolated' = false,
    casLinearizabilityViolated' = false,
  }

  // Action 1: MoE-Lookahead-Actor (Lane-B) pins k cold/warm experts via SRFI-230 CAS into Hot-VRAM
  action actorLookaheadPin(k: int, fromWarm: int): bool = {
    val newHot = hotCount + k
    val newWarm = warmCount - fromWarm
    val newPins = pinnedHot + k
    all {
      k >= 1,
      k <= 2,
      fromWarm >= 0,
      fromWarm <= k,
      fromWarm <= warmCount,
      newHot <= MAX_HOT_SLOTS,
      openEpochs < 4,
      hotCount' = newHot,
      warmCount' = newWarm,
      pinnedHot' = newPins,
      openEpochs' = openEpochs + 1,
      useAfterEvictObserved' = useAfterEvictObserved,
      budgetOverflowObserved' = (budgetOverflowObserved or (newHot * EXPERT_MB > HOT_CAP_MB) or (newWarm * EXPERT_MB > WARM_CAP_MB)),
      lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
      casLinearizabilityViolated' = (casLinearizabilityViolated or (newPins > newHot)),
    }
  }

  // Action 2: Wave-Dispatch-Actor (Lane-A) executes wave & verifies lookahead stall dominance + releases epoch pins
  action actorWaveCommitAndUnpin(k: int, coldMisses: int, prefetchedHits: int): bool = {
    val remainingStalls = coldMisses - prefetchedHits
    val newPins = pinnedHot - k
    all {
      openEpochs > 0,
      k >= 1,
      k <= pinnedHot,
      coldMisses >= 0,
      coldMisses <= 4,
      prefetchedHits >= 0,
      prefetchedHits <= coldMisses,
      hotCount' = hotCount,
      warmCount' = warmCount,
      pinnedHot' = newPins,
      openEpochs' = openEpochs - 1,
      useAfterEvictObserved' = useAfterEvictObserved,
      budgetOverflowObserved' = budgetOverflowObserved,
      lookaheadStallDominanceViolated' = (lookaheadStallDominanceViolated or (remainingStalls > coldMisses) or (prefetchedHits > 0 and remainingStalls >= coldMisses)),
      casLinearizabilityViolated' = (casLinearizabilityViolated or (newPins < 0)),
    }
  }

  // Action 3: Governor-Actor evicts ONE strictly unpinned Hot expert to Warm-RAM (SRFI-230 CAS pin==0 guard!)
  action governorEvictHotToWarm = {
    val newHot = hotCount - 1
    val newWarm = warmCount + 1
    all {
      hotCount > pinnedHot,
      newWarm <= MAX_WARM_SLOTS,
      hotCount' = newHot,
      warmCount' = newWarm,
      pinnedHot' = pinnedHot,
      openEpochs' = openEpochs,
      useAfterEvictObserved' = (useAfterEvictObserved or (newHot < pinnedHot)),
      budgetOverflowObserved' = (budgetOverflowObserved or (newWarm * EXPERT_MB > WARM_CAP_MB)),
      lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
      casLinearizabilityViolated' = casLinearizabilityViolated,
    }
  }

  // Action 4: Governor-Actor Tier-2 hard reclaim drops unpinned Hot & Warm to Cold-NVMe
  action governorReclaimCold = {
    val droppedHot = hotCount - pinnedHot
    all {
      hotCount' = pinnedHot,
      warmCount' = 0,
      pinnedHot' = pinnedHot,
      openEpochs' = openEpochs,
      useAfterEvictObserved' = (useAfterEvictObserved or (droppedHot < 0)),
      budgetOverflowObserved' = budgetOverflowObserved,
      lookaheadStallDominanceViolated' = lookaheadStallDominanceViolated,
      casLinearizabilityViolated' = casLinearizabilityViolated,
    }
  }

  action step = any {
    nondet k = oneOf(Set(1, 2))
    nondet fw = oneOf(Set(0, 1, 2))
    actorLookaheadPin(k, fw),
    nondet k = oneOf(Set(1, 2))
    nondet cm = oneOf(Set(0, 1, 2, 4))
    nondet ph = oneOf(Set(0, 1, 2, 4))
    actorWaveCommitAndUnpin(k, cm, ph),
    governorEvictHotToWarm,
    governorReclaimCold,
  }

  val invBudget = (hotCount * EXPERT_MB <= HOT_CAP_MB) and (warmCount * EXPERT_MB <= WARM_CAP_MB) and not(budgetOverflowObserved)
  val invNoUseAfterEvict = (pinnedHot <= hotCount) and (pinnedHot >= 0) and not(useAfterEvictObserved)
  val invLookaheadDominates = not(lookaheadStallDominanceViolated)
  val invCasLinearizable = not(casLinearizabilityViolated) and (openEpochs >= 0)

  val invAll = invBudget and invNoUseAfterEvict and invLookaheadDominates and invCasLinearizable
}
