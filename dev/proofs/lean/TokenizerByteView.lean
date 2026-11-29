-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TokenPieceMask

namespace Kontinuum.TokenizerByteView
open TokenPieceMask
set_option maxRecDepth 4096

abbrev Bytes := List UInt8

/- ByteLevel's direct ranges and reassignment of the remaining bytes to
   consecutive code points starting at 256, as in init_byte_level_tables. -/
private def direct (n : Nat) : Bool :=
  decide (33 ≤ n ∧ n ≤ 126 ∨ 161 ≤ n ∧ n ≤ 172 ∨ 174 ≤ n ∧ n ≤ 255)
def symbol (x : UInt8) : Nat :=
  let b := x.toNat
  if direct b then b else if b < 33 then 256+b else if b ≤ 160 then 289+(b-127) else 323
def unsymbol (n : Nat) : Option UInt8 :=
  if direct n then some n.toUInt8
  else if 256 ≤ n ∧ n ≤ 288 then some (n-256).toUInt8
  else if 289 ≤ n ∧ n ≤ 322 then some (n-289+127).toUInt8
  else if n = 323 then some 173 else none

private theorem inverseBytes : ∀ i : Fin 256, unsymbol (symbol i.val.toUInt8) = some i.val.toUInt8 := by decide
theorem byte_inverse (x : UInt8) : unsymbol (symbol x) = some x := by
  simpa using inverseBytes ⟨x.toNat,x.toNat_lt⟩
theorem emission_roundtrip (xs : Bytes) :
    (xs.map symbol).mapM unsymbol = some xs := by
  induction xs with
  | nil => rfl
  | cons b bs ih => simp [List.mapM_cons,byte_inverse,ih]

/-- Specialize the C loader's output loop to direct ASCII symbols. Each
    source and destination advances one byte. The loop tests o+4 < cap. -/
def asciiEnd (cap off : Nat) : Nat → Nat
  | 0 => off
  | n+1 => if off+4 < cap then asciiEnd cap (off+1) n else off

theorem ascii_capacity (cap off n : Nat) :
    asciiEnd cap off n = off + min n (cap-(off+4)) := by
  induction n generalizing off with
  | zero => simp [asciiEnd]
  | succ n ih =>
    simp only [asciiEnd]
    split
    · rw [ih]; omega
    · omega

example : asciiEnd 4096 0 4093 = 4092 := by rw [ascii_capacity]; decide

inductive Entry | hole | content (value : Bytes) | control (value : Bytes)
  deriving DecidableEq, Repr
-- The plugin normalizes token IDs, decoder stages and added-token policy.
-- A malformed ordinary spelling rejects this table as a whole.
inductive Source | hole | alphabet (symbols : List Nat) | literal (value : Bytes) | control (value : Bytes)
  deriving DecidableEq
def expected : Source → Option Entry
  | .hole => some .hole
  | .alphabet xs => (xs.mapM unsymbol).map Entry.content
  | .literal bs => some (.content bs)
  | .control bs => some (.control bs)

inductive Slot | hole | span (isControl : Bool) (offset count : Nat)
  deriving DecidableEq
structure Key where
  tableRevision : Nat
  emissionContext : Nat   -- constant for a context-independent table
  deriving DecidableEq
structure Image where
  key : Key
  arena : Bytes
  slots : List Slot

def read (img : Image) (id : Nat) : Option Entry := do
  match ← img.slots[id]? with
  | .hole => return .hole
  | .span control off len =>
    guard (off ≤ img.arena.length ∧ len ≤ img.arena.length-off)
    let bs := (img.arena.drop off).take len
    return if control then .control bs else .content bs

/-- Check every physical index. The two Option failures must never compare
    as a successful match. Source rows already include holes and controls. -/
def qualify (current : Key) (source : List Source) (img : Image) : Bool :=
  decide (img.key = current ∧ 0 < source.length ∧ img.slots.length = source.length) &&
    (List.range source.length).all fun t =>
      match source[t]?.bind expected with
      | none => false
      | some e => decide (read img t = some e)

theorem table_refines (ok : qualify current source img = true) (t : Nat) (inside : t < source.length) :
    img.key = current ∧ ∃ e, source[t]?.bind expected = some e ∧ read img t = some e := by
  obtain ⟨binding,allRows⟩ := Bool.and_eq_true_iff.mp ok
  have atRow := List.all_eq_true.mp allRows t (List.mem_range.mpr inside)
  refine ⟨(of_decide_eq_true binding).1,?_⟩
  cases eq : source[t]?.bind expected with
  | none => simp [eq] at atRow
  | some e => exact ⟨e,rfl,by simpa [eq] using atRow⟩

def content : Option Entry → Option Bytes
  | some (.content bs) => some bs
  | _ => none

/-- Equality includes out-of-range IDs, declared controls and mapped
    zero-length pieces. Deciding whether epsilon is allowed is a grammar law. -/
theorem all_content (ok : qualify current source img = true) (t : Nat) :
    content (read img t) = content (source[t]?.bind expected) := by
  by_cases inside : t < source.length
  · obtain ⟨_,e,ref,actual⟩ := table_refines ok t inside
    rw [ref,actual]
  · have size := (of_decide_eq_true (Bool.and_eq_true_iff.mp ok).1).2.2
    simp [read,List.getElem?_eq_none (by omega : img.slots.length ≤ t),
      List.getElem?_eq_none (by omega : source.length ≤ t),content]

def snapshot (img : Image) (grammar : Snapshot P C) : Snapshot P C :=
  {grammar with bytes := fun t => content (read img t)}

theorem snapshot_refines (ok : qualify current source img = true) (grammar : Snapshot P C) :
    snapshot img grammar = {grammar with bytes := fun id => content (source[id]?.bind expected)} := by
  have eq := funext (all_content ok)
  simp [snapshot,eq]

/-- A published bit is true exactly when the original normalized spelling
    has a successor in this branch's parser. The live worker reads only the
    bound image. The independent comparison belongs at load or specialization. -/
theorem published_mask (ok : qualify current source img = true) (grammar : Snapshot P C)
    (width workers t : Nat) (inside : t < source.length) (pos : 0 < width)
    (room : source.length ≤ workers*width*64) :
    let actual := snapshot img grammar
    let ref := {grammar with bytes := fun id => content (source[id]?.bind expected)}
    readBit (publish actual (index actual source.length width) workers) (StructuredBatch.ownerOf width t) t =
      (successor ref t).isSome := by
  intro actual ref
  rw [bit_correct actual _ (index_covers actual source.length width) workers t inside
    (StructuredBatch.shard_cover _ _ _ _ pos room inside)]
  simp only [successor,actual,ref,snapshot,all_content ok]

/- The inspected Gambit CHAR_ENCODING_NATIVE branch scans to zero and maps
   each unsigned char to the same Unicode scalar. Model the UTF-8 encoding
   of those Scheme characters, before transport escaping. -/
private def scalarBytes (b : UInt8) : Bytes :=
  if b.toNat < 128 then [b] else [(192+b.toNat/64).toUInt8,(128+b.toNat%64).toUInt8]

theorem native_scalar_utf8 (b : UInt8) : scalarBytes b = String.utf8EncodeChar (Char.ofNat b.toNat) := by
  have allBytes : ∀ i : Fin 256, scalarBytes i.val.toUInt8 =
      String.utf8EncodeChar (Char.ofNat i.val.toUInt8.toNat) := by decide
  simpa using allBytes ⟨b.toNat,b.toNat_lt⟩

def legacy : Bytes → Bytes
  | [] => []
  | b::bs => if b = 0 then [] else scalarBytes b ++ legacy bs

/-- Reinterpreting the returned native characters as unsigned octets can
    retain high bytes. External ID presence and the stored byte length are
    needed to qualify this route. -/
def nativeOctets : Bytes → Bytes
  | [] => []
  | b::bs => if b = 0 then [] else b :: nativeOctets bs

theorem native_length_guard (bs : Bytes) :
    ((nativeOctets bs).length = bs.length ↔ (0 : UInt8) ∉ bs) ∧
    ((0 : UInt8) ∉ bs → nativeOctets bs = bs) := by
  induction bs with
  | nil => simp [nativeOctets]
  | cons b bs ih =>
    by_cases z : b = 0
    · simp [nativeOctets,z]
    · have nz : (0 : UInt8) ≠ b := Ne.symm z
      simpa [nativeOctets,z,nz,ih.1] using ih.2

theorem legacy_reencodes_native (bs : Bytes) : legacy bs = (nativeOctets bs).flatMap scalarBytes := by
  induction bs with
  | nil => rfl
  | cons b bs ih => by_cases z : b = 0 <;> simp [nativeOctets,legacy,z,ih]

private theorem nonzero_encoding (b : UInt8) (nz : b ≠ 0) : (0 : UInt8) ∉ scalarBytes b := by
  have checked : ∀ i : Fin 256, i.val.toUInt8 ≠ 0 → (0 : UInt8) ∉ scalarBytes i.val.toUInt8 := by decide
  simpa using checked ⟨b.toNat,b.toNat_lt⟩ (by simpa using nz)

private theorem zero_absent (bs : Bytes) : (0 : UInt8) ∉ legacy bs := by
  induction bs with
  | nil => simp [legacy]
  | cons b bs ih =>
    by_cases h : b = 0
    · simp [legacy,h]
    · simp [legacy,h,ih,nonzero_encoding b h]

private theorem length_nonzero (bs : Bytes) (h : (0 : UInt8) ∉ bs) :
    (legacy bs).length = bs.length + (bs.filter (fun b => decide (128 ≤ b.toNat))).length := by
  induction bs with
  | nil => rfl
  | cons b bs ih =>
    have nz : b ≠ 0 := by intro e; subst b; simp at h
    have tail : (0 : UInt8) ∉ bs := fun hm => h (List.mem_cons_of_mem b hm)
    by_cases low : b.toNat < 128
    · have high : ¬128 ≤ b.toNat := by omega
      simp [legacy,nz,scalarBytes,low,ih tail,high,Nat.add_assoc,Nat.add_comm,Nat.add_left_comm]
    · have high : 128 ≤ b.toNat := by omega
      simp [legacy,nz,scalarBytes,low,ih tail,high,Nat.add_assoc,Nat.add_comm,Nat.add_left_comm]

/-- An exact characterization for a mapped piece under the inspected
    native-char and UTF-8 path. Mapping and control status are separate. -/
theorem legacy_exact (bs : Bytes) : legacy bs = bs ↔ ∀ b ∈ bs, b ≠ 0 ∧ b.toNat < 128 := by
  constructor
  · intro same
    have nz : (0 : UInt8) ∉ bs := same ▸ zero_absent bs
    have n := length_nonzero bs nz
    rw [same] at n
    have empty : bs.filter (fun b => decide (128 ≤ b.toNat)) = [] := List.length_eq_zero_iff.mp (by omega)
    intro b hb
    have small := List.filter_eq_nil_iff.mp empty b hb
    exact ⟨fun e => nz (e ▸ hb),by simpa using small⟩
  · intro safe
    induction bs with
    | nil => rfl
    | cons b bs ih =>
      have hb := safe b (by simp)
      simp [legacy,hb.1,scalarBytes,hb.2,ih (fun t ht => safe t (List.mem_cons_of_mem b ht))]

/-- Strict text conversion is defined on the complete sealed delta. Its
    UTF-8 bytes are exactly the concatenated original token fragments. -/
def textCut (pieces : List Bytes) := String.fromUTF8? ⟨pieces.flatten.toArray⟩
theorem text_cut_bytes (pieces : List Bytes) (txt : String) (ok : textCut pieces = some txt) :
    txt.toByteArray.data.toList = pieces.flatten := by
  unfold textCut String.fromUTF8? at ok
  split at ok
  · cases ok; simp [String.fromUTF8]
  · contradiction

namespace Checks
private def key : Key := ⟨7,2⟩
private def source : List Source :=
  [.alphabet [65,256,66],.alphabet [195],.alphabet [169],.literal [],.hole,.control [0]]
private def img : Image :=
  ⟨key,[65,0,66,195,169,0],[.span false 0 3,.span false 3 1,.span false 4 1,
    .span false 6 0,.hole,.span true 5 1]⟩
example : qualify key source img = true ∧ read img 0 = some (.content [65,0,66]) ∧
    read img 3 = some (.content []) ∧ read img 4 = some .hole ∧ read img 5 = some (.control [0]) := by decide
example : qualify ⟨7,3⟩ source img = false ∧ qualify ⟨8,2⟩ source img = false ∧
    qualify key source {img with slots := img.slots.set 0 (.span false 0 1)} = false ∧
    qualify key source {img with slots := img.slots.set 3 .hole} = false ∧
    qualify key source {img with slots := img.slots.set 5 (.span false 5 1)} = false ∧
    qualify key [.alphabet [5000]] ⟨key,[],[.span false 1 1]⟩ = false := by decide
example : legacy [65,0,66] = [65] ∧ legacy [195] ++ legacy [169] = [195,131,194,169] := by decide
example : textCut [[195]] = none ∧ textCut [[169]] = none ∧ textCut [[195],[169]] = some "é" ∧
    textCut [[240,159],[152],[128]] = some "😀" ∧ textCut [[195],[65]] = none := by decide
private def quoted (q : Nat) (b : UInt8) : Option Nat :=
  match q,b with
  | 0,34 => some 1 | 1,195 => some 2 | 2,169 => some 3 | 3,34 => some 4 | _,_ => none
example : advance quoted 0 [34,195] = some 2 ∧ advance quoted 0 (legacy [34,195]) = none ∧
    advance quoted 0 [34,0,120] = none ∧ advance quoted 0 (legacy [34,0,120]) = some 1 := by decide
end Checks
#print axioms published_mask
#print axioms legacy_exact
end Kontinuum.TokenizerByteView
