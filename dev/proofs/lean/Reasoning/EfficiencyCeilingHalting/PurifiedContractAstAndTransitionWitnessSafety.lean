-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Safety Proofs for Domain-Agnostic Production Contract Purity,
-- Declarative Contract-Driven Structural AST Tree Projection, L1 Flow-Precedence
-- Compaction, and Pure Structural State-Transition Counterfactual Witness Invariance.

namespace Reasoning.EfficiencyCeilingHalting.PurifiedContractAstAndTransitionWitnessSafety

-- 1. Production Contract Purity: Universal Memory Contracts Are Disjoint From Benchmark Wrappers
def productionContractClean (hasBenchWrapper hasDomainHint : Bool) : Bool :=
  !hasBenchWrapper && !hasDomainHint

theorem production_contract_disjoint_from_benchmark_wrappers
    (hasBenchWrapper hasDomainHint : Bool)
    (hclean : productionContractClean hasBenchWrapper hasDomainHint = true) :
    hasBenchWrapper = false ∧ hasDomainHint = false := by
  unfold productionContractClean at hclean
  cases hasBenchWrapper <;> cases hasDomainHint <;> simp at hclean ⊢

-- 2. Pure Structural State-Transition Witness Invariance (Zero Domain Verb Blocklists)
def substantiveTransitionWitness
    (hasHeading isPreBaseline hasSelfDiff hasNextDiff anchorChanged : Bool) : Bool :=
  hasHeading && !isPreBaseline && (hasSelfDiff || hasNextDiff || anchorChanged)

theorem state_transition_witness_rejects_zero_delta_steps
    (hasHeading isPreBaseline : Bool) :
    substantiveTransitionWitness hasHeading isPreBaseline false false false = false ∧
    substantiveTransitionWitness false false true true true = false ∧
    substantiveTransitionWitness true true true true true = false := by
  unfold substantiveTransitionWitness
  cases hasHeading <;> cases isPreBaseline <;> simp

def groundedRecoveryRenderable (hasPassAction hasEvidence distinctFromFail : Bool) : Bool :=
  hasPassAction && hasEvidence && distinctFromFail

theorem recovery_render_requires_grounded_evidence
    (hasPassAction distinctFromFail : Bool) :
    groundedRecoveryRenderable hasPassAction false distinctFromFail = false ∧
    groundedRecoveryRenderable hasPassAction true false = false := by
  unfold groundedRecoveryRenderable
  cases hasPassAction <;> cases distinctFromFail <;> simp

def admitContextAlignedContrast (sameAnchor : Bool) (sharedRareAtoms : Nat) : Bool :=
  sameAnchor || decide (sharedRareAtoms ≥ 2)

theorem multi_atom_context_alignment_rejects_spurious_single_atom_join
    (k : Nat) (hk : k ≤ 1) :
    admitContextAlignedContrast false k = false ∧
    admitContextAlignedContrast false 2 = true ∧
    admitContextAlignedContrast true 0 = true := by
  unfold admitContextAlignedContrast
  have hk2 : ¬ (k ≥ 2) := by omega
  simp [hk2]

def empiricalPivotAdmissible
    (hasTransition distinctAction : Bool) (actionFreq : Nat) : Bool :=
  hasTransition && distinctAction && decide (actionFreq ≤ 1)

theorem empirical_pivot_rejects_self_and_loops
    (hasTransition distinctAction : Bool) (freq : Nat)
    (h : empiricalPivotAdmissible hasTransition distinctAction freq = true) :
    hasTransition = true ∧ distinctAction = true ∧ freq ≤ 1 := by
  unfold empiricalPivotAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

def admitCrossTrajectoryLoopExitPivot
    (sameDoc sameDomain hasTransition : Bool) (sharedHeadAtoms candFreq : Nat)
    (distinctFromFail distinctFromAnchor : Bool) : Bool :=
  !sameDoc && sameDomain && hasTransition &&
  decide (sharedHeadAtoms ≥ 2) && decide (candFreq ≤ 1) &&
  distinctFromFail && distinctFromAnchor

theorem cross_trajectory_loop_exit_pivot_is_irreflexive_and_non_looping
    (sameDoc sameDomain hasTransition : Bool) (sharedHeadAtoms candFreq : Nat)
    (distinctFromFail distinctFromAnchor : Bool)
    (h : admitCrossTrajectoryLoopExitPivot sameDoc sameDomain hasTransition sharedHeadAtoms candFreq distinctFromFail distinctFromAnchor = true) :
    sameDoc = false ∧ sameDomain = true ∧ hasTransition = true ∧
    sharedHeadAtoms ≥ 2 ∧ candFreq ≤ 1 ∧ distinctFromFail = true ∧ distinctFromAnchor = true := by
  unfold admitCrossTrajectoryLoopExitPivot at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1.1, h.1.1.1.1.1.2, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

def retainedInformativeCount (maxW : Nat) (topIsInfo anyLaterInfo : Bool) : Nat :=
  if maxW = 0 then 0
  else if topIsInfo then 1
  else if maxW ≥ 2 && anyLaterInfo then 1
  else 0

theorem informative_priority_guarantees_witness
    (maxW : Nat) (hm : maxW ≥ 2) (topIsInfo : Bool) :
    retainedInformativeCount maxW topIsInfo true = 1 := by
  unfold retainedInformativeCount
  have hne : maxW ≠ 0 := by omega
  cases topIsInfo <;> simp [hne, hm]

-- 3. Contract-Driven Structural AST Tree Projection Safety
def canonicalContentSlice (marker : Nat) : List Nat → List Nat
  | [] => []
  | x :: xs => if x = marker then xs else canonicalContentSlice marker xs

theorem canonical_content_slice_erases_deltas
    (marker : Nat) (deltas body : List Nat) (hnd : marker ∉ deltas) :
    canonicalContentSlice marker (deltas ++ marker :: body) = body := by
  induction deltas with
  | nil => simp [canonicalContentSlice]
  | cons d ds ih =>
    have hne : d ≠ marker := by
      intro heq
      apply hnd
      simp [heq]
    have hds : marker ∉ ds := by
      intro hmem
      apply hnd
      simp [hmem]
    simp [canonicalContentSlice, hne, ih hds]

def structuralAstSummaryBpe (matchedStructuredNodes astBpe : Nat) : Nat :=
  if matchedStructuredNodes = 0 then 0 else astBpe

theorem plain_prose_yields_empty_ast_summary_preserving_full_l2_budget
    (l2Budget astBpe : Nat) :
    structuralAstSummaryBpe 0 astBpe = 0 ∧
    l2Budget - structuralAstSummaryBpe 0 astBpe = l2Budget := by
  simp [structuralAstSummaryBpe]

def packAstGroupsBpe : List Nat → Nat → Nat → Nat
  | [], used, _ => used
  | x :: xs, used, cap =>
    if used ≥ cap then used
    else if used + x ≤ cap then packAstGroupsBpe xs (used + x) cap
    else if cap - used ≥ 22 then cap
    else used

theorem structural_ast_packing_respects_budget_cap
    (xs : List Nat) (used cap : Nat) (h0 : used ≤ cap) :
    packAstGroupsBpe xs used cap ≤ cap := by
  induction xs generalizing used with
  | nil => simpa [packAstGroupsBpe] using h0
  | cons x tl ih =>
    unfold packAstGroupsBpe
    by_cases h1 : used ≥ cap
    · simp [h1, h0]
    · by_cases h2 : used + x ≤ cap
      · simp [h1, h2]
        exact ih (used + x) h2
      · by_cases h3 : cap - used ≥ 22
        · simp [h1, h2, h3]
        · simp [h1, h2, h3, h0]

def orderedListOrdinal (zeroIdx : Nat) : Nat := zeroIdx + 1

theorem ordered_list_ordinal_bounds_preserved
    (z n : Nat) (hz : z < n) :
    1 ≤ orderedListOrdinal z ∧ orderedListOrdinal z ≤ n := by
  unfold orderedListOrdinal
  omega

def astShareBpe (remBpe : Nat) : Nat :=
  if remBpe ≥ 88 then Nat.min 210 ((remBpe * 55) / 100) else 0

theorem fair_ast_verbatim_split_guarantees_verbatim_floor
    (remBpe : Nat) :
    astShareBpe remBpe ≤ remBpe ∧
    (remBpe ≥ 88 → (remBpe - astShareBpe remBpe) * 100 ≥ remBpe * 45) ∧
    (remBpe < 88 → astShareBpe remBpe = 0) := by
  unfold astShareBpe
  by_cases h : remBpe ≥ 88
  · simp only [h, ↓reduceIte, Nat.min_def]
    split <;> omega
  · simp only [h, ↓reduceIte]
    refine ⟨by omega, fun hge => by omega, fun _ => trivial⟩

-- 4. L1 Flow-Precedence, Endpoint-Preserving Clip & Action-Header IDF Tiebreak
def l1FlowBudget (dl1 hdrBpe flowBpe : Nat) : Nat :=
  Nat.min flowBpe (dl1 - hdrBpe)

def l1StepsBudget (dl1 hdrBpe flowBpe : Nat) : Nat :=
  dl1 - hdrBpe - l1FlowBudget dl1 hdrBpe flowBpe

theorem flow_precedence_preserves_outline_under_l1_budget
    (dl1 hdrBpe flowBpe : Nat) (hfit : hdrBpe + flowBpe ≤ dl1) :
    l1FlowBudget dl1 hdrBpe flowBpe = flowBpe ∧
    hdrBpe + l1FlowBudget dl1 hdrBpe flowBpe + l1StepsBudget dl1 hdrBpe flowBpe = dl1 := by
  unfold l1StepsBudget
  unfold l1FlowBudget
  simp only [Nat.min_def]
  split <;> omega

def endpointClipLen (rawLen maxCh : Nat) : Nat :=
  if rawLen ≤ maxCh then rawLen
  else if maxCh < 20 then maxCh
  else (maxCh - 10) + 2 + 8

theorem endpoint_clip_bounds_length_and_preserves_ends
    (rawLen maxCh : Nat) (hcap : maxCh ≥ 20) :
    endpointClipLen rawLen maxCh ≤ maxCh ∧
    (rawLen > maxCh → endpointClipLen rawLen maxCh = maxCh) := by
  unfold endpointClipLen
  have hlt : ¬ (maxCh < 20) := by omega
  by_cases hle : rawLen ≤ maxCh
  · simp [hle]; omega
  · simp [hle, hlt]; omega

def actionHeaderScore (baseScore headerIdf noteIdf : Nat) : Nat :=
  baseScore + headerIdf / 2 + noteIdf / 2

theorem action_header_idf_tiebreak_strict_and_bounded
    (baseScore headerIdf noteIdf : Nat)
    (hh : headerIdf ≥ 2) (hcapH : headerIdf ≤ 600) (hcapN : noteIdf ≤ 600) :
    actionHeaderScore baseScore headerIdf noteIdf > actionHeaderScore baseScore 0 noteIdf ∧
    actionHeaderScore baseScore headerIdf noteIdf ≤ baseScore + 600 := by
  unfold actionHeaderScore
  omega

end Reasoning.EfficiencyCeilingHalting.PurifiedContractAstAndTransitionWitnessSafety
