-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import HybridCheckpoint

namespace Kontinuum.PackedRecovery
open HybridCheckpoint
open RopeScatter (Word Memory Write)

structure Row (I : Type) where
  owner : Nat   -- the full immutable row/branch incarnation interned at issue
  input : I

/-- SSA operand identities include their definition/version. The backend
    qualifies only the live operands and the arithmetic used at this step. -/
structure Entry (I K H D : Type) where
  key : Image K H → I → K
  regs : Image K H → I → Nat → D
  cellPort : Nat
  recordPort : Nat
  update : H → D → H

structure Qualified (e : Entry I K H D) (law : Law I K H D) : Prop where
  tap : e.recordPort = e.cellPort
  key : ∀ s i, e.key s i = (law.project s i).1
  operand : ∀ s i, e.regs s i e.cellPort = (law.project s i).2
  update : ∀ h d, e.update h d = law.update h d

variable {I K H D : Type} {e : Entry I K H D} {law : Law I K H D}

def packed (e : Entry I K H D) (keep : Nat → Bool) (state : Nat → Image K H) :
    List (Row I) → (Nat → Image K H) × List D
  | [] => (state,[])
  | row :: rest =>
    let owner := row.owner
    let old := state owner
    let fresh := Image.mk (old.kv ++ [e.key old row.input]) (e.update old.cell (e.regs old row.input e.cellPort))
    let later := packed e keep (fun k => if k = owner then fresh else state k) rest
    (later.1, if keep owner then e.regs old row.input e.recordPort :: later.2 else later.2)

def inputs (owner : Nat) : List (Row I) → List I
  | [] => []
  | r :: rs => if r.owner = owner then r.input :: inputs owner rs else inputs owner rs

def table (keep : Nat → Bool) : List (Row I) → List Nat
  | [] => []
  | r :: rs => if keep r.owner then r.owner :: table keep rs else table keep rs

def gather (owner : Nat) : List Nat → List D → List D
  | k :: ks, d :: ds => if k = owner then d :: gather owner ks ds else gather owner ks ds
  | _,_ => []

/-- Global packing may interleave rows freely, preserving each branch's
    issued causal input order. Every branch executes its state transition.
    The compact output ordinal counts recorded positions only. -/
theorem packed_refines (q : Qualified e law) (keep : Nat → Bool)
    (rows : List (Row I)) (start : Nat → Image K H) (owner : Nat) :
    (packed e keep start rows).1 owner = run law (start owner) (inputs owner rows) ∧
    (packed e keep start rows).2.length = (table keep rows).length ∧
    gather owner (table keep rows) (packed e keep start rows).2 =
      (if keep owner then (records law (start owner) (inputs owner rows)).map Prod.snd else []) := by
  induction rows generalizing start with
  | nil => simp [packed,table,inputs,gather,run,records]
  | cons r rs ih =>
    let next := fun k => if k = r.owner then advance law (start r.owner) r.input else start k
    have step := ih next
    change (packed e keep next rs).1 owner = _ ∧ _ at step
    have body : (Image.mk ((start r.owner).kv ++ [e.key (start r.owner) r.input])
        (e.update (start r.owner).cell (e.regs (start r.owner) r.input e.cellPort))) =
        advance law (start r.owner) r.input := by simp [advance,q.key,q.operand,q.update]
    by_cases same : r.owner = owner
    · subst owner
      cases need : keep r.owner <;>
        simpa [packed,table,inputs,gather,need,next,records,run,advance,q.tap,q.key,q.operand,q.update] using step
    · have diff := Ne.symm same
      cases need : keep r.owner <;>
        simpa [packed,body,table,inputs,gather,need,next,same,diff] using step

/-- The scheduler can change physical order and the peer's recording demand.
    A branch with the same local input sequence and demand observes the same
    state and the same retained driver stream in both commands. -/
theorem repack (q : Qualified e law) (first second : List (Row I))
    (left right : Nat → Bool) (start : Nat → Image K H) (owner : Nat)
    (order : inputs owner first = inputs owner second) (demand : left owner = right owner) :
    (packed e left start first).1 owner = (packed e right start second).1 owner ∧
    gather owner (table left first) (packed e left start first).2 =
      gather owner (table right second) (packed e right start second).2 := by
  obtain ⟨s,_,a⟩ := packed_refines q left first start owner
  obtain ⟨t,_,b⟩ := packed_refines q right second start owner
  rw [s,t,a,b,order,demand]
  exact ⟨rfl,rfl⟩

theorem without_archive (q : Qualified e law) (rows : List (Row I)) (s : Nat → Image K H) (owner : Nat) :
    (packed e (fun _ => false) s rows).1 owner = run law (s owner) (inputs owner rows) ∧
    (packed e (fun _ => false) s rows).2 = [] := by
  have emptyTable : table (fun _ => false) rows = [] := by
    induction rows with
    | nil => rfl
    | cons r rs ih => simpa [table] using ih
  obtain ⟨state,size,_⟩ := packed_refines q (fun _ => false) rows s owner
  exact ⟨state,List.length_eq_zero_iff.mp (by simpa [emptyTable] using size)⟩

/-- A driver occupies a fixed, possibly padded record of 32-bit words. The
    codec covers the full live operand, including any per-layer fields. -/
structure Codec (D : Type) (width : Nat) where
  word : D → Nat → Word
  decode : (Fin width → Word) → D
  exactRead : ∀ d, decode (fun i => word d i.val) = d

def offsets (count pitch width : Nat) :=
  (List.range (count*pitch)).filter (fun off => decide (off%pitch < width))

def stores (codec : Codec D width) (base pitch : Nat) (ds : List D) : List Write :=
  (offsets ds.length pitch width).map fun off =>
    (base+off,(ds[off/pitch]?).elim 0 (fun d => codec.word d (off%pitch)))

private theorem offset_count (n pitch width : Nat) (fits : width ≤ pitch) :
    (offsets n pitch width).length = n*width := by
  have one : ((List.range pitch).filter (fun j => decide (j < width))).length = width := by
    obtain ⟨pad,h⟩ := Nat.exists_eq_add_of_le fits
    rw [h,List.range_add,List.filter_append]
    rw [List.filter_eq_self.mpr (by intro j hj; simpa using List.mem_range.mp hj)]
    rw [List.filter_eq_nil_iff.mpr (by intro j hj; obtain ⟨k,_,rfl⟩ := List.mem_map.mp hj; simp)]
    simp
  induction n with
  | zero => simp [offsets]
  | succ n ih =>
    unfold offsets at ih ⊢
    rw [Nat.succ_mul,List.range_add,List.filter_append,List.filter_map,List.length_append,List.length_map,ih]
    have same := List.filter_congr (l := List.range pitch)
      (p := (fun x => decide (x%pitch < width)) ∘ (fun j => n*pitch+j))
      (q := fun j => decide (j < width)) (by
        intro j hj
        simp only [Function.comp_apply,Nat.mul_comm n pitch,Nat.mul_add_mod,Nat.mod_eq_of_lt (List.mem_range.mp hj)])
    rw [same,one,Nat.succ_mul]

/-- Number of logical 32-bit stores in the archive. Padding consumes space
    but the command does not write it. Hardware transactions need a separate
    measurement. -/
theorem store_count (codec : Codec D width) (base pitch : Nat) (ds : List D) (fits : width ≤ pitch)
    (actual : List Write) (coverage : (stores codec base pitch ds).Perm actual) :
    actual.length = ds.length*width := by
  rw [← coverage.length_eq]
  simp [stores,offset_count _ _ _ fits]

theorem preserves_outside (codec : Codec D width) (base pitch : Nat) (ds : List D)
    (actual : List Write) (coverage : (stores codec base pitch ds).Perm actual) (mem : Memory) (a : Nat)
    (outside : ¬ (base ≤ a ∧ a-base < ds.length*pitch ∧ (a-base)%pitch < width)) :
    RopeScatter.execute mem actual a = mem a := by
  apply RopeScatter.frame
  intro member
  obtain ⟨w,hw,rfl⟩ := List.mem_map.mp ((coverage.map Prod.fst).mem_iff.mpr member)
  obtain ⟨off,inside,rfl⟩ := List.mem_map.mp hw
  simp [offsets] at inside
  exact outside (by simpa using inside)

private theorem distinct (codec : Codec D width) (base pitch : Nat) (ds : List D) :
    ((stores codec base pitch ds).map Prod.fst).Nodup := by
  simp only [stores,List.map_map]
  apply List.pairwise_map.mpr
  exact (List.nodup_range.filter _).imp (by intro a b h; exact fun eq => h (Nat.add_left_cancel eq))

private theorem written (mem : Memory) {ws : List Write} {w : Write}
    (present : w ∈ ws) (unique : (ws.map Prod.fst).Nodup) :
    RopeScatter.execute mem ws w.1 = w.2 := by
  induction ws generalizing mem with
  | nil => contradiction
  | cons h rest ih =>
    rcases List.mem_cons.mp present with eq | more
    · subst w
      exact (RopeScatter.frame (RopeScatter.put mem h) rest h.1 (List.nodup_cons.mp unique).1).trans
        (by simp [RopeScatter.put])
    · exact ih (RopeScatter.put mem h) more (List.nodup_cons.mp unique).2

def readTape (codec : Codec D width) (mem : Memory) (base pitch count : Nat) : List D :=
  (List.range count).map fun r => codec.decode (fun lane => mem (base+r*pitch+lane.val))

/-- Includes the entire four-byte word. The physical base is word aligned.
    Capacity is the smaller of the lease extent and the addressable extent,
    measured from the start of the resource. -/
theorem address_fits (base pitch count width r lane capacity : Nat)
    (extent : 4*(base+count*pitch) ≤ capacity) (inside : r < count) (col : lane < width)
    (fits : width ≤ pitch) : 4*(base+r*pitch+lane)+4 ≤ capacity := by
  have h := Nat.mul_le_mul_right pitch inside
  simp only [Nat.succ_mul] at h
  omega

/-- Actual stores can retire in any permutation of the qualified writes.
    Padding and other owners' storage outside the footprint retain their
    previous words during the command. Later writes outside the occupied
    words are allowed while the reader holds the destination. -/
theorem read_after_store (codec : Codec D width) (mem : Memory) (base pitch : Nat) (ds : List D)
    (fits : width ≤ pitch) (actual later : List Write) (cover : (stores codec base pitch ds).Perm actual)
    (held : ∀ a ∈ (stores codec base pitch ds).map Prod.fst, a ∉ later.map Prod.fst) :
    readTape codec (RopeScatter.execute (RopeScatter.execute mem actual) later) base pitch ds.length = ds := by
  apply List.ext_getElem (by simp [readTape])
  intro row _ valid
  simp only [readTape,List.getElem_map,List.getElem_range]
  rw [← codec.exactRead ds[row]]
  apply congrArg codec.decode
  funext lane
  have lt : lane.val < pitch := Nat.lt_of_lt_of_le lane.isLt fits
  have inside := Nat.mul_le_mul_right pitch valid
  simp only [Nat.succ_mul] at inside
  have div : (row*pitch+lane.val)/pitch = row := by
    rw [Nat.mul_comm row pitch,Nat.mul_add_div (by omega),Nat.div_eq_of_lt lt,Nat.add_zero]
  have md : (row*pitch+lane.val)%pitch = lane.val := by
    rw [Nat.mul_comm row pitch,Nat.mul_add_mod,Nat.mod_eq_of_lt lt]
  have member : row*pitch+lane.val ∈ offsets ds.length pitch width := by
    simp [offsets,md,lane.isLt]; omega
  have store : (base+row*pitch+lane.val,codec.word ds[row] lane.val) ∈ stores codec base pitch ds := by
    refine List.mem_map.mpr ⟨_,member,?_⟩
    simp [div,md,List.getElem?_eq_getElem valid,Nat.add_assoc]
  have addr := List.mem_map_of_mem (f := Prod.fst) store
  rw [RopeScatter.frame _ _ _ (held _ addr),← RopeScatter.order_independent mem cover (distinct ..)]
  exact written mem store (distinct ..)

/-- Recover A from the actual packed buffer and the frozen owner table.
    The KV provider separately qualifies the visible prefix. The arithmetic
    of the recurrence and the SSA operand binding are local entry laws. -/
theorem packed_cut (q : Qualified e law) (keep : Nat → Bool) (rows : List (Row I))
    (start : Nat → Image K H) (a : Nat) (retained : keep a = true) (before after : List I)
    (split : inputs a rows = before ++ after) (codec : Codec D width) (base pitch : Nat)
    (fits : width ≤ pitch) (mem : Memory) (actual later : List Write)
    (cover : (stores codec base pitch (packed e keep start rows).2).Perm actual)
    (held : ∀ k ∈ (stores codec base pitch (packed e keep start rows).2).map Prod.fst, k ∉ later.map Prod.fst) :
    let tape := readTape codec (RopeScatter.execute (RopeScatter.execute mem actual) later)
      base pitch (table keep rows).length
    recover law (start a).kv.length (start a).cell ((packed e keep start rows).1 a).kv
      (gather a (table keep rows) tape) before.length = some (run law (start a) before) := by
  dsimp only
  obtain ⟨stateEq,size,owned⟩ := packed_refines q keep rows start a
  rw [← size,read_after_store codec mem base pitch _ fits actual later cover held,owned,ite_eq_left retained,stateEq,split,
    HybridCheckpoint.joined_records,List.map_append]
  have splitState : run law (start a) (before ++ after) = run law (run law (start a) before) after := by
    simp [run,List.foldl_append]
  rw [splitState,(HybridCheckpoint.fields law _ after).1]
  exact recover_prefix ..

#print axioms packed_cut
#print axioms store_count
#print axioms without_archive
end Kontinuum.PackedRecovery
