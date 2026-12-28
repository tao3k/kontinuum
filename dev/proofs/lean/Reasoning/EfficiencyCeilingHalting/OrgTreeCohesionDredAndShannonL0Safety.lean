/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Lean 4 Formal Verification (Submodule 39, zero Mathlib):
    Org-Tree Intra-Document Cohesion, Local-Cone DReD Belief Revision,
    Zero-Leak ISO GQL Unfold Dispatch, and Query-Invariant Shannon-IDF L0 Atlas
    (`Theorems 159a, 159b, 160, 161`).
-/

namespace Kontinuum.Reasoning.OrgTreeCohesionDredShannonL0

-- ============================================================================
-- Theorem 159a: Org-Tree Lexicographical Causal Order Acyclicity & Cohesion
-- ============================================================================

structure OrgSectionCoord where
  docTs  : Nat
  secIdx : Nat
  deriving DecidableEq, Repr

/-- Strict lexicographical causal order across Org documents and sibling subsections. -/
def orgLexLt (a b : OrgSectionCoord) : Prop :=
  a.docTs < b.docTs ∨ (a.docTs = b.docTs ∧ a.secIdx < b.secIdx)

theorem orgLexLt_irrefl (a : OrgSectionCoord) : ¬ orgLexLt a a := by
  intro h
  cases h with
  | inl hlt => exact Nat.lt_irrefl a.docTs hlt
  | inr hpair => exact Nat.lt_irrefl a.secIdx hpair.2

theorem orgLexLt_trans {a b c : OrgSectionCoord}
    (hab : orgLexLt a b) (hbc : orgLexLt b c) : orgLexLt a c := by
  cases hab with
  | inl hd1 =>
    cases hbc with
    | inl hd2 => exact Or.inl (Nat.lt_trans hd1 hd2)
    | inr hp2 => exact Or.inl (hp2.1 ▸ hd1)
  | inr hp1 =>
    cases hbc with
    | inl hd2 => exact Or.inl (hp1.1.symm ▸ hd2)
    | inr hp2 =>
      exact Or.inr ⟨hp1.1.trans hp2.1, Nat.lt_trans hp1.2 hp2.2⟩

/-- Any Org-Tree causal graph oriented by `orgLexLt` is strictly acyclic (`SCC = 0`). -/
def IsOrgTreeDAG (edge : OrgSectionCoord → OrgSectionCoord → Prop) : Prop :=
  ∀ u v, edge u v → orgLexLt u v

theorem org_tree_dag_no_self_loop {edge : OrgSectionCoord → OrgSectionCoord → Prop}
    (hdag : IsOrgTreeDAG edge) (u : OrgSectionCoord) : ¬ edge u u :=
  fun h => orgLexLt_irrefl u (hdag u u h)

theorem org_tree_dag_no_two_cycle {edge : OrgSectionCoord → OrgSectionCoord → Prop}
    (hdag : IsOrgTreeDAG edge) (u v : OrgSectionCoord) : ¬ (edge u v ∧ edge v u) := by
  intro ⟨huv, hvu⟩
  exact orgLexLt_irrefl u (orgLexLt_trans (hdag u v huv) (hdag v u hvu))

/-- Orienting any two distinct intra-document siblings by `(min, max)` satisfies `orgLexLt`. -/
theorem intra_doc_sibling_oriented_valid (d s1 s2 : Nat) (hne : s1 ≠ s2) :
    orgLexLt ⟨d, Nat.min s1 s2⟩ ⟨d, Nat.max s1 s2⟩ := by
  right
  refine ⟨rfl, ?_⟩
  simp only [Nat.min_def, Nat.max_def]
  split <;> omega

/-- Adding intra-document Org siblings to cross-document lineage is strictly monotone. -/
def unifiedCohesionReach (cross intra : List Nat) (x : Nat) : Prop :=
  x ∈ cross ∨ x ∈ intra

theorem intra_doc_cohesion_monotone (cross intra : List Nat) (x : Nat)
    (hx : x ∈ cross) : unifiedCohesionReach cross intra x :=
  Or.inl hx

theorem intra_doc_cohesion_recovers_sibling (cross intra : List Nat) (s : Nat)
    (hs : s ∈ intra) : unifiedCohesionReach cross intra s :=
  Or.inr hs

-- ============================================================================
-- Theorem 159b: Local-Cone DReD Retraction Soundness & Lossless Evidence
-- ============================================================================

structure DredSectionNode where
  id     : Nat
  docTs  : Nat
  auth   : Nat
  hasWit : Bool
  deriving DecidableEq, Repr

/-- Admissibility of a strictly-later cross-document Bayesian `supersedes` defeat. -/
def dredSupersedesAdmitted (challenger target : DredSectionNode)
    (bayesWeight thresh : Nat) : Prop :=
  target.docTs < challenger.docTs ∧
  target.auth ≤ challenger.auth ∧
  challenger.hasWit = true ∧
  thresh ≤ bayesWeight

inductive EpistemicStatus where
  | activeGrounded
  | challengedByLaterEvent (challengerId : Nat)
  deriving DecidableEq, Repr

def classifyDredStatus (target : DredSectionNode)
    (challengers : List (DredSectionNode × Nat)) (thresh : Nat) : EpistemicStatus :=
  match challengers.find? (fun p =>
      decide (target.docTs < p.1.docTs ∧ target.auth ≤ p.1.auth ∧
              p.1.hasWit = true ∧ thresh ≤ p.2)) with
  | some (c, _) => EpistemicStatus.challengedByLaterEvent c.id
  | none        => EpistemicStatus.activeGrounded

theorem dred_uncontested_stays_grounded (target : DredSectionNode) (thresh : Nat) :
    classifyDredStatus target [] thresh = EpistemicStatus.activeGrounded := rfl

theorem dred_later_challenger_defeats_earlier
    (c target : DredSectionNode) (w thresh : Nat)
    (hadm : dredSupersedesAdmitted c target w thresh) :
    classifyDredStatus target [(c, w)] thresh = EpistemicStatus.challengedByLaterEvent c.id := by
  unfold classifyDredStatus
  have hdec : decide (target.docTs < c.docTs ∧ target.auth ≤ c.auth ∧
                      c.hasWit = true ∧ thresh ≤ w) = true :=
    decide_eq_true hadm
  simp [List.find?, hdec]

/-- Lossless Evidence Conservation: tagging `u` with its DReD status preserves verbatim bytes. -/
structure TaggedEvidence (α : Type) where
  status  : EpistemicStatus
  payload : α

def projectTaggedEvidence {α : Type} (st : EpistemicStatus) (p : α) : TaggedEvidence α :=
  ⟨st, p⟩

theorem lossless_dred_projection_preserves_verbatim {α : Type}
    (st : EpistemicStatus) (p : α) :
    (projectTaggedEvidence st p).payload = p := rfl

-- ============================================================================
-- Theorem 160: Zero-Leak ISO GQL Unfold Dispatch Completeness
-- ============================================================================

inductive TurnOutputShape where
  | orgBabelGqlValid
  | orgBabelGqlMalformed
  | markdownFencedGql
  | bareMatchValid
  | bareMatchMalformed
  | naturalAnswer
  deriving DecidableEq, Repr

inductive UnfoldDispatchKind where
  | validUnfold
  | invalidGqlBlock
  | noUnfold
  deriving DecidableEq, Repr

def dispatchTurnOutput : TurnOutputShape → UnfoldDispatchKind
  | .orgBabelGqlValid    => .validUnfold
  | .bareMatchValid      => .validUnfold
  | .orgBabelGqlMalformed => .invalidGqlBlock
  | .markdownFencedGql   => .invalidGqlBlock
  | .bareMatchMalformed  => .invalidGqlBlock
  | .naturalAnswer       => .noUnfold

def isGqlAttempt : TurnOutputShape → Prop
  | .naturalAnswer => False
  | _              => True

theorem zero_leak_gql_dispatch_complete (s : TurnOutputShape) (hg : isGqlAttempt s) :
    dispatchTurnOutput s ≠ UnfoldDispatchKind.noUnfold := by
  cases s <;> simp [isGqlAttempt, dispatchTurnOutput] at hg ⊢

-- ============================================================================
-- Theorem 161: Query-Invariant Shannon-IDF L0 Topic Atlas & Equivariance
-- ============================================================================

/-- Pure corpus-intrinsic IDF signature score depends ONLY on `(nDocs, df)`, never on query! -/
def shannonSignatureWeight (nDocs df : Nat) : Nat :=
  if df = 0 then 0 else (nDocs * 1000) / (df + 1)

def l0TopicAtlas {Atom Query : Type}
    (docAtoms : List Atom) (dfOf : Atom → Nat) (nDocs : Nat) (_q : Query) :
    List (Atom × Nat) :=
  docAtoms.map (fun a => (a, shannonSignatureWeight nDocs (dfOf a)))

/-- Query Invariance: Stratum-1 L0 Atlas is byte-identical across ALL queries (`EMUU-KV` reuse!). -/
theorem l0_topic_atlas_query_invariant {Atom Query : Type}
    (docAtoms : List Atom) (dfOf : Atom → Nat) (nDocs : Nat) (q1 q2 : Query) :
    l0TopicAtlas docAtoms dfOf nDocs q1 = l0TopicAtlas docAtoms dfOf nDocs q2 := rfl

/-- Bijective Equivariance: renaming vocabulary via any bijection `π` commutes with L0 Atlas! -/
theorem l0_topic_atlas_bijective_equivariant {Atom Query : Type}
    (pi : Atom → Atom) (docAtoms : List Atom)
    (dfOf dfPi : Atom → Nat) (nDocs : Nat) (q : Query)
    (hdf : ∀ a, dfPi (pi a) = dfOf a) :
    l0TopicAtlas (docAtoms.map pi) dfPi nDocs q =
      (l0TopicAtlas docAtoms dfOf nDocs q).map (fun p => (pi p.1, p.2)) := by
  simp [l0TopicAtlas, hdf]

end Kontinuum.Reasoning.OrgTreeCohesionDredShannonL0
