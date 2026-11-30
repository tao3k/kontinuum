-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import StructuredBatchService

namespace Kontinuum.TokenPieceMask
open StructuredBatch StructuredBatch.Greedy

/-- Frozen at a predecessor checkpoint. Tables may depend on the decoder's
    state there. Terminal policy sees the original token ID and all bytes'
    parser effects, and returns the next complete decoder/parser checkpoint. -/
structure Snapshot (Parser Cursor : Type) where
  bytes : Nat → Option (List UInt8)
  start : Parser
  step : Parser → UInt8 → Option Parser
  finish : Parser → Nat → Option Cursor

/-- Captured on the issuing owner's turn. Workers retain this key and the
    original physical width with the immutable tokenizer/grammar snapshot. -/
structure Issued (Key Parser Cursor : Type) where
  key : Key
  rows : Nat
  snapshot : Snapshot Parser Cursor

def advance (step : P → UInt8 → Option P) (p : P) : List UInt8 → Option P
  | [] => some p
  | b :: bs => (step p b).bind fun q => advance step q bs

theorem advance_append (step : P → UInt8 → Option P) (p : P) (xs ys : List UInt8) :
    advance step p (xs ++ ys) = (advance step p xs).bind (fun q => advance step q ys) := by
  induction xs generalizing p with
  | nil => rfl
  | cons b bs ih => cases eq : step p b <;> simp [advance,eq,ih]

def successor (s : Snapshot P C) (t : Nat) : Option C := do
  let bs ← s.bytes t
  let q ← advance s.step s.start bs
  s.finish q t

/-- A byte trie for one worker's word range. A terminal can share a
    node with longer tokens, and distinct IDs can have the same spelling. -/
inductive Trie
  | empty
  | terminal (id : Nat)
  | byte (b : UInt8) (child : Trie)
  | fork (l r : Trie)

def spells : Trie → List (Nat × List UInt8)
  | .empty => []
  | .terminal id => [(id,[])]
  | .byte b t => (spells t).map fun (id,bs) => (id,b :: bs)
  | .fork l r => spells l ++ spells r

/-- Count actual byte transitions in this traversal. A rejected byte cuts
    off its descendants. Terminal decisions are still per original ID. -/
def visit (s : Snapshot P C) (p : P) : Trie → Nat × List (Nat × C)
  | .empty => (0,[])
  | .terminal id => (0, (s.finish p id).toList.map fun q => (id,q))
  | .byte b t =>
    match s.step p b with
    | none => (1,[])
    | some q => let (n,xs) := visit s q t; (1+n,xs)
  | .fork l r =>
    let (n,xs) := visit s p l
    let (m,ys) := visit s p r
    (n+m,xs++ys)

/-- Factoring one common byte out of two reachable edges saves exactly one
    transition, including when that byte rejects both suffixes. Original
    terminals and their ordered results are preserved. -/
theorem factor_byte (s : Snapshot P C) (p : P) (b : UInt8) (l r : Trie) :
    let separate := visit s p (.fork (.byte b l) (.byte b r))
    let shared := visit s p (.byte b (.fork l r))
    separate.1 = shared.1 + 1 ∧ separate.2 = shared.2 := by
  cases h : s.step p b <;> simp [visit,h] <;> omega

theorem visit_spec (s : Snapshot P C) (tree : Trie) (p : P) (id : Nat) (post : C) :
    (id,post) ∈ (visit s p tree).2 ↔ ∃ bs, (id,bs) ∈ spells tree ∧
      ((advance s.step p bs).bind fun q => s.finish q id) = some post := by
  induction tree generalizing p with
  | empty => simp [visit,spells]
  | terminal n =>
    by_cases e : id = n
    · subst n; cases h : s.finish p id <;> simp [visit,spells,advance,h,eq_comm]
    · simp [visit,spells,List.mem_map,e,Ne.symm e]
  | fork l r il ir =>
    simp only [visit,spells,List.mem_append,il,ir]
    grind
  | byte b t ih =>
    cases h : s.step p b with
    | none =>
      simp [visit,h,spells,List.mem_map]
      grind [advance]
    | some q =>
      simp only [visit,h,spells,List.mem_map]
      rw [ih]
      constructor
      · rintro ⟨bs,inTree,eq⟩
        exact ⟨b::bs,⟨(id,bs),inTree,rfl⟩,by simpa [advance,h] using eq⟩
      · rintro ⟨_,⟨⟨x,bs⟩,inside,eq⟩,result⟩
        cases eq
        exact ⟨bs,inside,by simpa [advance,h] using result⟩

/-- Loader/contract-decoder obligation for the leased lexicon. This compares
    exact bytes for every in-range ID owned by k, including interior holes. -/
def Covers (s : Snapshot P C) (trees : Nat → Trie) (rows width : Nat) : Prop :=
  ∀ k t bs, (t,bs) ∈ spells (trees k) ↔
    t < rows ∧ ownerOf width t = k ∧ s.bytes t = some bs

private def path (id : Nat) (bs : List UInt8) : Trie := bs.foldr Trie.byte (.terminal id)

private theorem spells_path (id : Nat) (bs : List UInt8) : spells (path id bs) = [(id,bs)] := by
  induction bs with
  | nil => rfl
  | cons b bs ih =>
    change (spells (path id bs)).map (fun (i,xs) => (i,b::xs)) = _
    rw [ih]
    rfl

private def hasEdge (b : UInt8) : Trie → Bool
  | .byte x _ => x == b
  | .fork l r => hasEdge b l || hasEdge b r
  | _ => false

/-- Insert a spelling by following its matching byte edge. At a terminal
    retain each original ID, even when another ID has the same spelling. -/
private def insert (id : Nat) (bs : List UInt8) : Trie → Trie
  | .empty => path id bs
  | .terminal n => .fork (.terminal n) (path id bs)
  | .byte b child => match bs with
    | [] => .fork (.terminal id) (.byte b child)
    | x::xs => if x = b then .byte b (insert id xs child) else .fork (.byte b child) (path id (x::xs))
  | .fork l r => match bs with
    | [] => .fork (.terminal id) (.fork l r)
    | x::xs => if hasEdge x l then .fork (insert id (x::xs) l) r else .fork l (insert id (x::xs) r)
termination_by structural tree => tree

private theorem mem_byte (t : Trie) (b : UInt8) (id : Nat) (bs : List UInt8) :
    (id,bs) ∈ spells (.byte b t) ↔ ∃ tail, bs = b::tail ∧ (id,tail) ∈ spells t := by
  simp only [spells,List.mem_map]
  constructor
  · rintro ⟨⟨n,tail⟩,mem,h⟩; cases h; exact ⟨tail,rfl,mem⟩
  · rintro ⟨tail,rfl,mem⟩; exact ⟨(id,tail),mem,rfl⟩

private theorem insert_spec (tr : Trie) (n t : Nat) (input bs : List UInt8) :
    (t,bs) ∈ spells (insert n input tr) ↔ (t = n ∧ bs = input) ∨ (t,bs) ∈ spells tr := by
  induction tr generalizing input bs with
  | empty => simp [insert,spells_path,spells]
  | terminal => simp [insert,spells_path,spells,or_comm]
  | byte b child ih =>
    cases input with
    | nil => simp [insert,spells]
    | cons x xs =>
      by_cases h : x = b
      · subst x; simp only [insert,ite_true,mem_byte,ih]; grind
      · simp [insert,h,spells,spells_path,or_comm]
  | fork l r il ir =>
    cases input with
    | nil => simp [insert,spells]
    | cons x xs => cases h : hasEdge x l <;> simp [insert,h,spells,il,ir] <;> grind

private def indexIds (s : Snapshot P C) (width k : Nat) : List Nat → Trie
  | [] => .empty
  | t::ts => let rest := indexIds s width k ts
             if ownerOf width t = k then
               match s.bytes t with
               | none => rest
               | some bytes => insert t bytes rest
             else rest

def index (s : Snapshot P C) (rows width k : Nat) := indexIds s width k (List.range rows)

/-- The constructed word-shard index contains exactly the admitted spelling
    of every mapped ID. Arbitrary physical widths and holes are allowed. -/
theorem index_covers (s : Snapshot P C) (rows width : Nat) : Covers s (index s rows width) rows width := by
  intro k t bs
  have spec (ts : List Nat) : (t,bs) ∈ spells (indexIds s width k ts) ↔
      t ∈ ts ∧ ownerOf width t = k ∧ s.bytes t = some bs := by
    induction ts with
    | nil => simp [indexIds,spells]
    | cons x xs ih =>
      by_cases own : ownerOf width x = k
      · cases eq : s.bytes x <;> simp [indexIds,own,eq,insert_spec,ih] <;> grind
      · simp [indexIds,own,ih]; grind
  simpa [index] using spec (List.range rows)

theorem worker_result (s : Snapshot P C) (trees : Nat → Trie) (h : Covers s trees rows width)
    (t : Nat) (post : C) (valid : t < rows) :
    (t,post) ∈ (visit s s.start (trees (ownerOf width t))).2 ↔ successor s t = some post := by
  rw [visit_spec]
  simp only [h _ _ _,valid,true_and]
  cases e : s.bytes t <;> simp [successor,e]

def publish (s : Snapshot P C) (trees : Nat → Trie) (workers : Nat) :=
  (List.range workers).map fun k => (visit s s.start (trees k)).2

/-- Extensional view of the published word bits. A lookup reads the
    stored IDs and has no dependency on the byte-transition function. -/
def readBit (image : List (List (Nat × C))) (k t : Nat) :=
  (image[k]?.getD []).any fun pair => pair.1 == t

/-- Construct the worker-correctness field that the packed greedy proof
    consumes. Neither a token's length nor the alphabet size is fixed. -/
theorem bit_correct (s : Snapshot P C) (trees : Nat → Trie) (h : Covers s trees rows width)
    (workers t : Nat) (valid : t < rows) (owned : ownerOf width t < workers) :
    readBit (publish s trees workers) (ownerOf width t) t = (successor s t).isSome := by
  apply Bool.eq_iff_iff.mpr
  simp only [readBit,publish,List.getElem?_map,List.getElem?_range owned,Option.map_some,
    Option.getD_some,List.any_eq_true,beq_iff_eq]
  constructor
  · rintro ⟨⟨id,post⟩,mem,rfl⟩
    simp [(worker_result s trees h id post valid).mp mem]
  · intro yes
    obtain ⟨post,e⟩ := Option.isSome_iff_exists.mp yes
    exact ⟨(t,post),(worker_result s trees h t post valid).mpr e,rfl⟩

def receipt (s : Snapshot P C) (trees : Nat → Trie) (h : Covers s trees rows width)
    (key : K) (rank : Nat → Nat) (workers : Nat) (room : rows ≤ workers*width*64)
    (pos : 0 < width) (lanes : List (List Nat)) (coversIds : lanes.flatten.Perm (List.range rows)) :
    FrozenRow K :=
  let image := publish s trees workers
  { logitsWidth := rows, key, semantic := fun t => (successor s t).isSome,
    bits := readBit image, rank, width, workers, lanes, ids := coversIds,
    cover := fun t ht => shard_cover rows width workers t pos room ht,
    correct := by intro k t hk ht eq; subst k; exact bit_correct s trees h workers t ht hk }

/-- After a successful qualified selection the winning original ID has
    exactly the reference successor in its worker's returned entries. -/
theorem winner_cursor (s : Snapshot P C) (trees : Nat → Trie) (h : Covers s trees rows width)
    (key : K) (rank : Nat → Nat) (workers : Nat) (room : rows ≤ workers*width*64)
    (pos : 0 < width) (lanes : List (List Nat)) (coversIds : lanes.flatten.Perm (List.range rows))
    (won : (receipt s trees h key rank workers room pos lanes coversIds).deviceToken = some t) :
    ∃ post, successor s t = some post ∧
      ∀ q, (t,q) ∈ (visit s s.start (trees (ownerOf width t))).2 ↔ q = post := by
  let f := receipt s trees h key rank workers room pos lanes coversIds
  have eq : f.deviceToken = f.referenceToken :=
    packed_refines _ _ f.ids _ _ _ _ _ f.cover f.correct
  have ref := eq.symm.trans won
  have law := winner_spec rows (mask := fun t => (successor s t).isSome) (rank := rank)
    (ids := List.range rows) ref
  obtain ⟨post,e⟩ := Option.isSome_iff_exists.mp law.2.2.1
  exact ⟨post,e,fun q => by rw [worker_result s trees h t q law.2.1,e]; simp [eq_comm]⟩

namespace Checks

private def step (state : Nat) (b : UInt8) : Option Nat :=
  match state,b with
  | 0,91 => some 1   -- [
  | 1,49 => some 2   -- 1
  | 2,50 => some 3   -- 2
  | 3,93 => some 4   -- ]
  | _,_ => none

private def snap : Snapshot Nat Nat :=
  ⟨fun t => [[91],[91,49],[91,49],[91,49,120]][t]?,0,step,fun q _ => some q⟩
private def shared : Trie :=
  let afterOne := Trie.fork (.terminal 1) (.fork (.terminal 2) (.byte 120 (.terminal 3)))
  .byte 91 (.fork (.terminal 0) (.byte 49 afterOne))
private def separate : Trie :=
  (spells shared).foldr (fun (id,bs) rest => .fork (bs.foldr Trie.byte (.terminal id)) rest) .empty

example : (visit snap 0 shared) = (3,[(0,1),(1,2),(2,2)]) ∧
    (visit snap 0 separate) = (8,[(0,1),(1,2),(2,2)]) ∧ successor snap 3 = none := by decide
example : (visit snap 0 (index snap 4 1 0)).1 = 3 := by decide
-- Token aliases still have independent policy at a common trie node.
example : (visit {snap with finish := fun q t => if t = 1 then none else some q} 0 shared).2 =
    [(0,1),(2,2)] := by decide

-- Prefix machine for the JSON string whose body is the two bytes C3 A9.
-- State 2 carries the pending lead byte across the token boundary.
private def quoted (q : Nat) (b : UInt8) : Option Nat :=
  match q,b with
  | 0,34 => some 1
  | 1,195 => some 2
  | 2,169 => some 3
  | 3,34 => some 4
  | _,_ => none
example : advance quoted 0 [34,195] = some 2 ∧ advance quoted 2 [169,34] = some 4 ∧
    advance quoted 0 [34,195,169,34] = some 4 ∧ advance quoted 2 [34] = none := by decide

end Checks
end Kontinuum.TokenPieceMask
