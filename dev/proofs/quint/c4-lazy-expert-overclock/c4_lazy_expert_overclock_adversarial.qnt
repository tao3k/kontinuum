// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0074 Adversarial Mutant Regression Suite (6/6 Mutants Killed)
// for `c4_lazy_expert_overclock.qnt`.

module c4_lazy_expert_overclock_adversarial {
  import c4_lazy_expert_overclock.* from "./c4_lazy_expert_overclock"

  // Mutant 1: Evict a PINNED_ACTIVE expert while a GPU wave holds an immutable pin
  action mutantEvictPinnedExpert = all {
    childAState == 3,
    childAPins > 0,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = 0,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = childAPins,
    childBPins' = childBPins,
    parentEpoch' = parentEpoch,
    childAEpoch' = childAEpoch,
    childBEpoch' = childBEpoch,
    ocAmxGib' = ocAmxGib,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = true,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Mutant 2: Unload the `suffix: #t` 5 GiB AnchorFloor spine
  action mutantEvictAnchorFloor = all {
    floorResident' = false,
    parentState' = parentState,
    childAState' = childAState,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = childAPins,
    childBPins' = childBPins,
    parentEpoch' = parentEpoch,
    childAEpoch' = childAEpoch,
    childBEpoch' = childBEpoch,
    ocAmxGib' = ocAmxGib,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = true,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Mutant 3: Stack-like unload pops shared Parent while ChildA is still resident (C4 violation)
  action mutantUnloadParentBeforeChild = all {
    parentState == 2,
    isResident(childAState),
    floorResident' = floorResident,
    parentState' = 0,
    childAState' = childAState,
    childBState' = childBState,
    parentPins' = 0,
    childAPins' = childAPins,
    childBPins' = childBPins,
    parentEpoch' = parentEpoch,
    childAEpoch' = childAEpoch,
    childBEpoch' = childBEpoch,
    ocAmxGib' = ocAmxGib,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = true,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Mutant 4: Overclock headroom allocation overflows 28 GiB usable unified RAM
  action mutantOverclockBudgetOverflow = all {
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = childAState,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = childAPins,
    childBPins' = childBPins,
    parentEpoch' = parentEpoch,
    childAEpoch' = childAEpoch,
    childBEpoch' = childBEpoch,
    ocAmxGib' = HEADROOM_CAP_GIB + 4,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = true,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Mutant 5: Off-by-one QSBR (`>=` instead of strict `>`) issues MADV_DONTNEED at retire epoch
  action mutantQsbrOffByOneReclaim = all {
    childBState == 4,
    cpuSafeEpoch == childBEpoch,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = childAState,
    childBState' = 0,
    parentPins' = parentPins,
    childAPins' = childAPins,
    childBPins' = 0,
    parentEpoch' = parentEpoch,
    childAEpoch' = childAEpoch,
    childBEpoch' = childBEpoch,
    ocAmxGib' = ocAmxGib,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = true,
    hysteresisViolated' = hysteresisViolated,
  }

  // Mutant 6: Premature thrash bypasses anti-thrashing cooldown hysteresis
  action mutantBypassHysteresis = all {
    childBState == 2,
    epochClock - childBEpoch < COOLDOWN_EPOCHS,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = childAState,
    childBState' = 4,
    parentPins' = parentPins,
    childAPins' = childAPins,
    childBPins' = 0,
    parentEpoch' = parentEpoch,
    childAEpoch' = childAEpoch,
    childBEpoch' = epochClock,
    ocAmxGib' = ocAmxGib,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = true,
  }

  run mutantEvictPinnedExpertTest =
    init.then(lazyLoadParent).then(lazyLoadChildA).then(pinChildA)
        .then(mutantEvictPinnedExpert).expect(not(invAll))

  run mutantEvictAnchorFloorTest =
    init.then(mutantEvictAnchorFloor).expect(not(invAll))

  run mutantUnloadParentBeforeChildTest =
    init.then(lazyLoadParent).then(lazyLoadChildA)
        .then(mutantUnloadParentBeforeChild).expect(not(invAll))

  run mutantOverclockBudgetOverflowTest =
    init.then(mutantOverclockBudgetOverflow).expect(not(invAll))

  run mutantQsbrOffByOneReclaimTest =
    init.then(lazyLoadParent).then(lazyLoadChildB)
        .then(advanceEpoch).then(advanceEpoch)
        .then(beginDrainChildB)
        .then(mutantQsbrOffByOneReclaim).expect(not(invAll))

  run mutantBypassHysteresisTest =
    init.then(lazyLoadParent).then(lazyLoadChildB)
        .then(mutantBypassHysteresis).expect(not(invAll))
}
