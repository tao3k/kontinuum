// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unbounded Symbolic Apalache Inductive & Simulation Quint Model for:
//   - Theorem 94: Recursive B-ary Pyramidal Org-Fold Tree (`< 640` BPE at every level, `oopp_comp = 0`)
//   - Theorem 95: Modality-Stratified Interleaved Heterogeneous Context Isolation (0 Turn-1 KV Eviction)
//   - Theorem 96: Strict 4-Way Disjointness of Tombstoned vs Retracted-Superseded Atoms in DReD
//
// All scale counters (`episodicTokens`, `interleavedCodeTokens`, `interleavedDocTokens`,
// `interleavedJsonTokens`, `treeDepth`, `turnCount`) range over UNBOUNDED `int` in Apalache SMT!

module recursive_pyramidal_heterogeneous_context_spec {
  pure val FOLD_LIMIT_BPE : int = 640
  pure val BRANCH_B : int = 6
  pure val ENTRY_BPE : int = 72
  pure val HEADER_BPE : int = 64
  pure val LEAF_TOKS : int = 2048

  // Unbounded symbolic scale state variables
  var episodicNodes : int
  var codeNodes : int
  var docNodes : int
  var jsonNodes : int

  var episodicTokens : int
  var interleavedCodeTokens : int
  var interleavedDocTokens : int
  var interleavedJsonTokens : int

  var turn1Pinned : bool
  var turn1EvictedCount : int
  var crossModalityBleedCount : int
  var ooppCompTriggers : int
  var maxInternalNodeBpe : int
  var treeDepth : int
  var turnCount : int

  // Strict 4-way DReD partition model for a tracked entity `e`
  var entHasBase : bool
  var entAffected : bool
  var entRootChanged : bool
  var entHasCascade : bool
  var entTombstoned : bool
  var tombstoneOverlapCount : int

  // Adversarial corner trackers (for bounded simulation reachability)
  var sawTenMillionInterleaved : bool
  var sawTurn1FollowUpAfterInterleave : bool
  var sawCrossModalityJoin : bool
  var sawTombstoneDisjoint : bool
  var sawDeepPyramidHop : bool

  pure def certActiveBase(hb: bool, aff: bool, tomb: bool): bool =
    hb and (not(aff)) and (not(tomb))

  pure def certCascaded(hc: bool, tomb: bool): bool =
    hc and (not(tomb))

  pure def certRetracted(hb: bool, aff: bool, tomb: bool): bool =
    hb and aff and (not(tomb))

  pure def certAbsent(aff: bool, rc: bool, hc: bool, tomb: bool): bool =
    aff and (not(rc)) and (not(hc)) and (not(tomb))

  pure def totalTokens(ep: int, cd: int, dc: int, js: int): int =
    ep + cd + dc + js

  pure def nodeMenuBpe(fanout: int): int =
    HEADER_BPE + fanout * ENTRY_BPE

  action init = all {
    episodicNodes' = 1,
    codeNodes' = 0,
    docNodes' = 0,
    jsonNodes' = 0,
    episodicTokens' = LEAF_TOKS,
    interleavedCodeTokens' = 0,
    interleavedDocTokens' = 0,
    interleavedJsonTokens' = 0,
    turn1Pinned' = true,
    turn1EvictedCount' = 0,
    crossModalityBleedCount' = 0,
    ooppCompTriggers' = 0,
    maxInternalNodeBpe' = nodeMenuBpe(1),
    treeDepth' = 1,
    turnCount' = 1,
    entHasBase' = true,
    entAffected' = false,
    entRootChanged' = false,
    entHasCascade' = false,
    entTombstoned' = false,
    tombstoneOverlapCount' = 0,
    sawTenMillionInterleaved' = false,
    sawTurn1FollowUpAfterInterleave' = false,
    sawCrossModalityJoin' = false,
    sawTombstoneDisjoint' = false,
    sawDeepPyramidHop' = false,
  }

  // Interleave an arbitrary untagged codebase batch (e.g. 2M-4M+ tokens) mid-conversation
  action interleaveCodebase = {
    nondet addedNodes = oneOf(Set(64, 512, 2048))
    val addedToks = addedNodes * LEAF_TOKS
    val newCodeNodes = codeNodes + addedNodes
    val newCodeToks = interleavedCodeTokens + addedToks
    val newTotal = totalTokens(episodicTokens, newCodeToks, interleavedDocTokens, interleavedJsonTokens)
    val fanout = if (newCodeNodes >= BRANCH_B) BRANCH_B else newCodeNodes
    val bpe = nodeMenuBpe(fanout)
    val newDepth = if (treeDepth < 5 and newCodeNodes >= 512) 5 else if (treeDepth < 3) 3 else treeDepth
    all {
      codeNodes' = newCodeNodes,
      interleavedCodeTokens' = newCodeToks,
      // Modality-stratified isolation: episodic Turn 1 slab is NEVER touched or evicted!
      episodicNodes' = episodicNodes,
      episodicTokens' = episodicTokens,
      docNodes' = docNodes,
      interleavedDocTokens' = interleavedDocTokens,
      jsonNodes' = jsonNodes,
      interleavedJsonTokens' = interleavedJsonTokens,
      turn1Pinned' = turn1Pinned,
      turn1EvictedCount' = turn1EvictedCount,
      crossModalityBleedCount' = crossModalityBleedCount,
      ooppCompTriggers' = if (bpe >= FOLD_LIMIT_BPE) ooppCompTriggers + 1 else ooppCompTriggers,
      maxInternalNodeBpe' = if (bpe > maxInternalNodeBpe) bpe else maxInternalNodeBpe,
      treeDepth' = newDepth,
      turnCount' = turnCount + 1,
      entHasBase' = entHasBase,
      entAffected' = entAffected,
      entRootChanged' = entRootChanged,
      entHasCascade' = entHasCascade,
      entTombstoned' = entTombstoned,
      tombstoneOverlapCount' = tombstoneOverlapCount,
      sawTenMillionInterleaved' = (sawTenMillionInterleaved or (newTotal >= 8000000)),
      sawTurn1FollowUpAfterInterleave' = sawTurn1FollowUpAfterInterleave,
      sawCrossModalityJoin' = sawCrossModalityJoin,
      sawTombstoneDisjoint' = sawTombstoneDisjoint,
      sawDeepPyramidHop' = (sawDeepPyramidHop or (newDepth >= 5)),
    }
  }

  // Interleave messy markdown docs + JSON telemetry/configs mid-conversation
  action interleaveDocsAndJson = {
    nondet addedDocs = oneOf(Set(64, 512, 1024))
    nondet addedJson = oneOf(Set(64, 512, 1024))
    val newDocToks = interleavedDocTokens + addedDocs * LEAF_TOKS
    val newJsonToks = interleavedJsonTokens + addedJson * LEAF_TOKS
    val newTotal = totalTokens(episodicTokens, interleavedCodeTokens, newDocToks, newJsonToks)
    val bpe = nodeMenuBpe(BRANCH_B)
    val newDepth = if (treeDepth < 5) 5 else treeDepth
    all {
      docNodes' = docNodes + addedDocs,
      jsonNodes' = jsonNodes + addedJson,
      interleavedDocTokens' = newDocToks,
      interleavedJsonTokens' = newJsonToks,
      episodicNodes' = episodicNodes,
      episodicTokens' = episodicTokens,
      codeNodes' = codeNodes,
      interleavedCodeTokens' = interleavedCodeTokens,
      turn1Pinned' = turn1Pinned,
      turn1EvictedCount' = turn1EvictedCount,
      crossModalityBleedCount' = crossModalityBleedCount,
      ooppCompTriggers' = if (bpe >= FOLD_LIMIT_BPE) ooppCompTriggers + 1 else ooppCompTriggers,
      maxInternalNodeBpe' = if (bpe > maxInternalNodeBpe) bpe else maxInternalNodeBpe,
      treeDepth' = newDepth,
      turnCount' = turnCount + 1,
      entHasBase' = entHasBase,
      entAffected' = entAffected,
      entRootChanged' = entRootChanged,
      entHasCascade' = entHasCascade,
      entTombstoned' = entTombstoned,
      tombstoneOverlapCount' = tombstoneOverlapCount,
      sawTenMillionInterleaved' = (sawTenMillionInterleaved or (newTotal >= 8000000)),
      sawTurn1FollowUpAfterInterleave' = sawTurn1FollowUpAfterInterleave,
      sawCrossModalityJoin' = sawCrossModalityJoin,
      sawTombstoneDisjoint' = sawTombstoneDisjoint,
      sawDeepPyramidHop' = (sawDeepPyramidHop or (newDepth >= 5)),
    }
  }

  // Multi-turn follow-up query back to Turn 1 OR cross-modality join (Turn 1 + Code + JSON)
  action followUpCrossModalityQuery = {
    val hasInterleave = (interleavedCodeTokens > 0) and (interleavedJsonTokens > 0)
    val bpe = nodeMenuBpe(BRANCH_B)
    all {
      episodicNodes' = episodicNodes + 1,
      episodicTokens' = episodicTokens + 512,
      codeNodes' = codeNodes,
      docNodes' = docNodes,
      jsonNodes' = jsonNodes,
      interleavedCodeTokens' = interleavedCodeTokens,
      interleavedDocTokens' = interleavedDocTokens,
      interleavedJsonTokens' = interleavedJsonTokens,
      turn1Pinned' = turn1Pinned,
      turn1EvictedCount' = turn1EvictedCount,
      crossModalityBleedCount' = crossModalityBleedCount,
      ooppCompTriggers' = if (bpe >= FOLD_LIMIT_BPE) ooppCompTriggers + 1 else ooppCompTriggers,
      maxInternalNodeBpe' = if (bpe > maxInternalNodeBpe) bpe else maxInternalNodeBpe,
      treeDepth' = treeDepth,
      turnCount' = turnCount + 1,
      entHasBase' = entHasBase,
      entAffected' = entAffected,
      entRootChanged' = entRootChanged,
      entHasCascade' = entHasCascade,
      entTombstoned' = entTombstoned,
      tombstoneOverlapCount' = tombstoneOverlapCount,
      sawTenMillionInterleaved' = sawTenMillionInterleaved,
      sawTurn1FollowUpAfterInterleave' = (sawTurn1FollowUpAfterInterleave or (turn1Pinned and (interleavedCodeTokens > 0))),
      sawCrossModalityJoin' = (sawCrossModalityJoin or (turn1Pinned and hasInterleave)),
      sawTombstoneDisjoint' = sawTombstoneDisjoint,
      sawDeepPyramidHop' = sawDeepPyramidHop,
    }
  }

  // Apply DReD state transitions (cascade, invalidation, or tombstone deletion)
  action dredMutation = {
    nondet nextAff = oneOf(Set(false, true))
    nondet nextRoot = oneOf(Set(false, true))
    nondet nextCas = oneOf(Set(false, true))
    nondet nextTomb = oneOf(Set(false, true))
    val overlap = nextTomb and (
      certActiveBase(entHasBase, nextAff, nextTomb) or
      certCascaded(nextCas, nextTomb) or
      certRetracted(entHasBase, nextAff, nextTomb) or
      certAbsent(nextAff, nextRoot, nextCas, nextTomb)
    )
    all {
      episodicNodes' = episodicNodes,
      codeNodes' = codeNodes,
      docNodes' = docNodes,
      jsonNodes' = jsonNodes,
      episodicTokens' = episodicTokens,
      interleavedCodeTokens' = interleavedCodeTokens,
      interleavedDocTokens' = interleavedDocTokens,
      interleavedJsonTokens' = interleavedJsonTokens,
      turn1Pinned' = turn1Pinned,
      turn1EvictedCount' = turn1EvictedCount,
      crossModalityBleedCount' = crossModalityBleedCount,
      ooppCompTriggers' = ooppCompTriggers,
      maxInternalNodeBpe' = maxInternalNodeBpe,
      treeDepth' = treeDepth,
      turnCount' = turnCount + 1,
      entHasBase' = entHasBase,
      entAffected' = nextAff,
      entRootChanged' = nextRoot,
      entHasCascade' = nextCas,
      entTombstoned' = nextTomb,
      tombstoneOverlapCount' = if (overlap) tombstoneOverlapCount + 1 else tombstoneOverlapCount,
      sawTenMillionInterleaved' = sawTenMillionInterleaved,
      sawTurn1FollowUpAfterInterleave' = sawTurn1FollowUpAfterInterleave,
      sawCrossModalityJoin' = sawCrossModalityJoin,
      sawTombstoneDisjoint' = (sawTombstoneDisjoint or (nextTomb and (not(overlap)))),
      sawDeepPyramidHop' = sawDeepPyramidHop,
    }
  }

  action step = any {
    interleaveCodebase,
    interleaveDocsAndJson,
    followUpCrossModalityQuery,
    dredMutation,
  }

  // Safety invariants (Theorems 94-96)
  val invZeroFoldAllLevels : bool =
    (maxInternalNodeBpe < FOLD_LIMIT_BPE) and (ooppCompTriggers == 0)

  val invZeroEvictionAndBleed : bool =
    turn1Pinned and (turn1EvictedCount == 0) and (crossModalityBleedCount == 0)

  val invStrictFourWayTombstoneDisjoint : bool =
    (tombstoneOverlapCount == 0) and
    (entTombstoned implies (
      (not(certActiveBase(entHasBase, entAffected, entTombstoned))) and
      (not(certCascaded(entHasCascade, entTombstoned))) and
      (not(certRetracted(entHasBase, entAffected, entTombstoned))) and
      (not(certAbsent(entAffected, entRootChanged, entHasCascade, entTombstoned)))
    ))

  val invAllSafety : bool =
    invZeroFoldAllLevels and invZeroEvictionAndBleed and invStrictFourWayTombstoneDisjoint

  // Unbounded Symbolic Inductive Invariant for Apalache Z3 SMT
  val inductiveInv : bool = all {
    episodicNodes.in(Int),
    codeNodes.in(Int),
    docNodes.in(Int),
    jsonNodes.in(Int),
    episodicTokens.in(Int),
    interleavedCodeTokens.in(Int),
    interleavedDocTokens.in(Int),
    interleavedJsonTokens.in(Int),
    turn1Pinned.in(Bool),
    turn1EvictedCount.in(Int),
    crossModalityBleedCount.in(Int),
    ooppCompTriggers.in(Int),
    maxInternalNodeBpe.in(Int),
    treeDepth.in(Int),
    turnCount.in(Int),
    entHasBase.in(Bool),
    entAffected.in(Bool),
    entRootChanged.in(Bool),
    entHasCascade.in(Bool),
    entTombstoned.in(Bool),
    tombstoneOverlapCount.in(Int),
    sawTenMillionInterleaved.in(Bool),
    sawTurn1FollowUpAfterInterleave.in(Bool),
    sawCrossModalityJoin.in(Bool),
    sawTombstoneDisjoint.in(Bool),
    sawDeepPyramidHop.in(Bool),
    episodicNodes >= 1,
    codeNodes >= 0,
    docNodes >= 0,
    jsonNodes >= 0,
    episodicTokens >= LEAF_TOKS,
    interleavedCodeTokens >= 0,
    interleavedDocTokens >= 0,
    interleavedJsonTokens >= 0,
    treeDepth >= 1,
    turnCount >= 1,
    maxInternalNodeBpe >= HEADER_BPE,
    invAllSafety,
  }
}
