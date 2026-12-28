/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 38 (`Theorems 157-158`) — Bayesian Posterior Causal Link Dominance,
  Strict Chronological Lineage DAG Acyclicity (`SCC = 0`), 2-Hop Causal Lineage
  Closure, and Byte-Exact Orgize Stratum-2 Append Prefix Conservation.

  Zero Mathlib, zero `sorry`, verified under `lake env lean -DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

-- ============================================================================
-- Theorem 157a: Exact Bayesian Posterior Causal Link Dominance & Equivariance
-- ============================================================================

/-- Exact integer-scaled Bayesian posterior causal link weight:
    `W_Bayes(df) = floor(1000 / (df - 1))` for `df >= 2`, `0` otherwise. -/
def bayesianLinkWeight (df : Nat) : Nat :=
  if df <= 1 then 0 else 1000 / (df - 1)

theorem bayesian_link_weight_two : bayesianLinkWeight 2 = 1000 := by
  decide

theorem bayesian_link_weight_antitone (d1 d2 : Nat)
    (h1 : 2 <= d1) (hle : d1 <= d2) :
    bayesianLinkWeight d2 <= bayesianLinkWeight d1 := by
  have h1' : ¬ d1 <= 1 := by omega
  have h2' : ¬ d2 <= 1 := by omega
  simp only [bayesianLinkWeight, h1', h2', ↓reduceIte]
  exact Nat.div_le_div_left (by omega) (by omega)

theorem bayesian_link_weight_boilerplate_bound (d : Nat) (hd : 12 <= d) :
    bayesianLinkWeight d <= 90 := by
  have h12 : bayesianLinkWeight d <= bayesianLinkWeight 12 :=
    bayesian_link_weight_antitone 12 d (by omega) hd
  have hv : bayesianLinkWeight 12 = 90 := by decide
  omega

/-- Strict Rare-Bridge Dominance (`Theorem 157a`):
    One unique `df = 2` entity bridge (`1000`) strictly dominates up to `11`
    generic boilerplate co-occurring atoms (`df >= 12`, weight `<= 90` each). -/
theorem bayesian_rare_bridge_dominance (d k : Nat) (hd : 12 <= d) (hk : k <= 11) :
    k * bayesianLinkWeight d < bayesianLinkWeight 2 := by
  have hb : bayesianLinkWeight d <= 90 := bayesian_link_weight_boilerplate_bound d hd
  have hmul : k * bayesianLinkWeight d <= 11 * 90 := Nat.mul_le_mul hk hb
  have h2 : bayesianLinkWeight 2 = 1000 := bayesian_link_weight_two
  omega

/-- Bijective Equivariance (`Theorem 157a`):
    Any label-renaming bijection preserving document frequencies yields
    identical Bayesian causal link weights (zero hardcoded vocabulary). -/
theorem bayesian_link_weight_equivariant (df1 df2 : Nat) (h : df1 = df2) :
    bayesianLinkWeight df1 = bayesianLinkWeight df2 := by
  rw [h]

-- ============================================================================
-- Theorem 157b: Strict Chronological Lineage DAG Acyclicity & 2-Hop Closure
-- ============================================================================

/-- A directed graph is strictly chronological iff every edge goes strictly
    forward in timestamp order (`ts u < ts v`). -/
def IsChronoDAG (ts : Nat -> Nat) (edges : List (Nat × Nat)) : Prop :=
  ∀ e, e ∈ edges -> ts e.1 < ts e.2

/-- Non-empty directed path reachability over `edges`. -/
inductive ChronoPath (edges : List (Nat × Nat)) : Nat -> Nat -> Prop
  | step {u v : Nat} (h : (u, v) ∈ edges) : ChronoPath edges u v
  | trans {u m v : Nat} (h1 : (u, m) ∈ edges) (h2 : ChronoPath edges m v) :
      ChronoPath edges u v

theorem chrono_path_strict_time {ts : Nat -> Nat} {edges : List (Nat × Nat)}
    (hdag : IsChronoDAG ts edges) {u v : Nat} (hp : ChronoPath edges u v) :
    ts u < ts v := by
  induction hp with
  | step h => exact hdag _ h
  | trans h1 _ ih =>
    have ht1 : ts _ < ts _ := hdag _ h1
    exact Nat.lt_trans ht1 ih

/-- Zero Cycles (`SCC = 0`, `Theorem 157b`):
    No node can reach itself via a non-empty directed path in a chronological DAG. -/
theorem chrono_dag_acyclic {ts : Nat -> Nat} {edges : List (Nat × Nat)}
    (hdag : IsChronoDAG ts edges) (u : Nat) :
    ¬ ChronoPath edges u u := by
  intro hcyc
  have hlt := chrono_path_strict_time hdag hcyc
  omega

/-- Forward 1-hop neighborhood of a node set `s` along `edges`. -/
def forwardStep (edges : List (Nat × Nat)) (s : List Nat) : List Nat :=
  (edges.filter (fun e => e.1 ∈ s)).map Prod.snd

/-- Certified 2-hop forward causal lineage closure (`seeds ∪ hop1 ∪ hop2`). -/
def twoHopLineageClosure (edges : List (Nat × Nat)) (seeds : List Nat) : List Nat :=
  let h1 := forwardStep edges seeds
  let h2 := forwardStep edges h1
  seeds ++ h1 ++ h2

theorem two_hop_lineage_inflation (edges : List (Nat × Nat)) (seeds : List Nat)
    (u : Nat) (hu : u ∈ seeds) :
    u ∈ twoHopLineageClosure edges seeds := by
  simp only [twoHopLineageClosure, List.mem_append]
  exact Or.inl (Or.inl hu)

theorem forward_step_monotone (edges : List (Nat × Nat)) (s1 s2 : List Nat)
    (hsub : ∀ x, x ∈ s1 -> x ∈ s2) (y : Nat) (hy : y ∈ forwardStep edges s1) :
    y ∈ forwardStep edges s2 := by
  simp only [forwardStep, List.mem_map, List.mem_filter, decide_eq_true_eq] at hy ⊢
  rcases hy with ⟨e, ⟨he, h1⟩, rfl⟩
  exact ⟨e, ⟨he, hsub e.1 h1⟩, rfl⟩

theorem two_hop_lineage_monotone (edges : List (Nat × Nat)) (s1 s2 : List Nat)
    (hsub : ∀ x, x ∈ s1 -> x ∈ s2) (y : Nat) (hy : y ∈ twoHopLineageClosure edges s1) :
    y ∈ twoHopLineageClosure edges s2 := by
  simp only [twoHopLineageClosure, List.mem_append] at hy ⊢
  rcases hy with (h0 | h1) | h2
  · exact Or.inl (Or.inl (hsub y h0))
  · exact Or.inl (Or.inr (forward_step_monotone edges s1 s2 hsub y h1))
  · have hsub1 : ∀ z, z ∈ forwardStep edges s1 -> z ∈ forwardStep edges s2 :=
      fun z hz => forward_step_monotone edges s1 s2 hsub z hz
    exact Or.inr (forward_step_monotone edges _ _ hsub1 y h2)

theorem mem_forwardStep_iff (edges : List (Nat × Nat)) (s : List Nat) (y : Nat) :
    y ∈ forwardStep edges s ↔ ∃ e, e ∈ edges ∧ e.1 ∈ s ∧ e.2 = y := by
  simp only [forwardStep, List.mem_map, List.mem_filter, decide_eq_true_eq]
  constructor
  · rintro ⟨e, ⟨he, hs⟩, rfl⟩; exact ⟨e, he, hs, rfl⟩
  · rintro ⟨e, he, hs, rfl⟩; exact ⟨e, ⟨he, hs⟩, rfl⟩

theorem two_hop_descendant_strict_time {ts : Nat -> Nat} {edges : List (Nat × Nat)}
    (hdag : IsChronoDAG ts edges) (seeds : List Nat) (y : Nat)
    (hy : y ∈ forwardStep edges seeds ∨ y ∈ forwardStep edges (forwardStep edges seeds)) :
    ∃ s, s ∈ seeds ∧ ts s < ts y := by
  rcases hy with h1 | h2
  · rcases (mem_forwardStep_iff edges seeds y).mp h1 with ⟨e, he, hs, rfl⟩
    exact ⟨e.1, hs, hdag e he⟩
  · rcases (mem_forwardStep_iff edges (forwardStep edges seeds) y).mp h2 with ⟨e2, he2, hm, rfl⟩
    rcases (mem_forwardStep_iff edges seeds e2.1).mp hm with ⟨e1, he1, hs, hmid⟩
    have ht1 : ts e1.1 < ts e1.2 := hdag e1 he1
    have ht2 : ts e2.1 < ts e2.2 := hdag e2 he2
    rw [hmid] at ht1
    exact ⟨e1.1, hs, Nat.lt_trans ht1 ht2⟩

-- ============================================================================
-- Theorem 158: Byte-Exact Orgize Stratum-2 Append Prefix Conservation
-- ============================================================================

/-- Direct Stratum-2 append: renders the new section independently via `orgize`
    and concatenates strictly after `base` (NEVER re-normalizing `base`!). -/
def directStratum2Append (base sep renderedSec : List Nat) : List Nat :=
  base ++ sep ++ renderedSec

/-- Byte-Exact Prefix Conservation (`Theorem 158`):
    For EVERY `base` byte sequence (0, 1, or 2 trailing newlines, arbitrary UTF-8),
    `directStratum2Append` preserves `[0, base.length)` byte-for-byte (`pfx_ok = true`). -/
theorem direct_stratum2_append_prefix_conserved (base sep renderedSec : List Nat) :
    (directStratum2Append base sep renderedSec).take base.length = base := by
  unfold directStratum2Append
  rw [List.append_assoc]
  simp

theorem direct_stratum2_append_length_ge (base sep renderedSec : List Nat) :
    base.length <= (directStratum2Append base sep renderedSec).length := by
  unfold directStratum2Append
  simp only [List.length_append]
  omega

end Kontinuum.Reasoning.EfficiencyCeilingHalting
