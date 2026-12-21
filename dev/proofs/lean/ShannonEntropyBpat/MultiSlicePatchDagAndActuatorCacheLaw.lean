/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Pillar 3:
    1. Generalized Multi-Slice Disjoint-Region Hazard Algebra (`all` vs slice tag `Nat`)
    2. Disjoint Per-Layer Ground Scratch Allocation & Non-Overlap Law
    3. Exact Dynamic Patch-Offset Remapping under Concurrent DAG Compilation
    4. 1-CB Fused Concurrent Ground + Barrier + Diffusion Remapping & Happens-Before Law
    5. Blind Metal Actuator Encoder State-Shadow Cache Equivalence (0 Policy Bits,
       strict `setBytes` slot invalidation & encoder-boundary reset)
-/

namespace ShannonEntropyBpat.MultiSlicePatchDagAndActuatorCacheLaw

/-- Generalized region tag: `all` covers the whole buffer; `slice k` covers disjoint sub-slice `k`
    (subsuming 3-value `cold = slice 0`, `hot = slice 1`, and per-layer `slice l`). -/
inductive SliceRegion where
  | all : SliceRegion
  | slice : Nat -> SliceRegion
  deriving DecidableEq, Repr

/-- Exact multi-slice conflict predicate: `all` conflicts with everything;
    two slices conflict iff they have the same slice ID. -/
def sliceConflict (r1 r2 : SliceRegion) : Bool :=
  match r1, r2 with
  | .all, _ => true
  | _, .all => true
  | .slice a, .slice b => a == b

theorem sliceConflict_refl (r : SliceRegion) : sliceConflict r r = true := by
  cases r with
  | all => rfl
  | slice a => simp [sliceConflict]

theorem sliceConflict_symm (r1 r2 : SliceRegion) :
    sliceConflict r1 r2 = sliceConflict r2 r1 := by
  cases r1 <;> cases r2 <;> simp [sliceConflict, beq_comm]

theorem distinct_slices_disjoint (a b : Nat) (hNe : a ≠ b) :
    sliceConflict (.slice a) (.slice b) = false := by
  simp [sliceConflict, hNe]

theorem all_conflicts_any (r : SliceRegion) :
    sliceConflict .all r = true ∧ sliceConflict r .all = true := by
  cases r <;> simp [sliceConflict]

/-- Access descriptor: `(bufferHandle, region)`. -/
structure SliceAccess where
  buf : Nat
  reg : SliceRegion
  deriving DecidableEq, Repr

def accessConflict (a b : SliceAccess) : Bool :=
  (a.buf == b.buf) && sliceConflict a.reg b.reg

theorem same_buf_distinct_layer_slices_conflict_free (buf l1 l2 : Nat) (hNe : l1 ≠ l2) :
    accessConflict ⟨buf, .slice l1⟩ ⟨buf, .slice l2⟩ = false := by
  simp [accessConflict, sliceConflict, hNe]

/-- Section 2: Per-layer ground scratch slice allocation bounds & pairwise disjointness. -/
def groundLayerOffset (layerIdx stride : Nat) : Nat :=
  layerIdx * stride

def groundTotalBytes (nLayers stride : Nat) : Nat :=
  nLayers * stride

theorem ground_layer_slice_in_bounds
    (l nLayers stride useBytes : Nat)
    (hL : l < nLayers) (hUse : useBytes ≤ stride) :
    groundLayerOffset l stride + useBytes ≤ groundTotalBytes nLayers stride := by
  unfold groundLayerOffset groundTotalBytes
  have hStep : (l + 1) * stride ≤ nLayers * stride := Nat.mul_le_mul_right stride hL
  have hExp : (l + 1) * stride = l * stride + stride := by
    rw [Nat.add_mul, Nat.one_mul]
  omega

theorem ground_layer_slices_disjoint
    (l1 l2 stride useBytes : Nat)
    (hLt : l1 < l2) (hUse : useBytes ≤ stride) :
    groundLayerOffset l1 stride + useBytes ≤ groundLayerOffset l2 stride := by
  unfold groundLayerOffset
  have hStep : (l1 + 1) * stride ≤ l2 * stride := Nat.mul_le_mul_right stride hLt
  have hExp : (l1 + 1) * stride = l1 * stride + stride := by
    rw [Nat.add_mul, Nat.one_mul]
  omega

/-- Section 3: Exact 256-byte POD record patch-offset remapping under DAG compilation. -/
def dispBytes : Nat := 256

def patchRecIdx (off : Nat) : Nat := off / dispBytes
def patchFieldRel (off : Nat) : Nat := off % dispBytes

def remapPatchOff (newRecPos : Nat -> Nat) (off : Nat) : Nat :=
  newRecPos (patchRecIdx off) * dispBytes + patchFieldRel off

theorem remapPatchOff_preserves_field_alignment
    (newRecPos : Nat -> Nat) (off : Nat) :
    remapPatchOff newRecPos off % dispBytes = off % dispBytes := by
  unfold remapPatchOff patchFieldRel dispBytes
  have hMod : (newRecPos (patchRecIdx off) * 256 + off % 256) % 256 = (off % 256) % 256 := by
    rw [Nat.mul_comm, Nat.mul_add_mod]
  rw [hMod, Nat.mod_mod]

theorem remapPatchOff_lands_on_new_record
    (newRecPos : Nat -> Nat) (off : Nat) :
    remapPatchOff newRecPos off / dispBytes = newRecPos (patchRecIdx off) := by
  unfold remapPatchOff patchFieldRel dispBytes
  have hLt : off % 256 < 256 := Nat.mod_lt off (by decide)
  rw [Nat.mul_comm, Nat.mul_add_div (by decide)]
  have hZero : (off % 256) / 256 = 0 := Nat.div_eq_of_lt hLt
  omega

theorem remapPatchOff_u32_in_bounds
    (newRecPos : Nat -> Nat) (off outRecs : Nat)
    (hPos : newRecPos (patchRecIdx off) < outRecs)
    (hField : patchFieldRel off + 4 ≤ dispBytes) :
    remapPatchOff newRecPos off + 4 ≤ outRecs * dispBytes := by
  unfold remapPatchOff dispBytes at *
  have hStep : (newRecPos (patchRecIdx off) + 1) * 256 ≤ outRecs * 256 :=
    Nat.mul_le_mul_right 256 hPos
  have hExp : (newRecPos (patchRecIdx off) + 1) * 256 = newRecPos (patchRecIdx off) * 256 + 256 := by
    rw [Nat.add_mul, Nat.one_mul]
  omega

/-- Section 4: 1-CB Fused Concurrent Ground + Barrier + Diffusion offset shift & ordering. -/
def fusedDiffRecOffset (groundNd : Nat) : Nat := groundNd + 1

def shiftFusedDiffPatchOff (groundNd off : Nat) : Nat :=
  off + fusedDiffRecOffset groundNd * dispBytes

theorem fused_diff_patch_preserves_alignment (groundNd off : Nat) :
    shiftFusedDiffPatchOff groundNd off % dispBytes = off % dispBytes := by
  unfold shiftFusedDiffPatchOff fusedDiffRecOffset dispBytes
  rw [Nat.add_comm, Nat.mul_comm, Nat.mul_add_mod]

theorem fused_diff_patch_strictly_after_barrier
    (groundNd off : Nat) :
    groundNd < shiftFusedDiffPatchOff groundNd off / dispBytes := by
  unfold shiftFusedDiffPatchOff fusedDiffRecOffset dispBytes
  rw [Nat.add_comm, Nat.mul_comm, Nat.mul_add_div (by decide)]
  omega

theorem fused_ground_and_diff_u32_in_bounds
    (groundNd diffNd off : Nat)
    (hIn : off + 4 ≤ diffNd * dispBytes) :
    shiftFusedDiffPatchOff groundNd off + 4 ≤ (groundNd + 1 + diffNd) * dispBytes := by
  unfold shiftFusedDiffPatchOff fusedDiffRecOffset dispBytes at *
  have hExp : (groundNd + 1 + diffNd) * 256 = (groundNd + 1) * 256 + diffNd * 256 :=
    Nat.add_mul (groundNd + 1) diffNd 256
  omega

/-- Section 5: Blind Metal Actuator State-Shadow Cache Equivalence (`policy_bits == 0`).
    Models hardware encoder state as `(pso, slot -> SlotBinding)` where each slot holds either
    `unbound`, `buf(handle, off)`, or `bytes(tag)`. -/
inductive SlotBinding where
  | unbound : SlotBinding
  | buf : Nat -> Nat -> SlotBinding
  | bytes : Nat -> SlotBinding
  deriving DecidableEq, Repr

structure EncoderHwState where
  pso : Option Nat
  slots : Nat -> SlotBinding

/-- Shadow cache stores `lastPso` and optional `(handle, off)` per slot (never caches `bytes`). -/
structure ShadowCache where
  lastPso : Option Nat
  bufCache : Nat -> Option (Nat × Nat)

def shadowValid (hw : EncoderHwState) (sc : ShadowCache) : Prop :=
  sc.lastPso = hw.pso ∧
  (∀ s h o, sc.bufCache s = some (h, o) -> hw.slots s = .buf h o)

def freshHw : EncoderHwState := ⟨none, fun _ => .unbound⟩
def freshShadow : ShadowCache := ⟨none, fun _ => none⟩

theorem fresh_shadow_valid : shadowValid freshHw freshShadow := by
  constructor
  · rfl
  · intro s h o hSome
    cases hSome

/-- Direct (uncached) encoder operations. -/
def hwSetPso (hw : EncoderHwState) (p : Nat) : EncoderHwState :=
  { hw with pso := some p }

def hwSetBuf (hw : EncoderHwState) (s h o : Nat) : EncoderHwState :=
  { hw with slots := fun i => if i = s then .buf h o else hw.slots i }

def hwSetBytes (hw : EncoderHwState) (s tag : Nat) : EncoderHwState :=
  { hw with slots := fun i => if i = s then .bytes tag else hw.slots i }

/-- Cached (state-coalesced) encoder operations. -/
def cachedSetPso (hw : EncoderHwState) (sc : ShadowCache) (p : Nat) :
    EncoderHwState × ShadowCache :=
  if sc.lastPso = some p then
    (hw, sc)
  else
    (hwSetPso hw p, { sc with lastPso := some p })

def cachedSetBuf (hw : EncoderHwState) (sc : ShadowCache) (s h o : Nat) :
    EncoderHwState × ShadowCache :=
  if sc.bufCache s = some (h, o) then
    (hw, sc)
  else
    (hwSetBuf hw s h o,
     { sc with bufCache := fun i => if i = s then some (h, o) else sc.bufCache i })

def cachedSetBytes (hw : EncoderHwState) (sc : ShadowCache) (s tag : Nat) :
    EncoderHwState × ShadowCache :=
  (hwSetBytes hw s tag,
   { sc with bufCache := fun i => if i = s then none else sc.bufCache i })

theorem cachedSetPso_exact_and_valid
    (hw : EncoderHwState) (sc : ShadowCache) (p : Nat)
    (hV : shadowValid hw sc) :
    let res := cachedSetPso hw sc p
    res.1 = hwSetPso hw p ∧ shadowValid res.1 res.2 := by
  rcases hV with ⟨hPso, hBuf⟩
  unfold cachedSetPso
  split
  · rename_i hHit
    have hEq : hw.pso = some p := by rw [← hPso, hHit]
    constructor
    · cases hw with
      | mk pso slots =>
        simp [hwSetPso] at hEq ⊢
        exact hEq.symm
    · exact ⟨hPso, hBuf⟩
  · constructor
    · rfl
    · exact ⟨rfl, hBuf⟩

theorem cachedSetBuf_exact_and_valid
    (hw : EncoderHwState) (sc : ShadowCache) (s h o : Nat)
    (hV : shadowValid hw sc) :
    let res := cachedSetBuf hw sc s h o
    res.1 = hwSetBuf hw s h o ∧ shadowValid res.1 res.2 := by
  rcases hV with ⟨hPso, hBuf⟩
  unfold cachedSetBuf
  split
  · rename_i hHit
    have hSlot : hw.slots s = .buf h o := hBuf s h o hHit
    constructor
    · cases hw with
      | mk pso slots =>
        simp only [hwSetBuf, EncoderHwState.mk.injEq, true_and]
        funext i
        by_cases hi : i = s
        · subst hi; simp [hSlot]
        · simp [hi]
    · exact ⟨hPso, hBuf⟩
  · constructor
    · rfl
    · constructor
      · exact hPso
      · intro i h' o' hSome
        by_cases hi : i = s
        · subst hi
          simp only [↓reduceIte, Option.some.injEq, Prod.mk.injEq] at hSome
          rcases hSome with ⟨rfl, rfl⟩
          simp [hwSetBuf]
        · simp only [hi, ↓reduceIte] at hSome
          simp [hwSetBuf, hi, hBuf i h' o' hSome]

theorem cachedSetBytes_exact_and_valid
    (hw : EncoderHwState) (sc : ShadowCache) (s tag : Nat)
    (hV : shadowValid hw sc) :
    let res := cachedSetBytes hw sc s tag
    res.1 = hwSetBytes hw s tag ∧ shadowValid res.1 res.2 := by
  rcases hV with ⟨hPso, hBuf⟩
  unfold cachedSetBytes
  constructor
  · rfl
  · constructor
    · exact hPso
    · intro i h' o' hSome
      by_cases hi : i = s
      · subst hi
        simp at hSome
      · simp only [hi, ↓reduceIte] at hSome
        simp [hwSetBytes, hi, hBuf i h' o' hSome]

end ShannonEntropyBpat.MultiSlicePatchDagAndActuatorCacheLaw
