-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Lean 4 Formalization for EMMU Columnar Super32 Exact Interval
-- Attention Pruner & Canonical 6-Field 3-Repo Frame Contract (`REQ-EMMU-10..11`).
-- Zero `sorry`, zero custom axioms, zero external imports.

namespace Kontinuum.EmmuSuper32Safety

/-- Scalar interval product upper bound over exact integers (scaled fixed-point):
    for any `q`, `k` with `lo <= k <= hi`, `q * k <= max (q * lo) (q * hi)`. -/
def intervalProdUpper (q lo hi : Int) : Int :=
  if q * lo ≥ q * hi then q * lo else q * hi

/-- Theorem 1 (1D Exact Interval Product Soundness — ZERO False Negatives):
    For ALL integers `q, k, lo, hi`, if `lo ≤ k ≤ hi` then `q * k ≤ max(q*lo, q*hi)`. -/
theorem interval_prod_upper_sound (q k lo hi : Int) (hlo : lo ≤ k) (hhi : k ≤ hi) :
    q * k ≤ intervalProdUpper q lo hi := by
  unfold intervalProdUpper
  by_cases hq : 0 ≤ q
  · have hmul : q * k ≤ q * hi := Int.mul_le_mul_of_nonneg_left hhi hq
    split <;> omega
  · have hqpos : 0 ≤ -q := by omega
    have hneg : (-q) * lo ≤ (-q) * k := Int.mul_le_mul_of_nonneg_left hlo hqpos
    have hmul : q * k ≤ q * lo := by
      have h1 : (-q) * lo = -(q * lo) := Int.neg_mul q lo
      have h2 : (-q) * k = -(q * k) := Int.neg_mul q k
      omega
    split <;> omega

/-- Vector dot product and exact interval upper bound over arbitrary dimension `d`. -/
def dotProd : List Int → List Int → Int
  | [], _ => 0
  | _, [] => 0
  | q :: qs, k :: ks => q * k + dotProd qs ks

def intervalDotUpper : List Int → List Int → List Int → Int
  | [], _, _ => 0
  | _, [], _ => 0
  | _, _, [] => 0
  | q :: qs, l :: ls, u :: us => intervalProdUpper q l u + intervalDotUpper qs ls us

/-- Inductive box-membership predicate `inBox ks los his`: every coordinate
    satisfies `lo_j <= k_j <= hi_j`. -/
inductive InBox : List Int → List Int → List Int → Prop where
  | nil : InBox [] [] []
  | cons {k lo hi : Int} {ks los his : List Int} :
      lo ≤ k → k ≤ hi → InBox ks los his → InBox (k :: ks) (lo :: los) (hi :: his)

/-- Theorem 2 (Unbounded Multi-Dimensional Super32 Upper-Bound Soundness):
    For EVERY query vector `qs` and EVERY key vector `ks` inside bounding box
    `[los, his]` of arbitrary dimension `d`, `dotProd qs ks ≤ intervalDotUpper qs los his`.
    Therefore pruning when `intervalDotUpper < threshold` has ZERO false negatives! -/
theorem super32_dot_upper_bound_sound
    (qs ks los his : List Int) (hbox : InBox ks los his) :
    dotProd qs ks ≤ intervalDotUpper qs los his := by
  induction hbox generalizing qs with
  | nil =>
    cases qs <;> simp [dotProd, intervalDotUpper]
  | cons hlo hhi _ ih =>
    cases qs with
    | nil => simp [dotProd, intervalDotUpper]
    | cons q qrest =>
      simp only [dotProd, intervalDotUpper]
      have h1 := interval_prod_upper_sound q _ _ _ hlo hhi
      have h2 := ih qrest
      omega

/-- Theorem 3 (Outward-Widened Box Monotonicity):
    Widening a bounding box outward (`lo' <= lo` and `hi <= hi'`, modeling FP16
    outward rounding) NEVER lowers the interval upper bound. -/
theorem outward_widen_preserves_upper_bound
    (q lo lo' hi hi' : Int) (hlo : lo' ≤ lo) (hhi : hi ≤ hi') (hle : lo ≤ hi) :
    intervalProdUpper q lo hi ≤ intervalProdUpper q lo' hi' := by
  have h1 : q * lo ≤ intervalProdUpper q lo' hi' :=
    interval_prod_upper_sound q lo lo' hi' hlo (by omega)
  have h2 : q * hi ≤ intervalProdUpper q lo' hi' :=
    interval_prod_upper_sound q hi lo' hi' (by omega) hhi
  change (if q * lo ≥ q * hi then q * lo else q * hi) ≤ intervalProdUpper q lo' hi'
  split <;> assumption

/-- Block-level admission predicate matching C11 `kont_emmu_super32_block_keep`. -/
def super32BlockPrunable (blockIdx nBlocks nSink nLocal : Nat)
    (upperMilli threshMilli : Int) : Bool :=
  decide (blockIdx ≥ nSink) &&
  decide (blockIdx + nLocal < nBlocks) &&
  decide (upperMilli < threshMilli)

/-- Theorem 4 (Sink & Local Window Unconditional Protection):
    No sink block (`blockIdx < nSink`) and no local window block
    (`blockIdx + nLocal >= nBlocks`) is EVER marked prunable. -/
theorem sink_and_local_blocks_never_pruned
    (blockIdx nBlocks nSink nLocal : Nat) (upperMilli threshMilli : Int)
    (hprot : blockIdx < nSink ∨ blockIdx + nLocal ≥ nBlocks) :
    super32BlockPrunable blockIdx nBlocks nSink nLocal upperMilli threshMilli = false := by
  unfold super32BlockPrunable
  cases hprot with
  | inl hsink =>
    have h1 : decide (blockIdx ≥ nSink) = false := decide_eq_false (by omega)
    simp [h1]
  | inr hloc =>
    have h2 : decide (blockIdx + nLocal < nBlocks) = false := decide_eq_false (by omega)
    simp [h2]

/-- Theorem 5 (Canonical 6-Field 3-Repo Frame Admission Soundness, `REQ-EMMU-11`): -/
def frameAdmitted (domain role spanCount : Nat) (spansOrdered digestsValid : Bool) : Bool :=
  decide (domain > 0) &&
  decide (role ≤ 3) &&
  decide (spanCount ≤ 64) &&
  spansOrdered &&
  digestsValid

theorem frame_admitted_certifies_domain_and_role
    (domain role spanCount : Nat) (spansOrdered digestsValid : Bool)
    (h : frameAdmitted domain role spanCount spansOrdered digestsValid = true) :
    domain > 0 ∧ role ≤ 3 ∧ spanCount ≤ 64 ∧ spansOrdered = true ∧ digestsValid = true := by
  simp only [frameAdmitted, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨⟨⟨hdom, hrole⟩, hsp⟩, hord⟩, hdig⟩ := h
  exact ⟨hdom, hrole, hsp, hord, hdig⟩

#guard super32BlockPrunable 2 512 4 32 (-20000) (-9210) == false
#guard super32BlockPrunable 495 512 4 32 (-20000) (-9210) == false
#guard super32BlockPrunable 120 512 4 32 (-14200) (-9210) == true
#guard frameAdmitted 77 1 6 true true == true
#guard frameAdmitted 0 1 6 true true == false

end Kontinuum.EmmuSuper32Safety
