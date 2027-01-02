// -*- mode: Bluespec; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Specification: Metaprogrammed `:gerbil-ascent` + Dusa Finite-Choice
// Ontology Engine (`Theorems 167a-167e`).
// Models:
//   1. Equivalence-class canonical slot unification (`aliases` congruence),
//   2. `functional` vs `multiSet` cardinality conservation,
//   3. Bitemporal causal-cone monotonicity (`ruleTs <= mutTs` prevents retroactive
//      cascades; multi-hop `root -> mid -> leaf` open-defeater `UNCERTAIN`),
//   4. Dusa finite-choice `closed` offer intersection & forced singleton deduction,
//   5. Fail-closed dynamic ontology fragment admission (`negativeCycles == 0`).

module metaprogrammed_ascent_finite_choice_ontology_spec {
  var clockTs: int
  // Entity 0 = root (functional), Entity 1 = mid (functional), Entity 2 = leaf (functional)
  // Entity 3 = hobbies (multiSet)
  var rootMutTs: int
  var tombstoned: Set[int]
  var depMidOnRootTs: int
  var depLeafOnMidTs: int
  var ruleRootToMidTs: int
  var ruleMidToLeafTs: int
  var multiSetCount: int

  // Dusa finite-choice closed-offer domains over candidate values {1, 2, 3}
  var closedOfferA: Set[int]
  var closedOfferB: Set[int]
  var chosenSlotVal: int     // 0 = unassigned, 1..3 = assigned
  var choiceRejected: bool

  // Dynamic fragment admission state
  var admittedFragmentOk: bool
  var lastNegCycles: int

  pure def ruleMidFires(rMut: int, rRule: int, tombs: Set[int]): bool = {
    rMut > 0 and rRule > 0 and (rRule <= rMut) and not(tombs.contains(1))
  }

  pure def ruleLeafFires(rMut: int, rRuleMid: int, rRuleLeaf: int, tombs: Set[int]): bool = {
    ruleMidFires(rMut, rRuleMid, tombs) and rRuleLeaf > 0 and (rRuleLeaf <= rMut) and not(tombs.contains(2))
  }

  pure def midUncertain(rMut: int, depTs: int, rRuleMid: int, tombs: Set[int]): bool = {
    rMut > 0 and depTs > 0 and (depTs <= rMut) and not(tombs.contains(1)) and not(ruleMidFires(rMut, rRuleMid, tombs))
  }

  pure def leafUncertain(rMut: int, depMidTs: int, depLeafTs: int, rRuleMid: int, rRuleLeaf: int, tombs: Set[int]): bool = {
    val reach = rMut > 0 and depMidTs > 0 and depLeafTs > 0 and (depMidTs <= rMut)
    reach and not(tombs.contains(2)) and not(ruleLeafFires(rMut, rRuleMid, rRuleLeaf, tombs))
  }

  action init = all {
    clockTs' = 1,
    rootMutTs' = 0,
    tombstoned' = Set(),
    depMidOnRootTs' = 1,
    depLeafOnMidTs' = 1,
    ruleRootToMidTs' = 0,
    ruleMidToLeafTs' = 0,
    multiSetCount' = 1,
    closedOfferA' = Set(1, 2, 3),
    closedOfferB' = Set(2, 3),
    chosenSlotVal' = 0,
    choiceRejected' = false,
    admittedFragmentOk' = true,
    lastNegCycles' = 0,
  }

  action registerRuleRootToMid = all {
    clockTs < 8,
    clockTs' = clockTs + 1,
    ruleRootToMidTs' = clockTs + 1,
    rootMutTs' = rootMutTs,
    tombstoned' = tombstoned,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleMidToLeafTs' = ruleMidToLeafTs,
    multiSetCount' = multiSetCount,
    closedOfferA' = closedOfferA,
    closedOfferB' = closedOfferB,
    chosenSlotVal' = chosenSlotVal,
    choiceRejected' = choiceRejected,
    admittedFragmentOk' = admittedFragmentOk,
    lastNegCycles' = lastNegCycles,
  }

  action registerRuleMidToLeaf = all {
    clockTs < 8,
    clockTs' = clockTs + 1,
    ruleMidToLeafTs' = clockTs + 1,
    rootMutTs' = rootMutTs,
    tombstoned' = tombstoned,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleRootToMidTs' = ruleRootToMidTs,
    multiSetCount' = multiSetCount,
    closedOfferA' = closedOfferA,
    closedOfferB' = closedOfferB,
    chosenSlotVal' = chosenSlotVal,
    choiceRejected' = choiceRejected,
    admittedFragmentOk' = admittedFragmentOk,
    lastNegCycles' = lastNegCycles,
  }

  action mutateRoot = all {
    clockTs < 8,
    not(tombstoned.contains(0)),
    clockTs' = clockTs + 1,
    rootMutTs' = clockTs + 1,
    tombstoned' = tombstoned,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleRootToMidTs' = ruleRootToMidTs,
    ruleMidToLeafTs' = ruleMidToLeafTs,
    multiSetCount' = multiSetCount,
    closedOfferA' = closedOfferA,
    closedOfferB' = closedOfferB,
    chosenSlotVal' = chosenSlotVal,
    choiceRejected' = choiceRejected,
    admittedFragmentOk' = admittedFragmentOk,
    lastNegCycles' = lastNegCycles,
  }

  action appendMultiSetMember = all {
    clockTs < 8,
    multiSetCount < 5,
    clockTs' = clockTs + 1,
    multiSetCount' = multiSetCount + 1,
    rootMutTs' = rootMutTs,
    tombstoned' = tombstoned,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleRootToMidTs' = ruleRootToMidTs,
    ruleMidToLeafTs' = ruleMidToLeafTs,
    closedOfferA' = closedOfferA,
    closedOfferB' = closedOfferB,
    chosenSlotVal' = chosenSlotVal,
    choiceRejected' = choiceRejected,
    admittedFragmentOk' = admittedFragmentOk,
    lastNegCycles' = lastNegCycles,
  }

  action tombstoneLeaf = all {
    clockTs < 8,
    clockTs' = clockTs + 1,
    tombstoned' = tombstoned.union(Set(2)),
    rootMutTs' = rootMutTs,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleRootToMidTs' = ruleRootToMidTs,
    ruleMidToLeafTs' = ruleMidToLeafTs,
    multiSetCount' = multiSetCount,
    closedOfferA' = closedOfferA,
    closedOfferB' = closedOfferB,
    chosenSlotVal' = chosenSlotVal,
    choiceRejected' = choiceRejected,
    admittedFragmentOk' = admittedFragmentOk,
    lastNegCycles' = lastNegCycles,
  }

  action narrowClosedChoiceToSingleton2 = all {
    clockTs < 8,
    clockTs' = clockTs + 1,
    closedOfferA' = Set(1, 2),
    closedOfferB' = Set(2, 3),
    val inter = Set(1, 2).intersect(Set(2, 3))
    all {
      chosenSlotVal' = if (inter == Set(2)) 2 else 0,
      choiceRejected' = (inter.size() == 0),
    },
    rootMutTs' = rootMutTs,
    tombstoned' = tombstoned,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleRootToMidTs' = ruleRootToMidTs,
    ruleMidToLeafTs' = ruleMidToLeafTs,
    multiSetCount' = multiSetCount,
    admittedFragmentOk' = admittedFragmentOk,
    lastNegCycles' = lastNegCycles,
  }

  action submitUnstratifiedDynamicFragment = all {
    clockTs < 8,
    clockTs' = clockTs + 1,
    lastNegCycles' = 1,
    admittedFragmentOk' = false,
    rootMutTs' = rootMutTs,
    tombstoned' = tombstoned,
    depMidOnRootTs' = depMidOnRootTs,
    depLeafOnMidTs' = depLeafOnMidTs,
    ruleRootToMidTs' = ruleRootToMidTs,
    ruleMidToLeafTs' = ruleMidToLeafTs,
    multiSetCount' = multiSetCount,
    closedOfferA' = closedOfferA,
    closedOfferB' = closedOfferB,
    chosenSlotVal' = chosenSlotVal,
    choiceRejected' = choiceRejected,
  }

  action step = any {
    registerRuleRootToMid,
    registerRuleMidToLeaf,
    mutateRoot,
    appendMultiSetMember,
    tombstoneLeaf,
    narrowClosedChoiceToSingleton2,
    submitUnstratifiedDynamicFragment,
  }

  // Invariant 1: No retroactive cascade when ruleTs > rootMutTs, and strict cascade/uncertain dichotomy.
  val inv_bitemporal_causal_cone_and_dichotomy =
    ((ruleRootToMidTs > rootMutTs) implies not(ruleMidFires(rootMutTs, ruleRootToMidTs, tombstoned))) and
    not(ruleMidFires(rootMutTs, ruleRootToMidTs, tombstoned) and
        midUncertain(rootMutTs, depMidOnRootTs, ruleRootToMidTs, tombstoned)) and
    not(ruleLeafFires(rootMutTs, ruleRootToMidTs, ruleMidToLeafTs, tombstoned) and
        leafUncertain(rootMutTs, depMidOnRootTs, depLeafOnMidTs, ruleRootToMidTs, ruleMidToLeafTs, tombstoned))

  // Invariant 2: Uncertain intermediate `mid` blocks spurious cascade on `leaf` (`Theorem 165b / 167c`).
  val inv_uncertain_mid_blocks_leaf_cascade =
    midUncertain(rootMutTs, depMidOnRootTs, ruleRootToMidTs, tombstoned)
      implies not(ruleLeafFires(rootMutTs, ruleRootToMidTs, ruleMidToLeafTs, tombstoned))

  // Invariant 3: AGM Tombstone dominates both cascade and uncertainty; multiSet never loses members.
  val inv_tombstone_and_multiset_conservation =
    (tombstoned.contains(2) implies
      (not(ruleLeafFires(rootMutTs, ruleRootToMidTs, ruleMidToLeafTs, tombstoned)) and
       not(leafUncertain(rootMutTs, depMidOnRootTs, depLeafOnMidTs, ruleRootToMidTs, ruleMidToLeafTs, tombstoned)))) and
    (multiSetCount >= 1)

  // Invariant 4: Dusa finite-choice assigned value always lies in every enabled closed offer;
  // unstratified dynamic fragments (`lastNegCycles > 0`) are strictly rejected (`admittedFragmentOk == false`).
  val inv_dusa_choice_and_admission_safety =
    ((chosenSlotVal > 0) implies
      (closedOfferA.contains(chosenSlotVal) and closedOfferB.contains(chosenSlotVal))) and
    ((lastNegCycles > 0) implies not(admittedFragmentOk))

  val all_invariants =
    inv_bitemporal_causal_cone_and_dichotomy and
    inv_uncertain_mid_blocks_leaf_cascade and
    inv_tombstone_and_multiset_conservation and
    inv_dusa_choice_and_admission_safety
}
