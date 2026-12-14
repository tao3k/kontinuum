// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsCausalBranchingMvccSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_causal_branching_mvcc_base {
  var currentEpoch: int
  var minValidEpoch: int
  var c4Ranks: str -> int
  var c4Edges: Set[(str, str)]
  var agentSnapshots: str -> str -> int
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

  pure def flatSharePct(zRel: int, zBg: int, nBg: int): int =
    ((100 * zRel) / (zRel + (nBg * zBg)))

  pure def routedSharePct(zRel: int, zBg: int, topM: int): int =
    ((100 * zRel) / (zRel + ((topM - 1) * zBg)))

  pure def routingDropAllowed(track: str, droppedMass: int, qUlpFloor: int): bool =
    (if ((track == "flat_strict_zero_ulp")) (droppedMass <= qUlpFloor) else (track == "star_causal_routed_top_m"))

  pure def qsbrSafeToReclaim(retireEp: int, readers: Set[int]): bool =
    readers.forall(r => (retireEp < r))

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

  val baseSnap: str -> int = Map("anchor" -> 1, "doc_x" -> 10, "doc_y" -> 20)

  action actThermodynamicRoute(track: str, zRel: int, zBg: int, nBg: int, topM: int, droppedMass: int, qUlpFloor: int): bool = all {
    (topM >= 1),
    ((topM - 1) <= nBg),
    (zRel > 0),
    (zBg >= 0),
    val ok = routingDropAllowed(track, droppedMass, qUlpFloor)
    all {
      lastRoutedSharePct' = (if ((ok and (track == "star_causal_routed_top_m"))) routedSharePct(zRel, zBg, topM) else (if (ok) flatSharePct(zRel, zBg, nBg) else lastRoutedSharePct)),
      currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs,
      registeredPlugins' = registeredPlugins, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
    },
  }

  action actExtendCausalBranch(parent: str, child: str, childRank: int): bool = all {
    parent.in(c4Ranks.keys()),
    val pRank = c4Ranks.get(parent)
    val admissible = ((pRank < childRank) and not(child.in(c4Ranks.keys())))
    all {
      c4Ranks' = (if (admissible) c4Ranks.put(child, childRank) else c4Ranks),
      c4Edges' = (if (admissible) c4Edges.union(Set((parent, child))) else c4Edges),
      currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct,
      danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
    },
  }

  action actAgentMvccCommit(agent: str, atom: str, newVer: int, slabId: int): bool = all {
    agent.in(agentSnapshots.keys()),
    (atom != "anchor"),
    not(slabId.in(retiredSlabs.keys())),
    not(slabId.in(reclaimedSlabs)),
    val prev = agentSnapshots.get(agent)
    val nextEp = (currentEpoch + 1)
    all {
      agentSnapshots' = agentSnapshots.put(agent, prev.put(atom, newVer)),
      retiredSlabs' = retiredSlabs.put(slabId, currentEpoch),
      currentEpoch' = nextEp,
      minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges, activeReaderEpochs' = activeReaderEpochs,
      reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount,
      dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount,
      bpeSeamViolationCount' = bpeSeamViolationCount,
    },
  }

  action actAdvanceReaderEpochs: bool = all {
    activeReaderEpochs' = Set(currentEpoch),
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
    agentSnapshots' = agentSnapshots, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
    staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actQsbrReclaim(slabId: int): bool = all {
    slabId.in(retiredSlabs.keys()),
    not(slabId.in(reclaimedSlabs)),
    val retireEp = retiredSlabs.get(slabId)
    val safe = qsbrSafeToReclaim(retireEp, activeReaderEpochs)
    all {
      reclaimedSlabs' = (if (safe) reclaimedSlabs.union(Set(slabId)) else reclaimedSlabs),
      currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, registeredPlugins' = registeredPlugins,
      lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
    },
  }

  action actDynamicParserIngest(pluginId: str, totalLen: int, spanSum: int, contiguous: bool, seamMergeFree: bool): bool = {
    val valid = ((contiguous and (spanSum == totalLen)) and seamMergeFree)
    all {
      registeredPlugins' = (if (valid) registeredPlugins.union(Set(pluginId)) else registeredPlugins),
      currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs,
      lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount,
      staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
    }
  }

  action actAscentRelateOrRetract(isRetract: bool, src: str, dst: str, factEpoch: int): bool = all {
    src.in(c4Ranks.keys()),
    dst.in(c4Ranks.keys()),
    val acyclic = (c4Ranks.get(src) < c4Ranks.get(dst))
    val fresh = (factEpoch >= minValidEpoch)
    all {
      minValidEpoch' = (if (isRetract) currentEpoch else minValidEpoch),
      c4Edges' = (if (((not(isRetract) and acyclic) and fresh)) c4Edges.union(Set((src, dst))) else c4Edges),
      currentEpoch' = currentEpoch, c4Ranks' = c4Ranks, agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs,
      retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct,
      danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
    },
  }

  action actBuggyStrictDrop: bool = all {
    dilutedStrictDropCount' = (dilutedStrictDropCount + 1),
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
    agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs,
    registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, cycleViolationCount' = cycleViolationCount,
    staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyCycleInject(src: str, dst: str): bool = all {
    src.in(c4Ranks.keys()),
    dst.in(c4Ranks.keys()),
    c4Edges' = c4Edges.union(Set((src, dst))),
    cycleViolationCount' = (cycleViolationCount + 1),
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, agentSnapshots' = agentSnapshots,
    activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs, registeredPlugins' = registeredPlugins,
    lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount, staleAscentAdmitCount' = staleAscentAdmitCount,
    lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyPrematureReclaim(slabId: int): bool = all {
    slabId.in(retiredSlabs.keys()),
    val unsafe = not(qsbrSafeToReclaim(retiredSlabs.get(slabId), activeReaderEpochs))
    all {
      reclaimedSlabs' = (if (unsafe) reclaimedSlabs.union(Set(slabId)) else reclaimedSlabs),
      danglingReadCount' = (if (unsafe) (danglingReadCount + 1) else danglingReadCount),
      currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
      agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, registeredPlugins' = registeredPlugins,
      lastRoutedSharePct' = lastRoutedSharePct, dilutedStrictDropCount' = dilutedStrictDropCount, cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount,
      lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
    },
  }

  action actBuggyLossyParser: bool = all {
    lossyParserAdmitCount' = (lossyParserAdmitCount + 1),
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
    agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs,
    registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount,
    cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyStaleAscent: bool = all {
    staleAscentAdmitCount' = (staleAscentAdmitCount + 1),
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
    agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs,
    registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount,
    cycleViolationCount' = cycleViolationCount, lossyParserAdmitCount' = lossyParserAdmitCount, bpeSeamViolationCount' = bpeSeamViolationCount,
  }

  action actBuggyBpeSeamMerge: bool = all {
    bpeSeamViolationCount' = (bpeSeamViolationCount + 1),
    currentEpoch' = currentEpoch, minValidEpoch' = minValidEpoch, c4Ranks' = c4Ranks, c4Edges' = c4Edges,
    agentSnapshots' = agentSnapshots, activeReaderEpochs' = activeReaderEpochs, retiredSlabs' = retiredSlabs, reclaimedSlabs' = reclaimedSlabs,
    registeredPlugins' = registeredPlugins, lastRoutedSharePct' = lastRoutedSharePct, danglingReadCount' = danglingReadCount, dilutedStrictDropCount' = dilutedStrictDropCount,
    cycleViolationCount' = cycleViolationCount, staleAscentAdmitCount' = staleAscentAdmitCount, lossyParserAdmitCount' = lossyParserAdmitCount,
  }

  action baseStep = any {
    actAdvanceReaderEpochs,
    {
      nondet slabId = oneOf(Set(101, 102))
      actQsbrReclaim(slabId)
    },
    actThermodynamicRoute("star_causal_routed_top_m", 100, 1, 299, 8, 292, 1),
    actThermodynamicRoute("flat_strict_zero_ulp", 100, 1, 299, 8, 1, 1),
    actThermodynamicRoute("flat_strict_zero_ulp", 100, 1, 299, 8, 50, 1),
    actExtendCausalBranch("a", "branch_1", 3),
    actExtendCausalBranch("a", "branch_2", 4),
    actAgentMvccCommit("agent1", "doc_x", 11, 101),
    actAgentMvccCommit("agent2", "doc_y", 22, 102),
    actDynamicParserIngest("markdown", 1024, 1024, true, true),
    actDynamicParserIngest("org_mode", 2048, 2048, true, true),
    actDynamicParserIngest("excel_table", 4096, 4096, true, true),
    actDynamicParserIngest("buggy_gap", 20, 18, false, true),
    actDynamicParserIngest("buggy_bpe_seam", 20, 20, true, false),
    actAscentRelateOrRetract(false, "root", "a", currentEpoch),
    actAscentRelateOrRetract(false, "a", "root", currentEpoch),
    actAscentRelateOrRetract(true, "q", "a", currentEpoch),
    actAscentRelateOrRetract(false, "root", "a", 0),
  }

  val invPrecedenceAcyclicity = ((cycleViolationCount == 0) and c4Edges.forall(e => (c4Ranks.get(e._1) < c4Ranks.get(e._2))))
  val invMultiAgentMvccIsolation = and {
    (agentSnapshots.get("agent1").get("anchor") == 1),
    (agentSnapshots.get("agent2").get("anchor") == 1),
    (agentSnapshots.get("agent1").get("doc_y") == 20),
    (agentSnapshots.get("agent2").get("doc_x") == 10)
  }
  val invQsbrZeroDanglingSlabs = (danglingReadCount == 0)
  val invZeroStrictDilutionLeak = (dilutedStrictDropCount == 0)
  val invParserAndAscentClosure = and {
    (staleAscentAdmitCount == 0),
    (lossyParserAdmitCount == 0),
    (bpeSeamViolationCount == 0)
  }

  val invAll = all {
    invPrecedenceAcyclicity,
    invMultiAgentMvccIsolation,
    invQsbrZeroDanglingSlabs,
    invZeroStrictDilutionLeak,
    invParserAndAscentClosure,
  }
}

module ics_causal_branching_mvcc_and_parser_spec {
  import ics_causal_branching_mvcc_base.*

  action step = baseStep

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
      .expect(and {
    invAll,
    (lastRoutedSharePct == 93),
    reclaimedSlabs.contains(101),
    registeredPlugins.contains("excel_table")
  })

  run runNegIcs11StrictDilutionCaughtTest =
    init
      .then(actThermodynamicRoute("flat_strict_zero_ulp", 100, 1, 299, 8, 50, 1))
      .expect(and {
    invAll,
    (flatSharePct(100, 1, 299) == 25),
    (routedSharePct(100, 1, 8) == 93)
  })
      .then(actBuggyStrictDrop)
      .expect(not(invZeroStrictDilutionLeak))

  run runNegIcs12aCycleBreaksC4CaughtTest =
    init
      .then(actAscentRelateOrRetract(false, "a", "root", 1))
      .expect((invAll and not(c4Edges.contains(("a", "root")))))
      .then(actBuggyCycleInject("a", "root"))
      .expect(not(invPrecedenceAcyclicity))

  run runNegIcs12bPrematureQsbrReclaimCaughtTest =
    init
      .then(actAgentMvccCommit("agent1", "doc_x", 11, 101))
      .then(actQsbrReclaim(101))
      .expect((invAll and not(reclaimedSlabs.contains(101))))
      .then(actBuggyPrematureReclaim(101))
      .expect(not(invQsbrZeroDanglingSlabs))

  run runNegIcs13aLossyDynamicParserCaughtTest =
    init
      .then(actDynamicParserIngest("bad_gap", 20, 18, false, true))
      .expect((invAll and not(registeredPlugins.contains("bad_gap"))))
      .then(actBuggyLossyParser)
      .expect(not(invParserAndAscentClosure))

  run runNegIcs13bStaleAscentZombieCaughtTest =
    init
      .then(actAgentMvccCommit("agent1", "doc_x", 11, 101))
      .then(actAscentRelateOrRetract(true, "q", "a", 2))
      .then(actAscentRelateOrRetract(false, "root", "a", 1))
      .expect((invAll and not(c4Edges.contains(("root", "a")))))
      .then(actBuggyStaleAscent)
      .expect(not(invParserAndAscentClosure))

  run runNegIcs13cBpeSeamMergeCaughtTest =
    init
      .then(actDynamicParserIngest("bad_bpe", 20, 20, true, false))
      .expect((invAll and not(registeredPlugins.contains("bad_bpe"))))
      .then(actBuggyBpeSeamMerge)
      .expect(not(invParserAndAscentClosure))
}

module neg1_strict_dilution_drop {
  import ics_causal_branching_mvcc_base.*

  action step = any {
    baseStep,
    actBuggyStrictDrop,
  }
}

module neg2_cycle_breaks_c4 {
  import ics_causal_branching_mvcc_base.*

  action step = any {
    baseStep,
    actBuggyCycleInject("a", "root"),
  }
}

module neg3_premature_qsbr_reclaim {
  import ics_causal_branching_mvcc_base.*

  action step = any {
    baseStep,
    {
      nondet slabId = oneOf(Set(101, 102))
      actBuggyPrematureReclaim(slabId)
    },
  }
}

module neg4_lossy_dynamic_parser {
  import ics_causal_branching_mvcc_base.*

  action step = any {
    baseStep,
    actBuggyLossyParser,
  }
}

module neg5_stale_ascent_zombie {
  import ics_causal_branching_mvcc_base.*

  action step = any {
    baseStep,
    actBuggyStaleAscent,
  }
}

module neg6_bpe_seam_merge {
  import ics_causal_branching_mvcc_base.*

  action step = any {
    baseStep,
    actBuggyBpeSeamMerge,
  }
}
