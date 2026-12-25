-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowWatchAdmission

namespace Kontinuum.CowWatchCancellation
open CowWatchAdmission
open CowTimerWatch (Watch)
open Slice3B2AtomicsChaseLev (AtomicBoxState atomicCas)

structure Entry where
  shard : Nat
  ordinal : Nat
  intent : Intent
  deriving DecidableEq

structure Pick where
  entry : Entry
  index : Nat
  turn : Nat
  tag : Nat
  deriving DecidableEq

inductive Decision where
  | pending
  | cancelled
  | awarded (p : Pick)
  deriving DecidableEq

def Decision.code : Decision → Nat
  | .pending => 0
  | .cancelled => 1
  | .awarded p => p.tag+2

/-- One pinned decision cell per exact posted intent. For an award, code
    identifies the immutable grant descriptor in this cell's shard epoch. -/
def decide (d proposal : Decision) := if d = .pending then proposal else d

theorem strong_cas_decides (box : AtomicBoxState) (d proposal : Decision) (cell : box.slot = d.code) :
    let out := atomicCas box Decision.pending.code proposal.code
    out.1.slot = (decide d proposal).code ∧ out.2 = d.code := by
  cases d <;> simp [atomicCas,cell,Decision.code,decide]

def cancel (owner : CowJoinPark.WaitKey) (address msg : Entry) (d : Decision) :=
  if msg = address ∧ owner = address.intent.offer.wait then decide d .cancelled else d

def claim (live : Option Pick) (p : Pick) (d : Decision) :=
  if live = some p then decide d (.awarded p) else d

def install (live : Option Pick) (p : Pick) (d : Decision) : Option Watch :=
  if live = some p ∧ d = .awarded p then some (bind ⟨p.index,p.tag⟩ p.entry.intent) else none

theorem competing_orders (p : Pick) :
    let revoke := cancel p.entry.intent.offer.wait p.entry p.entry
    claim (some p) p (revoke .pending) = .cancelled ∧
    install (some p) p (claim (some p) p (revoke .pending)) = none ∧
    revoke (claim (some p) p .pending) = .awarded p ∧
    install (some p) p (revoke (claim (some p) p .pending)) =
      some (bind ⟨p.index,p.tag⟩ p.entry.intent) := by simp [claim,install,cancel,decide]

theorem stale_pick (old current : Pick) (diff : old ≠ current) (d : Decision) :
    claim (some current) old d = d ∧ install (some current) old d = none := by
  simp [claim,install,Ne.symm diff]

theorem stale_cancel (owner : CowJoinPark.WaitKey) (address old : Entry) (d : Decision)
    (wrong : old ≠ address ∨ owner ≠ address.intent.offer.wait) : cancel owner address old d = d := by
  rcases wrong with h | h <;> simp [cancel,h]

/-- Boolean input orders the two authenticated operations, including a
    cancel immediately after selection. A grant already won is irreversible. -/
def disposition (cancelFirst : Bool) (p : Pick) :=
  let revoke := cancel p.entry.intent.offer.wait p.entry p.entry
  if cancelFirst then claim (some p) p (revoke .pending)
    else revoke (claim (some p) p .pending)

theorem skip_iff_won (p : Pick) (first : Bool) :
    (disposition first p = .cancelled ↔ first = true) ∧
    (disposition first p = .awarded p ↔ first = false) := by
  cases first <;> simp [disposition,claim,cancel,decide]

/-- The lane visit freezes its tail. A cancelled terminal consumes one
    ordinal, retaining the vacancy. Work appended later stays outside this scan. -/
def scan (vac : Vacancy) (shard turn : Nat) (first : Entry → Bool) (ordinal : Nat) :
    List Intent → Option (Watch × List Intent)
  | [] => none
  | r :: rs =>
    let e : Entry := ⟨shard,ordinal,r⟩
    let p : Pick := ⟨e,vac.index,turn,vac.tag⟩
    if disposition (first e) p = .cancelled then scan vac shard turn first (ordinal+1) rs
    else (install (some p) p (disposition (first e) p)).map (fun w => (w,rs))

theorem scan_head (v : Vacancy) (sh t n : Nat) (f : Entry → Bool) (r : Intent) (rs : List Intent) :
    scan v sh t f n (r::rs) =
      if f ⟨sh,n,r⟩ then scan v sh t f (n+1) rs else some (bind v r,rs) := by
  cases h : f ⟨sh,n,r⟩ <;> simp [scan,disposition,h,cancel,claim,decide,install]

theorem third_reuses_vacancy (v : Vacancy) (sh t n : Nat) (old cold : Intent)
    (f : Entry → Bool) (gone : f ⟨sh,n,old⟩ = true)
    (live : f ⟨sh,n+1,cold⟩ = false) (rest : List Intent) :
    scan v sh t f n (old :: cold :: rest) = some (bind v cold,rest) := by
  simp [scan_head,gone,live]

/-- A visit containing a live target either binds it or binds an older
    request and leaves strictly fewer predecessors. All skipped terminals
    cost zero returns. The home actor need not deliver a cancellation hint. -/
private theorem target_visit (v : Vacancy) (sh t : Nat) (f : Entry → Bool)
    (cold : Intent) (live : ∀ n, f ⟨sh,n,cold⟩ = false) (older later : List Intent) (ordinal : Nat) :
    scan v sh t f ordinal (older ++ cold :: later) = some (bind v cold,later) ∨
    ∃ w tail, scan v sh t f ordinal (older ++ cold :: later) = some (w,tail ++ cold :: later) ∧
      tail.length < older.length := by
  induction older generalizing ordinal with
  | nil => exact Or.inl (by simp [scan_head,live])
  | cons h older ih =>
    rw [List.cons_append,scan_head]
    split
    · rcases ih (ordinal+1) with win | ⟨w,tail,found,lt⟩
      · exact Or.inl win
      · exact Or.inr ⟨w,tail,found,by simp; omega⟩
    · exact Or.inr ⟨bind v h,older,rfl,by simp⟩

structure LaneCut where
  head : Nat
  items : List Intent

structure Turn where
  vacancy : Vacancy
  shard : Nat
  serial : Nat
  earlier : Nat → LaneCut
  cancelFirst : Entry → Bool
  later : List Intent

def visit (e : Turn) (n : Nat) := scan e.vacancy e.shard e.serial e.cancelFirst n

-- Other lane visits use the same finite scan and retain the same vacancy.
def remote (e : Turn) (i : Nat) : Option Intent := do
  let lane := e.earlier i
  let (w,_) ← visit e lane.head lane.items
  return ⟨w.epoch,w.offer,w.consumed,w.deadline⟩

def grantsAfterCancel (lanes gap ordinal : Nat) (pending : List Intent) : List Turn → List Watch
  | [] => []
  | e :: rest => match firstBefore gap (remote e) with
    | some (i,h) => bind e.vacancy h :: grantsAfterCancel lanes (gap-(i+1)) ordinal (pending ++ e.later) rest
    | none => match visit e ordinal pending with
      | none => []
      | some (w,tail) => w :: grantsAfterCancel lanes (lanes-1)
                            (ordinal+(pending.length-tail.length)) (tail ++ e.later) rest

theorem admitted_despite_cancel (cold : Intent) (events : List Turn) (older later : List Intent)
    (gap lanes ordinal : Nat) (valid : gap < lanes)
    (eligible : ∀ e ∈ events, ∀ n, e.cancelFirst ⟨e.shard,n,cold⟩ = false)
    (enough : bound lanes gap older.length ≤ events.length) :
    ∃ e ∈ events, bind e.vacancy cold ∈ grantsAfterCancel lanes gap ordinal (older ++ cold :: later) events := by
  induction events generalizing gap ordinal older later with
  | nil => simp [bound] at enough
  | cons e rest ih =>
    simp only [List.length_cons] at enough
    have live := fun a (ha : a ∈ rest) => eligible a (List.mem_cons_of_mem _ ha)
    cases h : firstBefore gap (remote e) with
    | some p =>
      obtain ⟨i,o⟩ := p
      have lt := before_lt gap (remote e) h
      obtain ⟨u,mem,win⟩ := ih older (later++e.later) (gap-(i+1)) ordinal (by omega) live
        (by unfold bound at enough ⊢; omega)
      exact ⟨u,by simp [mem],by simpa [grantsAfterCancel,h,List.append_assoc] using Or.inr win⟩
    | none =>
      rcases target_visit e.vacancy e.shard e.serial e.cancelFirst cold (eligible e (by simp)) older later ordinal
        with won | ⟨w,tail,found,lt⟩
      · exact ⟨e,by simp,by simp [grantsAfterCancel,h,visit,won]⟩
      · have less := Nat.mul_le_mul_right lanes (Nat.succ_le_of_lt lt)
        simp only [Nat.succ_mul] at less
        obtain ⟨u,mem,win⟩ := ih tail (later++e.later) (lanes-1) _ (by omega) live
          (by unfold bound at enough ⊢; omega)
        refine ⟨u,by simp [mem],?_⟩
        simpa [grantsAfterCancel,h,visit,found,List.append_assoc] using Or.inr win

end Kontinuum.CowWatchCancellation
