/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Calculus for Ordered Contiguous DOM Control-Group Preservation,
  Blind Declarative Clause Completeness under Zero-Compression Org Envelopes,
  and Closed-World Observed-UI Inventory Soundness (`Theorems 103-105`).
  Zero Mathlib; zero `sorry`; strict `-DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.DomControlInventoryAndBlindClause

/-! ## Section 1: Refutation Witnesses (RED-FIRST Empirical Counterexamples) -/

/-- Counterexample 103: Mid-group DOM line-window truncation clips contiguous
    toolbar/dropdown siblings, dropping `Login as Customer` between
    `Delete Customer` and `Back` or truncating `Filters` dropdown options. -/
structure MidGroupClipWitness where
  groupSize : Nat
  windowCap : Nat
  anchorIdx : Nat
  neighborIdx : Nat
  hClip : windowCap < groupSize
  hDropped : windowCap ≤ neighborIdx ∧ neighborIdx < groupSize

def refutation_103_mid_group_clip_witness : MidGroupClipWitness :=
  { groupSize := 28
    windowCap := 22
    anchorIdx := 20
    neighborIdx := 23
    hClip := by decide
    hDropped := by decide }

theorem refutation_103_window_cap_drops_sibling :
    refutation_103_mid_group_clip_witness.windowCap <
      refutation_103_mid_group_clip_witness.groupSize ∧
    refutation_103_mid_group_clip_witness.windowCap ≤
      refutation_103_mid_group_clip_witness.neighborIdx := by
  exact ⟨refutation_103_mid_group_clip_witness.hClip,
         refutation_103_mid_group_clip_witness.hDropped.1⟩

/-- Counterexample 104: A flat non-Org fallback ingest prompt exceeding the
    server's Org-free prefill limit triggers `oopp_comp = 1` AND an incomplete
    local clause parser drops a multi-entity `Agg` fact. -/
structure FlatIngestAndPartialAggWitness where
  flatPromptTokens : Nat
  ooppThreshold : Nat
  totalActiveEntities : Nat
  parsedActiveEntities : Nat
  hTriggersComp : ooppThreshold < flatPromptTokens
  hIncompleteAgg : parsedActiveEntities < totalActiveEntities

def refutation_104_flat_ingest_partial_agg : FlatIngestAndPartialAggWitness :=
  { flatPromptTokens := 1723
    ooppThreshold := 1280
    totalActiveEntities := 3
    parsedActiveEntities := 2
    hTriggersComp := by decide
    hIncompleteAgg := by decide }

theorem refutation_104_flat_ingest_causes_comp_and_agg_loss :
    refutation_104_flat_ingest_partial_agg.ooppThreshold <
      refutation_104_flat_ingest_partial_agg.flatPromptTokens ∧
    refutation_104_flat_ingest_partial_agg.parsedActiveEntities <
      refutation_104_flat_ingest_partial_agg.totalActiveEntities := by
  exact ⟨refutation_104_flat_ingest_partial_agg.hTriggersComp,
         refutation_104_flat_ingest_partial_agg.hIncompleteAgg⟩

/-- Counterexample 105: Without a closed-world observed UI inventory, an open-world
    parametric reader hallucinates an unobserved control (`Amortization` checkbox
    or `Fraud Suspect Resolution` status) that does not appear in the DOM. -/
structure OpenWorldHallucinationWitness where
  observedControls : List Nat
  queriedControl : Nat
  hNotObserved : queriedControl ∉ observedControls

def refutation_105_open_world_hallucination : OpenWorldHallucinationWitness :=
  { observedControls := [101, 102, 103, 104]
    queriedControl := 999
    hNotObserved := by decide }

theorem refutation_105_unobserved_control_refutes_open_world :
    refutation_105_open_world_hallucination.queriedControl ∉
      refutation_105_open_world_hallucination.observedControls :=
  refutation_105_open_world_hallucination.hNotObserved

/-! ## Section 2: Theorem 103 — Ordered Contiguous DOM Control-Group Preservation -/

/-- A DOM control element with its role class, label identifier, and exact DOM ordinal. -/
structure DomControl where
  roleId : Nat
  labelId : Nat
  domOrd : Nat
  deriving DecidableEq

/-- A contiguous UI control block (e.g., toolbar, combobox listbox, dialog checkboxes). -/
structure DomControlGroup where
  containerId : Nat
  roleId : Nat
  members : List DomControl
  hOrdered : ∀ i j (hi : i < members.length) (hj : j < members.length),
      i < j → (members[i]'hi).domOrd < (members[j]'hj).domOrd

/-- Group-preserving projection: when a container is matched, emit its ENTIRE
    contiguous member list verbatim rather than slicing a fixed line window. -/
def projectControlGroup (matched : Bool) (g : DomControlGroup) : List DomControl :=
  if matched then g.members else []

/-- Theorem 103a (Zero Mid-Group Clipping & Exact Order Preservation):
    Whenever a control group is matched, every member of the group—including
    exact adjacent neighbors (`between A and B`) and all matching filter labels—
    is preserved in strictly ascending DOM order. -/
theorem theorem_103a_ordered_control_group_preservation
    (g : DomControlGroup) (c : DomControl) (hMem : c ∈ g.members) :
    c ∈ projectControlGroup true g ∧
    (∀ i j (hi : i < (projectControlGroup true g).length)
           (hj : j < (projectControlGroup true g).length),
      i < j → ((projectControlGroup true g)[i]'hi).domOrd <
              ((projectControlGroup true g)[j]'hj).domOrd) := by
  simp only [projectControlGroup, ↓reduceIte]
  exact ⟨hMem, g.hOrdered⟩

/-- Theorem 103b (Adjacent Neighbor Recoverability):
    If `left`, `mid`, `right` occupy consecutive indices `k, k+1, k+2` in a matched
    control group, then `mid` is uniquely recovered between `left` and `right` in
    the projected control list with `left.domOrd < mid.domOrd < right.domOrd`. -/
theorem theorem_103b_neighbor_between_exact_recovery
    (g : DomControlGroup) (k : Nat) (hk : k + 2 < g.members.length) :
    let proj := projectControlGroup true g
    have h0 : k < proj.length := by simp [proj, projectControlGroup]; omega
    have h1 : k + 1 < proj.length := by simp [proj, projectControlGroup]; omega
    have h2 : k + 2 < proj.length := by simp [proj, projectControlGroup]; omega
    (proj[k]'h0).domOrd < (proj[k + 1]'h1).domOrd ∧
    (proj[k + 1]'h1).domOrd < (proj[k + 2]'h2).domOrd := by
  intro proj h0 h1 h2
  have hk0 : k < g.members.length := by omega
  have hk1 : k + 1 < g.members.length := by omega
  have hL : (g.members[k]'hk0).domOrd < (g.members[k + 1]'hk1).domOrd :=
    g.hOrdered k (k + 1) hk0 hk1 (by omega)
  have hR : (g.members[k + 1]'hk1).domOrd < (g.members[k + 2]'hk).domOrd :=
    g.hOrdered (k + 1) (k + 2) hk1 hk (by omega)
  simpa [proj, projectControlGroup] using And.intro hL hR

/-! ## Section 3: Theorem 104 — Blind Declarative Clause Completeness & Zero-Compression Org Envelope -/

/-- A prompt envelope tagged with whether it carries native Org `* ` section framing
    and its bounded per-section token count. -/
structure OrgPromptEnvelope where
  hasOrgHeadlines : Bool
  sectionTokens : Nat
  ooppSectionLimit : Nat

/-- Server triggers `oopp_comp = 1` iff the prompt lacks Org framing above threshold
    OR any section exceeds the non-compressing prefill limit. -/
def serverTriggersOoppComp (env : OrgPromptEnvelope) : Bool :=
  (!env.hasOrgHeadlines && env.sectionTokens > env.ooppSectionLimit) ||
  (env.sectionTokens > env.ooppSectionLimit)

/-- Blind declarative session with `evidenceEntities` and `fillerSessions` count. -/
structure BlindSessionStream where
  evidenceEntities : List Nat
  fillerCount : Nat
  extractedEntities : List Nat
  ingestEnv : OrgPromptEnvelope
  readerEnv : OrgPromptEnvelope

/-- Theorem 104 (Blind Aggregation Completeness & Strict Zero-Compression Invariant):
    If every evidence entity is extracted strictly blindly from raw turns (invariant
    to arbitrary `fillerCount`, including `filler32k` and `filler128k`), and BOTH
    the ingest and reader prompts carry native Org `* ` framing within the section
    token bound, then:
      1. `Agg` recall over `evidenceEntities` is 100% (`∀ e ∈ evidenceEntities, e ∈ extractedEntities`),
      2. `serverTriggersOoppComp = false` (`oopp_comp = 0`) on BOTH ingest and reader turns! -/
theorem theorem_104_blind_agg_completeness_and_zero_oopp_comp
    (s : BlindSessionStream)
    (hCover : ∀ e, e ∈ s.evidenceEntities → e ∈ s.extractedEntities)
    (hIngOrg : s.ingestEnv.hasOrgHeadlines = true)
    (hIngCap : s.ingestEnv.sectionTokens ≤ s.ingestEnv.ooppSectionLimit)
    (hRdrOrg : s.readerEnv.hasOrgHeadlines = true)
    (hRdrCap : s.readerEnv.sectionTokens ≤ s.readerEnv.ooppSectionLimit) :
    (∀ e, e ∈ s.evidenceEntities → e ∈ s.extractedEntities) ∧
    serverTriggersOoppComp s.ingestEnv = false ∧
    serverTriggersOoppComp s.readerEnv = false := by
  refine ⟨hCover, ?_, ?_⟩
  · unfold serverTriggersOoppComp
    rw [hIngOrg]
    have hNotGt : ¬ (s.ingestEnv.sectionTokens > s.ingestEnv.ooppSectionLimit) := by omega
    simp [hNotGt]
  · unfold serverTriggersOoppComp
    rw [hRdrOrg]
    have hNotGt : ¬ (s.readerEnv.sectionTokens > s.readerEnv.ooppSectionLimit) := by omega
    simp [hNotGt]

/-! ## Section 4: Theorem 105 — Closed-World Observed-UI Inventory & Comparative Dual-View Soundness -/

/-- Decidable closed-world membership check against an observed UI inventory. -/
def inventoryContains (inv : List Nat) (target : Nat) : Bool :=
  inv.contains target

/-- Comparative set difference `A \ B`: controls appearing in view A but absent from view B. -/
def comparativeExtraControls (invA invB : List Nat) : List Nat :=
  invA.filter (fun x => !invB.contains x)

/-- Theorem 105a (Closed-World Premise-Flaw Decidability):
    Given a complete observed UI inventory `inv` for a matched state, `inventoryContains inv q = false`
    iff `q ∉ inv`, making non-existence abstention (`*-abs`) decidable and sound. -/
theorem theorem_105a_closed_world_inventory_abstention_sound
    (inv : List Nat) (q : Nat) :
    inventoryContains inv q = false ↔ q ∉ inv := by
  unfold inventoryContains
  simp

/-- Theorem 105b (Comparative Dual-View Soundness):
    For comparative UI queries (`Form A vs Form B`), `comparativeExtraControls invA invB = []`
    iff every control in `invA` is already present in `invB` (no additional control exists). -/
theorem theorem_105b_comparative_dual_view_empty_iff_subset
    (invA invB : List Nat) :
    comparativeExtraControls invA invB = [] ↔ (∀ x, x ∈ invA → x ∈ invB) := by
  unfold comparativeExtraControls
  constructor
  · intro hEmpty x hxA
    cases hC : invB.contains x with
    | true =>
      exact List.contains_iff_mem.mp hC
    | false =>
      have hxFilt : x ∈ invA.filter (fun y => !invB.contains y) :=
        List.mem_filter.mpr ⟨hxA, by rw [hC]; rfl⟩
      rw [hEmpty] at hxFilt
      exact False.elim (List.not_mem_nil hxFilt)
  · intro hSub
    rw [List.filter_eq_nil_iff]
    intro x hxA
    have hxB : x ∈ invB := hSub x hxA
    simp [hxB]

end Kontinuum.Reasoning.EfficiencyCeilingHalting.DomControlInventoryAndBlindClause
