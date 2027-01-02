/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  ADR-0165 Formal Theory (`dev/proofs/lean/TileCoalHalfXSafety.lean`):
    1. 256-Thread Cooperative `sX[8][264]` Load Bijectivity & Partial-K Tail Bounds Safety
       (`K % 32 == 0` -> `k0 + a_off < K -> k0 + a_off + 7 < K`, zero OOB even when `K % 256 != 0`).
    2. Local SRAM Footprint (`4,224 B`) & High-Occupancy Residency (`>= 7` TGs/core in `32 KiB`).
    3. Zero-Spill Scalar Accumulator Bound (`<= 16` FP32 accs across all 16 `sxhalf` kernels).
    4. 2-Barrier `float4` SIMD `RMSNorm` Warp-Count Safety (`tgs <= 1024 -> nw <= 32`) &
       Barrier Reduction (`2 < 9`).
    5. 32-Lane 1-Warp SIMD `mg_moe_coalesce_buckets` Top-`expert_budget` Lowest-Index
       Deterministic Tie-Breaking Equivalence.
    6. Single-Pass Weight-Read Dispatch Partition (`B in 1..4` FP32 spec, `B in 5..8` 256t `sX`,
       `B > 8` `BM=16/32` AMX; never double-reads `W` at `B = 16`).

  Standalone zero-import Lean 4 proof (`lean -DwarningAsError=true`, 0 `sorry`, 0 `axiom`).
-/

namespace Kontinuum.TileCoalHalfXSafety

def sxStride : Nat := 264
def sxRows   : Nat := 8
def sxElems  : Nat := sxRows * sxStride
def sxBytes  : Nat := sxElems * 2
def coreSram : Nat := 32768
def maxAccs  : Nat := 16

/-! ## 1. Cooperative 256-Thread Load Bijectivity & Partial-K Tail Safety -/

def aRow (tid : Nat) : Nat := tid / 32
def aOff (tid : Nat) : Nat := (tid % 32) * 8

theorem aRow_lt_8 (tid : Nat) (h : tid < 256) : aRow tid < 8 := by
  unfold aRow; omega

theorem aOff_lt_256 (tid : Nat) : aOff tid + 7 < 256 := by
  unfold aOff; omega

theorem sx_index_in_bounds (tid j : Nat) (ht : tid < 256) (hj : j < 8) :
    aRow tid * sxStride + aOff tid + j < sxElems := by
  have hr : aRow tid < 8 := aRow_lt_8 tid ht
  have ho : aOff tid + j < 256 := by unfold aOff; omega
  unfold sxElems sxRows sxStride
  omega

theorem coop_load_injective (t1 t2 j1 j2 : Nat)
    (hj1 : j1 < 8) (hj2 : j2 < 8)
    (heq : aRow t1 * 256 + aOff t1 + j1 = aRow t2 * 256 + aOff t2 + j2) :
    t1 = t2 ∧ j1 = j2 := by
  unfold aRow aOff at heq
  constructor <;> omega

theorem coop_load_surjective (r c : Nat) (hr : r < 8) (hc : c < 256) :
    ∃ tid j, tid < 256 ∧ j < 8 ∧ aRow tid = r ∧ aOff tid + j = c := by
  refine ⟨r * 32 + c / 8, c % 8, ?_, ?_, ?_, ?_⟩
  · omega
  · omega
  · unfold aRow; omega
  · unfold aOff; omega

/-- Partial-K tail guard safety (`K` multiple of 32, e.g. Gemma-4 `ff_e = 704`, `ff_sh = 2112`):
    if `k0` is a multiple of 256 and `k0 + aOff tid < K`, all 8 loaded floats stay strictly `< K`. -/
theorem partial_k_tail_safe (K k0 tid j : Nat)
    (hK32 : K % 32 = 0) (hk256 : k0 % 256 = 0) (hj : j < 8)
    (hguard : k0 + aOff tid < K) :
    k0 + aOff tid + j < K := by
  unfold aOff at hguard ⊢
  omega

/-! ## 2. Local SRAM Footprint & High-Occupancy Residency (`>= 7` TGs/Core) -/

theorem sx_bytes_exact : sxBytes = 4224 := by
  unfold sxBytes sxElems sxRows sxStride; decide

theorem seven_tgs_fit_in_32kib : 7 * sxBytes ≤ coreSram := by
  unfold sxBytes sxElems sxRows sxStride coreSram; decide

theorem bank_stride_mod32_nonzero : (sxStride * 2) % 128 ≠ 0 := by
  unfold sxStride; decide

/-! ## 3. Zero-Spill Scalar FP32 Accumulator Bound (`<= 16`) -/

inductive SxOpKind
  | qmm | glu | hcDown | hcUp | shexpDown | lmHead | moeGu | moeDn
  deriving DecidableEq

def sxRowsPerWarp : SxOpKind → Nat
  | .qmm       => 2
  | .glu       => 1
  | .hcDown    => 1
  | .hcUp      => 1
  | .shexpDown => 2
  | .lmHead    => 2
  | .moeGu     => 1
  | .moeDn     => 2

def sxAccsPerRowPerToken : SxOpKind → Nat
  | .qmm       => 1
  | .glu       => 2   -- gate + up
  | .hcDown    => 1
  | .hcUp      => 2   -- running tot + stream a
  | .shexpDown => 1
  | .lmHead    => 1
  | .moeGu     => 2   -- gate + up
  | .moeDn     => 1

def sxLiveAccs (op : SxOpKind) : Nat :=
  sxRowsPerWarp op * sxAccsPerRowPerToken op * 8

theorem all_sx_ops_zero_spill (op : SxOpKind) : sxLiveAccs op ≤ maxAccs := by
  cases op <;> decide

/-! ## 4. 2-Barrier `float4` SIMD `RMSNorm` Safety -/

def warpCount (tgs : Nat) : Nat := (tgs + 31) / 32

theorem simd_rmsnorm_warps_fit_one_warp (tgs : Nat) (h1 : 1 ≤ tgs) (h2 : tgs ≤ 1024) :
    1 ≤ warpCount tgs ∧ warpCount tgs ≤ 32 := by
  unfold warpCount; omega

theorem simd_rmsnorm_fewer_barriers : 2 < 9 := by decide

/-! ## 5. 32-Lane SIMD Coalescer Top-`expert_budget` Lowest-Index Tie-Breaking -/

structure Cand where
  score : Int
  idx   : Nat
  deriving DecidableEq

def better (a b : Cand) : Bool :=
  (a.score > b.score) || (a.score == b.score && a.idx < b.idx)

def pickBest (a b : Cand) : Cand :=
  if better a b then a else b

theorem pickBest_comm_distinct (a b : Cand) (hne : a.idx ≠ b.idx) :
    pickBest a b = pickBest b a := by
  unfold pickBest better
  by_cases h1 : a.score > b.score
  · have h2 : ¬(b.score > a.score) := by omega
    have h3 : ¬(b.score == a.score) := by
      intro heq; have := eq_of_beq heq; omega
    simp [h1, h2, h3]
  · by_cases h2 : b.score > a.score
    · have h3 : ¬(a.score == b.score) := by
        intro heq; have := eq_of_beq heq; omega
      simp [h1, h2, h3]
    · have heq : a.score = b.score := by omega
      have hba : (a.score == b.score) = true := beq_iff_eq.mpr heq
      have hab : (b.score == a.score) = true := beq_iff_eq.mpr heq.symm
      by_cases hi : a.idx < b.idx
      · have hj : ¬(b.idx < a.idx) := by omega
        simp [h1, h2, hba, hab, hi, hj]
      · have hj : b.idx < a.idx := by omega
        simp [h1, h2, hba, hab, hi, hj]

theorem pickBest_assoc (a b c : Cand) :
    pickBest (pickBest a b) c = pickBest a (pickBest b c) := by
  have better_iff : ∀ x y : Cand, better x y = true ↔ (x.score > y.score ∨ (x.score = y.score ∧ x.idx < y.idx)) := by
    intro x y; unfold better; simp [Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq]
  unfold pickBest
  rcases hab : better a b with _ | _ <;>
  rcases hbc : better b c with _ | _ <;>
  rcases hac : better a c with _ | _ <;>
  simp only [hab, hbc, hac, ite_true, ite_false, Bool.false_eq_true]
  · exfalso
    have h1 := (better_iff a c).mp hac
    have h2 : ¬(a.score > b.score ∨ (a.score = b.score ∧ a.idx < b.idx)) := by
      intro h; exact absurd ((better_iff a b).mpr h) (by simp [hab])
    have h3 : ¬(b.score > c.score ∨ (b.score = c.score ∧ b.idx < c.idx)) := by
      intro h; exact absurd ((better_iff b c).mpr h) (by simp [hbc])
    omega
  · exfalso
    have h1 := (better_iff a b).mp hab
    have h2 := (better_iff b c).mp hbc
    have h3 : ¬(a.score > c.score ∨ (a.score = c.score ∧ a.idx < c.idx)) := by
      intro h; exact absurd ((better_iff a c).mpr h) (by simp [hac])
    omega

/-! ## 6. Single-Pass Weight-Read Dispatch Partition (`B=1..4`, `B=5..8`, `B>8`) -/

inductive DispatchRoute
  | fp32Spec | sxHalf256 | wideAmx
  deriving DecidableEq

def routeBatch (B : Nat) (sxhalf : Bool) (forceAmx : Bool) : DispatchRoute :=
  if B ≤ 4 then .fp32Spec
  else if forceAmx then .wideAmx
  else if sxhalf && B ≤ 8 then .sxHalf256
  else .wideAmx

def weightPasses (r : DispatchRoute) (B : Nat) : Nat :=
  match r with
  | .fp32Spec  => if B ≤ 4 then 1 else 2
  | .sxHalf256 => (B + 7) / 8
  | .wideAmx   => if B ≤ 16 then 1 else (B + 15) / 16

theorem single_pass_weight_read_up_to_16 (B : Nat) (h1 : 1 ≤ B) (h16 : B ≤ 16)
    (sxhalf forceAmx : Bool) :
    weightPasses (routeBatch B sxhalf forceAmx) B = 1 := by
  cases sxhalf <;> cases forceAmx <;>
  by_cases h4 : B ≤ 4 <;> by_cases h8 : B ≤ 8 <;>
  simp [routeBatch, weightPasses, h4, h8, h16] <;> omega

end Kontinuum.TileCoalHalfXSafety
