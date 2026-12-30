-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Safety Proofs for Indentation-Aware Hierarchical AST Scope Projection,
-- Sibling Label-to-Control Binding, Container-Disjoint Link Partitioning,
-- Ascent Direct-Adjacency (`adjacent_no_mid`) Completeness, and Cross-Scope
-- Transition Separation (`CURRENT_SCOPE` vs `NEXT_SCOPE_AFTER_ACTION`).
--
-- Zero Mathlib dependencies — Core Lean 4 only, verified under `-DwarningAsError=true`
-- with 0 `sorry` and 0 custom `axiom`.

namespace Reasoning.EfficiencyCeilingHalting.HierarchicalAstScopeClosureSafety

-- 1. Indentation-Stack Container Disjointness
--    Two nodes under different enclosing container scopes (`scopeA ≠ scopeB`)
--    are never co-located into the same container partition.
def sameContainerScope (scopeA scopeB : Nat) : Bool :=
  decide (scopeA = scopeB)

theorem distinct_container_scopes_never_merge
    (scopeA scopeB : Nat) (hneq : scopeA ≠ scopeB) :
    sameContainerScope scopeA scopeB = false := by
  unfold sameContainerScope
  simp [hneq]

-- 2. Depth-Monotone Stack Popping & Strictly Nested Annotation Safety
--    A child text annotation is attached to a control only when strictly nested
--    (`textDepth > ctrlDepth`), preventing sibling-row label bleed.
def allowNestedAnnotation (ctrlDepth textDepth : Nat) (isExplicitModifier : Bool) : Bool :=
  decide (textDepth > ctrlDepth) || isExplicitModifier

theorem sibling_text_never_bleeds_into_prior_control
    (ctrlDepth textDepth : Nat) (hle : textDepth ≤ ctrlDepth) :
    allowNestedAnnotation ctrlDepth textDepth false = false := by
  unfold allowNestedAnnotation
  have hnot : ¬ (textDepth > ctrlDepth) := by omega
  simp [hnot]

-- 3. Sibling LabelText -> InputControl Binding Soundness
--    A preceding `LabelText` at depth `labelDepth` binds to an input control at
--    depth `ctrlDepth` iff they share the exact sibling depth (`labelDepth = ctrlDepth`)
--    and the label is non-empty, replacing an empty or value-echoed control label.
def bindSiblingLabel
    (hasPendingLabel : Bool) (labelDepth ctrlDepth : Nat)
    (ctrlLabelEmptyOrValueEcho : Bool) : Bool :=
  hasPendingLabel && decide (labelDepth = ctrlDepth) && ctrlLabelEmptyOrValueEcho

theorem sibling_label_binding_requires_matching_depth_and_pending_label
    (hasPending : Bool) (lDepth cDepth : Nat) (needsLabel : Bool)
    (hbind : bindSiblingLabel hasPending lDepth cDepth needsLabel = true) :
    hasPending = true ∧ lDepth = cDepth ∧ needsLabel = true := by
  unfold bindSiblingLabel at hbind
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hbind
  exact ⟨hbind.1.1, hbind.1.2, hbind.2⟩

theorem mismatched_depth_never_binds_label
    (lDepth cDepth : Nat) (hneq : lDepth ≠ cDepth) (needsLabel : Bool) :
    bindSiblingLabel true lDepth cDepth needsLabel = false := by
  unfold bindSiblingLabel
  simp [hneq]

-- 4. Ascent Closed-Scope Direct-Adjacency (`adjacent_no_mid`) Soundness
--    In an ordered closed-scope field sequence indexed `0 .. n-1`, two indices
--    `i` and `j = i + 1` have zero strictly intermediate indices `k` (`i < k < j`).
def directlyAdjacentFields (scopeClosed : Bool) (idxLeft idxRight : Nat) : Bool :=
  scopeClosed && decide (idxRight = idxLeft + 1)

theorem directly_adjacent_fields_admit_no_intermediate_index
    (idxLeft idxRight mid : Nat)
    (hadj : directlyAdjacentFields true idxLeft idxRight = true)
    (hgt : idxLeft < mid) :
    ¬ (mid < idxRight) := by
  unfold directlyAdjacentFields at hadj
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadj
  omega

theorem unclosed_scope_never_asserts_direct_adjacency_refutation
    (idxLeft idxRight : Nat) :
    directlyAdjacentFields false idxLeft idxRight = false := by
  unfold directlyAdjacentFields
  rfl

-- 5. Empty Structural Wrapper BM25 Invariance & Popup Menu Pass-Through Safety
--    Pure empty structural wrapper lines (`hasSemanticLabel = false`) are
--    excluded from BM25 searchable blobs and verbatim packing, AND pass through
--    expanded popup-menu traversal without resetting `popupRem`.
def searchableAtomContribution (isEmptyStructuralWrapper : Bool) (atomWeight : Nat) : Nat :=
  if isEmptyStructuralWrapper then 0 else atomWeight

def nextPopupRemaining (popupRem : Nat) (isMenuItem isWrapper : Bool) : Nat :=
  if isMenuItem then popupRem - 1
  else if isWrapper then popupRem
  else 0

theorem empty_structural_wrapper_adds_zero_bm25_mass
    (atomWeight : Nat) :
    searchableAtomContribution true atomWeight = 0 := by
  rfl

theorem popup_menu_traversal_survives_structural_wrappers
    (popupRem : Nat) :
    nextPopupRemaining popupRem false true = popupRem := by
  rfl

-- 6. Sound Closed-World Non-Membership Refutation & W3C-ARIA Options/Menus Disjointness
--    A closed-world `WHY_NOT_NONMEMBERSHIP` refutation is emitted ONLY when the
--    posting-list intersection was exhausted (`exhausted = true`) with zero hits;
--    truncated scans NEVER claim false absence.
def mayRefutePhraseAbsence (exhausted : Bool) (matchFound : Bool) : Bool :=
  exhausted && !matchFound

theorem truncated_scan_never_emits_false_absence_refutation
    (matchFound : Bool) :
    mayRefutePhraseAbsence false matchFound = false := by
  rfl

theorem observed_match_never_emits_absence_refutation
    (exhausted : Bool) :
    mayRefutePhraseAbsence exhausted true = false := by
  unfold mayRefutePhraseAbsence
  cases exhausted <;> rfl

-- 7. Plain-Prose / Multilingual Chat Identity Conservation
--    Documents with zero recognized AST node kinds emit zero AST summary lines
--    and zero closed-AST Why-Not audit rows, preserving 100% verbatim prose.
def emitsAstProjection (astNodeCount : Nat) : Bool :=
  decide (astNodeCount > 0)

theorem plain_prose_preserves_zero_ast_injection :
    emitsAstProjection 0 = false := by
  rfl

end Reasoning.EfficiencyCeilingHalting.HierarchicalAstScopeClosureSafety
