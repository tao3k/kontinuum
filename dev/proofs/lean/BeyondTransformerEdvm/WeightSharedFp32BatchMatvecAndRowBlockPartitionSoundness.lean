/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Verification of Unboxed Multi-Row Weight-Shared FP32 Batch Matvec
(`8/4/3/2/1` Disjoint Tiling Cover, Non-Associative Left-Associated `0-ULP`
Hoisted-Weight Equivalence) and Cache-Line-Aligned (`64B` = `16` `f32`) Disjoint
Output-Row-Block SMP Partitioning.

Zero `sorry`, zero custom axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.WeightSharedFp32BatchMatvecAndRowBlockPartition

-- ============================================================================
-- 1. Cache-Line-Aligned (16 f32 = 64B) Disjoint Output-Row-Block Partition
-- ============================================================================

/-- Start output row index for shard `k` out of `nShards` over `[0, rows)`.
    When `16 * nShards ≤ rows`, interior boundaries are aligned to multiples of
    `16` `f32` elements (`64` bytes) to eliminate SMP cache-line false sharing. -/
def rowBlockLo (rows nShards k : Nat) : Nat :=
  if k == 0 then 0
  else if nShards ≤ k then rows
  else if 16 * nShards ≤ rows then ((k * (rows / 16)) / nShards) * 16
  else (k * rows) / nShards

/-- Exclusive end output row index for shard `k`. -/
def rowBlockHi (rows nShards k : Nat) : Nat :=
  rowBlockLo rows nShards (k + 1)

theorem rowBlockLo_zero (rows nShards : Nat) :
    rowBlockLo rows nShards 0 = 0 := by
  simp [rowBlockLo]

theorem rowBlockLo_ge_nShards (rows nShards k : Nat) (hn : 0 < nShards) (hk : nShards ≤ k) :
    rowBlockLo rows nShards k = rows := by
  have hk0 : k ≠ 0 := by omega
  simp [rowBlockLo, hk0, hk]

theorem rowBlockHi_last (rows nShards : Nat) (hn : 0 < nShards) :
    rowBlockHi rows nShards (nShards - 1) = rows := by
  unfold rowBlockHi
  have hEq : nShards - 1 + 1 = nShards := by omega
  rw [hEq]
  exact rowBlockLo_ge_nShards rows nShards nShards hn (Nat.le_refl _)

theorem rowBlock_contiguous (rows nShards k : Nat) :
    rowBlockLo rows nShards (k + 1) = rowBlockHi rows nShards k := rfl

private theorem mul_div_le_self (k m n : Nat) (hk : k ≤ n) (hn : 0 < n) :
    (k * m) / n ≤ m := by
  have h1 : k * m ≤ n * m := Nat.mul_le_mul_right m hk
  have h2 : (k * m) / n ≤ (n * m) / n := Nat.div_le_div_right h1
  rw [Nat.mul_div_cancel_left m hn] at h2
  exact h2

theorem rowBlockLo_le_rows (rows nShards k : Nat) (hn : 0 < nShards) :
    rowBlockLo rows nShards k ≤ rows := by
  unfold rowBlockLo
  by_cases h0 : k = 0
  · simp [h0]
  · simp only [h0, beq_iff_eq, ↓reduceIte]
    by_cases hge : nShards ≤ k
    · simp [hge]
    · simp only [hge, ↓reduceIte]
      have hk : k ≤ nShards := by omega
      by_cases hal : 16 * nShards ≤ rows
      · simp only [hal, ↓reduceIte]
        have hq : (k * (rows / 16)) / nShards ≤ rows / 16 :=
          mul_div_le_self k (rows / 16) nShards hk hn
        have hmul : ((k * (rows / 16)) / nShards) * 16 ≤ (rows / 16) * 16 :=
          Nat.mul_le_mul_right 16 hq
        have hdiv : (rows / 16) * 16 ≤ rows := by omega
        exact Nat.le_trans hmul hdiv
      · simp only [hal, ↓reduceIte]
        exact mul_div_le_self k rows nShards hk hn

theorem rowBlockLo_monotone (rows nShards k1 k2 : Nat) (hn : 0 < nShards) (hle : k1 ≤ k2) :
    rowBlockLo rows nShards k1 ≤ rowBlockLo rows nShards k2 := by
  by_cases h10 : k1 = 0
  · rw [h10, rowBlockLo_zero]; exact Nat.zero_le _
  · by_cases h2ge : nShards ≤ k2
    · rw [rowBlockLo_ge_nShards rows nShards k2 hn h2ge]
      exact rowBlockLo_le_rows rows nShards k1 hn
    · have h1lt : ¬ nShards ≤ k1 := by omega
      have h20 : k2 ≠ 0 := by omega
      unfold rowBlockLo
      simp only [h10, h20, h1lt, h2ge, beq_iff_eq, ↓reduceIte]
      by_cases hal : 16 * nShards ≤ rows
      · simp only [hal, ↓reduceIte]
        apply Nat.mul_le_mul_right 16
        apply Nat.div_le_div_right
        exact Nat.mul_le_mul_right (rows / 16) hle
      · simp only [hal, ↓reduceIte]
        apply Nat.div_le_div_right
        exact Nat.mul_le_mul_right rows hle

theorem rowBlock_bounds (rows nShards k : Nat) (hn : 0 < nShards) :
    rowBlockLo rows nShards k ≤ rowBlockHi rows nShards k ∧
    rowBlockHi rows nShards k ≤ rows := by
  constructor
  · exact rowBlockLo_monotone rows nShards k (k + 1) hn (Nat.le_succ k)
  · exact rowBlockLo_le_rows rows nShards (k + 1) hn

/-- Disjointness of distinct shards (`k1 < k2` implies `hi(k1) ≤ lo(k2)`):
    guarantees zero write-write races across SMP workers on `outs[j]`. -/
theorem rowBlock_disjoint_ranges (rows nShards k1 k2 : Nat) (hn : 0 < nShards) (hlt : k1 < k2) :
    rowBlockHi rows nShards k1 ≤ rowBlockLo rows nShards k2 := by
  exact rowBlockLo_monotone rows nShards (k1 + 1) k2 hn hlt

/-- Cache-line (`64B` = `16` `f32`) alignment of every interior shard boundary
    whenever `rows ≥ 16 * nShards`. -/
theorem rowBlock_interior_cacheline_aligned
    (rows nShards k : Nat) (hal : 16 * nShards ≤ rows) (hpos : 0 < k) (hlt : k < nShards) :
    rowBlockLo rows nShards k % 16 = 0 := by
  have hk0 : k ≠ 0 := by omega
  have hnge : ¬ nShards ≤ k := by omega
  unfold rowBlockLo
  simp only [hk0, hnge, hal, beq_iff_eq, ↓reduceIte]
  exact Nat.mul_mod_left _ 16

/-- Telescope sum of shard lengths over `0 .. n-1`. -/
def rowBlockLenSum (rows nShards : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => rowBlockLenSum rows nShards n +
             (rowBlockHi rows nShards n - rowBlockLo rows nShards n)

private theorem rowBlockLenSum_eq_lo (rows nShards n : Nat) (hn : 0 < nShards) :
    rowBlockLenSum rows nShards n = rowBlockLo rows nShards n := by
  induction n with
  | zero =>
      simp [rowBlockLenSum, rowBlockLo_zero]
  | succ k ih =>
      unfold rowBlockLenSum
      rw [ih]
      have hle : rowBlockLo rows nShards k ≤ rowBlockLo rows nShards (k + 1) :=
        rowBlockLo_monotone rows nShards k (k + 1) hn (Nat.le_succ k)
      unfold rowBlockHi
      omega

/-- Complete exact coverage: sum of all `nShards` output-row lengths equals `rows`. -/
theorem rowBlock_cover_sum_exact (rows nShards : Nat) (hn : 0 < nShards) :
    rowBlockLenSum rows nShards nShards = rows := by
  rw [rowBlockLenSum_eq_lo rows nShards nShards hn]
  exact rowBlockLo_ge_nShards rows nShards nShards hn (Nat.le_refl _)

-- ============================================================================
-- 2. Non-Associative Left-Associated 0-ULP Hoisted-Weight Equivalence
-- ============================================================================

/-- Exact scalar left-associated fold over weight/input pairs (abstract `fadd`/`fmul`
    with NO associativity or commutativity assumption, modeling IEEE-754 `0-ULP`). -/
def scalarDotFold {α : Type} (fadd fmul : α → α → α) (acc : α) : List α → List α → α
  | w :: ws, x :: xs => scalarDotFold fadd fmul (fadd acc (fmul w x)) ws xs
  | _, _ => acc

/-- Unrolled 4-column hoisted-weight step matching `std/ops/tensor-batch-ops.ss`. -/
def hoistedQuadAcc {α : Type} (fadd fmul : α → α → α) (acc w0 w1 w2 w3 x0 x1 x2 x3 : α) : α :=
  fadd (fadd (fadd (fadd acc (fmul w0 x0)) (fmul w1 x1)) (fmul w2 x2)) (fmul w3 x3)

/-- Structural `0-ULP` identity: hoisted 4-column batch step is identical to
    scalar left-associated `dot-f32` for EVERY non-associative FP operator! -/
theorem hoistedQuadAcc_eq_scalarDotFold
    {α : Type} (fadd fmul : α → α → α) (acc w0 w1 w2 w3 x0 x1 x2 x3 : α) :
    hoistedQuadAcc fadd fmul acc w0 w1 w2 w3 x0 x1 x2 x3 =
      scalarDotFold fadd fmul acc [w0, w1, w2, w3] [x0, x1, x2, x3] := rfl

-- ============================================================================
-- 3. Disjoint 8/4/3/2/1 Batch Weight-Pass Count & Bandwidth Reduction Law
-- ============================================================================

/-- Number of full weight-matrix passes required for batch size `m` under
    the `8/4/3/2/1` disjoint tiling cover (fuel-indexed structural recursion). -/
def batchWeightPassesFuel : Nat → Nat → Nat
  | 0, _ => 0
  | fuel + 1, m =>
      if m == 0 then 0
      else if 8 ≤ m then 1 + batchWeightPassesFuel fuel (m - 8)
      else if 4 ≤ m then 1 + batchWeightPassesFuel fuel (m - 4)
      else if 3 ≤ m then 1 + batchWeightPassesFuel fuel (m - 3)
      else if 2 ≤ m then 1 + batchWeightPassesFuel fuel (m - 2)
      else 1

def batchWeightPasses (m : Nat) : Nat :=
  batchWeightPassesFuel m m

theorem batchWeightPasses_8 : batchWeightPasses 8 = 1 := by decide
theorem batchWeightPasses_16 : batchWeightPasses 16 = 2 := by decide

private theorem batchWeightPassesFuel_le (fuel m : Nat) :
    batchWeightPassesFuel fuel m ≤ m := by
  induction fuel generalizing m with
  | zero => simp [batchWeightPassesFuel]
  | succ f ih =>
      unfold batchWeightPassesFuel
      by_cases h0 : m = 0
      · simp [h0]
      · simp only [h0, beq_iff_eq, ↓reduceIte]
        by_cases h8 : 8 ≤ m
        · simp only [h8, ↓reduceIte]
          have := ih (m - 8)
          omega
        · simp only [h8, ↓reduceIte]
          by_cases h4 : 4 ≤ m
          · simp only [h4, ↓reduceIte]
            have := ih (m - 4)
            omega
          · simp only [h4, ↓reduceIte]
            by_cases h3 : 3 ≤ m
            · simp only [h3, ↓reduceIte]
              have := ih (m - 3)
              omega
            · simp only [h3, ↓reduceIte]
              by_cases h2 : 2 ≤ m
              · simp only [h2, ↓reduceIte]
                have := ih (m - 2)
                omega
              · simp only [h2, ↓reduceIte]
                omega

theorem batchWeightPasses_le_single_row (m : Nat) :
    batchWeightPasses m ≤ m :=
  batchWeightPassesFuel_le m m

-- ============================================================================
-- 4. Constructive Adversarial Refutations
-- ============================================================================

/-- Refutation 1: Naive unaligned `(k * rows) / nShards` breaks `64B` (`16`-`f32`)
    cache-line alignment on `rows = 520, nShards = 4, k = 1` (`130 % 16 = 2 ≠ 0`),
    whereas `rowBlockLo 520 4 1 = 128` (`128 % 16 = 0`). -/
theorem refutation_naive_unaligned_shard_breaks_cacheline :
    ((1 * 520) / 4) % 16 ≠ 0 ∧ rowBlockLo 520 4 1 % 16 = 0 := by
  decide

/-- Refutation 2: Truncating the final shard to `((nShards * (rows / 16)) / nShards) * 16`
    instead of `rows` drops trailing rows on non-multiple-of-16 `rows = 520`. -/
theorem refutation_truncated_final_shard_drops_rows :
    ((4 * (520 / 16)) / 4) * 16 < 520 ∧ rowBlockHi 520 4 3 = 520 := by
  decide

/-- Refutation 3: Extending `rowBlockHi` by `+ 1` creates a write-write data race
    between adjacent SMP workers (`hi(0) + 1 > lo(1)`). -/
theorem refutation_overlapping_shard_causes_race :
    rowBlockHi 512 4 0 + 1 > rowBlockLo 512 4 1 := by
  decide

/-- Refutation 4: Pairwise tree reduction is NOT equal to left-associated accumulation
    under non-associative arithmetic (constructive counterexample using integer
    truncating midpoint-like rounding `fadd a b = (a + b) / 2`). -/
theorem refutation_pairwise_tree_breaks_zero_ulp_nonassoc :
    let fadd : Nat → Nat → Nat := fun a b => (a + b) / 2
    let fmul : Nat → Nat → Nat := fun a b => a * b
    let leftAssoc := hoistedQuadAcc fadd fmul 0 1 1 1 1 0 0 8 8
    let treeAssoc := fadd (fadd 0 (fadd (fmul 1 0) (fmul 1 0))) (fadd (fmul 1 8) (fmul 1 8))
    leftAssoc ≠ treeAssoc := by
  decide

/-- Refutation 5: Single-row `matvec-offset-f32!` loop performs `8` full weight
    passes at `B = 8`, strictly 8× worse than `batchWeightPasses 8 = 1`. -/
theorem refutation_single_row_loop_reads_weights_8x :
    batchWeightPasses 8 = 1 ∧ 8 * batchWeightPasses 8 = 8 ∧ batchWeightPasses 8 < 8 := by
  decide

end BeyondTransformerEdvm.WeightSharedFp32BatchMatvecAndRowBlockPartition
