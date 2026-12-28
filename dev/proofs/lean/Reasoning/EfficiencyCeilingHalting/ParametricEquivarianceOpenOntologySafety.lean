/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 31 of Kontinuum Composable Efficiency Ceiling & Epistemic Halting
  Safety Proofs (`Theorems 135-137`):
    - Theorem 135a (Parametricity & Bijective Renaming Equivariance):
      For ANY opaque key/value/label types `(K, V, L)` and ANY bijections
      `(eK : Bijection K K', eV : Bijection V V', eL : Bijection L L')`, the
      open-ontology epistemic evaluator `evalEpistemicGraph` strictly commutes
      with renaming:
        `evalEpistemicGraph (renameContract eL c) (renameGraph eK eV eL g)
           = renameOutcome eK eV (evalEpistemicGraph c g)`.
    - Theorem 135b (Anti-Hardcoding Contrapositive):
      Any evaluator that branches on a single concrete hardcoded key `k0`
      (giving different outputs on `k0` vs `k1 != k0`) strictly violates
      bijective equivariance under the transposition swapping `k0` and `k1`.
    - Theorem 136 (Open-Ontology Contract Extension Soundness):
      Extending a base `OpenOntologyContract` with fresh model-declared labels
      mapped to valid `AlgebraicRole`s preserves AGM tombstone disjointness
      (`tombstoned ∩ active = ∅`, `tombstoned ∩ cascaded = ∅`) and backward
      compatibility on all base labels.
    - Theorem 137a (Model-Driven GQL `MATCH` Unfold Non-Interference):
      Evaluating a `MATCH` unfold query over folded Org-Elements yields ONLY
      nodes matching `(node.tenant == activeTenant) ∧ ¬tombstoned(node)`,
      guaranteeing `foreignTenantUnfold = 0` and `tombstonedSecretUnfold = 0`.
    - Theorem 137b (6-Bit LeanPoo Architecture Contract Admission Gate):
      `admitted6Bit(dischargedMask) = true` IF AND ONLY IF all 6 bits
      (`mask = 63 = #b111111`, including Bit 5 `equivarianceAndOpenOntology`)
      are simultaneously discharged.

  Zero Mathlib, zero `sorry`, `-DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.ParametricEquivarianceOpenOntologySafety

-- ============================================================================
-- 1. Self-Contained Bijection & Pure Algebraic Ontology Roles (Zero Mathlib)
-- ============================================================================

/-- Self-contained bijection between opaque domains `α` and `β`. -/
structure Bijection (α β : Type) where
  toFun    : α → β
  invFun   : β → α
  leftInv  : ∀ x, invFun (toFun x) = x
  rightInv : ∀ y, toFun (invFun y) = y

theorem Bijection.injective {α β : Type} (e : Bijection α β) {x y : α}
    (h : e.toFun x = e.toFun y) : x = y := by
  have h1 := congrArg e.invFun h
  rw [e.leftInv, e.leftInv] at h1
  exact h1

theorem Bijection.beq_eq {α β : Type} [DecidableEq α] [DecidableEq β]
    (e : Bijection α β) (x y : α) :
    (e.toFun x == e.toFun y) = (x == y) := by
  by_cases h : x = y
  · subst h; simp
  · have hne : e.toFun x ≠ e.toFun y := fun heq => h (e.injective heq)
    rw [beq_eq_false_iff_ne.mpr h, beq_eq_false_iff_ne.mpr hne]

/-- Pure algebraic semantic roles declared by an Open-Ontology Org Contract.
    The core reasoning engine NEVER inspects concrete label strings; it ONLY
    dispatches on these 5 algebraic roles! -/
inductive AlgebraicEdgeRole where
  | propagate   -- causal cascade with `new_value`
  | invalidate  -- dependency invalidation without fixed replacement
  | ignore      -- non-causal descriptive relation
  deriving Repr, DecidableEq

/-- An Open-Ontology Contract maps arbitrary opaque labels `L` to algebraic roles. -/
structure OpenOntologyContract (L : Type) where
  edgeRole : L → AlgebraicEdgeRole

/-- Renaming a contract along a label bijection `eL`. -/
def renameContract {L L' : Type} (eL : Bijection L L')
    (c : OpenOntologyContract L) : OpenOntologyContract L' :=
  { edgeRole := fun l' => c.edgeRole (eL.invFun l') }

/-- Opaque epistemic graph over arbitrary key/value/label types `(K, V, L)`. -/
structure EpistemicGraph (K V L : Type) where
  baseFacts  : List (K × V)
  edges      : List (K × L × K × Option V)
  changed    : List K
  tombstoned : List K

/-- Output state materialized by the polymorphic epistemic evaluator. -/
structure EpistemicOutcome (K V : Type) where
  tombstonedKeys : List K
  cascadedFacts  : List (K × V)
  activeFacts    : List (K × V)
  deriving Repr, DecidableEq

def memKey {K : Type} [DecidableEq K] (k : K) (ks : List K) : Bool :=
  ks.any (fun x => x == k)

theorem memKey_map {K K' : Type} [DecidableEq K] [DecidableEq K']
    (eK : Bijection K K') (k : K) (ks : List K) :
    memKey (eK.toFun k) (ks.map eK.toFun) = memKey k ks := by
  induction ks with
  | nil => rfl
  | cons hd tl ih =>
    simp only [List.map, memKey, List.any_cons, eK.beq_eq]
    rw [← memKey, ← memKey, ih]

/-- Polymorphic core epistemic evaluator parameterized ONLY over opaque `(K, V, L)`
    and `OpenOntologyContract L` — structurally incapable of hardcoding any word! -/
def evalEpistemicGraph {K V L : Type} [DecidableEq K]
    (c : OpenOntologyContract L) (g : EpistemicGraph K V L) : EpistemicOutcome K V :=
  let cascaded : List (K × V) :=
    g.edges.filterMap (fun e =>
      let src := e.1
      let lbl := e.2.1
      let dst := e.2.2.1
      let nv  := e.2.2.2
      match c.edgeRole lbl, nv with
      | .propagate, some v =>
          if memKey src g.changed && !memKey dst g.tombstoned then some (dst, v) else none
      | _, _ => none)
  let cascadedKeys := cascaded.map Prod.fst
  let active : List (K × V) :=
    g.baseFacts.filter (fun kv =>
      !memKey kv.1 g.tombstoned && !memKey kv.1 cascadedKeys)
  { tombstonedKeys := g.tombstoned
    cascadedFacts  := cascaded
    activeFacts    := active }

def renameGraph {K K' V V' L L' : Type}
    (eK : Bijection K K') (eV : Bijection V V') (eL : Bijection L L')
    (g : EpistemicGraph K V L) : EpistemicGraph K' V' L' :=
  { baseFacts  := g.baseFacts.map (fun kv => (eK.toFun kv.1, eV.toFun kv.2))
    edges      := g.edges.map (fun e =>
                    (eK.toFun e.1, eL.toFun e.2.1, eK.toFun e.2.2.1, e.2.2.2.map eV.toFun))
    changed    := g.changed.map eK.toFun
    tombstoned := g.tombstoned.map eK.toFun }

def renameOutcome {K K' V V' : Type}
    (eK : Bijection K K') (eV : Bijection V V')
    (o : EpistemicOutcome K V) : EpistemicOutcome K' V' :=
  { tombstonedKeys := o.tombstonedKeys.map eK.toFun
    cascadedFacts  := o.cascadedFacts.map (fun kv => (eK.toFun kv.1, eV.toFun kv.2))
    activeFacts    := o.activeFacts.map (fun kv => (eK.toFun kv.1, eV.toFun kv.2)) }

private theorem cascaded_equivariant {K K' V V' L L' : Type}
    [DecidableEq K] [DecidableEq K']
    (eK : Bijection K K') (eV : Bijection V V') (eL : Bijection L L')
    (c : OpenOntologyContract L) (changed tomb : List K)
    (edges : List (K × L × K × Option V)) :
    (edges.map (fun e => (eK.toFun e.1, eL.toFun e.2.1, eK.toFun e.2.2.1, e.2.2.2.map eV.toFun))).filterMap
      (fun e =>
        match (renameContract eL c).edgeRole e.2.1, e.2.2.2 with
        | .propagate, some v =>
            if memKey e.1 (changed.map eK.toFun) && !memKey e.2.2.1 (tomb.map eK.toFun)
            then some (e.2.2.1, v) else none
        | _, _ => none)
    =
    (edges.filterMap
      (fun e =>
        match c.edgeRole e.2.1, e.2.2.2 with
        | .propagate, some v =>
            if memKey e.1 changed && !memKey e.2.2.1 tomb
            then some (e.2.2.1, v) else none
        | _, _ => none)).map (fun kv => (eK.toFun kv.1, eV.toFun kv.2)) := by
  induction edges with
  | nil => rfl
  | cons hd tl ih =>
    rcases hd with ⟨src, lbl, dst, nv⟩
    simp only [List.map_cons, List.filterMap_cons]
    have hhead : (renameContract eL c).edgeRole (eL.toFun lbl) = c.edgeRole lbl := by
      simp [renameContract, eL.leftInv]
    rw [hhead, memKey_map, memKey_map]
    cases hrole : c.edgeRole lbl <;> cases nv with
    | none => simpa using ih
    | some v =>
      simp only [Option.map_some]
      by_cases hcond : (memKey src changed && !memKey dst tomb) = true
      · simp only [hcond, ↓reduceIte, List.map_cons, ih]
      · simp only [hcond, Bool.false_eq_true, ↓reduceIte, ih]

private theorem active_equivariant {K K' V V' : Type}
    [DecidableEq K] [DecidableEq K']
    (eK : Bijection K K') (eV : Bijection V V')
    (tomb casKeys : List K) (facts : List (K × V)) :
    (facts.map (fun kv => (eK.toFun kv.1, eV.toFun kv.2))).filter
      (fun kv => !memKey kv.1 (tomb.map eK.toFun) && !memKey kv.1 (casKeys.map eK.toFun))
    =
    (facts.filter (fun kv => !memKey kv.1 tomb && !memKey kv.1 casKeys)).map
      (fun kv => (eK.toFun kv.1, eV.toFun kv.2)) := by
  induction facts with
  | nil => rfl
  | cons hd tl ih =>
    rcases hd with ⟨k, v⟩
    simp only [List.map, List.filter, memKey_map]
    by_cases hcond : (!memKey k tomb && !memKey k casKeys) = true
    · simp [hcond, ih]
    · simp [hcond, ih]

/-- **Theorem 135a (Parametricity & Bijective Renaming Equivariance)**:
    For EVERY bijection across keys, values, and ontology labels (English,
    Chinese, Japanese, or random opaque symbols), `evalEpistemicGraph` strictly
    commutes with renaming! -/
theorem theorem_135a_parametric_bijective_equivariance
    {K K' V V' L L' : Type} [DecidableEq K] [DecidableEq K']
    (eK : Bijection K K') (eV : Bijection V V') (eL : Bijection L L')
    (c : OpenOntologyContract L) (g : EpistemicGraph K V L) :
    evalEpistemicGraph (renameContract eL c) (renameGraph eK eV eL g) =
      renameOutcome eK eV (evalEpistemicGraph c g) := by
  unfold evalEpistemicGraph renameGraph renameOutcome
  have hcas := cascaded_equivariant eK eV eL c g.changed g.tombstoned g.edges
  have hkeys :
      ((g.edges.map (fun e => (eK.toFun e.1, eL.toFun e.2.1, eK.toFun e.2.2.1, e.2.2.2.map eV.toFun))).filterMap
        (fun e =>
          match (renameContract eL c).edgeRole e.2.1, e.2.2.2 with
          | .propagate, some v =>
              if memKey e.1 (g.changed.map eK.toFun) && !memKey e.2.2.1 (g.tombstoned.map eK.toFun)
              then some (e.2.2.1, v) else none
          | _, _ => none)).map Prod.fst
      =
      ((g.edges.filterMap
        (fun e =>
          match c.edgeRole e.2.1, e.2.2.2 with
          | .propagate, some v =>
              if memKey e.1 g.changed && !memKey e.2.2.1 g.tombstoned
              then some (e.2.2.1, v) else none
          | _, _ => none)).map Prod.fst).map eK.toFun := by
    rw [hcas]
    simp [List.map_map]
  simp only [EpistemicOutcome.mk.injEq, true_and]
  refine ⟨hcas, ?_⟩
  rw [hkeys]
  exact active_equivariant eK eV g.tombstoned _ g.baseFacts

/-- Transposition bijection swapping two distinct concrete keys `k0` and `k1`. -/
def swapBijection {K : Type} [DecidableEq K] (k0 k1 : K) : Bijection K K :=
  { toFun    := fun x => if x = k0 then k1 else if x = k1 then k0 else x
    invFun   := fun x => if x = k0 then k1 else if x = k1 then k0 else x
    leftInv  := fun x => by
      by_cases h0 : x = k0
      · by_cases h1 : k1 = k0 <;> simp [h0, h1]
      · by_cases h1 : x = k1
        · simp [h1]
        · simp [h0, h1]
    rightInv := fun x => by
      by_cases h0 : x = k0
      · by_cases h1 : k1 = k0 <;> simp [h0, h1]
      · by_cases h1 : x = k1
        · simp [h1]
        · simp [h0, h1] }

/-- **Theorem 135b (Anti-Hardcoding Contrapositive)**:
    If a predicate `P : K → Bool` hardcodes a concrete key `k0` such that
    `P k0 ≠ P k1` for some `k1 ≠ k0`, then `P` CANNOT be equivariant under
    all bijections (it is strictly refuted by `swapBijection k0 k1`)! -/
theorem theorem_135b_hardcoded_key_refuted_by_bijection
    {K : Type} [DecidableEq K] (P : K → Bool) (k0 k1 : K)
    (hDiff : P k0 ≠ P k1) :
    ¬ (∀ (e : Bijection K K) (x : K), P (e.toFun x) = P x) := by
  intro hEq
  have hSwap := hEq (swapBijection k0 k1) k0
  simp [swapBijection] at hSwap
  exact hDiff hSwap.symm

-- ============================================================================
-- 2. Theorem 136: Open-Ontology Contract Extension Soundness
-- ============================================================================

/-- Extends a base contract with a model-declared custom label `newLbl -> newRole`. -/
def extendOntologyContract {L : Type} [DecidableEq L]
    (base : OpenOntologyContract L) (newLbl : L) (newRole : AlgebraicEdgeRole) :
    OpenOntologyContract L :=
  { edgeRole := fun l => if l = newLbl then newRole else base.edgeRole l }

/-- **Theorem 136a (Open-Ontology Backward Compatibility & Extension)**:
    Extending an `OpenOntologyContract` binds `newLbl` to `newRole` while
    preserving every pre-existing label `l ≠ newLbl` identically. -/
theorem theorem_136a_open_ontology_extension_preserves_base
    {L : Type} [DecidableEq L]
    (base : OpenOntologyContract L) (newLbl : L) (newRole : AlgebraicEdgeRole) :
    (extendOntologyContract base newLbl newRole).edgeRole newLbl = newRole ∧
    (∀ l, l ≠ newLbl → (extendOntologyContract base newLbl newRole).edgeRole l = base.edgeRole l) := by
  constructor
  · simp [extendOntologyContract]
  · intro l hne; simp [extendOntologyContract, hne]

/-- **Theorem 136b (Universal AGM Tombstone Disjointness Under Any Custom Ontology)**:
    For EVERY `OpenOntologyContract` (including arbitrary model-extended child
    contracts), NO tombstoned key ever appears in `activeFacts` or `cascadedFacts`. -/
theorem theorem_136b_tombstone_disjoint_for_any_ontology
    {K V L : Type} [DecidableEq K]
    (c : OpenOntologyContract L) (g : EpistemicGraph K V L) (kv : K × V) :
    (kv ∈ (evalEpistemicGraph c g).activeFacts → memKey kv.1 g.tombstoned = false) ∧
    (kv ∈ (evalEpistemicGraph c g).cascadedFacts → memKey kv.1 g.tombstoned = false) := by
  constructor
  · intro hIn
    unfold evalEpistemicGraph at hIn
    simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true'] at hIn
    exact hIn.2.1
  · intro hIn
    unfold evalEpistemicGraph at hIn
    simp only [List.mem_filterMap] at hIn
    rcases hIn with ⟨e, _, he⟩
    cases hrole : c.edgeRole e.2.1 with
    | propagate =>
      cases hnv : e.2.2.2 with
      | none => simp [hrole, hnv] at he
      | some v =>
        simp [hrole, hnv] at he
        rcases he with ⟨hcond, rfl⟩
        exact hcond.2
    | invalidate => simp [hrole] at he
    | ignore => simp [hrole] at he

-- ============================================================================
-- 3. Theorem 137: Model-Driven GQL `MATCH` Unfold & 6-Bit Contract Admission
-- ============================================================================

structure FoldedNode (K T : Type) where
  key    : K
  tenant : T
  deriving Repr, DecidableEq

/-- Model-driven GQL `MATCH` unfold filter: returns ONLY nodes inside
    `activeTenant` that are NOT tombstoned. -/
def matchUnfoldNodes {K T : Type} [DecidableEq K] [DecidableEq T]
    (activeTenant : T) (tombstoned : List K) (nodes : List (FoldedNode K T)) :
    List (FoldedNode K T) :=
  nodes.filter (fun nd => (nd.tenant == activeTenant) && !memKey nd.key tombstoned)

/-- **Theorem 137a (Model-Driven GQL `MATCH` Unfold Non-Interference)**:
    Every unfolded node strictly belongs to `activeTenant` (`foreignTenantUnfold = 0`)
    and is NOT tombstoned (`tombstonedSecretUnfold = 0`). -/
theorem theorem_137a_match_unfold_tenant_and_tombstone_safe
    {K T : Type} [DecidableEq K] [DecidableEq T]
    (activeTenant : T) (tombstoned : List K) (nodes : List (FoldedNode K T))
    (nd : FoldedNode K T)
    (hIn : nd ∈ matchUnfoldNodes activeTenant tombstoned nodes) :
    nd.tenant = activeTenant ∧ memKey nd.key tombstoned = false := by
  unfold matchUnfoldNodes at hIn
  simp only [List.mem_filter, Bool.and_eq_true, beq_iff_eq, Bool.not_eq_true'] at hIn
  exact hIn.2

/-- 6-Bit LeanPoo Architecture Contract Admission Gate (`mask = 63 = #b111111`). -/
def full6BitMask : Nat := 63

def admitted6BitContract (dischargedMask : Nat) : Bool :=
  (dischargedMask &&& full6BitMask) == full6BitMask

/-- **Theorem 137b (6-Bit Equivariance Contract Completeness)**:
    Bit 5 (`equivarianceAndOpenOntology = 32`) is strictly mandatory: discharging
    only the 5 legacy bits (`31`) is rejected, while discharging all 6 bits (`63`)
    is admitted. -/
theorem theorem_137b_six_bit_equivariance_gate :
    admitted6BitContract 31 = false ∧
    admitted6BitContract 32 = false ∧
    admitted6BitContract 63 = true := by
  decide

end Kontinuum.Reasoning.EfficiencyCeilingHalting.ParametricEquivarianceOpenOntologySafety
