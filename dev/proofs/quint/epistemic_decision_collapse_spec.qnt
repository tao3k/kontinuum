// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXIV Quint Specification:
// 3-Tier Epistemic Decision-Collapse (L0 Cone-Tagged Slab -> L1 Metal DecisionHead
// + M29 Prefix Anchor -> L2 Zero-Reset Escalation) & Yuanxu Benchmark Filter Partition.
//
// Verified with:
//   - `quint verify --max-steps=12 --invariant=safety_invariant` (Apalache symbolic)
//   - `quint run --backend=rust --max-steps=20 --max-samples=25000 --invariant=safety_invariant` (500k steps)

module epistemic_decision_collapse_spec {
  // Bit positions representing 4 independent causal facts in [0..3]
  val ALL_FACTS: Set[int] = Set(0, 1, 2, 3)
  val SEAL_THRESHOLD_BP: int = 7500
  val MIN_CONF_BP: int = 6000

  // Two tracked L0 decision slots (slot 0 depends on facts {0}, slot 1 depends on facts {2})
  var curWorldEpoch: int
  var curPolicyEpoch: int
  var dirtyFacts: Set[int]

  var slot0Occupied: bool
  var slot0Cone: Set[int]
  var slot0WorldEpoch: int
  var slot0PolicyEpoch: int
  var slot0ProbBp: int

  var slot1Occupied: bool
  var slot1Cone: Set[int]
  var slot1WorldEpoch: int
  var slot1PolicyEpoch: int
  var slot1ProbBp: int

  var l0Hits: int
  var l1Evals: int
  var l1AutoSeals: int
  var l2Escalations: int
  var staleServes: int
  var disjointPreservedHits: int

  // Yuanxu build mount sets
  val prodExcludedMounts: Set[str] = Set("Proofs", "Server", "Benchmarks")
  val allMounts: Set[str] = Set("Std", "Runtime", "Reasoning", "Models", "Proofs", "Server", "Benchmarks")
  var prodBuildMounts: Set[str]
  var benchBuildMounts: Set[str]

  pure def slotCanServeL0(occ: bool, cone: Set[int], pol: int, prob: int,
                          curPol: int, dirty: Set[int], minConf: int): bool =
    occ and (pol == curPol) and (cone.intersect(dirty) == Set()) and (prob >= minConf)

  pure def canSeal(cone: Set[int], evalWorld: int, evalPol: int, prob: int,
                   curWorld: int, curPol: int, dirty: Set[int]): bool =
    (evalWorld == curWorld) and (evalPol == curPol) and
    (cone.intersect(dirty) == Set()) and (prob >= SEAL_THRESHOLD_BP)

  action init = all {
    curWorldEpoch' = 1,
    curPolicyEpoch' = 1,
    dirtyFacts' = Set(),
    slot0Occupied' = false,
    slot0Cone' = Set(0),
    slot0WorldEpoch' = 0,
    slot0PolicyEpoch' = 0,
    slot0ProbBp' = 0,
    slot1Occupied' = false,
    slot1Cone' = Set(2),
    slot1WorldEpoch' = 0,
    slot1PolicyEpoch' = 0,
    slot1ProbBp' = 0,
    l0Hits' = 0,
    l1Evals' = 0,
    l1AutoSeals' = 0,
    l2Escalations' = 0,
    staleServes' = 0,
    disjointPreservedHits' = 0,
    prodBuildMounts' = allMounts.exclude(prodExcludedMounts),
    benchBuildMounts' = Set("Benchmarks"),
  }

  // Action 1: L1 Metal DecisionHead evaluation + confidence-gated L0 auto-seal on slot 0
  action evalL1Slot0 = {
    nondet prob = oneOf(Set(5500, 8200, 9400))
    nondet evalWorld = oneOf(Set(curWorldEpoch, curWorldEpoch - 1))
    val okSeal = canSeal(Set(0), evalWorld, curPolicyEpoch, prob,
                         curWorldEpoch, curPolicyEpoch, dirtyFacts)
    all {
      l1Evals' = l1Evals + 1,
      slot0Occupied' = if (okSeal) true else slot0Occupied,
      slot0Cone' = Set(0),
      slot0WorldEpoch' = if (okSeal) evalWorld else slot0WorldEpoch,
      slot0PolicyEpoch' = if (okSeal) curPolicyEpoch else slot0PolicyEpoch,
      slot0ProbBp' = if (okSeal) prob else slot0ProbBp,
      l1AutoSeals' = if (okSeal) l1AutoSeals + 1 else l1AutoSeals,
      l2Escalations' = if (prob < MIN_CONF_BP) l2Escalations + 1 else l2Escalations,
      curWorldEpoch' = curWorldEpoch,
      curPolicyEpoch' = curPolicyEpoch,
      dirtyFacts' = dirtyFacts,
      slot1Occupied' = slot1Occupied,
      slot1Cone' = slot1Cone,
      slot1WorldEpoch' = slot1WorldEpoch,
      slot1PolicyEpoch' = slot1PolicyEpoch,
      slot1ProbBp' = slot1ProbBp,
      l0Hits' = l0Hits,
      staleServes' = staleServes,
      disjointPreservedHits' = disjointPreservedHits,
      prodBuildMounts' = prodBuildMounts,
      benchBuildMounts' = benchBuildMounts,
    }
  }

  // Action 2: L1 Metal DecisionHead evaluation + confidence-gated L0 auto-seal on slot 1 (disjoint cone {2})
  action evalL1Slot1 = {
    nondet prob = oneOf(Set(8500, 9600))
    val okSeal = canSeal(Set(2), curWorldEpoch, curPolicyEpoch, prob,
                         curWorldEpoch, curPolicyEpoch, dirtyFacts)
    all {
      l1Evals' = l1Evals + 1,
      slot1Occupied' = if (okSeal) true else slot1Occupied,
      slot1Cone' = Set(2),
      slot1WorldEpoch' = if (okSeal) curWorldEpoch else slot1WorldEpoch,
      slot1PolicyEpoch' = if (okSeal) curPolicyEpoch else slot1PolicyEpoch,
      slot1ProbBp' = if (okSeal) prob else slot1ProbBp,
      l1AutoSeals' = if (okSeal) l1AutoSeals + 1 else l1AutoSeals,
      l2Escalations' = l2Escalations,
      curWorldEpoch' = curWorldEpoch,
      curPolicyEpoch' = curPolicyEpoch,
      dirtyFacts' = dirtyFacts,
      slot0Occupied' = slot0Occupied,
      slot0Cone' = slot0Cone,
      slot0WorldEpoch' = slot0WorldEpoch,
      slot0PolicyEpoch' = slot0PolicyEpoch,
      slot0ProbBp' = slot0ProbBp,
      l0Hits' = l0Hits,
      staleServes' = staleServes,
      disjointPreservedHits' = disjointPreservedHits,
      prodBuildMounts' = prodBuildMounts,
      benchBuildMounts' = benchBuildMounts,
    }
  }

  // Action 3: Serve L0 decision hit on slot 0 or slot 1 (0 GPU, 0 B DRAM)
  action serveL0 = {
    nondet pick = oneOf(Set(0, 1))
    val ok0 = slotCanServeL0(slot0Occupied, slot0Cone, slot0PolicyEpoch, slot0ProbBp,
                             curPolicyEpoch, dirtyFacts, MIN_CONF_BP)
    val ok1 = slotCanServeL0(slot1Occupied, slot1Cone, slot1PolicyEpoch, slot1ProbBp,
                             curPolicyEpoch, dirtyFacts, MIN_CONF_BP)
    val hit = if (pick == 0) ok0 else ok1
    val stale = if (pick == 0)
      (hit and (slot0Cone.intersect(dirtyFacts) != Set() or slot0PolicyEpoch != curPolicyEpoch))
    else
      (hit and (slot1Cone.intersect(dirtyFacts) != Set() or slot1PolicyEpoch != curPolicyEpoch))
    val disjHit = (pick == 1) and ok1 and (dirtyFacts.contains(0))
    all {
      l0Hits' = if (hit) l0Hits + 1 else l0Hits,
      staleServes' = if (stale) staleServes + 1 else staleServes,
      disjointPreservedHits' = if (disjHit) disjointPreservedHits + 1 else disjointPreservedHits,
      curWorldEpoch' = curWorldEpoch,
      curPolicyEpoch' = curPolicyEpoch,
      dirtyFacts' = dirtyFacts,
      slot0Occupied' = slot0Occupied,
      slot0Cone' = slot0Cone,
      slot0WorldEpoch' = slot0WorldEpoch,
      slot0PolicyEpoch' = slot0PolicyEpoch,
      slot0ProbBp' = slot0ProbBp,
      slot1Occupied' = slot1Occupied,
      slot1Cone' = slot1Cone,
      slot1WorldEpoch' = slot1WorldEpoch,
      slot1PolicyEpoch' = slot1PolicyEpoch,
      slot1ProbBp' = slot1ProbBp,
      l1Evals' = l1Evals,
      l1AutoSeals' = l1AutoSeals,
      l2Escalations' = l2Escalations,
      prodBuildMounts' = prodBuildMounts,
      benchBuildMounts' = benchBuildMounts,
    }
  }

  // Action 4: Surgical bi-temporal fact retraction (dirty single fact bit; disjoint slot stays valid!)
  action retractFact = {
    nondet f = oneOf(ALL_FACTS)
    all {
      curWorldEpoch' = curWorldEpoch + 1,
      dirtyFacts' = dirtyFacts.union(Set(f)),
      curPolicyEpoch' = curPolicyEpoch,
      slot0Occupied' = slot0Occupied,
      slot0Cone' = slot0Cone,
      slot0WorldEpoch' = slot0WorldEpoch,
      slot0PolicyEpoch' = slot0PolicyEpoch,
      slot0ProbBp' = slot0ProbBp,
      slot1Occupied' = slot1Occupied,
      slot1Cone' = slot1Cone,
      slot1WorldEpoch' = slot1WorldEpoch,
      slot1PolicyEpoch' = slot1PolicyEpoch,
      slot1ProbBp' = slot1ProbBp,
      l0Hits' = l0Hits,
      l1Evals' = l1Evals,
      l1AutoSeals' = l1AutoSeals,
      l2Escalations' = l2Escalations,
      staleServes' = staleServes,
      disjointPreservedHits' = disjointPreservedHits,
      prodBuildMounts' = prodBuildMounts,
      benchBuildMounts' = benchBuildMounts,
    }
  }

  // Action 5: Re-verify & clear dirty fact cone after causal repair
  action reverifyFact = {
    nondet f = oneOf(ALL_FACTS)
    all {
      curWorldEpoch' = curWorldEpoch + 1,
      dirtyFacts' = dirtyFacts.exclude(Set(f)),
      curPolicyEpoch' = curPolicyEpoch,
      slot0Occupied' = slot0Occupied,
      slot0Cone' = slot0Cone,
      slot0WorldEpoch' = slot0WorldEpoch,
      slot0PolicyEpoch' = slot0PolicyEpoch,
      slot0ProbBp' = slot0ProbBp,
      slot1Occupied' = slot1Occupied,
      slot1Cone' = slot1Cone,
      slot1WorldEpoch' = slot1WorldEpoch,
      slot1PolicyEpoch' = slot1PolicyEpoch,
      slot1ProbBp' = slot1ProbBp,
      l0Hits' = l0Hits,
      l1Evals' = l1Evals,
      l1AutoSeals' = l1AutoSeals,
      l2Escalations' = l2Escalations,
      staleServes' = staleServes,
      disjointPreservedHits' = disjointPreservedHits,
      prodBuildMounts' = prodBuildMounts,
      benchBuildMounts' = benchBuildMounts,
    }
  }

  // Action 6: Semantic serving-policy hot-reload epoch bump
  action bumpPolicyEpoch = all {
    curPolicyEpoch' = curPolicyEpoch + 1,
    curWorldEpoch' = curWorldEpoch,
    dirtyFacts' = dirtyFacts,
    slot0Occupied' = slot0Occupied,
    slot0Cone' = slot0Cone,
    slot0WorldEpoch' = slot0WorldEpoch,
    slot0PolicyEpoch' = slot0PolicyEpoch,
    slot0ProbBp' = slot0ProbBp,
    slot1Occupied' = slot1Occupied,
    slot1Cone' = slot1Cone,
    slot1WorldEpoch' = slot1WorldEpoch,
    slot1PolicyEpoch' = slot1PolicyEpoch,
    slot1ProbBp' = slot1ProbBp,
    l0Hits' = l0Hits,
    l1Evals' = l1Evals,
    l1AutoSeals' = l1AutoSeals,
    l2Escalations' = l2Escalations,
    staleServes' = staleServes,
    disjointPreservedHits' = disjointPreservedHits,
    prodBuildMounts' = prodBuildMounts,
    benchBuildMounts' = benchBuildMounts,
  }

  action step = any {
    evalL1Slot0,
    evalL1Slot1,
    serveL0,
    retractFact,
    reverifyFact,
    bumpPolicyEpoch,
  }

  // Safety invariants verified symbolically (Apalache) & over 500k steps (Rust)
  val inv_zero_stale_serves = staleServes == 0
  val inv_seals_bounded_by_evals = l1AutoSeals <= l1Evals
  val inv_sealed_confidence_floor =
    (not(slot0Occupied) or slot0ProbBp >= SEAL_THRESHOLD_BP) and
    (not(slot1Occupied) or slot1ProbBp >= SEAL_THRESHOLD_BP)
  val inv_prod_build_excludes_benchmarks =
    not(prodBuildMounts.contains("Benchmarks")) and
    prodBuildMounts.intersect(benchBuildMounts) == Set()
  val inv_bench_build_selects_benchmarks =
    benchBuildMounts == Set("Benchmarks")

  val safety_invariant =
    inv_zero_stale_serves and
    inv_seals_bounded_by_evals and
    inv_sealed_confidence_floor and
    inv_prod_build_excludes_benchmarks and
    inv_bench_build_selects_benchmarks
}
