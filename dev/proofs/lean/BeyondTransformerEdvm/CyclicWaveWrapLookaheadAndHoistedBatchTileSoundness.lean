-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal soundness for Cyclic Wave-Wrap Async Lookahead (`L-1 -> Layer 0`),
-- Cyclic Cross-Layer Co-Activation Indexing (`l -> (l + 1) mod L`),
-- Wave-Scoped Quiescent Pin-Free Commit, Complete 8/4/3/2/1 Disjoint Batch
-- Tiling Cover, Hoisted-LUT Algebraic Identity, and Unrolled Low-Rank Epilogue.

namespace BeyondTransformerEdvm.CyclicWaveWrapLookaheadAndHoistedBatchTileSoundness

/-- Next lookahead target layer for slice `[slStart, slEnd)` of a `nLayers`-layer model.
    Returns `some (l + 1)` for intra-slice steps, `some 0` on the final layer of a
    full-model multi-layer pass, and `none` for partial slices or single-layer models. -/
def lookaheadTargetLayer (nLayers slStart slEnd l : Nat) : Option Nat :=
  if l + 1 < slEnd then
    some (l + 1)
  else if slStart = 0 ∧ slEnd ≥ nLayers ∧ nLayers ≥ 2 ∧ l + 1 = nLayers then
    some 0
  else
    none

/-- Predicate indicating whether a layer's lookahead wraps across wave boundary to Layer 0. -/
def isWaveWrapStep (nLayers slStart slEnd l : Nat) : Bool :=
  decide (¬ (l + 1 < slEnd) ∧ slStart = 0 ∧ slEnd ≥ nLayers ∧ nLayers ≥ 2 ∧ l + 1 = nLayers)

/-- Cyclic co-activation table index covering all `nLayers` transitions `l -> (l + 1) mod nLayers`. -/
def cyclicCoactIdx (nExperts l eid slot : Nat) : Nat :=
  l * (nExperts * 4) + eid * 4 + slot

/-- Cyclic successor layer `(l + 1) mod nLayers`. -/
def cyclicNextLayer (nLayers l : Nat) : Nat :=
  if l + 1 < nLayers then l + 1 else 0

/-- Wave-scoped async pipeline state at wave boundary commit. -/
structure WaveAsyncState where
  inflight       : Bool
  targetLayer    : Nat
  lastLayerPins  : Nat
  windowCommitted : Nat
  deriving DecidableEq, Repr

/-- Launch wave-wrap lookahead into disjoint staging before last layer pins its slots. -/
def launchWaveWrap (s : WaveAsyncState) (nLayers slStart slEnd l : Nat) : WaveAsyncState :=
  match lookaheadTargetLayer nLayers slStart slEnd l with
  | some tgt => { s with inflight := true, targetLayer := tgt }
  | none     => s

/-- Await and commit wave-wrap lookahead in wave-level finally after last layer unpins. -/
def awaitWaveFinally (s : WaveAsyncState) (admitted : Nat) : WaveAsyncState :=
  if s.inflight then
    { s with
      inflight := false
      windowCommitted := if s.lastLayerPins = 0 then s.windowCommitted + admitted else s.windowCommitted }
  else
    s

/-- Complete 8/4/3/2/1 disjoint row-tiling decomposition of batch size `bsz`. -/
def tileWidths84321 : Nat → List Nat
  | 0 => []
  | 1 => [1]
  | 2 => [2]
  | 3 => [3]
  | 4 => [4]
  | 5 => [4, 1]
  | 6 => [4, 2]
  | 7 => [4, 3]
  | n + 8 => 8 :: tileWidths84321 n

/-- Sum of widths in a tiling partition. -/
def sumWidths : List Nat → Nat
  | []      => 0
  | w :: ws => w + sumWidths ws

/-- Every width belongs to the specialized kernel set `{1, 2, 3, 4, 8}`. -/
def allValidTileWidths : List Nat → Prop
  | []      => True
  | w :: ws => (w = 1 ∨ w = 2 ∨ w = 3 ∨ w = 4 ∨ w = 8) ∧ allValidTileWidths ws

/-- Generic left-associated epilogue fold over `rk` low-rank terms. -/
def leftEpilogueFold (base : Int) : List Int → Int
  | []      => base
  | t :: ts => leftEpilogueFold (base + t) ts

/-- Specialized unrolled rank-1 epilogue. -/
def unrolledRank1 (base t0 : Int) : Int :=
  base + t0

/-- Specialized unrolled rank-2 epilogue. -/
def unrolledRank2 (base t0 t1 : Int) : Int :=
  (base + t0) + t1

/-- Hoisted-LUT evaluation of an 8-element quad pair against a row vector. -/
def evalQuadPairDirect (lut : Nat → Int) (x : Nat → Int) (la lb xi : Nat) : Int :=
  ((lut la * x xi + lut (la + 1) * x (xi + 1)) +
   (lut (la + 2) * x (xi + 2) + lut (la + 3) * x (xi + 3))) +
  ((lut lb * x (xi + 4) + lut (lb + 1) * x (xi + 5)) +
   (lut (lb + 2) * x (xi + 6) + lut (lb + 3) * x (xi + 7)))

/-- Hoisted-cell evaluation storing the 8 LUT entries once and reusing them across all rows. -/
def evalQuadPairHoisted (w0 w1 w2 w3 w4 w5 w6 w7 : Int) (x : Nat → Int) (xi : Nat) : Int :=
  ((w0 * x xi + w1 * x (xi + 1)) + (w2 * x (xi + 2) + w3 * x (xi + 3))) +
  ((w4 * x (xi + 4) + w5 * x (xi + 5)) + (w6 * x (xi + 6) + w7 * x (xi + 7)))

-- ── Core Soundness Theorems ──────────────────────────────────────────────────

theorem lookaheadTargetLayer_in_bounds
    (nLayers slStart slEnd l tgt : Nat)
    (hEnd : slEnd ≤ nLayers)
    (hSome : lookaheadTargetLayer nLayers slStart slEnd l = some tgt) :
    tgt < nLayers := by
  unfold lookaheadTargetLayer at hSome
  by_cases h1 : l + 1 < slEnd
  · simp [h1] at hSome
    omega
  · simp [h1] at hSome
    by_cases h2 : slStart = 0 ∧ nLayers ≤ slEnd ∧ 2 ≤ nLayers ∧ l + 1 = nLayers
    · simp [h2] at hSome
      omega
    · simp [h2] at hSome

theorem lookaheadTargetLayer_full_wave_wraps_to_zero
    (nLayers : Nat) (hGe2 : nLayers ≥ 2) :
    lookaheadTargetLayer nLayers 0 nLayers (nLayers - 1) = some 0 := by
  unfold lookaheadTargetLayer
  have hCond : 0 = 0 ∧ nLayers ≥ nLayers ∧ nLayers ≥ 2 ∧ nLayers - 1 + 1 = nLayers := by omega
  simp [hCond]

theorem lookaheadTargetLayer_never_self_wraps
    (nLayers slStart slEnd l tgt : Nat)
    (hSome : lookaheadTargetLayer nLayers slStart slEnd l = some tgt) :
    tgt ≠ l := by
  unfold lookaheadTargetLayer at hSome
  by_cases h1 : l + 1 < slEnd
  · simp [h1] at hSome
    omega
  · simp [h1] at hSome
    by_cases h2 : slStart = 0 ∧ nLayers ≤ slEnd ∧ 2 ≤ nLayers ∧ l + 1 = nLayers
    · simp [h2] at hSome
      omega
    · simp [h2] at hSome

theorem cyclicNextLayer_in_bounds (nLayers l : Nat) (hPos : nLayers > 0) :
    cyclicNextLayer nLayers l < nLayers := by
  unfold cyclicNextLayer
  split <;> omega

theorem cyclicCoactIdx_in_bounds
    (nLayers nExperts l eid slot : Nat)
    (hl : l < nLayers) (he : eid < nExperts) (hs : slot < 4) :
    cyclicCoactIdx nExperts l eid slot < nLayers * (nExperts * 4) := by
  unfold cyclicCoactIdx
  have h1 : eid * 4 + slot < nExperts * 4 := by omega
  have h2 : l * (nExperts * 4) + (eid * 4 + slot) < (l + 1) * (nExperts * 4) := by
    rw [Nat.add_mul, Nat.one_mul]
    omega
  have h3 : (l + 1) * (nExperts * 4) ≤ nLayers * (nExperts * 4) :=
    Nat.mul_le_mul_right (nExperts * 4) hl
  omega

theorem cyclicCoactIdx_injective
    (nExperts l1 l2 e1 e2 s1 s2 : Nat)
    (he1 : e1 < nExperts) (he2 : e2 < nExperts)
    (hs1 : s1 < 4) (hs2 : s2 < 4)
    (hEq : cyclicCoactIdx nExperts l1 e1 s1 = cyclicCoactIdx nExperts l2 e2 s2) :
    l1 = l2 ∧ e1 = e2 ∧ s1 = s2 := by
  unfold cyclicCoactIdx at hEq
  have hb1 : e1 * 4 + s1 < nExperts * 4 := by omega
  have hb2 : e2 * 4 + s2 < nExperts * 4 := by omega
  have hPos : nExperts * 4 > 0 := by omega
  have hl : l1 = l2 := by
    have hq1 : (l1 * (nExperts * 4) + (e1 * 4 + s1)) / (nExperts * 4) = l1 := by
      rw [Nat.mul_comm, Nat.mul_add_div hPos, Nat.div_eq_of_lt hb1, Nat.add_zero]
    have hq2 : (l2 * (nExperts * 4) + (e2 * 4 + s2)) / (nExperts * 4) = l2 := by
      rw [Nat.mul_comm, Nat.mul_add_div hPos, Nat.div_eq_of_lt hb2, Nat.add_zero]
    have hAssoc : l1 * (nExperts * 4) + (e1 * 4 + s1) = l2 * (nExperts * 4) + (e2 * 4 + s2) := by omega
    rw [← hq1, ← hq2, hAssoc]
  subst hl
  have hRem : e1 * 4 + s1 = e2 * 4 + s2 := by omega
  refine ⟨rfl, ?_, ?_⟩ <;> omega

theorem wave_finally_guarantees_quiescence
    (s : WaveAsyncState) (admitted : Nat) :
    (awaitWaveFinally s admitted).inflight = false := by
  unfold awaitWaveFinally
  cases h : s.inflight <;> simp [h]

theorem wave_finally_commits_when_unpinned
    (s : WaveAsyncState) (admitted : Nat)
    (hInf : s.inflight = true) (hUnpin : s.lastLayerPins = 0) :
    (awaitWaveFinally s admitted).windowCommitted = s.windowCommitted + admitted := by
  unfold awaitWaveFinally
  simp [hInf, hUnpin]

theorem tileWidths84321_sum_exact (bsz : Nat) :
    sumWidths (tileWidths84321 bsz) = bsz := by
  match bsz with
  | 0 => rfl
  | 1 => rfl
  | 2 => rfl
  | 3 => rfl
  | 4 => rfl
  | 5 => rfl
  | 6 => rfl
  | 7 => rfl
  | n + 8 =>
    simp only [tileWidths84321, sumWidths]
    rw [tileWidths84321_sum_exact n]
    omega

theorem tileWidths84321_all_valid (bsz : Nat) :
    allValidTileWidths (tileWidths84321 bsz) := by
  match bsz with
  | 0 => trivial
  | 1 => exact ⟨Or.inl rfl, trivial⟩
  | 2 => exact ⟨Or.inr (Or.inl rfl), trivial⟩
  | 3 => exact ⟨Or.inr (Or.inr (Or.inl rfl)), trivial⟩
  | 4 => exact ⟨Or.inr (Or.inr (Or.inr (Or.inl rfl))), trivial⟩
  | 5 => exact ⟨Or.inr (Or.inr (Or.inr (Or.inl rfl))), ⟨Or.inl rfl, trivial⟩⟩
  | 6 => exact ⟨Or.inr (Or.inr (Or.inr (Or.inl rfl))), ⟨Or.inr (Or.inl rfl), trivial⟩⟩
  | 7 => exact ⟨Or.inr (Or.inr (Or.inr (Or.inl rfl))), ⟨Or.inr (Or.inr (Or.inl rfl)), trivial⟩⟩
  | n + 8 =>
    exact ⟨Or.inr (Or.inr (Or.inr (Or.inr rfl))), tileWidths84321_all_valid n⟩

theorem hoisted_quad_pair_eq_direct
    (lut x : Nat → Int) (la lb xi : Nat) :
    evalQuadPairHoisted
      (lut la) (lut (la + 1)) (lut (la + 2)) (lut (la + 3))
      (lut lb) (lut (lb + 1)) (lut (lb + 2)) (lut (lb + 3))
      x xi =
    evalQuadPairDirect lut x la lb xi := rfl

theorem unrolled_rank1_eq_left_fold (base t0 : Int) :
    unrolledRank1 base t0 = leftEpilogueFold base [t0] := rfl

theorem unrolled_rank2_eq_left_fold (base t0 t1 : Int) :
    unrolledRank2 base t0 t1 = leftEpilogueFold base [t0, t1] := rfl

-- ── Constructive Refutations ─────────────────────────────────────────────────

theorem refute_partial_slice_wrap :
    lookaheadTargetLayer 4 1 4 3 = none ∧ lookaheadTargetLayer 4 0 3 2 = none := by
  constructor <;> decide

theorem refute_single_layer_self_wrap :
    lookaheadTargetLayer 1 0 1 0 = none := by
  decide

theorem refute_pinned_last_layer_commit :
    let s : WaveAsyncState := { inflight := true, targetLayer := 0, lastLayerPins := 2, windowCommitted := 4 }
    (awaitWaveFinally s 4).windowCommitted = 4 := by
  decide

theorem refute_wrap_layer_collides_with_zero :
    cyclicCoactIdx 16 3 0 0 ≠ cyclicCoactIdx 16 0 0 0 := by
  decide

theorem refute_eight_row_splits_into_two_fours :
    tileWidths84321 8 = [8] ∧ tileWidths84321 8 ≠ [4, 4] := by
  constructor <;> decide

end BeyondTransformerEdvm.CyclicWaveWrapLookaheadAndHoistedBatchTileSoundness
