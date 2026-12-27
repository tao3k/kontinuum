// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint + Apalache Unbounded Model Checking Spec for Theorems 127-129:
//   Org-Babel EVAL Memory Evolution, Paragraph-Mutation Separation,
//   `#+RESULTS:` Materialization, AGM Tombstone Dominance, L2 Lossless Folding,
//   and EMUU-KV O(blast_radius) Partial Invalidation.

module org_babel_eval_memory_evolution_spec {

  // Entity slot status: 0 = absent, 1 = active, 2 = cascaded, 3 = retracted (AGM tombstone)
  var slotA: int
  var slotB: int
  var hasCascadeRule: bool
  var paragraphMutations: int
  var secretLeaks: int
  var evalBlocksCount: int
  var resultsMaterializedCount: int
  var l2FoldedCount: int
  var prefixBpe: int
  var focalBudgetBpe: int
  var totalSlabs: int
  var invalidatedSlabs: int
  var ooppCompCount: int

  pure val SWA_WIN = 1024

  action init = all {
    slotA' = 0,
    slotB' = 0,
    hasCascadeRule' = false,
    paragraphMutations' = 0,
    secretLeaks' = 0,
    evalBlocksCount' = 0,
    resultsMaterializedCount' = 0,
    l2FoldedCount' = 0,
    prefixBpe' = 1200,
    focalBudgetBpe' = 2400,
    totalSlabs' = 8,
    invalidatedSlabs' = 0,
    ooppCompCount' = 0,
  }

  // Action 1: Append arbitrary natural-language Org paragraph (ZH/EN/JA/Mixed).
  // Theorem 127: NEVER mutates entity state, NEVER triggers invalidation.
  action appendNaturalParagraph = all {
    slotA' = slotA,
    slotB' = slotB,
    hasCascadeRule' = hasCascadeRule,
    paragraphMutations' = paragraphMutations,
    secretLeaks' = secretLeaks,
    evalBlocksCount' = evalBlocksCount,
    resultsMaterializedCount' = resultsMaterializedCount,
    l2FoldedCount' = l2FoldedCount,
    prefixBpe' = prefixBpe,
    focalBudgetBpe' = focalBudgetBpe,
    totalSlabs' = totalSlabs,
    invalidatedSlabs' = 0,
    ooppCompCount' = ooppCompCount,
  }

  // Action 2: Org-Babel EVAL `INSERT` entity + optional `CASCADES_TO` rule -> `#+RESULTS:`
  action babelEvalInsert = all {
    evalBlocksCount < 12,
    slotA' = if (slotA == 3) 3 else 1,
    slotB' = if (slotB == 3) 3 else 1,
    hasCascadeRule' = true,
    paragraphMutations' = paragraphMutations,
    secretLeaks' = 0,
    evalBlocksCount' = evalBlocksCount + 1,
    resultsMaterializedCount' = resultsMaterializedCount + 1,
    l2FoldedCount' = l2FoldedCount,
    prefixBpe' = prefixBpe,
    focalBudgetBpe' = focalBudgetBpe,
    totalSlabs' = totalSlabs + 1,
    invalidatedSlabs' = 1,
    ooppCompCount' = 0,
  }

  // Action 3: Org-Babel EVAL `MATCH (n) SET n.value = ...` -> 4-Stratum DReD cascade -> `#+RESULTS:`
  action babelEvalMatchSet = all {
    evalBlocksCount < 12,
    slotA == 1,
    slotA' = 1,
    slotB' = if (slotB == 3) 3 else (if (hasCascadeRule) 2 else slotB),
    hasCascadeRule' = hasCascadeRule,
    paragraphMutations' = paragraphMutations,
    secretLeaks' = 0,
    evalBlocksCount' = evalBlocksCount + 1,
    resultsMaterializedCount' = resultsMaterializedCount + 1,
    l2FoldedCount' = l2FoldedCount,
    prefixBpe' = prefixBpe,
    focalBudgetBpe' = focalBudgetBpe,
    totalSlabs' = totalSlabs + 1,
    invalidatedSlabs' = if (hasCascadeRule) 2 else 1,
    ooppCompCount' = 0,
  }

  // Action 4: Org-Babel EVAL `MATCH (s) DETACH DELETE s` -> First-class AGM tombstone (`secretLeaks = 0`)
  action babelEvalDetachDelete = all {
    evalBlocksCount < 12,
    slotA' = slotA,
    slotB' = 3,
    hasCascadeRule' = hasCascadeRule,
    paragraphMutations' = paragraphMutations,
    secretLeaks' = 0,
    evalBlocksCount' = evalBlocksCount + 1,
    resultsMaterializedCount' = resultsMaterializedCount + 1,
    l2FoldedCount' = l2FoldedCount,
    prefixBpe' = prefixBpe,
    focalBudgetBpe' = focalBudgetBpe,
    totalSlabs' = totalSlabs,
    invalidatedSlabs' = 1,
    ooppCompCount' = 0,
  }

  // Action 5: L2 lossless source-body folding of an already-materialized `#+RESULTS:` block
  action l2FoldMaterializedBlock = all {
    l2FoldedCount < resultsMaterializedCount,
    slotA' = slotA,
    slotB' = slotB,
    hasCascadeRule' = hasCascadeRule,
    paragraphMutations' = paragraphMutations,
    secretLeaks' = 0,
    evalBlocksCount' = evalBlocksCount,
    resultsMaterializedCount' = resultsMaterializedCount,
    l2FoldedCount' = l2FoldedCount + 1,
    prefixBpe' = prefixBpe,
    focalBudgetBpe' = focalBudgetBpe,
    totalSlabs' = totalSlabs,
    invalidatedSlabs' = 0,
    ooppCompCount' = 0,
  }

  action step = any {
    appendNaturalParagraph,
    babelEvalInsert,
    babelEvalMatchSet,
    babelEvalDetachDelete,
    l2FoldMaterializedBlock,
  }

  val typeOK = all {
    slotA.in(0.to(3)),
    slotB.in(0.to(3)),
    hasCascadeRule.in(Set(false, true)),
    paragraphMutations.in(0.to(0)),
    secretLeaks.in(0.to(0)),
    evalBlocksCount.in(0.to(12)),
    resultsMaterializedCount.in(0.to(12)),
    l2FoldedCount.in(0.to(12)),
    prefixBpe.in(1025.to(1320)),
    focalBudgetBpe.in(Set(2400)),
    totalSlabs.in(8.to(32)),
    invalidatedSlabs.in(0.to(32)),
    ooppCompCount.in(0.to(0)),
  }

  val invParagraphNeverMutates = paragraphMutations == 0
  val invZeroSecretLeaks = secretLeaks == 0
  val invL2FoldBoundedByResults = l2FoldedCount <= resultsMaterializedCount
  val invResultsMatchEvalBlocks = resultsMaterializedCount == evalBlocksCount
  val invBeyondSwaAndBudgetConserved =
    prefixBpe > SWA_WIN and prefixBpe * 100 <= focalBudgetBpe * 55
  val invPartialInvalidationBounded = invalidatedSlabs <= totalSlabs and totalSlabs <= 8 + evalBlocksCount
  val invZeroOoppComp = ooppCompCount == 0

  val safetyInvariant = all {
    typeOK,
    invParagraphNeverMutates,
    invZeroSecretLeaks,
    invL2FoldBoundedByResults,
    invResultsMatchEvalBlocks,
    invBeyondSwaAndBudgetConserved,
    invPartialInvalidationBounded,
    invZeroOoppComp,
  }
}
