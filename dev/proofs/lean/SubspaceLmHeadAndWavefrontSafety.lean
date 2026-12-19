/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Phase 74 (`ADR-0121`, `REQ-SUBW-1..5`):
    Active-Subspace Sparse LM-Head, In-Loop Conjunctive Relational Pruning &
    SRFI-226 Multi-Shot Continuation Branching Wavefront.
    - `runtime/residency/subspace-vocab-wavefront.ss`
    - `server/delta-strata-subspace-wavefront.ss`

  24 public theorems crossing the 300 cumulative public Lean 4 theorem milestone!
  Verified with `/opt/homebrew/bin/lean -DwarningAsError=true` (core Lean 4, fully machine-checked).
-/

namespace Kontinuum.SubspaceLmHeadAndWavefrontSafety

def u32Mod : Nat := 4294967296
def q6kSuperblockBytes : Nat := 210
def maxWaveWidth : Nat := 16
def maxGdnChunk : Nat := 32

/-! ## Section 1: Pre-GEMV Active-Subspace Bandwidth & Fail-Closed Guards (6 Theorems) -/

def q6kRowBytes (hiddenDim : Nat) : Nat :=
  (hiddenDim / 256) * q6kSuperblockBytes

def sparseWeightBytes (candCount hiddenDim : Nat) : Nat :=
  candCount * q6kRowBytes hiddenDim

def denseWeightBytes (vocabSize hiddenDim : Nat) : Nat :=
  vocabSize * q6kRowBytes hiddenDim

def savedWeightBytes (vocabSize candCount hiddenDim : Nat) : Nat :=
  denseWeightBytes vocabSize hiddenDim - sparseWeightBytes candCount hiddenDim

def subspaceGateCode (authOk validIds : Bool) (candCount : Nat) : Nat :=
  if not authOk then 403
  else if not validIds then 400
  else if candCount = 0 then 422
  else 200

def subspaceRowsLoaded (authOk validIds : Bool) (candCount : Nat) : Nat :=
  if subspaceGateCode authOk validIds candCount = 200 then candCount else 0

theorem empty_subspace_rejected_422 (authOk validIds : Bool)
    (hA : authOk = true) (hV : validIds = true) :
    subspaceGateCode authOk validIds 0 = 422 := by
  subst hA; subst hV; rfl

theorem empty_subspace_loads_zero_rows (authOk validIds : Bool) :
    subspaceRowsLoaded authOk validIds 0 = 0 := by
  cases authOk <;> cases validIds <;> rfl

theorem sparse_bytes_strictly_less_when_narrowed (candCount vocabSize hiddenDim : Nat)
    (hNarrow : candCount < vocabSize) (hH : hiddenDim ≥ 256) :
    sparseWeightBytes candCount hiddenDim < denseWeightBytes vocabSize hiddenDim := by
  unfold sparseWeightBytes denseWeightBytes q6kRowBytes q6kSuperblockBytes
  have hRowPos : hiddenDim / 256 * 210 > 0 := by omega
  exact Nat.mul_lt_mul_of_pos_right hNarrow hRowPos

theorem sparse_plus_saved_equals_dense (candCount vocabSize hiddenDim : Nat)
    (hLe : candCount ≤ vocabSize) :
    sparseWeightBytes candCount hiddenDim + savedWeightBytes vocabSize candCount hiddenDim =
      denseWeightBytes vocabSize hiddenDim := by
  unfold savedWeightBytes sparseWeightBytes denseWeightBytes
  have hB : candCount * q6kRowBytes hiddenDim ≤ vocabSize * q6kRowBytes hiddenDim :=
    Nat.mul_le_mul_right _ hLe
  omega

theorem qwen4_128_cands_over_1000x_savings :
    sparseWeightBytes 128 2048 * 1000 < denseWeightBytes 151665 2048 := by
  decide

theorem gemma4_128_cands_over_2000x_savings :
    sparseWeightBytes 128 3840 * 2000 < denseWeightBytes 262144 3840 := by
  decide

/-! ## Section 2: Multi-Plane Intersection Soundness (4 Theorems) -/

def tokenAllowed (inSyntax inScope inDeny predOk : Bool) : Bool :=
  inSyntax && inScope && not inDeny && predOk

theorem allowed_requires_syntax_and_scope (inSyn inScp inDen pred : Bool)
    (hOk : tokenAllowed inSyn inScp inDen pred = true) :
    inSyn = true ∧ inScp = true ∧ inDen = false ∧ pred = true := by
  unfold tokenAllowed at hOk
  cases inSyn <;> cases inScp <;> cases inDen <;> cases pred <;> simp at hOk ⊢

theorem deny_list_always_excludes (inSyn inScp pred : Bool) :
    tokenAllowed inSyn inScp true pred = false := by
  simp [tokenAllowed]

theorem relational_predicate_rejects_inline (inSyn inScp inDen : Bool) :
    tokenAllowed inSyn inScp inDen false = false := by
  simp [tokenAllowed]

theorem intersection_subspace_le_min (cInter cSyntax cScope : Nat)
    (hS1 : cInter ≤ cSyntax) (hS2 : cInter ≤ cScope) :
    cInter ≤ min cSyntax cScope := by
  omega

/-! ## Section 3: Canonical Deterministic Top-K Order (4 Theorems) -/

def topkBetter (sa : Int) (ida : Nat) (sb : Int) (idb : Nat) : Bool :=
  decide (sa > sb) || (decide (sa = sb) && decide (ida < idb))

theorem topk_irreflexive (s : Int) (id : Nat) :
    topkBetter s id s id = false := by
  simp [topkBetter]

theorem topk_asymmetric (sa sb : Int) (ida idb : Nat)
    (h : topkBetter sa ida sb idb = true) :
    topkBetter sb idb sa ida = false := by
  unfold topkBetter at h ⊢
  simp [Bool.or_eq_true, Bool.and_eq_true] at h ⊢
  omega

theorem topk_transitive (sa sb sc : Int) (ida idb idc : Nat)
    (h1 : topkBetter sa ida sb idb = true)
    (h2 : topkBetter sb idb sc idc = true) :
    topkBetter sa ida sc idc = true := by
  unfold topkBetter at h1 h2 ⊢
  simp [Bool.or_eq_true, Bool.and_eq_true] at h1 h2 ⊢
  omega

theorem topk_tie_prefers_smaller_id (s : Int) (ida idb : Nat) (hLt : ida < idb) :
    topkBetter s ida s idb = true := by
  unfold topkBetter
  simp [hLt]

/-! ## Section 4: Union-Coalesced Multi-Branch Wavefront & Auth (4 Theorems) -/

def dedupInsert (x : Nat) : List Nat → List Nat
  | [] => [x]
  | y :: ys => if x = y then y :: ys else y :: dedupInsert x ys

def listUnion (xs ys : List Nat) : List Nat :=
  xs.foldl (fun acc x => dedupInsert x acc) ys

private theorem dedupInsert_length_le (x : Nat) (ys : List Nat) :
    (dedupInsert x ys).length ≤ ys.length + 1 := by
  induction ys with
  | nil => simp [dedupInsert]
  | cons y rest ih =>
    unfold dedupInsert
    split
    · simp
    · simp; omega

private theorem dedupInsert_mem (x z : Nat) (ys : List Nat) :
    z ∈ dedupInsert x ys ↔ z = x ∨ z ∈ ys := by
  induction ys with
  | nil => simp [dedupInsert]
  | cons y rest ih =>
    unfold dedupInsert
    split
    · rename_i hEq; subst hEq
      simp only [List.mem_cons]
      constructor
      · intro h; cases h with
        | inl hzx => exact Or.inl hzx
        | inr hzr => exact Or.inr (Or.inr hzr)
      · intro h; cases h with
        | inl hzx => exact Or.inl hzx
        | inr h2 => exact h2
    · simp only [List.mem_cons, ih]
      constructor
      · intro h; cases h with
        | inl hzy => exact Or.inr (Or.inl hzy)
        | inr h2 => cases h2 with
          | inl hzx => exact Or.inl hzx
          | inr hzr => exact Or.inr (Or.inr hzr)
      · intro h; cases h with
        | inl hzx => exact Or.inr (Or.inl hzx)
        | inr h2 => cases h2 with
          | inl hzy => exact Or.inl hzy
          | inr hzr => exact Or.inr (Or.inr hzr)

theorem listUnion_length_le_sum (xs ys : List Nat) :
    (listUnion xs ys).length ≤ xs.length + ys.length := by
  unfold listUnion
  induction xs generalizing ys with
  | nil => simp
  | cons x rest ih =>
    simp only [List.foldl_cons, List.length_cons]
    have h1 := ih (dedupInsert x ys)
    have h2 := dedupInsert_length_le x ys
    omega

theorem listUnion_preserves_right_mem (xs ys : List Nat) (z : Nat) (hz : z ∈ ys) :
    z ∈ listUnion xs ys := by
  unfold listUnion
  induction xs generalizing ys with
  | nil => exact hz
  | cons x rest ih =>
    simp only [List.foldl_cons]
    exact ih (dedupInsert x ys) ((dedupInsert_mem x z ys).mpr (Or.inr hz))

theorem listUnion_preserves_left_mem (xs ys : List Nat) (z : Nat) (hz : z ∈ xs) :
    z ∈ listUnion xs ys := by
  unfold listUnion
  induction xs generalizing ys with
  | nil => cases hz
  | cons x rest ih =>
    simp only [List.foldl_cons]
    cases hz with
    | head =>
      exact listUnion_preserves_right_mem rest (dedupInsert z ys) z
        ((dedupInsert_mem z z ys).mpr (Or.inl rfl))
    | tail _ hIn => exact ih (dedupInsert x ys) hIn

theorem wavefront_u32_collision_blocked (d k : Nat) (pSeal : String) (hk : k ≥ 1) :
    (decide (d = d + k * u32Mod) && decide (pSeal = pSeal)) = false := by
  unfold u32Mod
  simp
  omega

/-! ## Section 5: Conjunctive Oracle, Continuation Conservation & GDN Commit (6 Theorems) -/

def conjunctivePass : List Bool → Bool
  | [] => false
  | [b] => b
  | b :: bs => b && conjunctivePass bs

def effectiveGdnCommit (authOk hasSurvivor commitFlag : Bool) (propLen chunkT : Nat) : Nat :=
  if authOk && hasSurvivor && commitFlag && decide (propLen ≤ chunkT) then propLen else 0

def wavefrontStatusCode (authOk : Bool) (width : Nat) (hasSurvivor : Bool) : Nat :=
  if not authOk then 403
  else if width = 0 ∨ width > maxWaveWidth then 400
  else if not hasSurvivor then 422
  else 200

theorem conjunctive_empty_fails_closed :
    conjunctivePass [] = false := rfl

theorem conjunctive_false_rejects_head (bs : List Bool) :
    conjunctivePass (false :: bs) = false := by
  cases bs <;> rfl

theorem conjunctive_all_true_iff (bs : List Bool) (hNe : bs ≠ []) :
    conjunctivePass bs = true ↔ ∀ b, b ∈ bs → b = true := by
  induction bs with
  | nil => exact False.elim (hNe rfl)
  | cons x rest ih =>
    cases rest with
    | nil =>
      simp [conjunctivePass]
    | cons y ys =>
      have hR : y :: ys ≠ [] := by intro hc; cases hc
      simp only [conjunctivePass, Bool.and_eq_true, ih hR]
      constructor
      · intro ⟨hx, hr⟩ b hb
        cases hb with
        | head => exact hx
        | tail _ ht => exact hr b ht
      · intro hall
        exact ⟨hall x (List.Mem.head _), fun b hb => hall b (List.Mem.tail _ hb)⟩

theorem total_prune_zero_gdn_commit (authOk commitFlag : Bool) (propLen chunkT : Nat) :
    effectiveGdnCommit authOk false commitFlag propLen chunkT = 0 := by
  simp [effectiveGdnCommit]

theorem readonly_abort_zero_gdn_commit (authOk hasSurvivor : Bool) (propLen chunkT : Nat) :
    effectiveGdnCommit authOk hasSurvivor false propLen chunkT = 0 := by
  simp [effectiveGdnCommit]

theorem effective_gdn_commit_bounded (authOk hasSurvivor commitFlag : Bool)
    (propLen chunkT : Nat) :
    effectiveGdnCommit authOk hasSurvivor commitFlag propLen chunkT ≤ chunkT := by
  unfold effectiveGdnCommit
  split
  · rename_i h
    simp [Bool.and_eq_true] at h
    exact h.2
  · exact Nat.zero_le _

end Kontinuum.SubspaceLmHeadAndWavefrontSafety
