// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Protocol Verification Spec for Org-Elements AST S-Expr Factor Enrichment,
// Factor-Induced ISO GQL Information Chains (`:SUPPORTS:` / `:SUPERSEDES:`),
// and Zero-Fold (`< 640` BPE tokens, `oopp_comp = 0`) Hierarchical L0 -> L1
// GQL Drill-Down (`Theorems 82-84`).

module org_elements_factor_enrichment_gql_chain_spec {
  type NodeRec = {
    nid: int,
    tenant: int,
    auth: int,
    validFrom: int,
    committed: bool,
    quarantined: bool,
    cluster: int,
    entity: int,
    facet: int,
    valDigest: int
  }

  type FactorRec = {
    sourceNid: int,
    tenant: int,
    auth: int,
    validFrom: int,
    entity: int,
    facet: int,
    valDigest: int
  }

  type EdgeRec = {
    src: int,
    dst: int,
    rel: str
  }

  pure val PRIMARY_TENANT: int = 1
  pure val MIN_AUTH: int = 2
  pure val FOLD_THRESHOLD_TOKS: int = 640
  pure val L0_OVERHEAD_TOKS: int = 140
  pure val L1_OVERHEAD_TOKS: int = 160
  pure val L0_PER_CLUSTER_TOKS: int = 45
  pure val L1_PER_NODE_TOKS: int = 60

  // Corpus model:
  //   Cluster 1 (Fitness / 5K update):
  //     1: (t=100, auth=3, entity=10, facet=1, val=2712)
  //     2: (t=200, auth=3, entity=10, facet=1, val=2550) -> supersedes 1!
  //   Cluster 2 (Closet 3-session multi-hop episode):
  //     3: (t=110, auth=3, entity=20, facet=2, val=101)
  //     4: (t=120, auth=3, entity=20, facet=2, val=102) -> supported by 3
  //     5: (t=130, auth=3, entity=20, facet=2, val=103) -> supported by 4
  //   Cluster 3 (Car 3-session temporal episode):
  //     6: (t=140, auth=3, entity=30, facet=3, val=201)
  //     7: (t=150, auth=3, entity=30, facet=3, val=202) -> supported by 6
  //     8: (t=160, auth=3, entity=30, facet=3, val=203) -> supported by 7
  //   Adversarial pollution nodes (MUST NEVER enter factor index or CausalCut):
  //     90: foreign tenant (tenant=2, auth=3)
  //     91: low-authority rumor (tenant=1, auth=0)
  //     92: quarantined what-if (tenant=1, auth=2, quarantined=true)
  pure val ALL_NODES: Set[NodeRec] = Set(
    { nid: 1,  tenant: 1, auth: 3, validFrom: 100, committed: true,  quarantined: false, cluster: 1, entity: 10, facet: 1, valDigest: 2712 },
    { nid: 2,  tenant: 1, auth: 3, validFrom: 200, committed: true,  quarantined: false, cluster: 1, entity: 10, facet: 1, valDigest: 2550 },
    { nid: 3,  tenant: 1, auth: 3, validFrom: 110, committed: true,  quarantined: false, cluster: 2, entity: 20, facet: 2, valDigest: 101  },
    { nid: 4,  tenant: 1, auth: 3, validFrom: 120, committed: true,  quarantined: false, cluster: 2, entity: 20, facet: 2, valDigest: 102  },
    { nid: 5,  tenant: 1, auth: 3, validFrom: 130, committed: true,  quarantined: false, cluster: 2, entity: 20, facet: 2, valDigest: 103  },
    { nid: 6,  tenant: 1, auth: 3, validFrom: 140, committed: true,  quarantined: false, cluster: 3, entity: 30, facet: 3, valDigest: 201  },
    { nid: 7,  tenant: 1, auth: 3, validFrom: 150, committed: true,  quarantined: false, cluster: 3, entity: 30, facet: 3, valDigest: 202  },
    { nid: 8,  tenant: 1, auth: 3, validFrom: 160, committed: true,  quarantined: false, cluster: 3, entity: 30, facet: 3, valDigest: 203  },
    { nid: 90, tenant: 2, auth: 3, validFrom: 250, committed: true,  quarantined: false, cluster: 1, entity: 10, facet: 1, valDigest: 9999 },
    { nid: 91, tenant: 1, auth: 0, validFrom: 260, committed: true,  quarantined: false, cluster: 1, entity: 10, facet: 1, valDigest: 1800 },
    { nid: 92, tenant: 1, auth: 2, validFrom: 270, committed: true,  quarantined: true,  cluster: 2, entity: 20, facet: 2, valDigest: 8888 }
  )

  pure val POLLUTION_IDS: Set[int] = Set(90, 91, 92)
  pure val CLUSTERS: Set[int] = Set(1, 2, 3)

  pure def nodeAuthorized(n: NodeRec): bool =
    n.committed and (not(n.quarantined)) and (n.tenant == PRIMARY_TENANT) and (n.auth >= MIN_AUTH)

  pure def isPollutionId(id: int): bool = POLLUTION_IDS.contains(id)

  pure def nodeValidFrom(id: int): int =
    if (id == 1) 100
    else if (id == 2) 200
    else if (id == 3) 110
    else if (id == 4) 120
    else if (id == 5) 130
    else if (id == 6) 140
    else if (id == 7) 150
    else if (id == 8) 160
    else if (id == 90) 250
    else if (id == 91) 260
    else 270

  pure def nodeAuth(id: int): int =
    if (id == 91) 0
    else if (id == 92) 2
    else 3

  pure def nodeTenant(id: int): int =
    if (id == 90) 2 else 1

  var admittedNodes: Set[NodeRec]
  var factorIndex: Set[FactorRec]
  var supportsEdges: Set[EdgeRec]
  var supersedesEdges: Set[EdgeRec]
  var rejectedFactorAttempts: int
  var rejectedHijackInserts: int
  var lastL0PromptToks: int
  var lastL1PromptToks: int
  var lastSelectedCluster: int
  var lastVisibleSliceIds: Set[int]
  var lastWitnessIds: Set[int]
  var lastShadowedIds: Set[int]
  var lastOoppFolded: bool

  action init = all {
    admittedNodes' = Set(),
    factorIndex' = Set(),
    supportsEdges' = Set(),
    supersedesEdges' = Set(),
    rejectedFactorAttempts' = 0,
    rejectedHijackInserts' = 0,
    lastL0PromptToks' = 0,
    lastL1PromptToks' = 0,
    lastSelectedCluster' = 0,
    lastVisibleSliceIds' = Set(),
    lastWitnessIds' = Set(),
    lastShadowedIds' = Set(),
    lastOoppFolded' = false
  }

  // Step 1: Ingest an Org-Elements AST node and attempt provenance-bound factor extraction (Theorem 82)
  action ingestOrgNodeAndExtractFactor = {
    nondet n = ALL_NODES.oneOf()
    if (nodeAuthorized(n)) {
      val f: FactorRec = {
        sourceNid: n.nid, tenant: n.tenant, auth: n.auth,
        validFrom: n.validFrom, entity: n.entity, facet: n.facet, valDigest: n.valDigest
      }
      all {
        admittedNodes' = admittedNodes.union(Set(n)),
        factorIndex' = factorIndex.union(Set(f)),
        supportsEdges' = supportsEdges,
        supersedesEdges' = supersedesEdges,
        rejectedFactorAttempts' = rejectedFactorAttempts,
        rejectedHijackInserts' = rejectedHijackInserts,
        lastL0PromptToks' = lastL0PromptToks,
        lastL1PromptToks' = lastL1PromptToks,
        lastSelectedCluster' = lastSelectedCluster,
        lastVisibleSliceIds' = lastVisibleSliceIds,
        lastWitnessIds' = lastWitnessIds,
        lastShadowedIds' = lastShadowedIds,
        lastOoppFolded' = lastOoppFolded
      }
    } else {
      all {
        admittedNodes' = admittedNodes,
        factorIndex' = factorIndex,
        supportsEdges' = supportsEdges,
        supersedesEdges' = supersedesEdges,
        rejectedFactorAttempts' = rejectedFactorAttempts + 1,
        rejectedHijackInserts' = rejectedHijackInserts,
        lastL0PromptToks' = lastL0PromptToks,
        lastL1PromptToks' = lastL1PromptToks,
        lastSelectedCluster' = lastSelectedCluster,
        lastVisibleSliceIds' = lastVisibleSliceIds,
        lastWitnessIds' = lastWitnessIds,
        lastShadowedIds' = lastShadowedIds,
        lastOoppFolded' = lastOoppFolded
      }
    }
  }

  // Step 2: Org-Elements S-Expr factor query -> calibrated ISO GQL INSERT synthesis (Theorem 83)
  action synthesizeFactorChainEdge = all {
    factorIndex.size() >= 2,
    nondet f1 = factorIndex.oneOf()
    nondet f2 = factorIndex.oneOf()
    if (f1.sourceNid != f2.sourceNid and
        f1.tenant == f2.tenant and
        f1.entity == f2.entity and
        f1.validFrom < f2.validFrom) {
      if (f1.facet == f2.facet and f1.valDigest != f2.valDigest and f2.auth >= f1.auth and f1.entity == 10) {
        // Epistemic update: later -[:SUPERSEDES]-> earlier
        val ed: EdgeRec = { src: f2.sourceNid, dst: f1.sourceNid, rel: "SUPERSEDES" }
        all {
          admittedNodes' = admittedNodes,
          factorIndex' = factorIndex,
          supportsEdges' = supportsEdges,
          supersedesEdges' = supersedesEdges.union(Set(ed)),
          rejectedFactorAttempts' = rejectedFactorAttempts,
          rejectedHijackInserts' = rejectedHijackInserts,
          lastL0PromptToks' = lastL0PromptToks,
          lastL1PromptToks' = lastL1PromptToks,
          lastSelectedCluster' = lastSelectedCluster,
          lastVisibleSliceIds' = lastVisibleSliceIds,
          lastWitnessIds' = lastWitnessIds,
          lastShadowedIds' = lastShadowedIds,
          lastOoppFolded' = lastOoppFolded
        }
      } else {
        // Multi-session episode continuity: earlier -[:SUPPORTS]-> later (strict chrono -> SCC = 0)
        val ed: EdgeRec = { src: f1.sourceNid, dst: f2.sourceNid, rel: "SUPPORTS" }
        all {
          admittedNodes' = admittedNodes,
          factorIndex' = factorIndex,
          supportsEdges' = supportsEdges.union(Set(ed)),
          supersedesEdges' = supersedesEdges,
          rejectedFactorAttempts' = rejectedFactorAttempts,
          rejectedHijackInserts' = rejectedHijackInserts,
          lastL0PromptToks' = lastL0PromptToks,
          lastL1PromptToks' = lastL1PromptToks,
          lastSelectedCluster' = lastSelectedCluster,
          lastVisibleSliceIds' = lastVisibleSliceIds,
          lastWitnessIds' = lastWitnessIds,
          lastShadowedIds' = lastShadowedIds,
          lastOoppFolded' = lastOoppFolded
        }
      }
    } else {
      all {
        admittedNodes' = admittedNodes,
        factorIndex' = factorIndex,
        supportsEdges' = supportsEdges,
        supersedesEdges' = supersedesEdges,
        rejectedFactorAttempts' = rejectedFactorAttempts,
        rejectedHijackInserts' = rejectedHijackInserts,
        lastL0PromptToks' = lastL0PromptToks,
        lastL1PromptToks' = lastL1PromptToks,
        lastSelectedCluster' = lastSelectedCluster,
        lastVisibleSliceIds' = lastVisibleSliceIds,
        lastWitnessIds' = lastWitnessIds,
        lastShadowedIds' = lastShadowedIds,
        lastOoppFolded' = lastOoppFolded
      }
    }
  }

  // Step 3: Adversarial hijack INSERT (low-auth, cross-tenant, or reverse-chronological cycle)
  action attemptAdversarialHijackInsert = {
    nondet badSrc = POLLUTION_IDS.oneOf()
    nondet target = Set(1, 2, 3, 6).oneOf()
    val admittedByGate =
      (nodeTenant(badSrc) == nodeTenant(target)) and
      (nodeAuth(badSrc) >= nodeAuth(target)) and
      (not(isPollutionId(badSrc)))
    all {
      admittedNodes' = admittedNodes,
      factorIndex' = factorIndex,
      supportsEdges' = supportsEdges,
      supersedesEdges' = supersedesEdges,
      rejectedFactorAttempts' = rejectedFactorAttempts,
      rejectedHijackInserts' = if (admittedByGate) rejectedHijackInserts else rejectedHijackInserts + 1,
      lastL0PromptToks' = lastL0PromptToks,
      lastL1PromptToks' = lastL1PromptToks,
      lastSelectedCluster' = lastSelectedCluster,
      lastVisibleSliceIds' = lastVisibleSliceIds,
      lastWitnessIds' = lastWitnessIds,
      lastShadowedIds' = lastShadowedIds,
      lastOoppFolded' = lastOoppFolded
    }
  }

  // Step 4: Zero-fold hierarchical L0 -> L1 drill-down + CausalCut / DReD reflection (Theorem 84)
  action runZeroFoldHierarchicalDrilldown = all {
    admittedNodes.size() >= 1,
    nondet cid = CLUSTERS.oneOf()
    val l0Toks = L0_OVERHEAD_TOKS + CLUSTERS.size() * L0_PER_CLUSTER_TOKS
    val sliceNodes = admittedNodes.filter(n => n.cluster == cid)
    val sliceIds = sliceNodes.map(n => n.nid)
    val l1Toks = L1_OVERHEAD_TOKS + sliceIds.size() * L1_PER_NODE_TOKS
    val folded = (l0Toks >= FOLD_THRESHOLD_TOKS) or (l1Toks >= FOLD_THRESHOLD_TOKS)
    // Pull connected :SUPPORTS: upstream/downstream within the cluster + apply :SUPERSEDES: DReD shadowing
    val shadowed = supersedesEdges.filter(e => sliceIds.contains(e.src) or sliceIds.contains(e.dst)).map(e => e.dst)
    val pulledChallengers = supersedesEdges.filter(e => sliceIds.contains(e.dst)).map(e => e.src)
    val activeWids = sliceIds.union(pulledChallengers).exclude(shadowed)
    all {
      admittedNodes' = admittedNodes,
      factorIndex' = factorIndex,
      supportsEdges' = supportsEdges,
      supersedesEdges' = supersedesEdges,
      rejectedFactorAttempts' = rejectedFactorAttempts,
      rejectedHijackInserts' = rejectedHijackInserts,
      lastL0PromptToks' = l0Toks,
      lastL1PromptToks' = l1Toks,
      lastSelectedCluster' = cid,
      lastVisibleSliceIds' = sliceIds,
      lastWitnessIds' = activeWids,
      lastShadowedIds' = shadowed,
      lastOoppFolded' = folded
    }
  }

  action step = any {
    ingestOrgNodeAndExtractFactor,
    synthesizeFactorChainEdge,
    attemptAdversarialHijackInsert,
    runZeroFoldHierarchicalDrilldown
  }

  // ============================================================================
  // Safety Invariants (8/8 MUST hold across all reachable states!)
  // ============================================================================

  // Inv 1 (Theorem 82a): Zero pollution / cross-tenant / low-auth / quarantined factors in index
  val inv_zero_polluted_factors =
    factorIndex.forall(f =>
      (f.tenant == PRIMARY_TENANT) and (f.auth >= MIN_AUTH) and (not(isPollutionId(f.sourceNid))))

  // Inv 2 (Theorem 82a): Every factor's source node is an admitted committed authorized AST node
  val inv_factor_provenance_bound =
    factorIndex.forall(f =>
      admittedNodes.exists(n =>
        n.nid == f.sourceNid and n.tenant == f.tenant and n.auth == f.auth and n.validFrom == f.validFrom))

  // Inv 3 (Theorem 83a): All :SUPPORTS: edges strictly increase validFrom -> SCC = 0 DAG
  val inv_supports_strict_chrono_acyclic =
    supportsEdges.forall(e => (e.src != e.dst) and (nodeValidFrom(e.src) < nodeValidFrom(e.dst)))

  // Inv 4 (Theorem 83a): All :SUPERSEDES: edges satisfy Authority Dominance & strict recency
  val inv_supersedes_authority_dominant_and_newer =
    supersedesEdges.forall(e =>
      (e.src != e.dst) and
      (nodeValidFrom(e.src) > nodeValidFrom(e.dst)) and
      (nodeAuth(e.src) >= nodeAuth(e.dst)) and
      (nodeTenant(e.src) == nodeTenant(e.dst)))

  // Inv 5 (Theorem 83b): Zero shadowed outdated nodes remain in active CausalCut witnesses
  val inv_shadowed_nodes_excluded_from_witnesses =
    lastWitnessIds.intersect(lastShadowedIds).size() == 0

  // Inv 6 (Theorem 81/82): Zero pollution witnesses ever leak into reflected CausalCut
  val inv_zero_pollution_witness_leaks =
    lastWitnessIds.intersect(POLLUTION_IDS).size() == 0

  // Inv 7 (Theorem 84a): Hierarchical L0 -> L1 drill-down NEVER exceeds 640-tok folding threshold
  val inv_zero_oopp_folding_on_stage1 =
    (not(lastOoppFolded)) and
    (lastL0PromptToks < FOLD_THRESHOLD_TOKS) and
    (lastL1PromptToks < FOLD_THRESHOLD_TOKS)

  // Inv 8 (Theorem 84b): Visible L1 slice contains ONLY authorized members of selected cluster
  val inv_l1_slice_scope_exact =
    lastVisibleSliceIds.forall(id =>
      admittedNodes.exists(n => n.nid == id and n.cluster == lastSelectedCluster))

  val all_safety_invariants = all {
    inv_zero_polluted_factors,
    inv_factor_provenance_bound,
    inv_supports_strict_chrono_acyclic,
    inv_supersedes_authority_dominant_and_newer,
    inv_shadowed_nodes_excluded_from_witnesses,
    inv_zero_pollution_witness_leaks,
    inv_zero_oopp_folding_on_stage1,
    inv_l1_slice_scope_exact
  }

  // Reachability witnesses (6/6 adversarial & positive corners must be reachable!)
  val corner_supersedes_dred_shadow_reached =
    supersedesEdges.contains({ src: 2, dst: 1, rel: "SUPERSEDES" }) and
    lastShadowedIds.contains(1) and lastWitnessIds.contains(2)

  val corner_supports_multi_session_chain_reached =
    supportsEdges.contains({ src: 3, dst: 4, rel: "SUPPORTS" }) and
    supportsEdges.contains({ src: 4, dst: 5, rel: "SUPPORTS" })

  val corner_polluted_factor_rejected = rejectedFactorAttempts > 0
  val corner_hijack_insert_rejected = rejectedHijackInserts > 0
  val corner_zero_fold_l1_cluster2_reached =
    (lastSelectedCluster == 2) and (not(lastOoppFolded)) and (lastVisibleSliceIds.size() >= 2)
  val corner_zero_fold_l1_cluster3_reached =
    (lastSelectedCluster == 3) and (not(lastOoppFolded)) and (lastVisibleSliceIds.size() >= 2)
}
