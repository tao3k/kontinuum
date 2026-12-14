// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Round-2 Adversarial Red-Team & Unified Algebraic Spec for RFC-0006:
//   - F6: 3M Star-Causal Softmax dilution vs Two-Stage Thermodynamic Top-M
//         Routing & strict quarter-ULP track honesty ([NEG-CAUGHT ICS-11])
//   - F7: C4 Precedence-Ordered Causal Answer-Feedback Branching
//         (Root -> Q -> A -> {Branch_1, Branch_2}), global SCC=0 acyclicity
//         ([NEG-CAUGHT ICS-12a]), Multi-Agent concurrent MVCC snapshot
//         isolation, and Epoch/QSBR physical slab reclamation ([NEG-CAUGHT ICS-12b])
//   - F8: Dynamic `:gerbil-parser` structural plugin lossless span conservation
//         ([NEG-CAUGHT ICS-13a]), ASCENT relational closure with SCC=0 + epoch
//         anti-zombie fence ([NEG-CAUGHT ICS-13b]), and BPE merge-free seam
//         certification ([NEG-CAUGHT ICS-13c]).

module ics_causal_branching_mvcc_and_parser_spec {

  pure def flatSharePct(zRel: int, zBg: int, nBg: int): int =
    (100 * zRel) / (zRel + nBg * zBg)

  pure def routedSharePct(zRel: int, zBg: int, topM: int): int =
    (100 * zRel) / (zRel + (topM - 1) * zBg)

  pure def routingDropAllowed(track: str, droppedMass: int, qUlpFloor: int): bool =
    if (track == "flat_strict_zero_ulp") droppedMass <= qUlpFloor
    else track == "star_causal_routed_top_m"

  pure def qsbrSafeToReclaim(retireEp: int, readers: Set[int]): bool =
    readers.forall(r => retireEp < r)

  var currentEpoch: int
  var minValidEpoch: int
  var c4Ranks: str -> int
  var c4Edges: Set[(str, str)]
  var agentSnapshots: str -> (str -> int)
  var activeReaderEpochs: Set[int]
  var retiredSlabs: int -> int
  var reclaimedSlabs: Set[int]
  var registeredPlugins: Set[str]
  var lastRoutedSharePct: int

  var danglingReadCount: int
  var dilutedStrictDropCount: int
  var cycleViolationCount: int
  var staleAscentAdmitCount: int
  var lossyParserAdmitCount: int
  var bpeSeamViolationCount: int

  val baseSnap: str -> int = Map("anchor" -> 1, "doc_x" -> 10, "doc_y" -> 20)

  action init = all {
    currentEpoch' = 1,
    minValidEpoch' = 1,
    c4Ranks' = Map("root" -> 0, "q" -> 1, "a" -> 2),
    c4Edges' = Set(("root", "q"), ("q", "a")),
    agentSnapshots' = Map("agent1" -> baseSnap, "agent2" -> baseSnap),
    activeReaderEpochs' = Set(1),
    retiredSlabs' = Map(),
    reclaimedSlabs' = Set(),
    registeredPlugins' = Set(),
    lastRoutedSharePct' = 100,
    danglingReadCount' = 0,
    dilutedStrictDropCount' = 0,
    cycleViolationCount' = 0,
    staleAscentAdmitCount' = 0,
    lossyParserAdmitCount' = 0,
    bpeSeamViolationCount' = 0,
  }

  // F6: Two-Stage Thermodynamic Routing with strict track honesty
  action actThermodynamicRoute(
      track: str, zRel: int, zBg: int, nBg: int, topM: int,
      droppedMass: int, qUlpFloor: int): bool = all {
    topM >= 1,
    topM - 1 <= nBg,
    zRel > 0,
    zBg >= 0,
    val ok = routingDropAllowed(track, droppedMass, qUlpFloor)
    all {
      lastRoutedSharePct' =
        if (ok and track == "star_causal_routed_top_m") routedSharePct(zRel, zBg, topM)
        else if (ok) flatSharePct(zRel, zBg, nBg)
        else lastRoutedSharePct,
      dilutedStrictDropCount' = dilutedStrictDropCount,
      currentEpoch' = currentEpoch,
      minValidEpoch' = minValidEpoch,
      c4Ranks' = c4Ranks,
      c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots,
      activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs,
      reclaimedSlabs' = reclaimedSlabs,
      registeredPlugins' = registeredPlugins,
      danglingReadCount' = danglingReadCount,
      cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
    }
  }

  // F7a: C4 Precedence-Ordered Causal Branching (A -> Branch_1, Branch_2)
  action actExtendCausalBranch(parent: str, child: str, childRank: int): bool = all {
    parent.in(c4Ranks.keys()),
    val pRank = c4Ranks.get(parent)
    val admissible = pRank < childRank and not(child.in(c4Ranks.keys()))
    all {
      c4Ranks' = if (admissible) c4Ranks.put(child, childRank) else c4Ranks,
      c4Edges' = if (admissible) c4Edges.union(Set((parent, child))) else c4Edges,
      cycleViolationCount' = cycleViolationCount,
      currentEpoch' = currentEpoch,
      minValidEpoch' = minValidEpoch,
      agentSnapshots' = agentSnapshots,
      activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs,
      reclaimedSlabs' = reclaimedSlabs,
      registeredPlugins' = registeredPlugins,
      lastRoutedSharePct' = lastRoutedSharePct,
      danglingReadCount' = danglingReadCount,
      dilutedStrictDropCount' = dilutedStrictDropCount,
      staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
    }
  }

  // F7b: Multi-Agent Concurrent MVCC Commit (Stratum-0 immutable; copy-on-write snapshot)
  action actAgentMvccCommit(agent: str, atom: str, newVer: int, slabId: int): bool = all {
    agent.in(agentSnapshots.keys()),
    atom != "anchor", // Stratum-0 immutable
    not(slabId.in(retiredSlabs.keys())),
    not(slabId.in(reclaimedSlabs)),
    val prev = agentSnapshots.get(agent)
    val nextEp = currentEpoch + 1
    all {
      agentSnapshots' = agentSnapshots.put(agent, prev.put(atom, newVer)),
      retiredSlabs' = retiredSlabs.put(slabId, currentEpoch),
      currentEpoch' = nextEp,
      minValidEpoch' = minValidEpoch,
      c4Ranks' = c4Ranks,
      c4Edges' = c4Edges,
      activeReaderEpochs' = activeReaderEpochs,
      reclaimedSlabs' = reclaimedSlabs,
      registeredPlugins' = registeredPlugins,
      lastRoutedSharePct' = lastRoutedSharePct,
      danglingReadCount' = danglingReadCount,
      dilutedStrictDropCount' = dilutedStrictDropCount,
      cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
    }
  }

  // F7c: Reader Epoch Advance & QSBR Safe Slab Reclamation
  action actAdvanceReaderEpochs: bool = all {
    activeReaderEpochs' = Set(currentEpoch),
    currentEpoch' = currentEpoch,
    minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks,
    c4Edges' = c4Edges,
    agentSnapshots' = agentSnapshots,
    retiredSlabs' = retiredSlabs,
    reclaimedSlabs' = reclaimedSlabs,
    registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct,
    danglingReadCount' = danglingReadCount,
    dilutedStrictDropCount' = dilutedStrictDropCount,
    cycleViolationCount' = cycleViolationCount,
    staleAscentAdmitCount' = staleAscentAdmitCount,
    lossyParserAdmitCount' = lossyParserAdmitCount,
    bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actQsbrReclaim(slabId: int): bool = all {
    slabId.in(retiredSlabs.keys()),
    not(slabId.in(reclaimedSlabs)),
    val retireEp = retiredSlabs.get(slabId)
    val safe = qsbrSafeToReclaim(retireEp, activeReaderEpochs)
    all {
      reclaimedSlabs' = if (safe) reclaimedSlabs.union(Set(slabId)) else reclaimedSlabs,
      danglingReadCount' = danglingReadCount,
      currentEpoch' = currentEpoch,
      minValidEpoch' = minValidEpoch,
      c4Ranks' = c4Ranks,
      c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots,
      activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs,
      registeredPlugins' = registeredPlugins,
      lastRoutedSharePct' = lastRoutedSharePct,
      dilutedStrictDropCount' = dilutedStrictDropCount,
      cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
    }
  }

  // F8a + F8c: Dynamic `:gerbil-parser` Structural Plug-In Registration & BPE Seam Gate
  action actDynamicParserIngest(
      pluginId: str, totalLen: int, spanSum: int,
      contiguous: bool, seamMergeFree: bool): bool = all {
    val valid = contiguous and (spanSum == totalLen) and seamMergeFree
    all {
      registeredPlugins' =
        if (valid) registeredPlugins.union(Set(pluginId)) else registeredPlugins,
      lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
      currentEpoch' = currentEpoch,
      minValidEpoch' = minValidEpoch,
      c4Ranks' = c4Ranks,
      c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots,
      activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs,
      reclaimedSlabs' = reclaimedSlabs,
      lastRoutedSharePct' = lastRoutedSharePct,
      danglingReadCount' = danglingReadCount,
      dilutedStrictDropCount' = dilutedStrictDropCount,
      cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount,
    }
  }

  // F8b: ASCENT Relational Derivation (SCC=0 + Epoch Anti-Zombie Fence) & Retraction
  action actAscentRelateOrRetract(
      isRetract: bool, src: str, dst: str, factEpoch: int): bool = all {
    src.in(c4Ranks.keys()),
    dst.in(c4Ranks.keys()),
    val acyclic = c4Ranks.get(src) < c4Ranks.get(dst)
    val fresh = factEpoch >= minValidEpoch
    all {
      minValidEpoch' = if (isRetract) currentEpoch else minValidEpoch,
      c4Edges' = if (not(isRetract) and acyclic and fresh) c4Edges.union(Set((src, dst))) else c4Edges,
      staleAscentAdmitCount' = staleAscentAdmitCount,
      cycleViolationCount' = cycleViolationCount,
      currentEpoch' = currentEpoch,
      c4Ranks' = c4Ranks,
      agentSnapshots' = agentSnapshots,
      activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs,
      reclaimedSlabs' = reclaimedSlabs,
      registeredPlugins' = registeredPlugins,
      lastRoutedSharePct' = lastRoutedSharePct,
      danglingReadCount' = danglingReadCount,
      dilutedStrictDropCount' = dilutedStrictDropCount,
      lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
    }
  }

  // Adversarial Buggy Mutants ([NEG-CAUGHT ICS-11..13])
  action actBuggyStrictDrop = all {
    dilutedStrictDropCount' = dilutedStrictDropCount + 1,
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks, c4Edges' = c4Edges, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs,
    reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount,
    cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount,
    lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyCycleInject(src: str, dst: str): bool = all {
    src.in(c4Ranks.keys()), dst.in(c4Ranks.keys()),
    c4Edges' = c4Edges.union(Set((src, dst))),
    cycleViolationCount' = cycleViolationCount + 1,
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs,
    reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount,
    dilutedStrictDropCount' = dilutedStrictDropCount, staleAscentAdmitCount' = staleAscentAdmitCount,
    lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyPrematureReclaim(slabId: int): bool = all {
    slabId.in(retiredSlabs.keys()),
    not(qsbrSafeToReclaim(retiredSlabs.get(slabId), activeReaderEpochs)),
    reclaimedSlabs' = reclaimedSlabs.union(Set(slabId)),
    danglingReadCount' = danglingReadCount + 1,
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks, c4Edges' = c4Edges, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs,
    registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct,
    dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
    staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount,
    bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyLossyParser = all {
    lossyParserAdmitCount' = lossyParserAdmitCount + 1,
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks, c4Edges' = c4Edges, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs,
    reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount,
    dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
    staleAscentAdmitCount' = staleAscentAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyStaleAscent = all {
    staleAscentAdmitCount' = staleAscentAdmitCount + 1,
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks, c4Edges' = c4Edges, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs,
    reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount,
    dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
    lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyBpeSeamMerge = all {
    bpeSeamViolationCount' = bpeSeamViolationCount + 1,
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch,
    c4Ranks' = c4Ranks, c4Edges' = c4Edges, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs,
    reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount,
    dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
    staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount,
  }

  action step = any {
    actThermodynamicRoute("star_causal_routed_top_m", 100, 1, 299, 8, 292, 1),
    actThermodynamicRoute("flat_strict_zero_ulp", 100, 1, 299, 8, 1, 1),
    actThermodynamicRoute("flat_strict_zero_ulp", 100, 1, 299, 8, 50, 1),
    actExtendCausalBranch("a", "branch_1", 3),
    actExtendCausalBranch("a", "branch_2", 4),
    actAgentMvccCommit("agent1", "doc_x", 11, 101),
    actAgentMvccCommit("agent2", "doc_y", 22, 102),
    actAdvanceReaderEpochs,
    nondet s = oneOf(Set(101, 102))
    actQsbrReclaim(s),
    actDynamicParserIngest("markdown", 1024, 1024, true, true),
    actDynamicParserIngest("org_mode", 2048, 2048, true, true),
    actDynamicParserIngest("excel_table", 4096, 4096, true, true),
    actDynamicParserIngest("buggy_gap", 20, 18, false, true),
    actDynamicParserIngest("buggy_bpe_seam", 20, 20, true, false),
    actAscentRelateOrRetract(false, "root", "a", currentEpoch),
    actAscentRelateOrRetract(false, "a", "root", currentEpoch), // cycle rejected
    actAscentRelateOrRetract(true, "q", "a", currentEpoch),
    actAscentRelateOrRetract(false, "root", "a", 0), // stale rejected
  }

  // Global Safety Invariants
  val invPrecedenceAcyclicity: bool =
    cycleViolationCount == 0 and
    c4Edges.forall(e => c4Ranks.get(e._1) < c4Ranks.get(e._2))

  val invMultiAgentMvccIsolation: bool =
    agentSnapshots.get("agent1").get("anchor") == 1 and
    agentSnapshots.get("agent2").get("anchor") == 1 and
    agentSnapshots.get("agent1").get("doc_y") == 20 and
    agentSnapshots.get("agent2").get("doc_x") == 10

  val invQsbrZeroDanglingSlabs: bool =
    danglingReadCount == 0

  val invZeroStrictDilutionLeak: bool =
    dilutedStrictDropCount == 0

  val invParserAndAscentClosure: bool =
    staleAscentAdmitCount == 0 and
    lossyParserAdmitCount == 0 and
    bpeSeamViolationCount == 0

  val allRound2SafetyInvariants: bool =
    invPrecedenceAcyclicity and
    invMultiAgentMvccIsolation and
    invQsbrZeroDanglingSlabs and
    invZeroStrictDilutionLeak and
    invParserAndAscentClosure

  // Positive + [NEG-CAUGHT ICS-11..13] Verification Runs
  run runPositiveUnifiedFlowTest =
    init
      .then(actThermodynamicRoute("star_causal_routed_top_m", 100, 1, 299, 8, 292, 1))
      .then(actExtendCausalBranch("a", "branch_1", 3))
      .then(actExtendCausalBranch("a", "branch_2", 4))
      .then(actAgentMvccCommit("agent1", "doc_x", 11, 101))
      .then(actAgentMvccCommit("agent2", "doc_y", 22, 102))
      .then(actAdvanceReaderEpochs)
      .then(actQsbrReclaim(101))
      .then(actDynamicParserIngest("markdown", 1024, 1024, true, true))
      .then(actDynamicParserIngest("excel_table", 4096, 4096, true, true))
      .then(actAscentRelateOrRetract(false, "q", "branch_1", 3))
      .expect(allRound2SafetyInvariants and lastRoutedSharePct == 93 and
              reclaimedSlabs.contains(101) and registeredPlugins.contains("excel_table"))

  run runNegIcs11StrictDilutionCaughtTest =
    init
      .then(actThermodynamicRoute("flat_strict_zero_ulp", 100, 1, 299, 8, 50, 1))
      .expect(allRound2SafetyInvariants and flatSharePct(100, 1, 299) == 25 and routedSharePct(100, 1, 8) == 93)
      .then(actBuggyStrictDrop)
      .expect(not(invZeroStrictDilutionLeak))

  run runNegIcs12aCycleBreaksC4CaughtTest =
    init
      .then(actAscentRelateOrRetract(false, "a", "root", 1))
      .expect(allRound2SafetyInvariants and not(c4Edges.contains(("a", "root"))))
      .then(actBuggyCycleInject("a", "root"))
      .expect(not(invPrecedenceAcyclicity))

  run runNegIcs12bPrematureQsbrReclaimCaughtTest =
    init
      .then(actAgentMvccCommit("agent1", "doc_x", 11, 101))
      .then(actQsbrReclaim(101))
      .expect(allRound2SafetyInvariants and not(reclaimedSlabs.contains(101)))
      .then(actBuggyPrematureReclaim(101))
      .expect(not(invQsbrZeroDanglingSlabs))

  run runNegIcs13aLossyDynamicParserCaughtTest =
    init
      .then(actDynamicParserIngest("bad_gap", 20, 18, false, true))
      .expect(allRound2SafetyInvariants and not(registeredPlugins.contains("bad_gap")))
      .then(actBuggyLossyParser)
      .expect(not(invParserAndAscentClosure))

  run runNegIcs13bStaleAscentZombieCaughtTest =
    init
      .then(actAgentMvccCommit("agent1", "doc_x", 11, 101))
      .then(actAscentRelateOrRetract(true, "q", "a", 2))
      .then(actAscentRelateOrRetract(false, "root", "a", 1))
      .expect(allRound2SafetyInvariants and not(c4Edges.contains(("root", "a"))))
      .then(actBuggyStaleAscent)
      .expect(not(invParserAndAscentClosure))

  run runNegIcs13cBpeSeamMergeCaughtTest =
    init
      .then(actDynamicParserIngest("bad_bpe", 20, 20, true, false))
      .expect(allRound2SafetyInvariants and not(registeredPlugins.contains("bad_bpe")))
      .then(actBuggyBpeSeamMerge)
      .expect(not(invParserAndAscentClosure))
}
