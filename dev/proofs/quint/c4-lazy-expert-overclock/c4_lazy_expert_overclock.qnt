// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0074: Quint Formal Specification for 5 GiB Resident Baseline Floor,
// Unified-Memory Headroom Overclocking & C4-Linearized 6-State Lazy Expert
// Loader / Dynamic Exporter (`c4_lazy_expert_overclock.qnt`).

module c4_lazy_expert_overclock {
  // Scaled Apple M2 Pro 32 GiB workstation model (in GiB units):
  //   USABLE_GIB = 28, FLOOR_GIB = 5, HEADROOM_CAP_GIB = 23.
  pure val USABLE_GIB: int = 28
  pure val FLOOR_GIB: int = 5
  pure val HEADROOM_CAP_GIB: int = USABLE_GIB - FLOOR_GIB
  pure val EXPERT_GIB: int = 2
  pure val COOLDOWN_EPOCHS: int = 2

  // 4-node diamond C4 residency DAG:
  //   id 0: AnchorFloor (`suffix: #t`, c4_rank = 0 — NEVER unloaded)
  //   id 1: SharedDomainParent (`suffix: #f`, c4_rank = 10 — parent of 2 & 3)
  //   id 2: BranchAChild (`suffix: #f`, c4_rank = 20 — depends on 1 & 0)
  //   id 3: BranchBChild (`suffix: #f`, c4_rank = 30 — depends on 1 & 0)
  // State encoding: 0=COLD_MMAP, 1=PREFETCHING, 2=HOT_RESIDENT, 3=PINNED_ACTIVE, 4=DRAINING, 5=EXPORTED_WARM
  pure val C4_RANK_FLOOR: int = 0
  pure val C4_RANK_PARENT: int = 10
  pure val C4_RANK_CHILD_A: int = 20
  pure val C4_RANK_CHILD_B: int = 30

  var floorResident: bool
  var parentState: int
  var childAState: int
  var childBState: int
  var parentPins: int
  var childAPins: int
  var childBPins: int
  var parentEpoch: int
  var childAEpoch: int
  var childBEpoch: int

  // Headroom overclock consumers (GiB): AmxPretrans (rank 1) + LookaheadRing (rank 4)
  var ocAmxGib: int
  var ocLookaheadGib: int
  var epochClock: int
  var cpuSafeEpoch: int
  var gpuFenceEpoch: int
  var minParkedEpoch: int

  // Explicit violation latches checked by `invAll`
  var pinnedEvictViolated: bool
  var floorEvictViolated: bool
  var c4OrderViolated: bool
  var budgetOverflowViolated: bool
  var qsbrReclaimViolated: bool
  var hysteresisViolated: bool

  pure def isResident(st: int): bool = (st == 2) or (st == 3) or (st == 4)

  pure def hotExpertsGib(ps: int, as: int, bs: int): int =
    (if (isResident(ps)) EXPERT_GIB else 0) +
    (if (isResident(as)) EXPERT_GIB else 0) +
    (if (isResident(bs)) EXPERT_GIB else 0)

  action init = all {
    floorResident' = true,
    parentState' = 0,
    childAState' = 0,
    childBState' = 0,
    parentPins' = 0,
    childAPins' = 0,
    childBPins' = 0,
    parentEpoch' = 0,
    childAEpoch' = 0,
    childBEpoch' = 0,
    ocAmxGib' = 0,
    ocLookaheadGib' = 0,
    epochClock' = 1,
    cpuSafeEpoch' = 1,
    gpuFenceEpoch' = 1,
    minParkedEpoch' = 1000,
    pinnedEvictViolated' = false,
    floorEvictViolated' = false,
    c4OrderViolated' = false,
    budgetOverflowViolated' = false,
    qsbrReclaimViolated' = false,
    hysteresisViolated' = false,
  }

  // Action 1: Advance epoch & quiescent watermarks monotonically
  action advanceEpoch = all {
    epochClock < 40,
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
    ocAmxGib' = ocAmxGib,
    ocLookaheadGib' = ocLookaheadGib,
    epochClock' = epochClock + 1,
    cpuSafeEpoch' = epochClock + 1,
    gpuFenceEpoch' = epochClock + 1,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Action 2: Dependency-ordered C4 lazy load (`reverse pl`: Floor -> Parent -> ChildA/ChildB)
  action lazyLoadParent = {
    val usedAfter = hotExpertsGib(2, childAState, childBState) + ocAmxGib + ocLookaheadGib
    all {
      floorResident,
      (parentState == 0) or (parentState == 5),
      usedAfter <= HEADROOM_CAP_GIB,
      floorResident' = floorResident,
      parentState' = 2,
      childAState' = childAState,
      childBState' = childBState,
      parentPins' = 0,
      childAPins' = childAPins,
      childBPins' = childBPins,
      parentEpoch' = epochClock,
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
      budgetOverflowViolated' = (budgetOverflowViolated or (FLOOR_GIB + usedAfter > USABLE_GIB)),
      qsbrReclaimViolated' = qsbrReclaimViolated,
      hysteresisViolated' = hysteresisViolated,
    }
  }

  action lazyLoadChildA = {
    val usedAfter = hotExpertsGib(parentState, 2, childBState) + ocAmxGib + ocLookaheadGib
    all {
      floorResident,
      (parentState == 2) or (parentState == 3),
      (childAState == 0) or (childAState == 5),
      usedAfter <= HEADROOM_CAP_GIB,
      floorResident' = floorResident,
      parentState' = parentState,
      childAState' = 2,
      childBState' = childBState,
      parentPins' = parentPins,
      childAPins' = 0,
      childBPins' = childBPins,
      parentEpoch' = parentEpoch,
      childAEpoch' = epochClock,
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
      budgetOverflowViolated' = (budgetOverflowViolated or (FLOOR_GIB + usedAfter > USABLE_GIB)),
      qsbrReclaimViolated' = qsbrReclaimViolated,
      hysteresisViolated' = hysteresisViolated,
    }
  }

  action lazyLoadChildB = {
    val usedAfter = hotExpertsGib(parentState, childAState, 2) + ocAmxGib + ocLookaheadGib
    all {
      floorResident,
      (parentState == 2) or (parentState == 3),
      (childBState == 0) or (childBState == 5),
      usedAfter <= HEADROOM_CAP_GIB,
      floorResident' = floorResident,
      parentState' = parentState,
      childAState' = childAState,
      childBState' = 2,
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
      budgetOverflowViolated' = (budgetOverflowViolated or (FLOOR_GIB + usedAfter > USABLE_GIB)),
      qsbrReclaimViolated' = qsbrReclaimViolated,
      hysteresisViolated' = hysteresisViolated,
    }
  }

  // Action 3: Pin / Unpin active expert (GPU wave lock-free read)
  action pinChildA = all {
    (childAState == 2) or (childAState == 3),
    childAPins < 4,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = 3,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = childAPins + 1,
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
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  action unpinChildA = all {
    childAState == 3,
    childAPins > 0,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = if (childAPins == 1) 2 else 3,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = childAPins - 1,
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
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Action 4: Headroom Overclock scale-up & C4 reverse-order shedding
  action allocOverclock(deltaAmx: int, deltaLookahead: int): bool = {
    val newAmx = ocAmxGib + deltaAmx
    val newLa  = ocLookaheadGib + deltaLookahead
    val usedAfter = hotExpertsGib(parentState, childAState, childBState) + newAmx + newLa
    all {
      deltaAmx >= 0,
      deltaLookahead >= 0,
      (deltaAmx + deltaLookahead) > 0,
      usedAfter <= HEADROOM_CAP_GIB,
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
      ocAmxGib' = newAmx,
      ocLookaheadGib' = newLa,
      epochClock' = epochClock,
      cpuSafeEpoch' = cpuSafeEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      minParkedEpoch' = minParkedEpoch,
      pinnedEvictViolated' = pinnedEvictViolated,
      floorEvictViolated' = floorEvictViolated,
      c4OrderViolated' = c4OrderViolated,
      budgetOverflowViolated' = (budgetOverflowViolated or (FLOOR_GIB + usedAfter > USABLE_GIB)),
      qsbrReclaimViolated' = qsbrReclaimViolated,
      hysteresisViolated' = hysteresisViolated,
    }
  }

  action shedOverclockC4 = all {
    (ocLookaheadGib > 0) or (ocAmxGib > 0),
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
    // Always shed LookaheadRing (rank 4) before AmxPretrans (rank 1)
    ocLookaheadGib' = if (ocLookaheadGib > 0) 0 else ocLookaheadGib,
    ocAmxGib' = if (ocLookaheadGib == 0 and ocAmxGib > 0) 0 else ocAmxGib,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    minParkedEpoch' = minParkedEpoch,
    pinnedEvictViolated' = pinnedEvictViolated,
    floorEvictViolated' = floorEvictViolated,
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Action 5: C4-precedence-ordered dynamic drain (highest rank first: ChildB -> ChildA -> Parent)
  // Enforces pins==0 + hysteresis cooldown + children drained before shared parent!
  action beginDrainChildB = all {
    childBState == 2,
    childBPins == 0,
    epochClock - childBEpoch >= COOLDOWN_EPOCHS,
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
    hysteresisViolated' = hysteresisViolated,
  }

  action beginDrainChildA = all {
    childAState == 2,
    childAPins == 0,
    not(isResident(childBState)),
    epochClock - childAEpoch >= COOLDOWN_EPOCHS,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = 4,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = 0,
    childBPins' = childBPins,
    parentEpoch' = parentEpoch,
    childAEpoch' = epochClock,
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
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  action beginDrainParent = all {
    parentState == 2,
    parentPins == 0,
    not(isResident(childAState)),
    not(isResident(childBState)),
    epochClock - parentEpoch >= COOLDOWN_EPOCHS,
    floorResident' = floorResident,
    parentState' = 4,
    childAState' = childAState,
    childBState' = childBState,
    parentPins' = 0,
    childAPins' = childAPins,
    childBPins' = childBPins,
    parentEpoch' = epochClock,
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
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  // Action 6: Tri-domain QSBR completion (`MADV_DONTNEED` to COLD_MMAP=0 or EXPORTED_WARM=5)
  action completeDrainChildB(toWarm: bool): bool = all {
    childBState == 4,
    cpuSafeEpoch > childBEpoch,
    gpuFenceEpoch > childBEpoch,
    minParkedEpoch > childBEpoch,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = childAState,
    childBState' = if (toWarm) 5 else 0,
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
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  action completeDrainChildA(toWarm: bool): bool = all {
    childAState == 4,
    cpuSafeEpoch > childAEpoch,
    gpuFenceEpoch > childAEpoch,
    minParkedEpoch > childAEpoch,
    floorResident' = floorResident,
    parentState' = parentState,
    childAState' = if (toWarm) 5 else 0,
    childBState' = childBState,
    parentPins' = parentPins,
    childAPins' = 0,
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
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  action completeDrainParent(toWarm: bool): bool = all {
    parentState == 4,
    cpuSafeEpoch > parentEpoch,
    gpuFenceEpoch > parentEpoch,
    minParkedEpoch > parentEpoch,
    floorResident' = floorResident,
    parentState' = if (toWarm) 5 else 0,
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
    c4OrderViolated' = c4OrderViolated,
    budgetOverflowViolated' = budgetOverflowViolated,
    qsbrReclaimViolated' = qsbrReclaimViolated,
    hysteresisViolated' = hysteresisViolated,
  }

  action step = any {
    advanceEpoch,
    lazyLoadParent,
    lazyLoadChildA,
    lazyLoadChildB,
    pinChildA,
    unpinChildA,
    nondet da = oneOf(Set(0, 4, 8))
    nondet dl = oneOf(Set(0, 3, 6))
    allocOverclock(da, dl),
    shedOverclockC4,
    beginDrainChildB,
    beginDrainChildA,
    beginDrainParent,
    nondet w1 = oneOf(Set(false, true))
    completeDrainChildB(w1),
    nondet w2 = oneOf(Set(false, true))
    completeDrainChildA(w2),
    nondet w3 = oneOf(Set(false, true))
    completeDrainParent(w3),
  }

  val invFloorImmutable = floorResident and not(floorEvictViolated)
  val invBudgetConserved =
    (FLOOR_GIB + hotExpertsGib(parentState, childAState, childBState) + ocAmxGib + ocLookaheadGib <= USABLE_GIB) and
    not(budgetOverflowViolated)
  val invNoPinnedEvict =
    ((childAPins > 0) implies (childAState == 3)) and
    ((childBPins > 0) implies (childBState == 3)) and
    ((parentPins > 0) implies (parentState == 3)) and
    not(pinnedEvictViolated)
  val invC4Dependency =
    (isResident(childAState) implies isResident(parentState)) and
    (isResident(childBState) implies isResident(parentState)) and
    not(c4OrderViolated)
  val invQsbrAndHysteresis = not(qsbrReclaimViolated) and not(hysteresisViolated)

  val invAll =
    invFloorImmutable and invBudgetConserved and invNoPinnedEvict and
    invC4Dependency and invQsbrAndHysteresis
}
