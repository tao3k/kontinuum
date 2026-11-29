-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SharedSyntaxMask

namespace Kontinuum.SelectedDecode

/-- Ordered graph positions. A turn after the root observes the first result
    before dispatch of a later child. A turn after the child can still run. -/
def canCross (root child : Nat) (hostTurns : List Nat) :=
  decide (root < child) && hostTurns.all (fun atOp => decide (atOp < root ∨ child ≤ atOp))

theorem graph_boundary (root child : Nat) (hostTurns : List Nat) :
    canCross root child hostTurns = true ↔
    root < child ∧ ∀ op ∈ hostTurns, ¬ (root ≤ op ∧ op < child) := by
  simp only [canCross,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true]
  constructor <;> rintro ⟨order,legal⟩ <;> refine ⟨order,fun op member => ?_⟩ <;>
    have h := legal op member <;> omega

/-- Logical state includes the entire versioned model state. The operand is
    pending. Its successor ID can index a mask while remaining the exact
    operand of the following body, even when two IDs spell the same bytes. -/
structure Cursor (S : Type) where
  state : S
  pending : Nat
  path : List Nat
  deriving DecidableEq

structure Ports (S H M : Type) where
  body : S → Nat → S × H
  select : H → M → Option Nat

inductive Stop | budget | handoff | fault deriving DecidableEq

structure Result (S : Type) where
  cursor : Cursor S
  remaining : Nat
  stop : Stop
  deriving DecidableEq

def next (c : Cursor S) (written : S) (id : Nat) : Cursor S :=
  ⟨written,id,c.path ++ [id]⟩

/-- Lookup precedes the next body. A failed selector discards its private
    write; an absent continuation leaves the already accepted prefix intact. -/
def execute (ops : Ports S H M) (read : List Nat → Option M) :
    Nat → Cursor S → Result S
  | 0, c => ⟨c,0,.budget⟩
  | n+1, c =>
    match read c.path with
    | none => ⟨c,n+1,.handoff⟩
    | some m =>
      let (written,hidden) := ops.body c.state c.pending
      match ops.select hidden m with
      | none => ⟨c,n+1,.fault⟩
      | some id => execute ops read n (next c written id)

/-- The reference returns none at a visible cut, external read/effect or
    other boundary requiring an actor turn. resume is applied to a reference
    contract frozen for the original ticket, before any external change. -/
def resume (ops : Ports S H M) (reference : List Nat → Option M) (r : Result S) :=
  if r.stop = .handoff then execute ops reference r.remaining r.cursor else r

theorem refine (ops : Ports S H M) (table reference : List Nat → Option M)
    (fresh : ∀ p m, table p = some m → reference p = some m)
    (fuel : Nat) (c : Cursor S) :
    resume ops reference (execute ops table fuel c) = execute ops reference fuel c := by
  induction fuel generalizing c with
  | zero => rfl
  | succ n ih =>
    cases h : table c.path with
    | none => simp [execute,h,resume]
    | some m =>
      have agreed := fresh c.path m h
      cases s : ops.select (ops.body c.state c.pending).2 m with
      | none => simp [execute,h,agreed,s,resume]
      | some id => simpa [execute,h,agreed,s] using ih (next c (ops.body c.state c.pending).1 id)

/-- Complete coverage for the actual first winner and an admissible second
    verdict suffice to seal the pair. The first state update and original
    ID are the operands of the second body even when mask images alias. -/
theorem complete_cut (ops : Ports S H M) (table : List Nat → Option M)
    (c : Cursor S) (rootMask : M) (canSeal : Nat → Nat → Prop)
    (root : table c.path = some rootMask)
    (canPick : ∃ id, ops.select (ops.body c.state c.pending).2 rootMask = some id)
    (covered : ∀ id, ops.select (ops.body c.state c.pending).2 rootMask = some id →
      ∃ m t, table (c.path ++ [id]) = some m ∧
        ops.select (ops.body (ops.body c.state c.pending).1 id).2 m = some t ∧ canSeal id t) :
    ∃ id t, canSeal id t ∧ execute ops table 2 c =
      ⟨next (next c (ops.body c.state c.pending).1 id)
        (ops.body (ops.body c.state c.pending).1 id).1 t,0,.budget⟩ := by
  obtain ⟨id,chosen⟩ := canPick
  obtain ⟨m,t,child,last,permitted⟩ := covered id chosen
  exact ⟨id,t,permitted,by simp [execute,root,chosen,next,child,last]⟩

/-- An edge's mask can be qualified from the compiler's shared parser trie
    and the row's private terminal resolver. Lookup still uses the complete
    original ID path, never a byte spelling as the next embedding operand. -/
theorem edge_bit (base : TokenPieceMask.Snapshot P C) (row : TokenPieceMask.Snapshot P D)
    (trees : Nat → TokenPieceMask.Trie) (cover : TokenPieceMask.Covers base trees rows width)
    (reads : ∀ id, id < rows →
      (base.bytes id).bind (TokenPieceMask.advance base.step base.start) =
      (row.bytes id).bind (TokenPieceMask.advance row.step row.start))
    (id : Nat) (valid : id < rows) :
    (∃ q, (id,q) ∈ SharedSyntaxMask.resolve row.finish
      (TokenPieceMask.visit (SharedSyntaxMask.parserOnly base) base.start
        (trees (StructuredBatch.ownerOf width id))).2) ↔
    (TokenPieceMask.successor row id).isSome = true := by
  simp only [SharedSyntaxMask.reusable_result base row trees cover reads id valid]
  exact Option.isSome_iff_exists.symm

/-- One explicit eager body slot for the root (none) and one per possible
    original operand. Achievability uses exactly those rows. This cost model
    assumes no qualified body-equivalence or lazy-state entry. -/
theorem eager_capacity (ids : List Nat) (different : ids.Nodup) (budget : Nat) :
    (∃ rows : List (Option Nat), rows.length ≤ budget ∧ none ∈ rows ∧
      ∀ id ∈ ids, some id ∈ rows) ↔ 1 + ids.length ≤ budget := by
  let need := none :: ids.map some
  have nd : need.Nodup := by
    apply List.nodup_cons.mpr
    exact ⟨by simp, different.map some (fun _ _ ne eq => ne (Option.some.inj eq))⟩
  constructor
  · rintro ⟨rows,cap,root,covers⟩
    have allRows : need ⊆ rows := by
      intro v hv
      rcases List.mem_cons.mp hv with h | h
      · simpa [h] using root
      · obtain ⟨t,ht,rfl⟩ := List.mem_map.mp h
        exact covers t ht
    have bound := nd.length_le_of_subset allRows
    simp [need] at bound
    omega
  · intro cap
    exact ⟨need,by simpa [need,Nat.add_comm] using cap,by simp [need],
      fun id h => by simp [need,h]⟩

/-- For a fixed lookup ABI one mask handle per participating ID can refer
    to the same immutable word image. Distinct reachable images give the
    precise minimum number of images, independent of the body-slot count. -/
theorem image_capacity (ids : List Nat) (mask : Nat → M) (images : List M)
    (different : images.Nodup) (coverage : ∀ m, m ∈ images ↔ ∃ id ∈ ids, mask id = m)
    (slots : Nat) : (∃ table : List M, table.length ≤ slots ∧ ∀ id ∈ ids, mask id ∈ table) ↔
      images.length ≤ slots := by
  constructor
  · rintro ⟨table,capacity,has⟩
    apply Nat.le_trans (different.length_le_of_subset (l₂ := table) ?_) capacity
    intro m hm
    obtain ⟨id,hi,rfl⟩ := (coverage m).mp hm
    exact has id hi
  · intro capacity
    exact ⟨images,capacity,fun id h => (coverage _).mpr ⟨id,h,rfl⟩⟩

#print axioms refine
#print axioms graph_boundary
#print axioms complete_cut
#print axioms edge_bit
#print axioms eager_capacity
#print axioms image_capacity
end Kontinuum.SelectedDecode
