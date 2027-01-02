/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 48: Phase 25 — W3C-ARIA Container-Scoped Window Alignment,
  Distinct-Document 1-Hop Causal Post-Action Successor Dominance &
  Rare-Atom Coordinated Counterfactual Failure Specificity (`Theorems 170a-170c`).
  Pure Lean 4 (zero Mathlib, zero `sorry`, `-DwarningAsError=true`).
-/

namespace Reasoning.EfficiencyCeilingHalting.ContainerScopedAriaCausalAndRareGotchaSafety

/-- Sibling BPE wasted before entering the target W3C-ARIA container `[role:label]`. -/
def precedingSiblingWasteScoped : Nat := 0

/-- Number of target container child items fitting in `budget` when starting at the
    container header (`scoped`) vs. starting `precedingSiblingBpe` earlier (`unscoped`). -/
def scopedChildCoverage (budget headerBpe childCost : Nat) : Nat :=
  (budget - headerBpe) / childCost

def unscopedChildCoverage (budget precedingSiblingBpe headerBpe childCost : Nat) : Nat :=
  (budget - min budget (precedingSiblingBpe + headerBpe)) / childCost

/-- Theorem 170a (W3C-ARIA Container Subtree Isolation & Monotone Coverage):
    Anchoring the density window strictly at the argmax W3C-ARIA `[role:label]` container
    header guarantees:
    1. Zero preceding-sibling BPE waste (`0`).
    2. Monotone child coverage: `scopedChildCoverage >= unscopedChildCoverage`.
    3. Exact BPE budget conservation: `headerBpe + scopedChildCoverage * childCost <= budget`. -/
theorem theorem_170a_aria_container_isolation_and_monotone_coverage
    (budget precedingSiblingBpe headerBpe childCost : Nat)
    (hBud : headerBpe ≤ budget) :
    precedingSiblingWasteScoped = 0 ∧
    unscopedChildCoverage budget precedingSiblingBpe headerBpe childCost ≤
      scopedChildCoverage budget headerBpe childCost ∧
    headerBpe + scopedChildCoverage budget headerBpe childCost * childCost ≤ budget := by
  refine ⟨rfl, ?_, ?_⟩
  · unfold unscopedChildCoverage scopedChildCoverage
    apply Nat.div_le_div_right
    omega
  · unfold scopedChildCoverage
    have hmul : (budget - headerBpe) / childCost * childCost ≤ budget - headerBpe :=
      Nat.div_mul_le_self (budget - headerBpe) childCost
    omega

/-- Distinct-document 1-hop causal post-action successor score (`Action(k) -> PostState(k+1)`).
    For any picked direct action rank `0 <= rank <= 4` and query-delta overlap `ov >= 0`,
    `causalSuccessorScore = 1200 + ov - 20 * rank`. -/
def causalSuccessorScore (rank deltaOverlap : Nat) : Nat :=
  1200 + deltaOverlap - 20 * rank

/-- Maximum score assignable to associative (non-causal) cross-document lineage siblings. -/
def maxAssociativeSiblingScore : Nat := 1000

/-- Theorem 170b (Distinct-Document 1-Hop Causal Post-Action Dominance):
    For every picked direct action at rank `rank <= 4` whose immediate successor `doc#(k+1)`
    carries an unseen `appeared` state transition (`deltaOverlap >= 0`), its causal score
    strictly dominates every associative cross-doc lineage sibling (`<= 1000`) and is
    monotone in `deltaOverlap`. -/
theorem theorem_170b_distinct_doc_causal_successor_dominance
    (rank deltaOverlap deltaOverlapHi assocScore : Nat)
    (hRank : rank ≤ 4)
    (hAssoc : assocScore ≤ maxAssociativeSiblingScore)
    (hOv : deltaOverlap ≤ deltaOverlapHi) :
    assocScore < causalSuccessorScore rank deltaOverlap ∧
    causalSuccessorScore rank deltaOverlap ≤ causalSuccessorScore rank deltaOverlapHi := by
  unfold causalSuccessorScore maxAssociativeSiblingScore at *
  omega

/-- Corpus-intrinsic filtered atom weight (`df > maxDf` contributes strictly `0`). -/
def filteredAtomWeight (df maxDf idf : Nat) : Nat :=
  if df ≤ maxDf then idf else 0

/-- Rare-atom coordinated counterfactual failure specificity score (`Theorem 170c`). -/
def rareCoordinatedFailScore (rawScore rareHits phraseBoost : Nat) : Nat :=
  (rawScore * (3 + min 4 rareHits)) / 4 + phraseBoost

/-- Theorem 170c (Rare-Atom Coordinated Counterfactual Failure Specificity):
    1. Common background atoms (`df > maxDf`) contribute strictly `0` to global failure recall.
    2. Any empirical failure matching a rare multi-word quoted phrase (`phraseBoost >= 1`)
       or high-information rare atoms (`rawScore >= 1, rareHits >= 1`) strictly outranks a
       noise failure matching only common background atoms (`rawGeneric = 0, phraseGeneric = 0`).
    3. Failure specificity is monotone in distinct rare-atom hits (`rareHits1 <= rareHits2`). -/
theorem theorem_170c_rare_atom_gotcha_specificity_dominance
    (df maxDf idf rawSpec rareHits1 rareHits2 phraseSpec : Nat)
    (hCommon : maxDf < df)
    (hRareOrd : rareHits1 ≤ rareHits2)
    (hSpecHit : 1 ≤ phraseSpec ∨ (1 ≤ rawSpec ∧ 1 ≤ rareHits1)) :
    filteredAtomWeight df maxDf idf = 0 ∧
    rareCoordinatedFailScore 0 0 0 < rareCoordinatedFailScore rawSpec rareHits1 phraseSpec ∧
    rareCoordinatedFailScore rawSpec rareHits1 phraseSpec ≤
      rareCoordinatedFailScore rawSpec rareHits2 phraseSpec := by
  refine ⟨?_, ?_, ?_⟩
  · unfold filteredAtomWeight
    have hNot : ¬ (df ≤ maxDf) := Nat.not_le.mpr hCommon
    simp [hNot]
  · unfold rareCoordinatedFailScore
    rcases hSpecHit with hPh | ⟨hRaw, hRare⟩
    · omega
    · have hFactor : 4 ≤ 3 + min 4 rareHits1 := by omega
      have hProd : 4 ≤ rawSpec * (3 + min 4 rareHits1) := by
        calc
          4 = 1 * 4 := by simp
          _ ≤ rawSpec * (3 + min 4 rareHits1) := Nat.mul_le_mul hRaw hFactor
      omega
  · unfold rareCoordinatedFailScore
    have hMul : rawSpec * (3 + min 4 rareHits1) ≤ rawSpec * (3 + min 4 rareHits2) :=
      Nat.mul_le_mul_left rawSpec (by omega)
    have hDiv :
        (rawSpec * (3 + min 4 rareHits1)) / 4 ≤ (rawSpec * (3 + min 4 rareHits2)) / 4 :=
      Nat.div_le_div_right hMul
    omega

/-- Bounded Quadratic Shannon Self-Information (`bits <= 8.5`, scale `8`, so `1 <= idf <= 578`):
    preserves quadratic separation of rare technical terms (`>= 200`) over low-IDF bloat (`<= 12`)
    while strictly bounding any single incidental hapax legomenon at `<= 578` (6.4x below cubic `3723`). -/
def boundedQuadShannonIdf (bitsMilli : Nat) : Nat :=
  max 1 ((8 * (min 8500 bitsMilli * min 8500 bitsMilli)) / 1000000)

/-- Theorem 170d (Bounded Quadratic Shannon Stability & Bloat Suppression):
    1. Any single incidental hapax legomenon (`bitsMilli <= 8500`) is capped at `<= 578`,
       so it CANNOT outweigh `k >= 3` genuine rare domain terms each carrying `>= 200` (`5 bits`).
    2. Low-IDF background words (`bitsMilli <= 1000`, `<= 1 bit`) contribute `<= 8`,
       preventing 500+ atom dumps from accumulating spurious linear-IDF mass. -/
theorem theorem_170d_bounded_quad_shannon_stability
    (hapaxBitsMilli bloatBitsMilli domainTerms perTermIdf : Nat)
    (hBloat : bloatBitsMilli ≤ 1000)
    (hTerms : 3 ≤ domainTerms)
    (hPer : 200 ≤ perTermIdf) :
    boundedQuadShannonIdf hapaxBitsMilli ≤ 578 ∧
    boundedQuadShannonIdf bloatBitsMilli ≤ 8 ∧
    boundedQuadShannonIdf hapaxBitsMilli < domainTerms * perTermIdf := by
  have hCap : boundedQuadShannonIdf hapaxBitsMilli ≤ 578 := by
    unfold boundedQuadShannonIdf
    have hmin : min 8500 hapaxBitsMilli ≤ 8500 := Nat.min_le_left _ _
    have hsq : min 8500 hapaxBitsMilli * min 8500 hapaxBitsMilli ≤ 8500 * 8500 :=
      Nat.mul_le_mul hmin hmin
    omega
  have hLow : boundedQuadShannonIdf bloatBitsMilli ≤ 8 := by
    unfold boundedQuadShannonIdf
    have hmin : min 8500 bloatBitsMilli ≤ 1000 := by omega
    have hsq : min 8500 bloatBitsMilli * min 8500 bloatBitsMilli ≤ 1000 * 1000 :=
      Nat.mul_le_mul hmin hmin
    omega
  have hDom : 600 ≤ domainTerms * perTermIdf := by
    calc
      600 = 3 * 200 := by simp
      _ ≤ domainTerms * perTermIdf := Nat.mul_le_mul hTerms hPer
  exact ⟨hCap, hLow, by omega⟩

/-- Theorem 170e (Empirical Joint Quoted-Phrase Self-Information Monotonicity):
    For any multi-word quoted phrase `w1 w2`, its exact empirical hit count
    `dfJoint <= min df1 df2`, so its joint self-information bits `bitsJoint >= max bits1 bits2`
    and `boundedQuadShannonIdf bitsJoint >= max (boundedQuadShannonIdf bits1) (boundedQuadShannonIdf bits2)`. -/
theorem theorem_170e_joint_quoted_phrase_self_information_monotone
    (bits1 bits2 bitsJoint : Nat)
    (hJoint1 : bits1 ≤ bitsJoint)
    (hJoint2 : bits2 ≤ bitsJoint) :
    boundedQuadShannonIdf bits1 ≤ boundedQuadShannonIdf bitsJoint ∧
    boundedQuadShannonIdf bits2 ≤ boundedQuadShannonIdf bitsJoint := by
  unfold boundedQuadShannonIdf
  have hm1 : min 8500 bits1 ≤ min 8500 bitsJoint := by omega
  have hm2 : min 8500 bits2 ≤ min 8500 bitsJoint := by omega
  have hs1 : min 8500 bits1 * min 8500 bits1 ≤ min 8500 bitsJoint * min 8500 bitsJoint :=
    Nat.mul_le_mul hm1 hm1
  have hs2 : min 8500 bits2 * min 8500 bits2 ≤ min 8500 bitsJoint * min 8500 bitsJoint :=
    Nat.mul_le_mul hm2 hm2
  constructor <;> omega

/-- Theorem 170f (Incremental State-Delta Guard & Hierarchical L1 Title Continuity):
    1. A full initial page dump (`appearedLines > 64`) receives strictly `0` incremental
       state-delta bonus (preventing un-normalized full-page BM25 bypass).
    2. An L1 document title matching a query atom with `titleDf >= 1` receives positive
       hierarchical self-information `>= 1` even when `l2BodyDf = 0`. -/
def incrementalDeltaBonus (appearedLines rawDeltaBonus : Nat) : Nat :=
  if appearedLines ≤ 64 then rawDeltaBonus else 0

def hierarchicalTitleAtomIdf (l2Idf titleBitsMilli : Nat) : Nat :=
  if 0 < l2Idf then l2Idf else boundedQuadShannonIdf titleBitsMilli

theorem theorem_170f_incremental_delta_guard_and_l1_title_continuity
    (appearedLines rawDeltaBonus titleBitsMilli : Nat)
    (hDump : 64 < appearedLines) :
    incrementalDeltaBonus appearedLines rawDeltaBonus = 0 ∧
    1 ≤ hierarchicalTitleAtomIdf 0 titleBitsMilli := by
  refine ⟨?_, ?_⟩
  · unfold incrementalDeltaBonus
    have hNot : ¬ (appearedLines ≤ 64) := Nat.not_le.mpr hDump
    simp [hNot]
  · unfold hierarchicalTitleAtomIdf boundedQuadShannonIdf
    simp
    omega

/-- Theorem 170g (Orthographic Proper-Entity & Rare Adjacent-Bigram Co-Occurrence Dominance):
    1. Common adjacent bigrams (`dfJoint > maxBigramDf`) contribute strictly `0`.
    2. A contiguous proper-entity match (`dfJoint <= maxPropDf`) adds `5 * max 160 iph >= 800`,
       strictly dominating any single bounded-quadratic boilerplate hapax (`<= 578`). -/
def rareBigramBoost (dfJoint maxDf iph mult floorVal : Nat) : Nat :=
  if dfJoint ≤ maxDf then mult * max floorVal iph else 0

theorem theorem_170g_orthographic_proper_and_rare_bigram_dominance
    (dfCommon maxDf dfProp maxPropDf iph hapaxBitsMilli : Nat)
    (hCommon : maxDf < dfCommon)
    (hProp : dfProp ≤ maxPropDf) :
    rareBigramBoost dfCommon maxDf iph 3 0 = 0 ∧
    boundedQuadShannonIdf hapaxBitsMilli < rareBigramBoost dfProp maxPropDf iph 5 160 := by
  refine ⟨?_, ?_⟩
  · unfold rareBigramBoost
    have hNot : ¬ (dfCommon ≤ maxDf) := Nat.not_le.mpr hCommon
    simp [hNot]
  · unfold rareBigramBoost boundedQuadShannonIdf
    have hmin : min 8500 hapaxBitsMilli ≤ 8500 := Nat.min_le_left _ _
    have hsq : min 8500 hapaxBitsMilli * min 8500 hapaxBitsMilli ≤ 8500 * 8500 :=
      Nat.mul_le_mul hmin hmin
    simp [hProp]
    omega

end Reasoning.EfficiencyCeilingHalting.ContainerScopedAriaCausalAndRareGotchaSafety
