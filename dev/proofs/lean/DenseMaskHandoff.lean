-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MaskShardPublication

namespace Kontinuum.DenseMaskHandoff
open StructuredBatch StructuredBatch.Greedy

abbrev Word := BitVec 64
def stride (v : Nat) := (v+63)/64

theorem all_row_bases (n v b : Nat) (row : b < n)
    (wordLimit : (n-1)*stride v < 2^32) (scoreLimit : (n-1)*v < 2^32) :
    b*stride v < 2^32 ∧ b*v < 2^32 := by
  have h : b ≤ n-1 := by omega
  exact ⟨Nat.lt_of_le_of_lt (Nat.mul_le_mul_right _ h) wordLimit,
    Nat.lt_of_le_of_lt (Nat.mul_le_mul_right _ h) scoreLimit⟩

/-- LSB-first native words. Bits above the vocabulary end are unobserved. -/
def packWord (bit : Nat → Bool) (w : Nat) : Word :=
  (BitVec.ofBoolListLE (List.ofFn (fun i : Fin 64 => bit (w*64+i)))).cast (by simp)

theorem word_bit (bit : Nat → Bool) (t : Nat) :
    (packWord bit (t/64)).getLsbD (t%64) = bit t := by
  have small := Nat.mod_lt t (by decide : 0 < 64)
  simp only [packWord,BitVec.getLsbD_cast,BitVec.getLsbD_ofBoolListLE,List.getD_eq_getElem?_getD,
    List.getElem?_ofFn,dite_eq_left small,Option.getD_some,Nat.div_add_mod']

abbrev Heap := Nat → Nat → Word  -- physical resource, then word offset

/-- The live part of a row-major memcpy into a dedicated storageModeShared
    resource. The source is the table frozen by batch_push, in physical order. -/
def stage (old : Heap) (slot n w : Nat) (table : Nat → K) (src : K → Nat → Word) : Heap :=
  fun s a => if s = slot ∧ a < n*w then src (table (a/w)) (a%w) else old s a

/-- The native MSL computes the row base using unsigned 32-bit multiplication
    before pointer addition. The word-within-row offset is a separate add. -/
def deviceBit (mem : Heap) (slot b w t : Nat) : Bool :=
  (mem slot ((b*w)%2^32 + t/64)).getLsbD (t%64)

theorem staged_word (old : Heap) (table : Nat → K) (src : K → Nat → Word)
    (slot n w b j : Nat) (row : b < n) (inside : j < w) :
    stage old slot n w table src slot (b*w+j) = src (table b) j := by
  have bound := Nat.mul_le_mul_right w (Nat.succ_le_of_lt row)
  have extent : b*w+j < n*w := by rw [Nat.succ_mul] at bound; omega
  have pos := Nat.zero_lt_of_lt inside
  rw [stage,ite_eq_left ⟨rfl,extent⟩]
  simp [Nat.mul_comm b w,Nat.mul_add_div pos,Nat.div_eq_of_lt inside,Nat.mod_eq_of_lt inside]

/-- Arbitrary CPU writes to any currently free buffer. Resource identity,
    including nonaliasing of the two physical slots, is a provider obligation. -/
structure CpuWrite where
  resource : Nat
  offset : Nat
  value : Word

def whileHeld (held : Nat) (mem : Heap) : List CpuWrite → Heap
  | [] => mem
  | e :: es => whileHeld held
      (if e.resource = held then mem else
        fun s a => if s = e.resource ∧ a = e.offset then e.value else mem s a) es

theorem held_read (held : Nat) (mem : Heap) (es : List CpuWrite) (a : Nat) :
    whileHeld held mem es held a = mem held a := by
  induction es generalizing mem with
  | nil => rfl
  | cons e es ih =>
    rw [whileHeld,ih]
    by_cases h : e.resource = held <;> simp [h,Ne.symm]

theorem committed_bit (old : Heap) (table : Nat → K) (bit : K → Nat → Bool)
    (slot n v b t : Nat) (row : b < n) (valid : t < v)
    (baseFits : b*stride v < 2^32) (writes : List CpuWrite) :
    deviceBit (whileHeld slot (stage old slot n (stride v) table
      (fun k => packWord (bit k))) writes) slot b (stride v) t = bit (table b) t := by
  have inside : t/64 < stride v := by unfold stride; omega
  simp only [deviceBit,held_read,Nat.mod_eq_of_lt baseFits,staged_word _ _ _ _ _ _ _ _ row inside,word_bit]

/-- The Metal provider supplies visibility of the *precommit* contents of
    the bound byte range, and an enabled has_mask flag. Acquire alone gives
    neither. The rank function is that row's qualified dense score order. -/
theorem device_winner (old observed : Heap) (table : Nat → K) (bit : K → Nat → Bool)
    (slot n v b : Nat) (row : b < n) (baseFits : b*stride v < 2^32)
    (writes : List CpuWrite) (hasMask : Bool) (enabled : hasMask = true) (rank : Nat → Nat)
    (reference : Nat → Bool) (acquired : ∀ t, t < v → bit (table b) t = reference t)
    (visible : ∀ a, a < n*stride v → observed slot a =
      whileHeld slot (stage old slot n (stride v) table (fun k => packWord (bit k))) writes slot a) :
    selected v (maximum ((laneGroups (· % 256) (List.range v) 256).map
      (laneMax v (fun t => !hasMask || deviceBit observed slot b (stride v) t) rank))) =
    selected v (laneMax v reference rank (List.range v)) := by
  rw [merge_groups]
  have eq : offer v (fun t => !hasMask || deviceBit observed slot b (stride v) t) rank =
      offer v reference rank := by
    funext t
    by_cases valid : t < v
    · have inside : t/64 < stride v := by unfold stride; omega
      have bound := Nat.mul_le_mul_right (stride v) (Nat.succ_le_of_lt row)
      rw [Nat.succ_mul] at bound
      have extent : (b*stride v)%2^32+t/64 < n*stride v := by rw [Nat.mod_eq_of_lt baseFits]; omega
      have same := congrArg (fun w : Word => w.getLsbD (t%64)) (visible _ extent)
      have bitEq : deviceBit observed slot b (stride v) t = bit (table b) t :=
        same.trans (committed_bit old table bit slot n v b t row valid baseFits writes)
      simp [offer,enabled,bitEq,acquired t valid]
    · simp [offer,valid]
  unfold laneMax
  rw [eq,reorder ((metal_covers (List.range v)).map _)]

open TokenPieceMask MaskShardPublication

/-- Discharges the acquired-row premise of device_winner for every token
    by reading the original shard image. Host word materialization uses
    packWord, whose bit representation is established by word_bit. -/
theorem from_publication [DecidableEq K] (key : K) (table : Nat → K) (b : Nat)
    (original : table b = key)
    (ok : TokenizerByteView.qualify current source img = true) (grammar : Snapshot P C)
    (width workers : Nat) (pos : 0 < width) (room : source.length ≤ workers*width*64)
    (nonempty : 0 < workers) (order : List Nat) (bounded : ∀ i ∈ order, i < workers)
    (storage : Nat → List (Nat × C)) (payload : List (List (Nat × C)))
    (bits : K → Nat → Bool) (host : ∀ id, bits key id = readBit payload (ownerOf width id) id) :
    let s := TokenizerByteView.snapshot img grammar
    let part := fun i => (visit s s.start (index s source.length width i)).2
    let flags := word (releases part order)
    let ref := {grammar with bytes := fun id => TokenizerByteView.content (source[id]?.bind TokenizerByteView.expected)}
    flags = 2^workers-1 →
    (∀ i p, visible i (releases part order) = some p → storage i = p) →
    readRow key key workers flags storage = some (key,payload) →
    ∀ t, t < source.length → bits (table b) t = (successor ref t).isSome := by
  intro s part flags ref full memory adopted t valid
  rw [original,host]
  have h := acquired_mask_bit key ok grammar width workers t valid pos room nonempty order bounded storage full memory
  rw [adopted] at h
  exact Option.some.inj h

#print axioms from_publication
#print axioms device_winner
end Kontinuum.DenseMaskHandoff
