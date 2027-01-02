/-
  Formal Proofs for:
  1. 4-Warp 1-Expert-Per-Thread MoE Coalescer Argmax Equivalence, Prefix-Sum Bijection,
     and Threadgroup Scratch Bounds (`Ee <= 128`, `B <= 16`)
  2. 8-Warp (`256t`) `BM=8, BN=32, BK=128` Single-Pass-`sA` Hot-MoE `Q4_K` Gate+Up
     and Shared-Expert Dual-Weight `Fp32ZeroUlp` SwiGLU Tile Geometry & SRAM Budget
  3. O(1) Bijective `ind-cache` `stage-slot = 0 -> 1` Handle-Rebind Clone Closure
-/

namespace FastCoalescerWideBk128AndIndCacheCloneLaw

-- ============================================================================
-- Section 1: 4-Warp 1-Expert-Per-Thread Coalescer Equivalence & Prefix Bijection
-- ============================================================================

/-- Admissibility guard for the 4-warp (`128`-thread) 1-expert-per-thread coalescer
    register path: every expert `e < Ee` maps uniquely to thread `tid = e`, and its
    per-row weight slice `tg_ew[tid * 16 + b]` stays strictly within `[0, 2048)`. -/
def fastCoalescerOneExpertPerThreadAdmissible (Ee B K : Nat) : Bool :=
  decide (Ee > 0 ∧ Ee ≤ 128 ∧ B > 0 ∧ B ≤ 16 ∧ B * K ≤ 128)

theorem fastCoalescer_tgEw_in_bounds
    (Ee B K tid b : Nat)
    (hadm : fastCoalescerOneExpertPerThreadAdmissible Ee B K = true)
    (htid : tid < Ee) (hb : b < B) :
    tid * 16 + b < 2048 := by
  unfold fastCoalescerOneExpertPerThreadAdmissible at hadm
  simp only [decide_eq_true_eq] at hadm
  omega

/-- Canonical `(gain, eid)` preference order: strictly higher gain wins; ties break
    deterministically by strictly smaller expert ID `eid`. -/
def candBetter (g1 e1 g2 e2 : Nat) : Bool :=
  decide (g1 > g2 ∨ (g1 = g2 ∧ e1 < e2))

/-- Pairwise reduction operator combining two `(gain, eid)` candidates under `candBetter`. -/
def candJoin (a b : Nat × Nat) : Nat × Nat :=
  if candBetter b.1 b.2 a.1 a.2 then b else a

theorem candJoin_assoc (a b c : Nat × Nat) :
    candJoin (candJoin a b) c = candJoin a (candJoin b c) := by
  rcases a with ⟨g1, e1⟩
  rcases b with ⟨g2, e2⟩
  rcases c with ⟨g3, e3⟩
  unfold candJoin candBetter
  by_cases h12 : g2 > g1 ∨ (g2 = g1 ∧ e2 < e1) <;>
  by_cases h23 : g3 > g2 ∨ (g3 = g2 ∧ e3 < e2) <;>
  by_cases h13 : g3 > g1 ∨ (g3 = g1 ∧ e3 < e1) <;>
  simp [h12, h23, h13] <;>
  omega

/-- Serial left-fold reduction over a non-empty list of candidates. -/
def foldCand (init : Nat × Nat) : List (Nat × Nat) → Nat × Nat
  | []      => init
  | x :: xs => foldCand (candJoin init x) xs

theorem foldCand_append (init : Nat × Nat) (xs ys : List (Nat × Nat)) :
    foldCand init (xs ++ ys) = foldCand (foldCand init xs) ys := by
  induction xs generalizing init with
  | nil => rfl
  | cons x xs ih =>
    simp only [List.cons_append, foldCand]
    exact ih (candJoin init x)

theorem foldCand_shift (a b : Nat × Nat) (xs : List (Nat × Nat)) :
    foldCand (candJoin a b) xs = candJoin a (foldCand b xs) := by
  induction xs generalizing a b with
  | nil => rfl
  | cons x xs ih =>
    simp only [foldCand]
    rw [candJoin_assoc, ih a (candJoin b x)]

/-- Hierarchical 4-warp `(warp0, warp1, warp2, warp3)` reduction is bit-identical to
    a single flat serial scan over `warp0 ++ warp1 ++ warp2 ++ warp3`. -/
theorem fourWarpArgmax_eq_serialScan
    (bot : Nat × Nat) (w0 w1 w2 w3 : List (Nat × Nat)) :
    candJoin (candJoin (candJoin (foldCand bot w0) (foldCand bot w1)) (foldCand bot w2)) (foldCand bot w3) =
    foldCand bot (w0 ++ (bot :: w1) ++ (bot :: w2) ++ (bot :: w3)) := by
  rw [foldCand_append, foldCand_append, foldCand_append]
  simp only [foldCand]
  rw [foldCand_shift, foldCand_shift, foldCand_shift]

/-- Sum of `f(lo) + f(lo + 1) + ... + f(lo + len - 1)`. -/
def rangeSum (f : Nat → Nat) (lo : Nat) : Nat → Nat
  | 0     => 0
  | n + 1 => rangeSum f lo n + f (lo + n)

theorem rangeSum_add (f : Nat → Nat) (lo a b : Nat) :
    rangeSum f lo (a + b) = rangeSum f lo a + rangeSum f (lo + a) b := by
  induction b with
  | zero => simp [rangeSum]
  | succ k ih =>
    rw [← Nat.add_assoc, rangeSum, ih, rangeSum, Nat.add_assoc, Nat.add_assoc]

/-- 4-warp exclusive prefix sum for `tid = 32 * sg + lane` (`sg < 4`, `lane < 32`):
    sum of prior warps' totals plus intra-warp prefix `[32*sg .. 32*sg + lane)`. -/
def fourWarpExclusivePrefix (f : Nat → Nat) (sg lane : Nat) : Nat :=
  rangeSum (fun w => rangeSum f (32 * w) 32) 0 sg + rangeSum f (32 * sg) lane

theorem fourWarpPrefix_blocks_eq (f : Nat → Nat) (sg : Nat) :
    rangeSum (fun w => rangeSum f (32 * w) 32) 0 sg = rangeSum f 0 (32 * sg) := by
  induction sg with
  | zero => simp [rangeSum]
  | succ k ih =>
    rw [rangeSum, ih]
    have hmul : 32 * (k + 1) = 32 * k + 32 := by omega
    rw [hmul, rangeSum_add]
    simp

/-- Main Prefix-Sum Equivalence Theorem: the 4-warp parallel exclusive prefix sum equals
    the exact serial exclusive prefix sum `rangeSum f 0 (32 * sg + lane)` for EVERY thread. -/
theorem fourWarpExclusivePrefix_eq_serial (f : Nat → Nat) (sg lane : Nat) :
    fourWarpExclusivePrefix f sg lane = rangeSum f 0 (32 * sg + lane) := by
  unfold fourWarpExclusivePrefix
  rw [fourWarpPrefix_blocks_eq, rangeSum_add]
  simp

/-- Strict slot-disjointness corollary: whenever `f(e) > 0`, thread `e`'s output range
    `[prefix(e), prefix(e) + f(e))` lies strictly before `prefix(e')` for all `e' > e`. -/
theorem prefix_ranges_disjoint
    (f : Nat → Nat) (e1 e2 : Nat) (hlt : e1 < e2) :
    rangeSum f 0 e1 + f e1 ≤ rangeSum f 0 e2 := by
  have hd : e2 = (e1 + 1) + (e2 - e1 - 1) := by omega
  rw [hd, rangeSum_add, rangeSum]
  simp only [Nat.zero_add]
  omega

-- ============================================================================
-- Section 2: 8-Warp (`256t`) `BM=8, BN=32, BK=128` Hot-MoE & Shared-Expert SwiGLU
-- ============================================================================

/-- Exact SRAM footprint (in bytes) of dual-weight `BM=8, BN=32, BK=128, pad=4` FP16-staged
    MMA tiles (`sA[8][132] + sBg[32][132] + sBu[32][132]`). -/
def dualWeightBk128Bn32SramBytes (bm bn bk bankPad : Nat) : Nat :=
  2 * (bm + 2 * bn) * (bk + bankPad)

theorem dualWeightBk128Bn32_sram_exact_and_safe :
    dualWeightBk128Bn32SramBytes 8 32 128 4 = 19008 ∧
    dualWeightBk128Bn32SramBytes 8 32 128 4 ≤ 32768 := by
  unfold dualWeightBk128Bn32SramBytes
  omega

/-- Pure admissibility predicate for 8-warp (`256t`) `BN=32, BK=128` Hot-MoE `Q4_K` Gate+Up. -/
def hotMoeW8Bk128Bn32Admissible (B H ffE : Nat) : Bool :=
  decide (3 ≤ B ∧ B ≤ 8 ∧ H > 0 ∧ H % 256 = 0 ∧ ffE > 0 ∧ ffE % 32 = 0)

/-- Exact `coal_meta[12]` (`+48 B`) indirect `grid.x = (ffE + 31) / 32` covers all `ffE`
    columns with zero out-of-bounds waste when `ffE % 32 = 0`. -/
theorem hotMoeW8Bk128Bn32_grid_matches_coalMeta48
    (B H ffE : Nat) (hadm : hotMoeW8Bk128Bn32Admissible B H ffE = true) :
    ((ffE + 31) / 32) * 32 = ffE ∧ (ffE + 31) / 32 > 0 := by
  unfold hotMoeW8Bk128Bn32Admissible at hadm
  simp only [decide_eq_true_eq] at hadm
  omega

/-- 1-pass cooperative `sA[8][128]` staging by `256` threads (`float4` = 4 elements/thread):
    every `(r, c)` in `[0..8) x [0..128)` has a unique owning thread `tid < 256` and lane offset `j < 4`. -/
def saOnePassRow (tid : Fin 256) : Nat := tid.val / 32
def saOnePassCol (tid : Fin 256) (j : Fin 4) : Nat := (tid.val % 32) * 4 + j.val

theorem saOnePass_bijection (r : Fin 8) (c : Fin 128) :
    ∃ (tid : Fin 256) (j : Fin 4), saOnePassRow tid = r.val ∧ saOnePassCol tid j = c.val := by
  refine ⟨⟨r.val * 32 + c.val / 4, by omega⟩, ⟨c.val % 4, by omega⟩, ?_, ?_⟩
  · unfold saOnePassRow; dsimp; omega
  · unfold saOnePassCol; dsimp; omega

theorem saOnePass_injective
    (t1 t2 : Fin 256) (j1 j2 : Fin 4)
    (hr : saOnePassRow t1 = saOnePassRow t2)
    (hc : saOnePassCol t1 j1 = saOnePassCol t2 j2) :
    t1 = t2 ∧ j1 = j2 := by
  unfold saOnePassRow at hr
  unfold saOnePassCol at hc
  exact ⟨Fin.ext (by omega), Fin.ext (by omega)⟩

/-- 1-pass dual-weight staging by `256` threads (`128` Gate + `128` Up, `4` lanes/row):
    every `(isUp, lr, wq)` covers all `2 x 32 x 4 = 256` quarter-row half-superblock slices. -/
def dualW8Stream (tid : Fin 256) : Bool := decide (tid.val ≥ 128)
def dualW8Row (tid : Fin 256) : Nat := (tid.val % 128) / 4
def dualW8Wq (tid : Fin 256) : Nat := (tid.val % 128) % 4

theorem dualW8_bijection (isUp : Bool) (row : Fin 32) (wq : Fin 4) :
    ∃ tid : Fin 256, dualW8Stream tid = isUp ∧ dualW8Row tid = row.val ∧ dualW8Wq tid = wq.val := by
  cases isUp
  · refine ⟨⟨row.val * 4 + wq.val, by omega⟩, ?_, ?_, ?_⟩
    · unfold dualW8Stream; dsimp; simp; omega
    · unfold dualW8Row; dsimp; omega
    · unfold dualW8Wq; dsimp; omega
  · refine ⟨⟨128 + row.val * 4 + wq.val, by omega⟩, ?_, ?_, ?_⟩
    · unfold dualW8Stream; dsimp; simp; omega
    · unfold dualW8Row; dsimp; omega
    · unfold dualW8Wq; dsimp; omega

/-- Shared-Expert `GLU` `BN=32, BK=128, 8-warp` avoids both the `BN <= 16` narrow-TG penalty
    and the `BK < 128` `Q4_K` superblock re-read penalty. -/
def narrowBn16PenaltyMilli (usesMatrix : Bool) (bn stagedW N : Nat) : Nat :=
  if usesMatrix && bn > 0 && bn ≤ 16 && N ≥ 1024 then
    (if stagedW ≥ 2 then 1500 else 1200)
  else 1000

def q4kRereadPenaltyMilli (usesMatrix : Bool) (isQ4k : Bool) (stagedW bk K : Nat) : Nat :=
  if usesMatrix && isQ4k && stagedW ≥ 1 && bk < 128 && K % 256 = 0 then 1120 else 1000

theorem gluBk128Bn32_dominates_penalties (N K : Nat) (hN : N ≥ 1024) (hK : K % 256 = 0) :
    narrowBn16PenaltyMilli true 32 2 N = 1000 ∧
    q4kRereadPenaltyMilli true true 2 128 K = 1000 ∧
    narrowBn16PenaltyMilli true 32 2 N < narrowBn16PenaltyMilli true 16 2 N ∧
    q4kRereadPenaltyMilli true true 2 128 K < q4kRereadPenaltyMilli true true 2 64 K := by
  unfold narrowBn16PenaltyMilli q4kRereadPenaltyMilli
  have h1 : N ≥ 1024 := hN
  have h2 : K % 256 = 0 := hK
  simp [h1, h2]

/-- Pure Little's-Law SRAM occupancy penalty (in milli-units):
    a wide `BK >= 128` dual-weight (`stagedW >= 2`) 8-warp (`warps >= 8`) memory-bound tile
    requires `min(minWarps, 8)` active warps/CU rather than `minWarps`, while preserving
    exact legacy penalties for all single-weight, narrow-`BK`, or 4-warp tiles. -/
def sramOccupancyPenaltyMilli
    (usesMatrix : Bool) (stagedW bm bk sram warps tgsCore minWarps : Nat) : Nat :=
  let warpsCore := tgsCore * warps
  let effMinWarps :=
    if usesMatrix && stagedW ≥ 2 && bk ≥ 128 && warps ≥ 8 then min minWarps 8 else minWarps
  if sram > 0 && warpsCore < effMinWarps then
    (effMinWarps * 1000) / max 1 warpsCore
  else if usesMatrix && stagedW = 1 && bm ≤ 16 && tgsCore ≥ 4 then
    940
  else
    1000

theorem gluBk128Bn32_occupancy_unity_and_legacy_preserved
    (minWarps : Nat) (hmin : minWarps ≥ 8) (hmax : minWarps ≤ 24) :
    sramOccupancyPenaltyMilli true 2 8 128 19008 8 1 minWarps = 1000 ∧
    sramOccupancyPenaltyMilli true 2 8 64 9792 8 3 minWarps = 1000 ∧
    sramOccupancyPenaltyMilli true 1 16 128 12672 4 2 12 = 1500 := by
  unfold sramOccupancyPenaltyMilli
  have hmin8 : min minWarps 8 = 8 := Nat.min_eq_right hmin
  have h24 : ¬ (24 < minWarps) := by omega
  simp [hmin8, h24]

-- ============================================================================
-- Section 3: O(1) Bijective `ind-cache` `stage-slot = 0 -> 1` Handle-Rebind Clone
-- ============================================================================

/-- Pure Tier-1 admissibility predicate deciding whether an `ind-cache` entry keyed by
    `(bw, lm?, comp?, lin?, flSpec, slBuf, tokb, planb)` is eligible for O(1) bijective
    `stage-slot = 0 -> 1` handle-rebind cloning during warm precompile. -/
def inramIndCacheStageSlotCloneKeyAdmissible
    (bw : Nat) (lm : Bool) (comp : Bool) (lin : Bool)
    (flSpec : Nat) (slBuf : Int) (tokb planb tok0 plan0 : Int) : Bool :=
  decide (
    (bw = 1 ∨ bw = 2 ∨ bw = 4 ∨ bw = 8 ∨ bw = 16) ∧
    comp = false ∧
    lin = true ∧
    flSpec ≥ 65536 ∧
    slBuf < 0 ∧
    (lm = false ∨ bw ≤ 8) ∧
    tokb = tok0 ∧
    planb = plan0)

/-- Handle substitution function for `stage-slot = 0 -> 1` rebinding. -/
def rebindSlotHandle (tok0 tok1 plan0 plan1 oopp0 oopp1 h : Int) : Int :=
  if h = tok0 then tok1
  else if h = plan0 then plan1
  else if oopp0 ≥ 0 ∧ oopp1 ≥ 0 ∧ h = oopp0 then oopp1
  else h

theorem rebindSlotHandle_maps_slot0_to_slot1
    (tok0 tok1 plan0 plan1 oopp0 oopp1 : Int)
    (hdisj : tok0 ≠ plan0 ∧ (oopp0 < 0 ∨ (oopp0 ≠ tok0 ∧ oopp0 ≠ plan0))) :
    rebindSlotHandle tok0 tok1 plan0 plan1 oopp0 oopp1 tok0 = tok1 ∧
    rebindSlotHandle tok0 tok1 plan0 plan1 oopp0 oopp1 plan0 = plan1 ∧
    (oopp0 ≥ 0 → oopp1 ≥ 0 → rebindSlotHandle tok0 tok1 plan0 plan1 oopp0 oopp1 oopp0 = oopp1) := by
  unfold rebindSlotHandle
  refine ⟨by simp, ?_, ?_⟩
  · have hnp : plan0 ≠ tok0 := fun h => hdisj.1 h.symm
    simp [hnp]
  · intro ho0 ho1
    rcases hdisj.2 with hlt | ⟨hnt, hnp⟩
    · omega
    · simp [hnt, hnp, ho0, ho1]

theorem rebindSlotHandle_preserves_other_handles
    (tok0 tok1 plan0 plan1 oopp0 oopp1 h : Int)
    (h1 : h ≠ tok0) (h2 : h ≠ plan0) (h3 : oopp0 < 0 ∨ h ≠ oopp0) :
    rebindSlotHandle tok0 tok1 plan0 plan1 oopp0 oopp1 h = h := by
  unfold rebindSlotHandle
  simp only [h1, h2, ↓reduceIte]
  rcases h3 with hlt | hne
  · have : ¬(oopp0 ≥ 0 ∧ oopp1 ≥ 0 ∧ h = oopp0) := by omega
    simp [this]
  · have : ¬(oopp0 ≥ 0 ∧ oopp1 ≥ 0 ∧ h = oopp0) := fun ⟨_, _, heq⟩ => hne heq
    simp [this]

/-- Complete closure theorem: cloning eligible `stage-slot = 0` `ind-cache` entries covers
    BOTH `lm = false` (`B in {1,2,4,8,16}`) and `lm = true` (`B in {1,2,4,8}`) `stage-slot = 1`
    dyadic prefill tail keys while strictly excluding shortlist/decode/compacted keys. -/
theorem inramIndCacheStageSlotClone_covers_dyadic_prefill_and_excludes_shortlist
    (tok0 plan0 : Int) :
    inramIndCacheStageSlotCloneKeyAdmissible 1  false false true 65536 (-1) tok0 plan0 tok0 plan0 = true ∧
    inramIndCacheStageSlotCloneKeyAdmissible 16 false false true 65536 (-1) tok0 plan0 tok0 plan0 = true ∧
    inramIndCacheStageSlotCloneKeyAdmissible 1  true  false true 65536 (-1) tok0 plan0 tok0 plan0 = true ∧
    inramIndCacheStageSlotCloneKeyAdmissible 8  true  false true 65536 (-1) tok0 plan0 tok0 plan0 = true ∧
    inramIndCacheStageSlotCloneKeyAdmissible 16 true  false true 65536 (-1) tok0 plan0 tok0 plan0 = false ∧
    inramIndCacheStageSlotCloneKeyAdmissible 8  true  false true 65536 5    tok0 plan0 tok0 plan0 = false ∧
    inramIndCacheStageSlotCloneKeyAdmissible 8  true  false true 39322 (-1) tok0 plan0 tok0 plan0 = false := by
  unfold inramIndCacheStageSlotCloneKeyAdmissible
  simp

end FastCoalescerWideBk128AndIndCacheCloneLaw
