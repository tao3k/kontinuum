-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PackedRowPublication

namespace Kontinuum.CowDispatchJoin
open PackedRowPublication (Root Binding branch)
open SegmentedDevicePageTable (RowId)

structure CopyOp where
  old : RowId
  target : RowId
  deriving DecidableEq

/-- The executed continuation of one submit attempt. A leaf copy cannot spawn
    additional work for this join. Choice follows the actual control path. -/
inductive Code where
  | submit
  | forkCow (op : CopyOp) (rest : Code)
  | select (decision : Bool) (yes no : Code)
  deriving DecidableEq

def Code.footprint : Code → List CopyOp
  | .submit => []
  | .forkCow op rest => op :: rest.footprint
  | .select d y n => if d then y.footprint else n.footprint

structure Scope where
  owner : Nat
  directory : SharedPrefixLifetime.Key
  packing : Nat
  attempt : Nat
  deriving DecidableEq

structure Grant where
  scope : Scope
  serial : Nat
  op : CopyOp
  deriving DecidableEq

structure Cursor where
  pc : Code
  issued : Array CopyOp

/-- Registration is the dispatch linearization point. The only output that can
    start a producer is issued by the transition that first records its edge. -/
def advance (key : Scope) (c : Cursor) : Cursor × Option Grant :=
  match c.pc with
  | .submit => (c,none)
  | .select d yes no => ({c with pc := if d then yes else no},none)
  | .forkCow op rest =>
    (⟨rest,c.issued.push op⟩,some ⟨key,c.issued.size,op⟩)

theorem dispatch_records (key : Scope) (c : Cursor) (g : Grant) (sent : (advance key c).2 = some g) :
    g.scope = key ∧ g.serial = c.issued.size ∧ (advance key c).1.issued[g.serial]? = some g.op := by
  cases c with
  | mk pc xs =>
    cases pc <;> simp [advance] at sent
    subst g
    simp [advance]

def Cursor.work (c : Cursor) := c.issued.toList ++ c.pc.footprint

theorem dispatch_conserves_work (key : Scope) (c : Cursor) : (advance key c).1.work = c.work := by
  cases c with
  | mk pc xs =>
    cases pc with
    | submit => rfl
    | forkCow op rest => simp [advance,Cursor.work,Code.footprint,List.append_assoc]
    | select d yes no => cases d <;> rfl

structure State where
  key : Scope
  cursor : Cursor
  root : Root
  receipts : Std.HashMap Nat RowId
  spent : Bool

def start (key : Scope) (plan : Code) (root : Root) : State :=
  ⟨key,⟨plan,#[]⟩,root,{},false⟩

def dispatch (s : State) : State × Option Grant :=
  let (c,g) := advance s.key s.cursor
  ({s with cursor := c},g)

/-- Delivered by a grant holder after its copy is visible. The owner checks
    scope, parent, old row and exact reserved successor before acknowledging.
    Store the receipt and child root in the same successful publication. -/
def account (s : State) (g : Grant) (parent : Nat × Nat) (copyVisible : Bool) : Option State := do
  if !copyVisible || s.spent || g.scope != s.key || s.key.packing != s.root.generation ||
      s.cursor.issued[g.serial]? != some g.op || s.receipts[g.serial]?.isSome then none else
    let child ← PackedRowPublication.publish s.root parent g.op.old g.op.target
    return {s with root := child, receipts := s.receipts.insert g.serial g.op.target}

theorem account_original (s t : State) (g : Grant) (p : Nat × Nat) (ready : Bool)
    (accepted : account s g p ready = some t) :
    g.scope = s.key ∧ s.cursor.issued[g.serial]? = some g.op ∧ ready = true ∧
    PackedRowPublication.publish s.root p g.op.old g.op.target = some t.root ∧
    t.receipts[g.serial]? = some g.op.target ∧ t.cursor = s.cursor ∧
    ∀ k, k ≠ g.serial → t.receipts[k]? = s.receipts[k]? := by
  unfold account at accepted
  split at accepted
  · contradiction
  next guard =>
    cases pub : PackedRowPublication.publish s.root p g.op.old g.op.target with
    | none => simp [pub] at accepted
    | some child =>
      simp [pub] at accepted
      subst t
      simp at guard
      obtain ⟨⟨⟨⟨⟨visible,unused⟩,key⟩,packing⟩,edge⟩,absent⟩ := guard
      refine ⟨key,edge,visible,rfl,by simp,rfl,?_⟩
      intro k h
      simp [Std.HashMap.getElem?_insert,Ne.symm h]

def present (s : State) (n : Nat) (op : CopyOp) : Bool :=
  s.receipts[n]? == some op.target &&
    (s.root.packing.inverse[branch op.target]?.bind s.root.row) == some op.target

def covered (s : State) : Bool :=
  (s.cursor.issued.toList.zipIdx).all (fun (op,n) => present s n op)

def reserve (s : State) (key : Scope) (sample : Nat × Nat) (width : Nat) : Option (State × Binding) := do
  if s.spent || s.key != key || s.key.packing != s.root.generation || s.cursor.pc != .submit || !covered s then none else
    let b ← PackedRowPublication.freeze s.root sample key.packing width
    return ({s with spent := true},b)

theorem reservation_requires_edges (s t : State) (key : Scope) (sample : Nat × Nat)
    (width : Nat) (b : Binding) (accepted : reserve s key sample width = some (t,b)) :
    s.cursor.pc = .submit ∧
    (∀ e ∈ s.cursor.issued.toList.zipIdx, present s e.2 e.1 = true) ∧ t.spent = true ∧
    PackedRowPublication.freeze s.root sample key.packing width = some b := by
  unfold reserve at accepted
  split at accepted
  · contradiction
  next guard =>
    simp [covered] at guard
    cases sealed : PackedRowPublication.freeze s.root sample key.packing width with
    | none => simp [sealed] at accepted
    | some binding =>
      simp [sealed] at accepted
      obtain ⟨rfl,rfl⟩ := accepted
      refine ⟨guard.1.2,?_,rfl,rfl⟩
      rintro ⟨op,n⟩ mem
      exact guard.2 op n mem

inductive Run (key : Scope) (plan : Code) (root : Root) : List Grant → State → Prop where
  | initial : Run key plan root [] (start key plan root)
  | launch {log s} : Run key plan root log s → Run key plan root log (dispatch s).1
  | commit {log s t} (g p visible) : Run key plan root log s → account s g p visible = some t →
      Run key plan root (g :: log) t

theorem enrolled_and_remaining (h : Run key plan root log s) : s.cursor.work = plan.footprint := by
  induction h with
  | initial => simp [start,Cursor.work]
  | launch _ ih => exact (dispatch_conserves_work _ _).trans ih
  | commit g p visible _ accepted ih => rw [(account_original _ _ _ _ _ accepted).2.2.2.2.2.1]; exact ih

/-- No dependency list is supplied to reserve. Every fork on the executed
    path, including a locally finished producer whose message is delayed,
    must already have its exact receipt and row binding at the selected cut. -/
theorem submitted_footprint (h : Run key plan root log s)
    (accepted : reserve s key sample width = some (t,b)) :
    ∀ e ∈ plan.footprint.zipIdx, present s e.2 e.1 = true := by
  obtain ⟨closed,allEdges,_⟩ := reservation_requires_edges _ _ _ _ _ _ accepted
  have exactEdges := enrolled_and_remaining h
  simp [Cursor.work,closed,Code.footprint] at exactEdges
  rw [←exactEdges]
  exact allEdges

/-- The log is a proof-only history of successful owner installations. Fork,
    local completion, delivery hints and unrelated receipts cannot enter it. -/
theorem receipt_origin (h : Run key plan root log s) (n : Nat) (v : RowId)
    (paid : s.receipts[n]? = some v) : ∃ g ∈ log, g.serial = n ∧ g.op.target = v := by
  induction h with
  | initial => simp [start] at paid
  | launch _ ih => exact ih paid
  | commit g p visible _ accepted ih =>
    obtain ⟨_,_,_,_,hit,_,others⟩ := account_original _ _ _ _ _ accepted
    by_cases same : n = g.serial
    · subst n
      exact ⟨g,List.mem_cons_self,rfl,Option.some.inj (hit.symm.trans paid)⟩
    · obtain ⟨actual,mem,id,result⟩ := ih ((others n same).symm.trans paid)
      exact ⟨actual,List.mem_cons_of_mem _ mem,id,result⟩

theorem submitted_only_after_install (h : Run key plan root log s)
    (accepted : reserve s key sample width = some (t,b)) (op : CopyOp) (n : Nat)
    (needed : (op,n) ∈ plan.footprint.zipIdx) :
    ∃ g ∈ log, g.serial = n ∧ g.op.target = op.target := by
  have ok := submitted_footprint h accepted (op,n) needed
  simp [present] at ok
  exact receipt_origin h n op.target ok.1

theorem missing_producer_blocks (h : Run key plan root log s)
    (required : (op,n) ∈ plan.footprint.zipIdx)
    (absent : ¬ ∃ g ∈ log, g.serial = n ∧ g.op.target = op.target) :
    reserve s key sample width = none := by
  cases decision : reserve s key sample width with
  | none => rfl
  | some result => exact False.elim (absent (submitted_only_after_install h decision op n required))

/-- Finite trace fixture: the continuation reaches two tail writes. The old
    ticket is the sole external holder. A direct write has separate execution
    readiness; it creates no row-handle replacement for this join. -/
def tailEffect (oldCmd : Binding) (ordinal : Nat) (op : CopyOp) (rest : Code) :=
  if oldCmd.get ordinal == some op.old then Code.forkCow op rest else rest

private def initialRow (i : Nat) : RowId := ⟨i,1,0⟩
private def edit (i : Nat) : CopyOp := ⟨initialRow i,⟨i,1,1⟩⟩
private def fixtureKey : Scope := ⟨7,⟨1,2,3,4,5,6,7⟩,10,5⟩

private def delayedTrace : Option Bool := do
  let r ← PackedRowPublication.repack 9 0 ((List.range 64).map initialRow)
  let original := Binding.patched r.packing.base .clean
  let first := tailEffect original 17 (edit 17) (tailEffect original 23 (edit 23) .submit)
  let (s1,sentA) := dispatch (start fixtureKey first r)
  let gA ← sentA
  let (s2,sentB) := dispatch s1
  let gB ← sentB
  let gap ← account s2 gB (r.generation,r.serial) true
  let early := reserve gap fixtureKey (gap.root.generation,gap.root.serial) 2
  let full ← account gap gA (gap.root.generation,gap.root.serial) true
  let (used,b) ← reserve full fixtureKey (full.root.generation,full.root.serial) 2
  match b with
  | .dense _ => return false
  | .patched _ d =>
    return early.isNone && gap.receipts[gA.serial]?.isNone && used.spent &&
      d == .two 23 (edit 23).target 17 (edit 17).target &&
      (List.range 64).all (fun i =>
        original.get i == some (initialRow i) && b.get i == full.root.row i)

set_option maxRecDepth 8192 in
set_option maxHeartbeats 2000000 in
theorem delayed_seventeenth_two_replacements : delayedTrace = some true := by cbv

end Kontinuum.CowDispatchJoin
