/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
  Standalone Zero-Import Lean 4 Safety & Equivalence Proofs for the
  Single-Authority Unified Wave Compiler, Parametric Tape Dispatch,
  Full-Capacity Prefill Chunking & Fused Single-CB Recurrent Backbone
  (`runtime/decode/unified-wave-compiler.ss`).
  All proofs are machine-checked with `lean -DwarningAsError=true` using
  pure kernel reduction and zero external imports or unproved assumptions.
-/

namespace KontinuumUnifiedWaveCompiler

-- ============================================================================
-- Dyadic Batch-Equivalence Lattice & Grid-Invariance Algebra
-- ============================================================================

def maxHardwareBatch : Nat := 64
def ceilDiv (a b : Nat) : Nat := if b = 0 then 0 else (a + b - 1) / b
def alignUp (x grain : Nat) : Nat := if grain = 0 then x else ((x + grain - 1) / grain) * grain
def dyadicBatchClass (batch : Nat) : Nat :=
  if batch <= 1 then 1 else if batch <= 2 then 2 else if batch <= 4 then 4
  else if batch <= 8 then 8 else if batch <= 16 then 16 else if batch <= 32 then 32 else 64
def isDyadicClass (c : Nat) : Prop :=
  c = 1 ∨ c = 2 ∨ c = 4 ∨ c = 8 ∨ c = 16 ∨ c = 32 ∨ c = 64
def dyadicClassIndex (c : Nat) : Nat :=
  if c <= 1 then 0 else if c <= 2 then 1 else if c <= 4 then 2
  else if c <= 8 then 3 else if c <= 16 then 4 else if c <= 32 then 5 else 6
def dyadicClassLower (c : Nat) : Nat :=
  if c <= 1 then 1 else if c <= 2 then 2 else if c <= 4 then 3
  else if c <= 8 then 5 else if c <= 16 then 9 else if c <= 32 then 17 else 33
theorem dyadicBatchClassCases (batch : Nat) :
    (batch <= 1 ∧ dyadicBatchClass batch = 1) ∨
    (batch = 2 ∧ dyadicBatchClass batch = 2) ∨
    (3 <= batch ∧ batch <= 4 ∧ dyadicBatchClass batch = 4) ∨
    (5 <= batch ∧ batch <= 8 ∧ dyadicBatchClass batch = 8) ∨
    (9 <= batch ∧ batch <= 16 ∧ dyadicBatchClass batch = 16) ∨
    (17 <= batch ∧ batch <= 32 ∧ dyadicBatchClass batch = 32) ∨
    (33 <= batch ∧ dyadicBatchClass batch = 64) := by
  unfold dyadicBatchClass
  by_cases h1 : batch <= 1
  · left; simp [h1]
  · by_cases h2 : batch <= 2
    · right; left; simp [h1, h2]; omega
    · by_cases h4 : batch <= 4
      · right; right; left; simp [h1, h2, h4]; omega
      · by_cases h8 : batch <= 8
        · right; right; right; left; simp [h1, h2, h4, h8]; omega
        · by_cases h16 : batch <= 16
          · right; right; right; right; left; simp [h1, h2, h4, h8, h16]; omega
          · by_cases h32 : batch <= 32
            · right; right; right; right; right; left; simp [h1, h2, h4, h8, h16, h32]; omega
            · right; right; right; right; right; right; simp [h1, h2, h4, h8, h16, h32]; omega
theorem dyadicBatchClassMember (batch : Nat) : isDyadicClass (dyadicBatchClass batch) := by
  unfold isDyadicClass
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> simp [h]
theorem dyadicBatchClassPos (batch : Nat) : 1 <= dyadicBatchClass batch := by
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
theorem dyadicBatchClassUpper (batch : Nat) : dyadicBatchClass batch <= maxHardwareBatch := by
  unfold maxHardwareBatch
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
theorem dyadicBatchClassCovers (batch : Nat) (hLe : batch <= maxHardwareBatch) :
    batch <= dyadicBatchClass batch := by
  unfold maxHardwareBatch at hLe
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
theorem dyadicBatchClassHalfStrict (batch : Nat) (hGt : 2 <= batch) :
    dyadicBatchClass batch / 2 < batch := by
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
theorem dyadicBatchClassBounds (batch : Nat) (hPos : 1 <= batch) (hLe : batch <= maxHardwareBatch) :
    dyadicClassLower (dyadicBatchClass batch) <= batch ∧ batch <= dyadicBatchClass batch := by
  unfold maxHardwareBatch at hLe
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;>
    (rw [h]; simp [dyadicClassLower]; omega)
theorem dyadicBatchClassIdempotent (batch : Nat) :
    dyadicBatchClass (dyadicBatchClass batch) = dyadicBatchClass batch := by
  rcases dyadicBatchClassCases batch with
    ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> (rw [h]; rfl)
theorem dyadicBatchClassMonotone (a b : Nat) (h : a <= b) :
    dyadicBatchClass a <= dyadicBatchClass b := by
  rcases dyadicBatchClassCases a with
    ⟨_, ha⟩ | ⟨_, ha⟩ | ⟨_, _, ha⟩ | ⟨_, _, ha⟩ | ⟨_, _, ha⟩ | ⟨_, _, ha⟩ | ⟨_, ha⟩ <;>
  rcases dyadicBatchClassCases b with
    ⟨_, hb⟩ | ⟨_, hb⟩ | ⟨_, _, hb⟩ | ⟨_, _, hb⟩ | ⟨_, _, hb⟩ | ⟨_, _, hb⟩ | ⟨_, hb⟩ <;> omega
theorem dyadicClassIndexBounded (c : Nat) : dyadicClassIndex c < 7 := by
  unfold dyadicClassIndex; repeat (split <;> try omega)
theorem dyadicClassIndexInjective (a b : Nat) (ha : isDyadicClass a) (hb : isDyadicClass b)
    (heq : dyadicClassIndex a = dyadicClassIndex b) : a = b := by
  unfold isDyadicClass at ha hb
  rcases ha with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
  rcases hb with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
  simp [dyadicClassIndex] at heq <;> rfl
theorem dyadicClassLowerPos (c : Nat) : 1 <= dyadicClassLower c := by
  unfold dyadicClassLower; repeat (split <;> try omega)
theorem dyadicClassLowerLeClass (c : Nat) (hc : isDyadicClass c) : dyadicClassLower c <= c := by
  unfold isDyadicClass at hc
  rcases hc with rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> decide
theorem dyadicClassPartitionDisjoint (a b : Nat) (_ha : 1 <= a) (_hb : 1 <= b)
    (hLt : dyadicBatchClass a < dyadicBatchClass b) : a < b := by
  rcases dyadicBatchClassCases a with
    ⟨_, hA⟩ | ⟨_, hA⟩ | ⟨_, _, hA⟩ | ⟨_, _, hA⟩ | ⟨_, _, hA⟩ | ⟨_, _, hA⟩ | ⟨_, hA⟩ <;>
  rcases dyadicBatchClassCases b with
    ⟨_, hB⟩ | ⟨_, hB⟩ | ⟨_, _, hB⟩ | ⟨_, _, hB⟩ | ⟨_, _, hB⟩ | ⟨_, _, hB⟩ | ⟨_, hB⟩ <;> omega
theorem dyadicClassFixedPoints :
    dyadicBatchClass 1 = 1 ∧ dyadicBatchClass 2 = 2 ∧ dyadicBatchClass 4 = 4 ∧
    dyadicBatchClass 8 = 8 ∧ dyadicBatchClass 16 = 16 ∧ dyadicBatchClass 32 = 32 ∧
    dyadicBatchClass 64 = 64 := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
-- Ceil-division & alignment fundamental lemmas
theorem ceilDivZeroDenom (a : Nat) : ceilDiv a 0 = 0 := by unfold ceilDiv; simp
theorem ceilDivOne (a : Nat) : ceilDiv a 1 = a := by unfold ceilDiv; simp
theorem ceilDivZeroNum (d : Nat) : ceilDiv 0 d = 0 := by
  unfold ceilDiv; by_cases hd : d = 0
  · simp [hd]
  · simp only [hd, ↓reduceIte]; exact Nat.div_eq_of_lt (by omega)
theorem ceilDivSelf (a : Nat) (ha : 1 <= a) : ceilDiv a a = 1 := by
  unfold ceilDiv
  have hne : a ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  exact Nat.le_antisymm
    (Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul (by omega)).2 (by omega)))
    ((Nat.le_div_iff_mul_le (by omega)).2 (by omega))
theorem ceilDivPos (a b : Nat) (ha : 1 <= a) (hb : 1 <= b) : 1 <= ceilDiv a b := by
  unfold ceilDiv
  have hne : b ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  exact (Nat.le_div_iff_mul_le (by omega)).2 (by omega)
theorem ceilDivMonotoneLeft (a b d : Nat) (hab : a <= b) : ceilDiv a d <= ceilDiv b d := by
  unfold ceilDiv; by_cases hd : d = 0
  · simp [hd]
  · simp only [hd, ↓reduceIte]; exact Nat.div_le_div_right (by omega)
theorem ceilDivAntitoneRight (a dOne dTwo : Nat) (hOne : 1 <= dOne) (hLe : dOne <= dTwo) :
    ceilDiv a dTwo <= ceilDiv a dOne := by
  unfold ceilDiv
  have h1 : dOne ≠ 0 := by omega
  have h2 : dTwo ≠ 0 := by omega
  simp only [h1, h2, ↓reduceIte]
  cases a with
  | zero => rw [Nat.div_eq_of_lt (by omega), Nat.div_eq_of_lt (by omega)]; omega
  | succ k =>
    have hEq1 : (k + 1 + dOne - 1) / dOne = k / dOne + 1 := by
      have : k + 1 + dOne - 1 = k + dOne := by omega
      rw [this, Nat.add_div_right _ (by omega)]
    have hEq2 : (k + 1 + dTwo - 1) / dTwo = k / dTwo + 1 := by
      have : k + 1 + dTwo - 1 = k + dTwo := by omega
      rw [this, Nat.add_div_right _ (by omega)]
    rw [hEq1, hEq2]
    have hdiv : k / dTwo <= k / dOne := Nat.div_le_div_left hLe (by omega)
    omega
theorem ceilDivMulGe (a b : Nat) (hb : 1 <= b) : a <= ceilDiv a b * b := by
  unfold ceilDiv
  have hne : b ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  have hmod := Nat.div_add_mod (a + b - 1) b
  have hlt := Nat.mod_lt (a + b - 1) (by omega : 0 < b)
  rw [Nat.mul_comm] at hmod; omega
theorem ceilDivTightUpper (a b : Nat) (ha : 1 <= a) (hb : 1 <= b) : (ceilDiv a b - 1) * b < a := by
  unfold ceilDiv
  have hne : b ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  have hge : 1 <= (a + b - 1) / b := (Nat.le_div_iff_mul_le (by omega)).2 (by omega)
  have hmod := Nat.div_add_mod (a + b - 1) b
  have hmul : ((a + b - 1) / b - 1) * b + b = (a + b - 1) / b * b := by
    rw [Nat.sub_mul, Nat.one_mul]
    have : b <= (a + b - 1) / b * b := Nat.le_mul_of_pos_left b hge
    omega
  rw [Nat.mul_comm] at hmod; omega
theorem alignUpZero (g : Nat) : alignUp 0 g = 0 := by
  unfold alignUp; by_cases hg : g = 0
  · simp [hg]
  · simp only [hg, ↓reduceIte]; rw [Nat.div_eq_of_lt (by omega)]; simp
theorem alignUpMultiple (x grain : Nat) (hg : 1 <= grain) : alignUp x grain % grain = 0 := by
  unfold alignUp
  have hne : grain ≠ 0 := by omega
  simp only [hne, ↓reduceIte]; exact Nat.mul_mod_left _ grain
theorem alignUpGe (x grain : Nat) : x <= alignUp x grain := by
  unfold alignUp; by_cases hg : grain = 0
  · simp [hg]
  · simp only [hg, ↓reduceIte]
    have hmod := Nat.div_add_mod (x + grain - 1) grain
    have hlt := Nat.mod_lt (x + grain - 1) (by omega : 0 < grain)
    rw [Nat.mul_comm] at hmod; omega
theorem alignUpUpperBound (x g : Nat) (hg : 1 <= g) : alignUp x g < x + g := by
  unfold alignUp
  have hne : g ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  have hmod := Nat.div_add_mod (x + g - 1) g; rw [Nat.mul_comm] at hmod; omega
theorem alignUpMonotone (a b grain : Nat) (h : a <= b) : alignUp a grain <= alignUp b grain := by
  unfold alignUp; by_cases hg : grain = 0
  · simp [hg]; exact h
  · simp only [hg, ↓reduceIte]; exact Nat.mul_le_mul_right grain (Nat.div_le_div_right (by omega))
theorem alignUpIdempotent (x g : Nat) (hg : 1 <= g) : alignUp (alignUp x g) g = alignUp x g := by
  have hmul : alignUp x g % g = 0 := alignUpMultiple x g hg
  generalize alignUp x g = y at hmul ⊢
  unfold alignUp
  have hne : g ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  have hdiv : y = (y / g) * g := by
    have hm := Nat.div_add_mod y g; rw [hmul, Nat.add_zero, Nat.mul_comm] at hm; exact hm.symm
  have hstep : (y + g - 1) / g = y / g := by
    have h1 : y + g - 1 = (g - 1) + (y / g) * g := by omega
    rw [h1, Nat.add_mul_div_right _ _ (by omega), Nat.div_eq_of_lt (by omega)]; omega
  rw [hstep]; exact hdiv.symm
-- Dyadic Tile-Class Grid Invariance Theorems
theorem dyadicGridInvariantTwoToFour (batch : Nat) (hLo : 3 <= batch) (hHi : batch <= 4) :
    ceilDiv batch 4 = 1 ∧ ceilDiv batch 2 = 2 := by unfold ceilDiv; simp; omega
theorem dyadicGridInvariantTileEight (batch : Nat) (hLo : 5 <= batch) (hHi : batch <= 8) :
    ceilDiv batch 8 = 1 ∧ ceilDiv batch 4 = 2 := by unfold ceilDiv; simp; omega
theorem dyadicGridInvariantTileSixteen (batch : Nat) (hLo : 9 <= batch) (hHi : batch <= 16) :
    ceilDiv batch 16 = 1 ∧ ceilDiv batch 8 = 2 := by unfold ceilDiv; simp; omega
theorem dyadicGridInvariantTileThirtyTwo (batch : Nat) (hLo : 17 <= batch) (hHi : batch <= 32) :
    ceilDiv batch 32 = 1 ∧ ceilDiv batch 16 = 2 := by unfold ceilDiv; simp; omega
theorem dyadicGridInvariantTileSixtyFour (batch : Nat) (hLo : 33 <= batch) (hHi : batch <= 64) :
    ceilDiv batch 64 = 1 ∧ ceilDiv batch 32 = 2 := by unfold ceilDiv; simp; omega
theorem dyadicGridInvariantGeneral (batch cls tileM : Nat)
    (hHalf : cls / 2 < batch) (hLe : batch <= cls)
    (hEq : cls = tileM ∨ cls = 2 * tileM) (hPos : 1 <= tileM) :
    ceilDiv batch tileM = ceilDiv cls tileM := by
  unfold ceilDiv
  have hne : tileM ≠ 0 := by omega
  simp only [hne, ↓reduceIte]
  rcases hEq with hE | hE
  · subst hE
    have hA : (batch + cls - 1) / cls = 1 :=
      Nat.le_antisymm (Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul (by omega)).2 (by omega)))
                      ((Nat.le_div_iff_mul_le (by omega)).2 (by omega))
    have hB : (cls + cls - 1) / cls = 1 :=
      Nat.le_antisymm (Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul (by omega)).2 (by omega)))
                      ((Nat.le_div_iff_mul_le (by omega)).2 (by omega))
    rw [hA, hB]
  · subst hE
    have hA : (batch + tileM - 1) / tileM = 2 :=
      Nat.le_antisymm (Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul (by omega)).2 (by omega)))
                      ((Nat.le_div_iff_mul_le (by omega)).2 (by omega))
    have hB : (2 * tileM + tileM - 1) / tileM = 2 :=
      Nat.le_antisymm (Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul (by omega)).2 (by omega)))
                      ((Nat.le_div_iff_mul_le (by omega)).2 (by omega))
    rw [hA, hB]

-- ============================================================================
-- Parametric Tape Template Patch Semantics & Bit-Exact Commutativity
-- ============================================================================

inductive PatchOp where
  | setPos | setPosPlusOne | setBatchMul (mult : Nat)
  | setBatchCeilDiv (mult : Nat) (div : Nat) | setBatchAlign (stride : Nat) (grain : Nat)
  deriving Repr, DecidableEq
def evalPatch (op : PatchOp) (pos batch : Nat) : Nat :=
  match op with
  | PatchOp.setPos => pos
  | PatchOp.setPosPlusOne => pos + 1
  | PatchOp.setBatchMul m => batch * m
  | PatchOp.setBatchCeilDiv m d => ceilDiv (batch * m) d
  | PatchOp.setBatchAlign s g => alignUp (batch * s) g
structure PatchSite where
  byteOffset : Nat
  op : PatchOp
  deriving Repr, DecidableEq
def applySite (mem : Nat -> Nat) (site : PatchSite) (pos batch : Nat) : Nat -> Nat :=
  fun off => if off = site.byteOffset then evalPatch site.op pos batch else mem off
def applyPatchList (mem : Nat -> Nat) (sites : List PatchSite) (pos batch : Nat) : Nat -> Nat :=
  sites.foldl (fun acc s => applySite acc s pos batch) mem
def siteNotIn (off : Nat) (sites : List PatchSite) : Prop :=
  ∀ s, s ∈ sites -> s.byteOffset ≠ off
theorem evalPatchPosAndBatch (m pos batch : Nat) :
    evalPatch PatchOp.setPos pos batch = pos ∧
    evalPatch PatchOp.setPosPlusOne pos batch = pos + 1 ∧
    evalPatch (PatchOp.setBatchMul m) pos batch = batch * m := ⟨rfl, rfl, rfl⟩
theorem evalPatchBatchCeilDivPos (m d pos batch : Nat) (hb : 1 <= batch) (hm : 1 <= m) (hd : 1 <= d) :
    1 <= evalPatch (PatchOp.setBatchCeilDiv m d) pos batch := by
  unfold evalPatch; exact ceilDivPos (batch * m) d (Nat.mul_le_mul hb hm) hd
theorem evalPatchBatchAlignMultiple (s g pos batch : Nat) (hg : 1 <= g) :
    evalPatch (PatchOp.setBatchAlign s g) pos batch % g = 0 := by
  unfold evalPatch; exact alignUpMultiple (batch * s) g hg
theorem evalPatchBatchAlignGe (s g pos batch : Nat) :
    batch * s <= evalPatch (PatchOp.setBatchAlign s g) pos batch := by
  unfold evalPatch; exact alignUpGe (batch * s) g
theorem evalPatchAlignBlockExact (s pos batch : Nat) :
    evalPatch (PatchOp.setBatchAlign s 256) pos batch % 256 = 0 ∧
    batch * s <= evalPatch (PatchOp.setBatchAlign s 256) pos batch :=
  ⟨evalPatchBatchAlignMultiple s 256 pos batch (by omega), evalPatchBatchAlignGe s 256 pos batch⟩
theorem evalPatchMonotoneBatch (op : PatchOp) (pos bOne bTwo : Nat) (h : bOne <= bTwo) :
    evalPatch op pos bOne <= evalPatch op pos bTwo := by
  cases op with
  | setPos => simp [evalPatch]
  | setPosPlusOne => simp [evalPatch]
  | setBatchMul m => exact Nat.mul_le_mul_right m h
  | setBatchCeilDiv m d => exact ceilDivMonotoneLeft _ _ d (Nat.mul_le_mul_right m h)
  | setBatchAlign s g => exact alignUpMonotone _ _ g (Nat.mul_le_mul_right s h)
theorem evalPatchMonotonePos (op : PatchOp) (pOne pTwo batch : Nat) (h : pOne <= pTwo) :
    evalPatch op pOne batch <= evalPatch op pTwo batch := by
  cases op with
  | setPos => exact h
  | setPosPlusOne => simp [evalPatch]; omega
  | setBatchMul _ => exact Nat.le_refl _
  | setBatchCeilDiv _ _ => exact Nat.le_refl _
  | setBatchAlign _ _ => exact Nat.le_refl _
theorem evalPatchSeparable (m d s g pOne pTwo bOne bTwo : Nat) :
    evalPatch PatchOp.setPos pOne bOne = evalPatch PatchOp.setPos pOne bTwo ∧
    evalPatch (PatchOp.setBatchMul m) pOne bOne = evalPatch (PatchOp.setBatchMul m) pTwo bOne ∧
    evalPatch (PatchOp.setBatchCeilDiv m d) pOne bOne = evalPatch (PatchOp.setBatchCeilDiv m d) pTwo bOne ∧
    evalPatch (PatchOp.setBatchAlign s g) pOne bOne = evalPatch (PatchOp.setBatchAlign s g) pTwo bOne :=
  ⟨rfl, rfl, rfl, rfl⟩
theorem applySiteOverwrite (mem : Nat -> Nat) (site : PatchSite) (pOne bOne pTwo bTwo : Nat) :
    applySite (applySite mem site pOne bOne) site pTwo bTwo = applySite mem site pTwo bTwo := by
  funext off; unfold applySite; by_cases h : off = site.byteOffset <;> simp [h]
theorem applySitePreservesOther (mem : Nat -> Nat) (site : PatchSite) (pos batch off : Nat)
    (hne : off ≠ site.byteOffset) : applySite mem site pos batch off = mem off := by
  unfold applySite; simp [hne]
theorem applySiteReadsOwn (mem : Nat -> Nat) (site : PatchSite) (pos batch : Nat) :
    applySite mem site pos batch site.byteOffset = evalPatch site.op pos batch := by
  unfold applySite; simp
theorem applySiteCommuteDisjoint (mem : Nat -> Nat) (sOne sTwo : PatchSite)
    (pOne bOne pTwo bTwo : Nat) (hdisj : sOne.byteOffset ≠ sTwo.byteOffset) :
    applySite (applySite mem sOne pOne bOne) sTwo pTwo bTwo =
    applySite (applySite mem sTwo pTwo bTwo) sOne pOne bOne := by
  funext off; unfold applySite
  by_cases h1 : off = sOne.byteOffset
  · subst h1; simp [hdisj]
  · by_cases h2 : off = sTwo.byteOffset
    · subst h2; simp [h1]
    · simp [h1, h2]
theorem patchListAppend (mem : Nat -> Nat) (a b : List PatchSite) (pos batch : Nat) :
    applyPatchList mem (a ++ b) pos batch =
    applyPatchList (applyPatchList mem a pos batch) b pos batch := by
  unfold applyPatchList; exact List.foldl_append
theorem applyPatchListPreservesUnlisted (mem : Nat -> Nat) (sites : List PatchSite)
    (pos batch off : Nat) (hNot : siteNotIn off sites) :
    applyPatchList mem sites pos batch off = mem off := by
  induction sites generalizing mem with
  | nil => rfl
  | cons hd tl ih =>
    unfold applyPatchList at *; simp only [List.foldl_cons]
    have hTl : siteNotIn off tl := fun s hs => hNot s (List.Mem.tail hd hs)
    have hHd : off ≠ hd.byteOffset := Ne.symm (hNot hd (List.Mem.head tl))
    rw [ih (applySite mem hd pos batch) hTl]
    exact applySitePreservesOther mem hd pos batch off hHd
theorem applyPatchListCongrOutside (sites : List PatchSite) (mA mB : Nat -> Nat)
    (pos batch off : Nat) (hAgree : ∀ u, siteNotIn u sites -> mA u = mB u) :
    applyPatchList mA sites pos batch off = applyPatchList mB sites pos batch off := by
  induction sites generalizing mA mB with
  | nil => exact hAgree off (fun _ hm => nomatch hm)
  | cons hd tl ih =>
    unfold applyPatchList at *; simp only [List.foldl_cons]
    apply ih; intro u hu; unfold applySite
    by_cases hEq : u = hd.byteOffset
    · simp [hEq]
    · simp only [hEq, ↓reduceIte]; apply hAgree u; intro s hs
      cases hs with
      | head _ => exact Ne.symm hEq
      | tail _ htl => exact hu s htl
theorem applyPatchListOverwriteExact (mem : Nat -> Nat) (sites : List PatchSite)
    (pOne bOne pTwo bTwo : Nat) :
    applyPatchList (applyPatchList mem sites pOne bOne) sites pTwo bTwo =
    applyPatchList mem sites pTwo bTwo := by
  funext off
  apply applyPatchListCongrOutside sites (applyPatchList mem sites pOne bOne) mem pTwo bTwo off
  intro u hu; exact applyPatchListPreservesUnlisted mem sites pOne bOne u hu
theorem applyPatchListFreshMatchesReused (base : Nat -> Nat) (sites : List PatchSite)
    (pInit bInit pTarget bTarget : Nat) :
    applyPatchList (applyPatchList base sites pInit bInit) sites pTarget bTarget =
    applyPatchList base sites pTarget bTarget :=
  applyPatchListOverwriteExact base sites pInit bInit pTarget bTarget

-- ============================================================================
-- Fused Single-CB Inline Recurrent Snapshot & Zero-Replay Full-Accept
-- ============================================================================

inductive RecurrentSaveMode where
  | noSave | inlineSnap | readonlyPrefix
  deriving Repr, DecidableEq
structure RecurrentWaveState where
  livePos : Nat
  snapPos : Nat
  snapValid : Bool
  totalCbs : Nat
  deriving Repr, DecidableEq
def execSeparateSnapWave (st : RecurrentWaveState) (batch nAcc : Nat) : RecurrentWaveState :=
  let afterSnap : RecurrentWaveState :=
    { livePos := st.livePos, snapPos := st.livePos, snapValid := true, totalCbs := st.totalCbs + 1 }
  let afterFwd : RecurrentWaveState :=
    { livePos := afterSnap.livePos + batch, snapPos := afterSnap.snapPos, snapValid := true, totalCbs := afterSnap.totalCbs + 1 }
  if nAcc < batch then
    { livePos := afterFwd.snapPos + nAcc, snapPos := afterFwd.snapPos, snapValid := true, totalCbs := afterFwd.totalCbs + 1 }
  else afterFwd
def execFusedInlineSnapWave (st : RecurrentWaveState) (batch nAcc : Nat) : RecurrentWaveState :=
  let afterFused : RecurrentWaveState :=
    { livePos := st.livePos + batch, snapPos := st.livePos, snapValid := true, totalCbs := st.totalCbs + 1 }
  if nAcc < batch then
    { livePos := afterFused.snapPos + nAcc, snapPos := afterFused.snapPos, snapValid := true, totalCbs := afterFused.totalCbs + 1 }
  else afterFused
def execReadonlyGdnWave (st : RecurrentWaveState) (_batch nAcc : Nat) : RecurrentWaveState :=
  let afterFwd : RecurrentWaveState :=
    { livePos := st.livePos, snapPos := st.livePos, snapValid := true, totalCbs := st.totalCbs + 1 }
  { livePos := afterFwd.snapPos + nAcc, snapPos := afterFwd.snapPos, snapValid := true, totalCbs := afterFwd.totalCbs + 1 }
def runFusedWaves (st : RecurrentWaveState) (waves : List (Nat × Nat)) : RecurrentWaveState :=
  waves.foldl (fun s p => execFusedInlineSnapWave s p.1 p.2) st
def sumAccepted (waves : List (Nat × Nat)) : Nat := waves.foldl (fun acc p => acc + p.2) 0
def allValidWaves (waves : List (Nat × Nat)) : Prop := ∀ p, p ∈ waves -> p.2 <= p.1
theorem fusedInlineSnapExactPos (st : RecurrentWaveState) (batch nAcc : Nat) (hLe : nAcc <= batch) :
    (execFusedInlineSnapWave st batch nAcc).livePos = st.livePos + nAcc := by
  unfold execFusedInlineSnapWave; by_cases h : nAcc < batch <;> simp [h] <;> omega
theorem fusedInlineSnapMatchesSeparatePos (st : RecurrentWaveState) (batch nAcc : Nat) (_hLe : nAcc <= batch) :
    (execFusedInlineSnapWave st batch nAcc).livePos = (execSeparateSnapWave st batch nAcc).livePos := by
  unfold execFusedInlineSnapWave execSeparateSnapWave; by_cases h : nAcc < batch <;> simp [h]
theorem fusedInlineSnapMatchesReadonlyPos (st : RecurrentWaveState) (batch nAcc : Nat) (hLe : nAcc <= batch) :
    (execFusedInlineSnapWave st batch nAcc).livePos = (execReadonlyGdnWave st batch nAcc).livePos := by
  unfold execFusedInlineSnapWave execReadonlyGdnWave; by_cases h : nAcc < batch <;> simp [h] <;> omega
theorem fusedInlineSnapSavesOneCbAlways (st : RecurrentWaveState) (batch nAcc : Nat) :
    (execFusedInlineSnapWave st batch nAcc).totalCbs + 1 = (execSeparateSnapWave st batch nAcc).totalCbs := by
  unfold execFusedInlineSnapWave execSeparateSnapWave; by_cases h : nAcc < batch <;> simp [h] <;> omega
theorem fusedInlineSnapFullAcceptSingleCb (st : RecurrentWaveState) (batch : Nat) :
    (execFusedInlineSnapWave st batch batch).totalCbs = st.totalCbs + 1 := by
  unfold execFusedInlineSnapWave; simp
theorem fusedInlineSnapFullAcceptBeatsReadonly (st : RecurrentWaveState) (batch : Nat) :
    (execFusedInlineSnapWave st batch batch).totalCbs + 1 = (execReadonlyGdnWave st batch batch).totalCbs := by
  unfold execFusedInlineSnapWave execReadonlyGdnWave; simp
theorem fusedInlineSnapPartialAcceptTwoCbs (st : RecurrentWaveState) (batch nAcc : Nat) (hLt : nAcc < batch) :
    (execFusedInlineSnapWave st batch nAcc).totalCbs = st.totalCbs + 2 := by
  unfold execFusedInlineSnapWave; simp [hLt]
theorem fusedInlineSnapPreservesSnapPos (st : RecurrentWaveState) (batch nAcc : Nat) :
    (execFusedInlineSnapWave st batch nAcc).snapPos = st.livePos ∧
    (execFusedInlineSnapWave st batch nAcc).snapValid = true := by
  unfold execFusedInlineSnapWave; by_cases h : nAcc < batch <;> simp [h]
theorem fusedInlineSnapNeverExceedsReadonlyCbs (st : RecurrentWaveState) (batch nAcc : Nat) :
    (execFusedInlineSnapWave st batch nAcc).totalCbs <= (execReadonlyGdnWave st batch nAcc).totalCbs := by
  unfold execFusedInlineSnapWave execReadonlyGdnWave; by_cases h : nAcc < batch <;> simp [h]
theorem runFusedWavesExactCursor (st : RecurrentWaveState) (waves : List (Nat × Nat))
    (hValid : allValidWaves waves) :
    (runFusedWaves st waves).livePos = st.livePos + sumAccepted waves := by
  induction waves generalizing st with
  | nil => unfold runFusedWaves sumAccepted; simp
  | cons hd tl ih =>
    unfold runFusedWaves sumAccepted at *; simp only [List.foldl_cons]
    have hHd : hd.2 <= hd.1 := hValid hd (List.Mem.head tl)
    have hTl : allValidWaves tl := fun p hp => hValid p (List.Mem.tail hd hp)
    rw [ih (execFusedInlineSnapWave st hd.1 hd.2) hTl, fusedInlineSnapExactPos st hd.1 hd.2 hHd]
    have hShift : ∀ (a : Nat) (xs : List (Nat × Nat)),
        xs.foldl (fun acc p => acc + p.2) a = a + xs.foldl (fun acc p => acc + p.2) 0 := by
      intro a xs
      induction xs generalizing a with
      | nil => simp
      | cons y ys iys => simp only [List.foldl_cons]; rw [iys (a + y.2), iys (0 + y.2)]; omega
    rw [hShift (0 + hd.2) tl]; omega
theorem fusedWaveStrictCbAdvantageTotal (st : RecurrentWaveState) (waves : List (Nat × Nat)) :
    (runFusedWaves st waves).totalCbs + waves.length =
    (waves.foldl (fun s p => execSeparateSnapWave s p.1 p.2) st).totalCbs := by
  have hAux : ∀ (sA sB : RecurrentWaveState) (ws : List (Nat × Nat)) (k : Nat),
      sA.totalCbs + k = sB.totalCbs ->
      (runFusedWaves sA ws).totalCbs + (k + ws.length) =
      (ws.foldl (fun s p => execSeparateSnapWave s p.1 p.2) sB).totalCbs := by
    intro sA sB ws
    induction ws generalizing sA sB with
    | nil => intro k hk; unfold runFusedWaves; simpa using hk
    | cons hd tl ih =>
      intro k hk; unfold runFusedWaves at *; simp only [List.foldl_cons, List.length_cons]
      have hStep : (execFusedInlineSnapWave sA hd.1 hd.2).totalCbs + (k + 1) =
                   (execSeparateSnapWave sB hd.1 hd.2).totalCbs := by
        unfold execFusedInlineSnapWave execSeparateSnapWave
        by_cases h : hd.2 < hd.1 <;> simp [h] <;> omega
      have hRec := ih (execFusedInlineSnapWave sA hd.1 hd.2) (execSeparateSnapWave sB hd.1 hd.2) (k + 1) hStep
      have hArith : k + (tl.length + 1) = (k + 1) + tl.length := by omega
      rw [hArith]; exact hRec
  simpa using hAux st st waves 0 (by omega)
theorem fusedWaveNeverLosesSnapValidity (st : RecurrentWaveState) (hd : Nat × Nat) (tl : List (Nat × Nat)) :
    (runFusedWaves st (hd :: tl)).snapValid = true := by
  have hStep : ∀ (s : RecurrentWaveState) (ws : List (Nat × Nat)),
      s.snapValid = true -> (runFusedWaves s ws).snapValid = true := by
    intro s ws
    induction ws generalizing s with
    | nil => intro h; exact h
    | cons x xs ih =>
      intro _; unfold runFusedWaves at *; simp only [List.foldl_cons]
      exact ih (execFusedInlineSnapWave s x.1 x.2) (fusedInlineSnapPreservesSnapPos s x.1 x.2).2
  unfold runFusedWaves; simp only [List.foldl_cons]
  exact hStep (execFusedInlineSnapWave st hd.1 hd.2) tl (fusedInlineSnapPreservesSnapPos st hd.1 hd.2).2

-- ============================================================================
-- Full-Capacity Prefill Chunk Planner (`cap = 64` vs Half-Capacity `cap = 32`)
-- ============================================================================

def prefillChunkPlanFuel : Nat -> Nat -> Nat -> List Nat
  | 0, _, _ => []
  | fuel + 1, remaining, chunkCap =>
    if chunkCap = 0 ∨ remaining = 0 then []
    else
      let take := if remaining <= chunkCap then remaining else chunkCap
      take :: prefillChunkPlanFuel fuel (remaining - take) chunkCap
def prefillChunkPlan (remaining chunkCap : Nat) : List Nat :=
  prefillChunkPlanFuel remaining remaining chunkCap
def listSum (xs : List Nat) : Nat := xs.foldl (fun a b => a + b) 0
theorem listSumCons (x : Nat) (xs : List Nat) : listSum (x :: xs) = x + listSum xs := by
  unfold listSum; simp only [List.foldl_cons]
  have h : ∀ (a : Nat) (ys : List Nat), ys.foldl (fun u v => u + v) a = a + ys.foldl (fun u v => u + v) 0 := by
    intro a ys
    induction ys generalizing a with
    | nil => simp
    | cons y rest ir => simp only [List.foldl_cons]; rw [ir (a + y), ir (0 + y)]; omega
  rw [h (0 + x) xs]; omega
theorem prefillFuelConserves (fuel remaining chunkCap : Nat) (hCap : 1 <= chunkCap) (hFuel : remaining <= fuel) :
    listSum (prefillChunkPlanFuel fuel remaining chunkCap) = remaining := by
  induction fuel generalizing remaining with
  | zero =>
    have hZ : remaining = 0 := by omega
    subst hZ; rfl
  | succ f ih =>
    unfold prefillChunkPlanFuel
    by_cases hRem : remaining = 0
    · simp [hRem, listSum]
    · have hCond : ¬ (chunkCap = 0 ∨ remaining = 0) := by omega
      simp only [hCond, ↓reduceIte]; rw [listSumCons]
      by_cases hLe : remaining <= chunkCap
      · simp only [hLe, ↓reduceIte]; rw [Nat.sub_self, ih 0 (by omega)]; omega
      · simp only [hLe, ↓reduceIte]; rw [ih (remaining - chunkCap) (by omega)]; omega
theorem prefillChunkPlanConservesTokens (remaining chunkCap : Nat) (hCap : 1 <= chunkCap) :
    listSum (prefillChunkPlan remaining chunkCap) = remaining :=
  prefillFuelConserves remaining remaining chunkCap hCap (Nat.le_refl _)
theorem prefillFuelBounded (fuel remaining chunkCap : Nat) (hCap : 1 <= chunkCap) :
    ∀ c, c ∈ prefillChunkPlanFuel fuel remaining chunkCap -> 1 <= c ∧ c <= chunkCap := by
  induction fuel generalizing remaining with
  | zero => intro c hc; simp [prefillChunkPlanFuel] at hc
  | succ f ih =>
    intro c hc; unfold prefillChunkPlanFuel at hc
    by_cases hCond : chunkCap = 0 ∨ remaining = 0
    · simp [hCond] at hc
    · simp only [hCond, ↓reduceIte] at hc
      cases hc with
      | head _ => by_cases hLe : remaining <= chunkCap <;> simp [hLe] <;> omega
      | tail _ htl => exact ih _ c htl
theorem prefillChunkPlanBounded (remaining chunkCap : Nat) (hCap : 1 <= chunkCap) :
    ∀ c, c ∈ prefillChunkPlan remaining chunkCap -> 1 <= c ∧ c <= chunkCap :=
  prefillFuelBounded remaining remaining chunkCap hCap
theorem prefillFuelLengthExact (fuel remaining chunkCap : Nat) (hCap : 1 <= chunkCap) (hFuel : remaining <= fuel) :
    (prefillChunkPlanFuel fuel remaining chunkCap).length = ceilDiv remaining chunkCap := by
  induction fuel generalizing remaining with
  | zero =>
    have hZ : remaining = 0 := by omega
    subst hZ; simp [prefillChunkPlanFuel, ceilDivZeroNum]
  | succ f ih =>
    unfold prefillChunkPlanFuel
    by_cases hRem : remaining = 0
    · simp [hRem, ceilDivZeroNum]
    · have hCond : ¬ (chunkCap = 0 ∨ remaining = 0) := by omega
      simp only [hCond, ↓reduceIte, List.length_cons]
      by_cases hLe : remaining <= chunkCap
      · simp only [hLe, ↓reduceIte]
        rw [Nat.sub_self, ih 0 (by omega), ceilDivZeroNum]; unfold ceilDiv
        have hne : chunkCap ≠ 0 := by omega
        simp only [hne, ↓reduceIte]
        have hOne : (remaining + chunkCap - 1) / chunkCap = 1 :=
          Nat.le_antisymm (Nat.le_of_lt_succ ((Nat.div_lt_iff_lt_mul (by omega)).2 (by omega)))
                          ((Nat.le_div_iff_mul_le (by omega)).2 (by omega))
        omega
      · simp only [hLe, ↓reduceIte]; rw [ih (remaining - chunkCap) (by omega)]; unfold ceilDiv
        have hne : chunkCap ≠ 0 := by omega
        simp only [hne, ↓reduceIte]
        have hEq : remaining + chunkCap - 1 = (remaining - chunkCap + chunkCap - 1) + chunkCap := by omega
        rw [hEq, Nat.add_div_right _ (by omega)]
theorem prefillChunkPlanLengthExact (remaining chunkCap : Nat) (hCap : 1 <= chunkCap) :
    (prefillChunkPlan remaining chunkCap).length = ceilDiv remaining chunkCap :=
  prefillFuelLengthExact remaining remaining chunkCap hCap (Nat.le_refl _)
theorem fullCapacityPrefillNeverMoreWaves (n : Nat) : ceilDiv n 64 <= ceilDiv n 32 :=
  ceilDivAntitoneRight n 32 64 (by omega) (by omega)
theorem fullCapacityPrefillStrictlyFewerWaves (n : Nat) (hGt : 33 <= n) (hLe : n <= 64) :
    ceilDiv n 64 = 1 ∧ ceilDiv n 32 = 2 := by unfold ceilDiv; simp; omega
theorem prefillFiveTurnPlansAndWaveReduction :
    prefillChunkPlan 151 64 = [64, 64, 23] ∧ prefillChunkPlan 79 64 = [64, 15] ∧
    prefillChunkPlan 56 64 = [56] ∧ prefillChunkPlan 44 64 = [44] ∧
    prefillChunkPlan 135 64 = [64, 64, 7] ∧
    (prefillChunkPlan 151 64).length + (prefillChunkPlan 79 64).length +
    (prefillChunkPlan 56 64).length + (prefillChunkPlan 44 64).length +
    (prefillChunkPlan 135 64).length = 10 ∧
    (prefillChunkPlan 151 32).length + (prefillChunkPlan 79 32).length +
    (prefillChunkPlan 56 32).length + (prefillChunkPlan 44 32).length +
    (prefillChunkPlan 135 32).length = 17 := ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩
theorem fullCapacityPrefillConservesAndValid (n : Nat) :
    listSum (prefillChunkPlan n 64) = n ∧
    (∀ c, c ∈ prefillChunkPlan n 64 -> 1 <= c ∧ c <= 64) ∧
    (prefillChunkPlan n 64).length <= ceilDiv n 32 := by
  refine ⟨prefillChunkPlanConservesTokens n 64 (by omega),
          prefillChunkPlanBounded n 64 (by omega), ?_⟩
  rw [prefillChunkPlanLengthExact n 64 (by omega)]; exact fullCapacityPrefillNeverMoreWaves n

-- ============================================================================
-- Single-Authority Shared Encoder Binding, Revision Fence & Atomic Close
-- ============================================================================

structure SharedCompilerState where
  encoderId : Nat
  bound : Bool
  libRev : Nat
  tapeRev : Nat
  policyRev : Nat
  compiledClasses : Nat
  maxClasses : Nat
  closed : Bool
  deriving Repr, DecidableEq
def compilerInit : SharedCompilerState :=
  { encoderId := 0, bound := false, libRev := 0, tapeRev := 0, policyRev := 0,
    compiledClasses := 0, maxClasses := 7, closed := false }
def compilerInvariant (s : SharedCompilerState) : Prop :=
  s.maxClasses = 7 ∧ s.compiledClasses <= s.maxClasses ∧
  (s.bound = false -> s.encoderId = 0 ∧ s.compiledClasses = 0) ∧
  (s.bound = true -> 1 <= s.encoderId)
def bindSharedEncoder (s : SharedCompilerState) (candId : Nat) : SharedCompilerState :=
  if s.closed ∨ s.bound ∨ candId = 0 then s else { s with encoderId := candId, bound := true }
def compileBatchClass (s : SharedCompilerState) (batch : Nat) (isMiss : Bool) : SharedCompilerState :=
  if s.closed ∨ s.bound = false ∨ batch = 0 ∨ batch > maxHardwareBatch then s
  else if isMiss = true ∧ s.compiledClasses < s.maxClasses then
    { s with compiledClasses := s.compiledClasses + 1 }
  else s
def invalidatePolicyRev (s : SharedCompilerState) : SharedCompilerState :=
  if s.closed then s else { s with policyRev := s.policyRev + 1, tapeRev := s.tapeRev + 1, compiledClasses := 0 }
def invalidateLibraryRev (s : SharedCompilerState) : SharedCompilerState :=
  if s.closed then s else { s with libRev := s.libRev + 1, tapeRev := s.tapeRev + 1, compiledClasses := 0 }
def closeCompiler (s : SharedCompilerState) : SharedCompilerState := { s with closed := true }
theorem compilerInitSatisfiesInv : compilerInvariant compilerInit := by
  unfold compilerInvariant compilerInit; simp
theorem bindSharedEncoderPreservesInv (s : SharedCompilerState) (candId : Nat)
    (hInv : compilerInvariant s) : compilerInvariant (bindSharedEncoder s candId) := by
  unfold bindSharedEncoder compilerInvariant at *
  by_cases hCond : s.closed = true ∨ s.bound = true ∨ candId = 0
  · simp [hCond]; exact hInv
  · simp only [hCond, ↓reduceIte]; rcases hInv with ⟨hm, hc, _, _⟩
    refine ⟨hm, hc, by simp, ?_⟩; intro _; omega
theorem bindSharedEncoderSingleAuthority (s : SharedCompilerState) (idOne idTwo : Nat) (hOne : 1 <= idOne) :
    (bindSharedEncoder (bindSharedEncoder s idOne) idTwo).encoderId =
    (bindSharedEncoder s idOne).encoderId := by
  unfold bindSharedEncoder
  have hNe : idOne ≠ 0 := by omega
  by_cases h1 : s.closed = true ∨ s.bound = true ∨ idOne = 0
  · simp only [h1, ↓reduceIte]
    rcases h1 with hcl | hb | hz
    · simp [hcl]
    · simp [hb]
    · exact absurd hz hNe
  · simp [h1]
theorem bindSharedEncoderWaitFreeAfterBind (s : SharedCompilerState) (idNew : Nat) (hBound : s.bound = true) :
    bindSharedEncoder s idNew = s := by unfold bindSharedEncoder; simp [hBound]
theorem compileBatchClassPreservesInv (s : SharedCompilerState) (batch : Nat) (isMiss : Bool)
    (hInv : compilerInvariant s) : compilerInvariant (compileBatchClass s batch isMiss) := by
  unfold compileBatchClass compilerInvariant at *
  by_cases hOpen : s.closed = true ∨ s.bound = false ∨ batch = 0 ∨ batch > maxHardwareBatch
  · simp [hOpen]; exact hInv
  · simp only [hOpen, ↓reduceIte]
    by_cases hMiss : isMiss = true ∧ s.compiledClasses < s.maxClasses
    · simp [hMiss]; rcases hInv with ⟨hm, _, _, hb⟩
      have hbt : s.bound = true := by
        cases h : s.bound
        · simp [h] at hOpen
        · rfl
      exact ⟨hm, by omega, by simp [hbt], hb⟩
    · simp [hMiss]; exact hInv
theorem invalidatePolicyRevPreservesInv (s : SharedCompilerState) (hInv : compilerInvariant s) :
    compilerInvariant (invalidatePolicyRev s) := by
  unfold invalidatePolicyRev compilerInvariant at *
  cases h : s.closed
  · rcases hInv with ⟨hm, _, hnb, hb⟩; simp; exact ⟨hm, fun hf => (hnb hf).1, hb⟩
  · simp; exact hInv
theorem invalidateLibraryRevPreservesInv (s : SharedCompilerState) (hInv : compilerInvariant s) :
    compilerInvariant (invalidateLibraryRev s) := by
  unfold invalidateLibraryRev compilerInvariant at *
  cases h : s.closed
  · rcases hInv with ⟨hm, _, hnb, hb⟩; simp; exact ⟨hm, fun hf => (hnb hf).1, hb⟩
  · simp; exact hInv
theorem invalidateRevisionsMonotone (s : SharedCompilerState) (hOpen : s.closed = false) :
    s.policyRev < (invalidatePolicyRev s).policyRev ∧ s.tapeRev < (invalidatePolicyRev s).tapeRev ∧
    s.libRev < (invalidateLibraryRev s).libRev ∧ s.tapeRev < (invalidateLibraryRev s).tapeRev := by
  unfold invalidatePolicyRev invalidateLibraryRev; simp [hOpen]
theorem closeCompilerPreservesInv (s : SharedCompilerState) (hInv : compilerInvariant s) :
    compilerInvariant (closeCompiler s) := hInv
theorem closeCompilerIdempotent (s : SharedCompilerState) :
    closeCompiler (closeCompiler s) = closeCompiler s := rfl
theorem closedBlocksAllTransitions (s : SharedCompilerState) (cid batch : Nat) (isMiss : Bool)
    (hClosed : s.closed = true) :
    bindSharedEncoder s cid = s ∧ compileBatchClass s batch isMiss = s ∧
    invalidatePolicyRev s = s ∧ invalidateLibraryRev s = s := by
  unfold bindSharedEncoder compileBatchClass invalidatePolicyRev invalidateLibraryRev
  simp [hClosed]
theorem compiledClassesBoundedSeven (s : SharedCompilerState) (hInv : compilerInvariant s) :
    s.compiledClasses <= 7 := by rcases hInv with ⟨hm, hc, _, _⟩; omega
theorem compilerCompileHitZeroGrowth (s : SharedCompilerState) (batch : Nat) :
    (compileBatchClass s batch false).compiledClasses = s.compiledClasses := by
  unfold compileBatchClass
  by_cases h : s.closed = true ∨ s.bound = false ∨ batch = 0 ∨ batch > maxHardwareBatch <;> simp [h]
theorem compilerInvalClearsClasses (s : SharedCompilerState) (hOpen : s.closed = false) :
    (invalidatePolicyRev s).compiledClasses = 0 ∧ (invalidateLibraryRev s).compiledClasses = 0 := by
  unfold invalidatePolicyRev invalidateLibraryRev; simp [hOpen]
theorem compilerRebindAfterCloseBlocked (s : SharedCompilerState) (cid : Nat) :
    (bindSharedEncoder (closeCompiler s) cid).encoderId = s.encoderId := by
  unfold bindSharedEncoder closeCompiler; simp
theorem compilerBindThenCompileValid (cid batch : Nat) (hCid : 1 <= cid)
    (hB : 1 <= batch) (hLe : batch <= 64) :
    let sOne := bindSharedEncoder compilerInit cid
    let sTwo := compileBatchClass sOne batch true
    compilerInvariant sTwo ∧ sTwo.encoderId = cid ∧ sTwo.compiledClasses = 1 := by
  have hInv1 := bindSharedEncoderPreservesInv compilerInit cid compilerInitSatisfiesInv
  have hInv2 := compileBatchClassPreservesInv (bindSharedEncoder compilerInit cid) batch true hInv1
  have hNeC : cid ≠ 0 := by omega
  have hNeB : batch ≠ 0 := by omega
  have hNotGt : ¬ (batch > 64) := by omega
  refine ⟨hInv2, ?_, ?_⟩ <;>
    (unfold bindSharedEncoder compileBatchClass compilerInit maxHardwareBatch; simp [hNeC, hNeB, hNotGt])

-- ============================================================================
-- Immutable Profile Physics Snapshot & Monotonic Tile-Class Dominance
-- ============================================================================

structure ProfilePhysics where
  coreSramBytes : Nat
  maxLiveMmaTiles : Nat
  computeUnits : Nat
  minTgsPerCore : Nat
  memRateGbps : Nat
  cacheRateGbps : Nat
  mmaTflopsTenths : Nat
  simdTflopsTenths : Nat
  stageOverheadUs : Nat
  overlapPct : Nat
  deriving Repr, DecidableEq
def snapshotProfile (p : ProfilePhysics) : ProfilePhysics :=
  { coreSramBytes := p.coreSramBytes, maxLiveMmaTiles := p.maxLiveMmaTiles,
    computeUnits := p.computeUnits, minTgsPerCore := p.minTgsPerCore,
    memRateGbps := p.memRateGbps, cacheRateGbps := p.cacheRateGbps,
    mmaTflopsTenths := p.mmaTflopsTenths, simdTflopsTenths := p.simdTflopsTenths,
    stageOverheadUs := p.stageOverheadUs, overlapPct := p.overlapPct }
theorem snapshotProfileExact (p : ProfilePhysics) : snapshotProfile p = p := by cases p; rfl
theorem snapshotProfilePreservesScore (p : ProfilePhysics) (f : ProfilePhysics -> Nat) :
    f (snapshotProfile p) = f p := by rw [snapshotProfileExact]
inductive QuantTileWinner where
  | zeroShiftOne | zeroShiftTwo | zeroShiftFour | coalescedMmaEight
  | coalescedMmaSixteen | compactMmaThirtyTwo | compactMmaSixtyFour
  deriving Repr, DecidableEq
def canonicalQuantTileForBatch (batch : Nat) : QuantTileWinner :=
  match dyadicBatchClass batch with
  | 1 => QuantTileWinner.zeroShiftOne
  | 2 => QuantTileWinner.zeroShiftTwo
  | 4 => QuantTileWinner.zeroShiftFour
  | 8 => QuantTileWinner.coalescedMmaEight
  | 16 => QuantTileWinner.coalescedMmaSixteen
  | 32 => QuantTileWinner.compactMmaThirtyTwo
  | _ => QuantTileWinner.compactMmaSixtyFour
theorem canonicalQuantTileUniformInClass (a b : Nat) (hSame : dyadicBatchClass a = dyadicBatchClass b) :
    canonicalQuantTileForBatch a = canonicalQuantTileForBatch b := by
  unfold canonicalQuantTileForBatch; rw [hSame]
theorem canonicalQuantTileFiveToEightUniform (batch : Nat) (hLo : 5 <= batch) (hHi : batch <= 8) :
    canonicalQuantTileForBatch batch = QuantTileWinner.coalescedMmaEight := by
  have hCls : dyadicBatchClass batch = 8 := by
    rcases dyadicBatchClassCases batch with
      ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
  unfold canonicalQuantTileForBatch; rw [hCls]; rfl
theorem canonicalQuantTileNineToSixteenUniform (batch : Nat) (hLo : 9 <= batch) (hHi : batch <= 16) :
    canonicalQuantTileForBatch batch = QuantTileWinner.coalescedMmaSixteen := by
  have hCls : dyadicBatchClass batch = 16 := by
    rcases dyadicBatchClassCases batch with
      ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
  unfold canonicalQuantTileForBatch; rw [hCls]; rfl
theorem canonicalQuantTileSeventeenToThirtyTwoUniform (batch : Nat) (hLo : 17 <= batch) (hHi : batch <= 32) :
    canonicalQuantTileForBatch batch = QuantTileWinner.compactMmaThirtyTwo := by
  have hCls : dyadicBatchClass batch = 32 := by
    rcases dyadicBatchClassCases batch with
      ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
  unfold canonicalQuantTileForBatch; rw [hCls]; rfl
theorem canonicalQuantTileThirtyThreeToSixtyFourUniform (batch : Nat) (hLo : 33 <= batch) (hHi : batch <= 64) :
    canonicalQuantTileForBatch batch = QuantTileWinner.compactMmaSixtyFour := by
  have hCls : dyadicBatchClass batch = 64 := by
    rcases dyadicBatchClassCases batch with
      ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, _, h⟩ | ⟨_, h⟩ <;> omega
  unfold canonicalQuantTileForBatch; rw [hCls]; rfl
theorem unifiedWaveCompilerMasterSafety
    (s : SharedCompilerState) (st : RecurrentWaveState)
    (base : Nat -> Nat) (sites : List PatchSite)
    (batch nAcc pInit bInit pCur nPrompt : Nat)
    (hInv : compilerInvariant s) (hLe : nAcc <= batch) :
    compilerInvariant (compileBatchClass s batch true) ∧
    (execFusedInlineSnapWave st batch nAcc).livePos = st.livePos + nAcc ∧
    (execFusedInlineSnapWave st batch nAcc).totalCbs + 1 = (execSeparateSnapWave st batch nAcc).totalCbs ∧
    applyPatchList (applyPatchList base sites pInit bInit) sites pCur batch =
      applyPatchList base sites pCur batch ∧
    listSum (prefillChunkPlan nPrompt 64) = nPrompt ∧
    isDyadicClass (dyadicBatchClass batch) :=
  ⟨compileBatchClassPreservesInv s batch true hInv,
   fusedInlineSnapExactPos st batch nAcc hLe,
   fusedInlineSnapSavesOneCbAlways st batch nAcc,
   applyPatchListFreshMatchesReused base sites pInit bInit pCur batch,
   prefillChunkPlanConservesTokens nPrompt 64 (by omega),
   dyadicBatchClassMember batch⟩

end KontinuumUnifiedWaveCompiler
