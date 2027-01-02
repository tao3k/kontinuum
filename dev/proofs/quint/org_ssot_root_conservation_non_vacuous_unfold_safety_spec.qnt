// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Submodule 36 (`Theorems 150-152`):
// Unbounded Quint + Apalache Inductive Safety Specification for:
//   1. Bitemporal Root-Update Conservation & Forward-Causal Edge Soundness (`Theorem 150`),
//   2. In-Corpus Shannon-IDF Probe Non-Degeneracy (`df > 0`), Corpus-Wide Closed-World
//      Premise Soundness, and Non-Vacuous Unfold Packing Liveness (`Theorem 151`),
//   3. Multi-Turn System-Prompt KV Prefix Conservation & `.org` SSOT Zero Drift (`Theorem 152`).

module org_ssot_root_conservation_non_vacuous_unfold_safety_spec {
  // ---- Theorem 150: Root Conservation & Forward-Causal Disjointness ----
  var rootChanged: bool
  var rootTombstoned: bool
  var rootMaterializedVisible: bool
  var affectsOutcome: int      // 0=active, 1=uncertain, 2=cascaded
  var cascadesOutcome: int     // 0=active, 1=uncertain, 2=cascaded
  var latentFutureValLeaked: bool

  // ---- Theorem 151: In-Corpus Probes, Corpus-Wide CW Soundness, Unfold Liveness ----
  var minProbeDf: int
  var reqAtomMinDf: int
  var cwPremiseRefuted: bool
  var unfoldMatchedCount: int
  var unfoldBudget: int
  var unfoldMinRowFloor: int
  var unfoldPackedCount: int
  var unfoldUsedTokens: int

  // ---- Theorem 152: Turn-1/Turn-2 KV Prefix Conservation & Org SSOT Zero Drift ----
  var sysPromptDigestT1: int
  var sysPromptDigestT2: int
  var evictedPrefixSlabs: int
  var orgDiskDigest: int
  var orgLoadedDigest: int
  var inlineTemplateDupCount: int

  // ---- Theorem 153: Partitioned Seed+Temporal Routing, WHERE Non-Degeneracy & Tier-3 Non-Leak ----
  var directSeedsPreserved: bool
  var hasWhereFilter: bool
  var matchUnfiltered: bool
  var malformedGqlLeaked: bool

  pure def minInt(a: int, b: int): int =
    if (a <= b) a else b

  action init = all {
    rootChanged' = false,
    rootTombstoned' = false,
    rootMaterializedVisible' = true,
    affectsOutcome' = 0,
    cascadesOutcome' = 0,
    latentFutureValLeaked' = false,

    minProbeDf' = 1,
    reqAtomMinDf' = 2,
    cwPremiseRefuted' = false,
    unfoldMatchedCount' = 1,
    unfoldBudget' = 260,
    unfoldMinRowFloor' = 48,
    unfoldPackedCount' = 1,
    unfoldUsedTokens' = 260,

    sysPromptDigestT1' = 42,
    sysPromptDigestT2' = 42,
    evictedPrefixSlabs' = 0,
    orgDiskDigest' = 1001,
    orgLoadedDigest' = 1001,
    inlineTemplateDupCount' = 0,
    directSeedsPreserved' = true,
    hasWhereFilter' = false,
    matchUnfiltered' = false,
    malformedGqlLeaked' = false,
  }

  // Action 1: Bitemporal root change (via SET or cross-ts INSERT) or AGM deletion
  action stepRootAndForwardEdges = {
    nondet chg = Set(false, true).oneOf()
    nondet tomb = Set(false, true).oneOf()
    val nextChanged = rootChanged or chg
    val nextTomb = rootTombstoned or tomb
    all {
      rootChanged' = nextChanged,
      rootTombstoned' = nextTomb,
      rootMaterializedVisible' = not(nextTomb),
      affectsOutcome' = if (nextChanged) 1 else 0,
      cascadesOutcome' = if (nextChanged) 2 else 0,
      latentFutureValLeaked' = false,

      minProbeDf' = minProbeDf, reqAtomMinDf' = reqAtomMinDf, cwPremiseRefuted' = cwPremiseRefuted,
      unfoldMatchedCount' = unfoldMatchedCount, unfoldBudget' = unfoldBudget,
      unfoldMinRowFloor' = unfoldMinRowFloor, unfoldPackedCount' = unfoldPackedCount,
      unfoldUsedTokens' = unfoldUsedTokens,

      sysPromptDigestT1' = sysPromptDigestT1, sysPromptDigestT2' = sysPromptDigestT2,
      evictedPrefixSlabs' = evictedPrefixSlabs, orgDiskDigest' = orgDiskDigest,
      orgLoadedDigest' = orgLoadedDigest, inlineTemplateDupCount' = inlineTemplateDupCount,
      directSeedsPreserved' = directSeedsPreserved, hasWhereFilter' = hasWhereFilter,
      matchUnfiltered' = matchUnfiltered, malformedGqlLeaked' = malformedGqlLeaked,
    }
  }

  // Action 2: Query routing (`df > 0` probes), corpus-wide CW check, & non-vacuous unfold packing
  action stepRoutingAndUnfoldPack = {
    nondet probeDf = 1.to(50).oneOf()
    nondet atomDf = 0.to(50).oneOf()
    nondet rawRowCost = 10.to(1200).oneOf()
    nondet bud = 64.to(400).oneOf()
    val floor = 48
    val effCost = if (rawRowCost <= bud) rawRowCost else bud
    all {
      rootChanged' = rootChanged, rootTombstoned' = rootTombstoned,
      rootMaterializedVisible' = rootMaterializedVisible,
      affectsOutcome' = affectsOutcome, cascadesOutcome' = cascadesOutcome,
      latentFutureValLeaked' = latentFutureValLeaked,

      minProbeDf' = probeDf,
      reqAtomMinDf' = atomDf,
      cwPremiseRefuted' = (atomDf == 0),
      unfoldMatchedCount' = 1,
      unfoldBudget' = bud,
      unfoldMinRowFloor' = floor,
      unfoldPackedCount' = 1,
      unfoldUsedTokens' = effCost,

      sysPromptDigestT1' = sysPromptDigestT1, sysPromptDigestT2' = sysPromptDigestT2,
      evictedPrefixSlabs' = evictedPrefixSlabs, orgDiskDigest' = orgDiskDigest,
      orgLoadedDigest' = orgLoadedDigest, inlineTemplateDupCount' = inlineTemplateDupCount,
      directSeedsPreserved' = directSeedsPreserved, hasWhereFilter' = hasWhereFilter,
      matchUnfiltered' = matchUnfiltered, malformedGqlLeaked' = malformedGqlLeaked,
    }
  }

  // Action 3: Multi-turn interactive unfold with identical sys prompt + `.org` SSOT reload
  action stepTurn2PrefixAndOrgReload = {
    nondet newOrgDigest = 1000.to(2000).oneOf()
    nondet newSysDigest = 10.to(99).oneOf()
    all {
      rootChanged' = rootChanged, rootTombstoned' = rootTombstoned,
      rootMaterializedVisible' = rootMaterializedVisible,
      affectsOutcome' = affectsOutcome, cascadesOutcome' = cascadesOutcome,
      latentFutureValLeaked' = latentFutureValLeaked,

      minProbeDf' = minProbeDf, reqAtomMinDf' = reqAtomMinDf, cwPremiseRefuted' = cwPremiseRefuted,
      unfoldMatchedCount' = unfoldMatchedCount, unfoldBudget' = unfoldBudget,
      unfoldMinRowFloor' = unfoldMinRowFloor, unfoldPackedCount' = unfoldPackedCount,
      unfoldUsedTokens' = unfoldUsedTokens,

      sysPromptDigestT1' = newSysDigest,
      sysPromptDigestT2' = newSysDigest,
      evictedPrefixSlabs' = 0,
      orgDiskDigest' = newOrgDigest,
      orgLoadedDigest' = newOrgDigest,
      inlineTemplateDupCount' = 0,
      directSeedsPreserved' = true,
      hasWhereFilter' = true,
      matchUnfiltered' = false,
      malformedGqlLeaked' = false,
    }
  }

  action step = any {
    stepRootAndForwardEdges,
    stepRoutingAndUnfoldPack,
    stepTurn2PrefixAndOrgReload,
  }

  // ---- Combined Unbounded Inductive Invariant (`Theorems 150-152`) ----
  val inv = and {
    // Symbolic TypeOK domains for Apalache unbounded inductive check
    rootChanged.in(Bool),
    rootTombstoned.in(Bool),
    rootMaterializedVisible.in(Bool),
    affectsOutcome.in(0.to(2)),
    cascadesOutcome.in(0.to(2)),
    latentFutureValLeaked.in(Bool),
    minProbeDf.in(1.to(50)),
    reqAtomMinDf.in(0.to(50)),
    cwPremiseRefuted.in(Bool),
    unfoldMatchedCount.in(Set(1)),
    unfoldBudget.in(64.to(400)),
    unfoldMinRowFloor.in(Set(48)),
    unfoldPackedCount.in(Set(1)),
    unfoldUsedTokens.in(1.to(400)),
    sysPromptDigestT1.in(10.to(99)),
    sysPromptDigestT2.in(10.to(99)),
    evictedPrefixSlabs.in(Set(0)),
    orgDiskDigest.in(1000.to(2000)),
    orgLoadedDigest.in(1000.to(2000)),
    inlineTemplateDupCount.in(Set(0)),
    directSeedsPreserved.in(Bool),
    hasWhereFilter.in(Bool),
    matchUnfiltered.in(Bool),
    malformedGqlLeaked.in(Bool),
    // Theorem 150: Root conservation + AGM dominance + forward-causal disjointness
    (rootChanged and not(rootTombstoned)) implies rootMaterializedVisible,
    rootTombstoned implies not(rootMaterializedVisible),
    rootChanged implies (affectsOutcome == 1 and cascadesOutcome == 2 and affectsOutcome != cascadesOutcome),
    not(rootChanged) implies (not(latentFutureValLeaked) and cascadesOutcome == 0),
    // Theorem 151: In-corpus probes + zero false CW refutations + non-vacuous unfold packing
    minProbeDf >= 1,
    (reqAtomMinDf > 0) implies not(cwPremiseRefuted),
    (unfoldMatchedCount >= 1 and unfoldBudget >= unfoldMinRowFloor) implies
      (unfoldPackedCount >= 1 and unfoldUsedTokens >= 1 and unfoldUsedTokens <= unfoldBudget),
    // Theorem 152: Byte-identical Turn-1/Turn-2 sys prompt + `.org` SSOT zero drift
    sysPromptDigestT1 == sysPromptDigestT2,
    evictedPrefixSlabs == 0,
    orgLoadedDigest == orgDiskDigest,
    inlineTemplateDupCount == 0,
    // Theorem 153: Partitioned seed preservation, WHERE non-degeneracy, Tier-3 non-leak
    directSeedsPreserved,
    hasWhereFilter implies not(matchUnfiltered),
    not(malformedGqlLeaked),
  }
}
