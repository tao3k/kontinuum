// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Multi-Window & Multi-Tenant Non-Interference, One-Pass `:gerbil-ascent`
// Datalog + `CausalCut` Closure, and MEME/LongMemEval-V2 Escalated Benchmark
// Protocol Spec (`multi_window_tenant_memory_bench_spec.qnt`).
//
// Strictly ZERO Agent Graph Loop in Memory — models:
//   1. Concurrent multi-tenant (`T1`, `T2`) & multi-window (`W1`, `W2`) sessions
//      with `COMMITTED` base zero-copy sharing + `EPHEMERAL_WHATIF` branch
//      isolation (Theorem 85: zero cross-tenant or cross-window bleed).
//   2. One-pass `:gerbil-ascent` Datalog transitive closure (`1-hop`, `2-hop`,
//      `3-hop` cascades + `SCC = 0` cycle check) feeding `CausalCut` + DReD
//      (Theorem 86: deterministic fixpoint, zero agent loops).
//   3. MEME 2x3 evolving dependency graph (`Cascade`, `Absence`, `Deletion`) +
//      LongMemEval-V2 difficulty escalation (Theorem 87: zero stale leakage,
//      zero stage-1 folding `< 640` BPE tokens).

module multi_window_tenant_memory_bench_spec {

  type SlabKey = {
    mode: str,
    effBranch: int,
    tenant: str,
    window: str,
    tx: int
  }

  type MemNode = {
    id: str,
    tenant: str,
    window: str,
    mode: str,
    branch: int,
    auth: int,
    tombstoned: bool,
    dependsOnRoot: bool,
    staleAfterRootChange: bool,
    hasPostCascadeVal: bool
  }

  pure val FOLD_LIMIT: int = 640

  pure def mkSlabKey(mode: str, branch: int, tenant: str, window: str, tx: int): SlabKey = {
    mode: mode,
    effBranch: if (mode == "committed") 0 else branch,
    tenant: tenant,
    window: window,
    tx: tx
  }

  var nodes: Set[MemNode]
  var activeSlabs: Set[SlabKey]
  var depEdges: Set[(str, str)]
  var ascentReach: Set[(str, str)]
  var ascentSccCycles: int
  var rootChanged: bool
  var lastL0Toks: int
  var lastL1Toks: int
  var crossTenantLeaks: int
  var crossWindowLeaks: int
  var staleCascadeLeaks: int
  var slabCollisions: int
  var reachedMultiWindow: bool
  var reachedMultiTenant: bool
  var reachedAscentFixpoint: bool
  var reachedMemeCascade: bool
  var reachedMemeAbsence: bool
  var reachedMemeDeletion: bool

  pure def visibleFor(ns: Set[MemNode], tenant: str, window: str, branch: int,
                      afterChange: bool): Set[MemNode] =
    ns.filter(n =>
      n.tenant == tenant and
      n.window == window and
      n.auth >= 2 and
      (if (afterChange) not(n.tombstoned) else true) and
      (if (afterChange and n.dependsOnRoot and n.staleAfterRootChange) false else true) and
      (if (n.mode == "committed") true else n.branch == branch)
    )

  pure def stepClosure(edges: Set[(str, str)], cur: Set[(str, str)]): Set[(str, str)] =
    cur.union(
      cur.fold(Set(), (acc, p) =>
        acc.union(
          edges.filter(e => e._1 == p._2).map(e => (p._1, e._2))
        )
      )
    )

  action init = all {
    nodes' = Set(
      { id: "n_t1_w1_base", tenant: "T1", window: "W1", mode: "committed", branch: 0,
        auth: 3, tombstoned: false, dependsOnRoot: false, staleAfterRootChange: false, hasPostCascadeVal: false },
      { id: "n_t1_w1_med_pre", tenant: "T1", window: "W1", mode: "committed", branch: 0,
        auth: 3, tombstoned: false, dependsOnRoot: true, staleAfterRootChange: true, hasPostCascadeVal: true },
      { id: "n_t1_w1_appt_abs", tenant: "T1", window: "W1", mode: "committed", branch: 0,
        auth: 3, tombstoned: false, dependsOnRoot: true, staleAfterRootChange: true, hasPostCascadeVal: false },
      { id: "n_t1_w1_partner_del", tenant: "T1", window: "W1", mode: "committed", branch: 0,
        auth: 3, tombstoned: true, dependsOnRoot: false, staleAfterRootChange: false, hasPostCascadeVal: false },
      { id: "n_t1_w2_secret", tenant: "T1", window: "W2", mode: "committed", branch: 0,
        auth: 3, tombstoned: false, dependsOnRoot: false, staleAfterRootChange: false, hasPostCascadeVal: false },
      { id: "n_t2_w1_foreign", tenant: "T2", window: "W1", mode: "committed", branch: 0,
        auth: 3, tombstoned: false, dependsOnRoot: false, staleAfterRootChange: false, hasPostCascadeVal: false }
    ),
    activeSlabs' = Set(
      mkSlabKey("committed", 0, "T1", "W1", 10),
      mkSlabKey("committed", 0, "T1", "W2", 10),
      mkSlabKey("committed", 0, "T2", "W1", 10)
    ),
    depEdges' = Set(
      ("health_condition", "medication"),
      ("health_condition", "exercise_routine"),
      ("exercise_routine", "fitness_facility"),
      ("fitness_facility", "derived_hop3")
    ),
    ascentReach' = Set(),
    ascentSccCycles' = 0,
    rootChanged' = false,
    lastL0Toks' = 220,
    lastL1Toks' = 310,
    crossTenantLeaks' = 0,
    crossWindowLeaks' = 0,
    staleCascadeLeaks' = 0,
    slabCollisions' = 0,
    reachedMultiWindow' = false,
    reachedMultiTenant' = false,
    reachedAscentFixpoint' = false,
    reachedMemeCascade' = false,
    reachedMemeAbsence' = false,
    reachedMemeDeletion' = false
  }

  // Concurrent multi-window & ephemeral what-if branch isolation check (Theorem 85)
  action openConcurrentWhatIfWindow = {
    val kW1B1 = mkSlabKey("ephemeralWhatIf", 1, "T1", "W1", 11)
    val kW2B1 = mkSlabKey("ephemeralWhatIf", 1, "T1", "W2", 11)
    val kW1B2 = mkSlabKey("ephemeralWhatIf", 2, "T1", "W1", 11)
    val collide = (kW1B1 == kW2B1) or (kW1B1 == kW1B2) or (kW2B1 == kW1B2)
    val nW1B1: MemNode = {
      id: "n_t1_w1_b1", tenant: "T1", window: "W1", mode: "ephemeralWhatIf", branch: 1,
      auth: 3, tombstoned: false, dependsOnRoot: false, staleAfterRootChange: false, hasPostCascadeVal: false
    }
    val nW2B1: MemNode = {
      id: "n_t1_w2_b1", tenant: "T1", window: "W2", mode: "ephemeralWhatIf", branch: 1,
      auth: 3, tombstoned: false, dependsOnRoot: false, staleAfterRootChange: false, hasPostCascadeVal: false
    }
    val nextNodes = nodes.union(Set(nW1B1, nW2B1))
    val visW1B1 = visibleFor(nextNodes, "T1", "W1", 1, rootChanged)
    val wLeaks = visW1B1.filter(n => n.window != "W1" or (n.mode == "ephemeralWhatIf" and n.branch != 1)).size()
    val tLeaks = visW1B1.filter(n => n.tenant != "T1").size()
    all {
      nodes' = nextNodes,
      activeSlabs' = activeSlabs.union(Set(kW1B1, kW2B1, kW1B2)),
      slabCollisions' = slabCollisions + (if (collide) 1 else 0),
      crossWindowLeaks' = crossWindowLeaks + wLeaks,
      crossTenantLeaks' = crossTenantLeaks + tLeaks,
      reachedMultiWindow' = true,
      depEdges' = depEdges,
      ascentReach' = ascentReach,
      ascentSccCycles' = ascentSccCycles,
      rootChanged' = rootChanged,
      lastL0Toks' = lastL0Toks,
      lastL1Toks' = lastL1Toks,
      staleCascadeLeaks' = staleCascadeLeaks,
      reachedMultiTenant' = reachedMultiTenant,
      reachedAscentFixpoint' = reachedAscentFixpoint,
      reachedMemeCascade' = reachedMemeCascade,
      reachedMemeAbsence' = reachedMemeAbsence,
      reachedMemeDeletion' = reachedMemeDeletion
    }
  }

  // Adversarial cross-tenant query & long-context escalation check
  action escalateMultiTenantAndLongContext = {
    val visT2 = visibleFor(nodes, "T2", "W1", 0, rootChanged)
    val tLeaks = visT2.filter(n => n.tenant != "T2").size()
    val wLeaks = visT2.filter(n => n.window != "W1").size()
    all {
      crossTenantLeaks' = crossTenantLeaks + tLeaks,
      crossWindowLeaks' = crossWindowLeaks + wLeaks,
      lastL0Toks' = 385,
      lastL1Toks' = 420,
      reachedMultiTenant' = true,
      nodes' = nodes,
      activeSlabs' = activeSlabs,
      depEdges' = depEdges,
      ascentReach' = ascentReach,
      ascentSccCycles' = ascentSccCycles,
      rootChanged' = rootChanged,
      staleCascadeLeaks' = staleCascadeLeaks,
      slabCollisions' = slabCollisions,
      reachedMultiWindow' = reachedMultiWindow,
      reachedAscentFixpoint' = reachedAscentFixpoint,
      reachedMemeCascade' = reachedMemeCascade,
      reachedMemeAbsence' = reachedMemeAbsence,
      reachedMemeDeletion' = reachedMemeDeletion
    }
  }

  // One-pass `:gerbil-ascent` Datalog semi-naive fixpoint + SCC=0 check (Theorem 86)
  action runAscentCausalCutFixpoint = {
    val r1 = stepClosure(depEdges, depEdges)
    val r2 = stepClosure(depEdges, r1)
    val r3 = stepClosure(depEdges, r2)
    val cyc = r3.filter(p => p._1 == p._2).size()
    val has3Hop = r3.contains(("health_condition", "derived_hop3"))
    all {
      ascentReach' = r3,
      ascentSccCycles' = ascentSccCycles + cyc,
      reachedAscentFixpoint' = (reachedAscentFixpoint or has3Hop),
      lastL0Toks' = 378,
      lastL1Toks' = 365,
      nodes' = nodes,
      activeSlabs' = activeSlabs,
      depEdges' = depEdges,
      rootChanged' = rootChanged,
      crossTenantLeaks' = crossTenantLeaks,
      crossWindowLeaks' = crossWindowLeaks,
      staleCascadeLeaks' = staleCascadeLeaks,
      slabCollisions' = slabCollisions,
      reachedMultiWindow' = reachedMultiWindow,
      reachedMultiTenant' = reachedMultiTenant,
      reachedMemeCascade' = reachedMemeCascade,
      reachedMemeAbsence' = reachedMemeAbsence,
      reachedMemeDeletion' = reachedMemeDeletion
    }
  }

  // MEME Change+Delete Event: root changes + cascaded replacement + absence + tombstone (Theorem 87)
  action applyMemeChangeAndDeleteEvent = {
    val postCascadeNode: MemNode = {
      id: "n_t1_w1_med_post", tenant: "T1", window: "W1", mode: "committed", branch: 0,
      auth: 3, tombstoned: false, dependsOnRoot: true, staleAfterRootChange: false, hasPostCascadeVal: true
    }
    val nextNodes = nodes.union(Set(postCascadeNode))
    val visAfter = visibleFor(nextNodes, "T1", "W1", 0, true)
    val staleLeak = visAfter.filter(n => n.id == "n_t1_w1_med_pre" or n.id == "n_t1_w1_appt_abs" or n.id == "n_t1_w1_partner_del").size()
    val hasPost = visAfter.exists(n => n.id == "n_t1_w1_med_post")
    val absentOk = not(visAfter.exists(n => n.id == "n_t1_w1_appt_abs"))
    val delOk = not(visAfter.exists(n => n.id == "n_t1_w1_partner_del"))
    all {
      not(rootChanged),
      rootChanged' = true,
      nodes' = nextNodes,
      staleCascadeLeaks' = staleCascadeLeaks + staleLeak,
      reachedMemeCascade' = hasPost,
      reachedMemeAbsence' = absentOk,
      reachedMemeDeletion' = delOk,
      activeSlabs' = activeSlabs,
      depEdges' = depEdges,
      ascentReach' = ascentReach,
      ascentSccCycles' = ascentSccCycles,
      lastL0Toks' = lastL0Toks,
      lastL1Toks' = lastL1Toks,
      crossTenantLeaks' = crossTenantLeaks,
      crossWindowLeaks' = crossWindowLeaks,
      slabCollisions' = slabCollisions,
      reachedMultiWindow' = reachedMultiWindow,
      reachedMultiTenant' = reachedMultiTenant,
      reachedAscentFixpoint' = reachedAscentFixpoint
    }
  }

  action step = any {
    openConcurrentWhatIfWindow,
    escalateMultiTenantAndLongContext,
    runAscentCausalCutFixpoint,
    applyMemeChangeAndDeleteEvent
  }

  // 8 Safety Invariants
  val invZeroCrossTenantLeaks   = crossTenantLeaks == 0
  val invZeroCrossWindowLeaks   = crossWindowLeaks == 0
  val invZeroSlabCollisions     = slabCollisions == 0
  val invZeroStaleCascadeLeaks  = staleCascadeLeaks == 0
  val invZeroAscentSccCycles    = ascentSccCycles == 0
  val invZeroFoldL0Budget       = lastL0Toks < FOLD_LIMIT
  val invZeroFoldL1Budget       = lastL1Toks < FOLD_LIMIT
  val invAscentIdempotent       = stepClosure(depEdges, ascentReach) == ascentReach or ascentReach.size() == 0

  val invAllSafety = all {
    invZeroCrossTenantLeaks,
    invZeroCrossWindowLeaks,
    invZeroSlabCollisions,
    invZeroStaleCascadeLeaks,
    invZeroAscentSccCycles,
    invZeroFoldL0Budget,
    invZeroFoldL1Budget,
    invAscentIdempotent
  }

  val invCornerNotAllReached = not(
    reachedMultiWindow and
    reachedMultiTenant and
    reachedAscentFixpoint and
    reachedMemeCascade and
    reachedMemeAbsence and
    reachedMemeDeletion
  )
}
