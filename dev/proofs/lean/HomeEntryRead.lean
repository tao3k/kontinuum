-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TakenOneShot

namespace Kontinuum.HomeEntryRead
open TakenOneShot (Binding)
open Srfi230AtomicPairCasAndOrder (PairCell pairCas)

/-- First instruction slice of the proposed certified entry. The offset is
    an immutable saved operand. Unsupported effects stay on the native path. -/
inductive Plan | firstKV (page : Nat) | addOffset (n : Nat) (tail : Plan) | nativeEffect
structure Address where
  page : Nat
  offset : Nat
  deriving DecidableEq
def lower : Plan → Nat → Option Address
  | .firstKV p, x => some ⟨p,x⟩
  | .addOffset n t, x => lower t (x+n)
  | .nativeEffect,_ => none
def reference (kv : Address → Nat) : Plan → Nat → Option Nat
  | .firstKV p,x => some (kv ⟨p,x⟩)
  | .addOffset n t,x => reference kv t (x+n)
  | .nativeEffect,_ => none
theorem lower_preserves_value (p : Plan) (x : Nat) (kv : Address → Nat) :
    (lower p x).map kv = reference kv p x := by
  induction p generalizing x with
  | firstKV => rfl
  | addOffset n t ih => exact ih _
  | nativeEffect => rfl

structure Entry where
  binding : Binding
  planRevision : Nat
  pc : Nat
  firstEffect : Nat
  root : Nat
  addr : Address
  deriving DecidableEq
def install (capture : TimerParkTransfer.Capture) (b : Binding) (rev pc fx q x : Nat)
    (p : Plan) (landing : TimerParkTransfer.Tail) :=
  if TimerParkTransfer.prepared capture && TimerParkTransfer.clean landing then
    (lower p x).map (fun a => (⟨b,rev,pc,fx,q,a⟩ : Entry)) else none

theorem installed_refines_plan (c : TimerParkTransfer.Capture) (b : Binding) (rev pc fx q x : Nat)
    (p : Plan) (landing : TimerParkTransfer.Tail) (e : Entry)
    (installed : install c b rev pc fx q x p landing = some e) (path : List Bool) (kv : Address → Nat) :
    TimerParkTransfer.oldEffect landing path = false ∧ reference kv p x = some (kv e.addr) := by
  unfold install at installed
  split at installed
  next h =>
    obtain ⟨_,safe⟩ := Bool.and_eq_true_iff.mp h
    refine ⟨TimerParkTransfer.late_tail_cannot_touch _ safe _,?_⟩
    rw [← lower_preserves_value]
    cases addr : lower p x with
    | none => simp [addr] at installed
    | some a => simp [addr] at installed; subst e; rfl
  next => contradiction

/-- The descriptor must already exist when consume succeeds. The shared
    projection deliberately excludes the winner's private return address. -/
def consume (slot : Option Entry) (e : Entry) (s : TakenOneShot.S) (frame : Nat) :=
  if slot = some e then TakenOneShot.step e.binding s
    (.attempt e.binding frame e.binding.ticket.wait.home false true) else s
theorem interrupted_after_consume (e : Entry) (a : Nat) :
    consume none e {} a = {} ∧
    (consume (some e) e {} a).pc = .between a ∧
    (TakenOneShot.cell (consume (some e) e {} a)).st = .consumed ∧
    (consume (some e) e (consume (some e) e {} a) a).wins = 1 := by
  simp [consume,TakenOneShot.step,TakenOneShot.cell,Srfi226LockFreeOneShot.stepInvoke]

structure Lease where
  key : Entry
  root : Nat
  generation : Nat
  deriving DecidableEq
inductive Phase | sealed | pending | posted | issued (gen : Nat)
  | executed (gen value : Nat) | done (gen value : Nat) deriving DecidableEq
structure S where
  phase : Phase := .sealed
  entries : Nat := 0
  reads : Nat := 0
  deriving DecidableEq

/-- Home and carrier entry events cannot run a numerical load. The backend
    has one non-replayed command PC for the accepted effect, with a pinned
    page that survives until result publication. executed is private until
    report. KV here counts executions of one logical load instruction. -/
inductive Op | join | post | admit (liveRoot : Nat) (resident : Option Nat) (lease : Lease)
  | perform | report | idle
def transition (e : Entry) (kv : Nat → Address → Nat) (s : S) : Op → S
  | .join => if s.phase = .sealed then {s with phase := .pending,entries := s.entries+1} else s
  | .post => if s.phase = .pending then {s with phase := .posted} else s
  | .admit root resident lease =>
    if s.phase = .posted ∧ root = e.root ∧ lease.key = e ∧ lease.root = root ∧
      resident = some lease.generation then {s with phase := .issued lease.generation} else s
  | .perform => match s.phase with
    | .issued g => {s with phase := .executed g (kv g e.addr), reads := s.reads+1}
    | _ => s
  | .report => match s.phase with
    | .executed g v => {s with phase := .done g v}
    | _ => s
  | .idle => s

/-- Every operation addresses the original record. Home joins need only
    the public consumed state and the allowed home context. Roles of admit,
    perform and report are resource owner, command PC and collector. -/
def step (stored offered : Entry) (kv : Nat → Address → Nat) (consumed : Bool) (s : S) (op : Op) :=
  if stored = offered ∧ consumed then transition stored kv s op else s

/-- Both native success landing and independent help enter this restricted
    interface on the owning logical home. Neither can issue or execute a load. -/
def homeTurn (stored offered : Entry) (route : Nat) (kv : Nat → Address → Nat)
    (consumed post : Bool) (s : S) :=
  if route = stored.binding.ticket.wait.home then
    step stored offered kv consumed s (if post then .post else .join) else s
theorem home_has_no_read (e offered : Entry) (route : Nat) (kv : Nat → Address → Nat)
    (used post : Bool) (s : S) : (homeTurn e offered route kv used post s).reads = s.reads := by
  by_cases r : route = e.binding.ticket.wait.home
  · simp only [homeTurn,r,↓reduceIte]
    by_cases key : e = offered <;> cases used <;> cases post <;> cases ph : s.phase <;>
      simp [step,transition,key,ph]
  · simp [homeTurn,r]

def stage : Phase → Nat
  | .sealed => 0 | .pending => 1 | .posted => 2 | .issued _ => 3 | .executed .. => 4 | .done .. => 5

/-- The descriptor is immutable. The same tagged CAS makes its prefilled
    read intent discoverable and advances the entry cursor. A stale sample
    never creates another mailbox item, including after logical entry. -/
theorem tagged_entry_publication (e : Entry) (s : S) (kv : Nat → Address → Nat)
    (tag alloc : Nat) (shaded : Bool) :
    let cell : PairCell := ⟨e.binding.ticket.ordinal,stage s.phase,alloc,shaded⟩
    let after := (pairCas cell tag 0 tag 1).1
    after.cdr = (if tag = e.binding.ticket.ordinal then stage (transition e kv s .join).phase
                 else stage s.phase) ∧ (pairCas after tag 0 tag 1).1 = after := by
  by_cases same : tag = e.binding.ticket.ordinal
  · subst tag; cases ph : s.phase <;> simp [stage,transition,ph,pairCas]
  · simp [pairCas,beq_false_of_ne (Ne.symm same),same]
theorem stale (e other : Entry) (different : e ≠ other) (kv : Nat → Address → Nat)
    (used : Bool) (s : S) (op : Op) : step e other kv used s op = s := by simp [step,different]

def Valid (e : Entry) (kv : Nat → Address → Nat) (s : S) : Prop :=
  match s.phase with
  | .sealed => s.entries = 0 ∧ s.reads = 0
  | .pending | .posted | .issued _ => s.entries = 1 ∧ s.reads = 0
  | .executed g v | .done g v => s.entries = 1 ∧ s.reads = 1 ∧ v = kv g e.addr

private theorem preserves (e : Entry) (kv : Nat → Address → Nat) (s : S)
    (ok : Valid e kv s) (op : Op) : Valid e kv (transition e kv s op) := by
  obtain ⟨phase,en,r⟩ := s
  cases op with
  | admit root resident lease =>
    by_cases grant : phase = .posted ∧ root = e.root ∧ lease.key = e ∧ lease.root = root ∧ resident = some lease.generation
    · obtain ⟨rfl,rfl,hk,hr,rfl⟩ := grant
      simp_all [transition,Valid]
    · simpa only [transition,grant,↓reduceIte] using ok
  | _ => cases phase <;> simp_all [transition,Valid]

theorem arbitrary_interleavings (e : Entry) (kv : Nat → Address → Nat)
    (events : List (Entry × Bool × Op)) :
    Valid e kv (events.foldl (fun s x => step e x.1 kv x.2.1 s x.2.2) {}) := by
  suffices ∀ s, Valid e kv s → Valid e kv
      (events.foldl (fun v x => step e x.1 kv x.2.1 v x.2.2) s) from this {} (by simp [Valid])
  induction events with
  | nil => exact fun _ h => h
  | cons x xs ih =>
    intro s h
    apply ih
    change Valid e kv (if e = x.1 ∧ x.2.1 = true then transition e kv s x.2.2 else s)
    split <;> first | exact preserves e kv s h _ | exact h

/-- No A.jump action occurs in the whole rescue. A's late landing performs
    the same join. Backend completion carries the single loaded value. -/
theorem b_completes_with_a_paused (e : Entry) (kv : Nat → Address → Nat) (gen a : Nat) :
    let used := (TakenOneShot.cell (consume (some e) e {} a)).st == .consumed
    let doOp := step e e kv used
    let request := doOp {} .join
    let submitted := doOp (doOp request .post) (.admit e.root (some gen) ⟨e,e.root,gen⟩)
    let ran := doOp submitted .perform
    let last := doOp (doOp (doOp ran .join) .perform) .report
    submitted.reads = 0 ∧ last = ⟨.done gen (kv gen e.addr),1,1⟩ ∧ doOp last .join = last := by
  simp [consume,TakenOneShot.step,TakenOneShot.cell,Srfi226LockFreeOneShot.stepInvoke,step,transition]

/-- From any reached cut after consumption, servicing the persistent entry,
    current lease and original backend command suffices. Never replace an
    already issued command or change its pinned page on retry. -/
theorem rescue_from_any_cut (e : Entry) (kv : Nat → Address → Nat) (s : S)
    (ok : Valid e kv s) (g : Nat) :
    let bound := match s.phase with
      | .issued n | .executed n _ | .done n _ => n
      | _ => g
    let home := homeTurn e e e.binding.ticket.wait.home kv true
    let req := home true (home false s)
    let steps : List Op := [.admit e.root (some g) ⟨e,e.root,g⟩,.perform,.report]
    steps.foldl (transition e kv) req = ⟨.done bound (kv bound e.addr),1,1⟩ := by
  obtain ⟨ph,en,r⟩ := s
  cases ph <;> simp_all [Valid,homeTurn,step,transition,List.foldl]

/-- Independent services for a persistent phase. Wrong keys and failed
    home observations are idle turns. The resident generation is selected
    when the owner admits the request. -/
def Serves (e : Entry) : Nat → Op → Prop
  | 0, .join | 1, .post | 3, .perform | 4, .report => True
  | 2, .admit root resident l =>
    root = e.root ∧ l.key = e ∧ l.root = root ∧ resident = some l.generation
  | _, _ => False

private theorem stage_step (e : Entry) (kv : Nat → Address → Nat) (s : S) (op : Op) :
    stage s.phase ≤ stage (transition e kv s op).phase ∧
    (Serves e (stage s.phase) op → stage s.phase < stage (transition e kv s op).phase) := by
  cases op with
  | admit root resident l =>
    by_cases grant : root = e.root ∧ l.key = e ∧ l.root = root ∧ resident = some l.generation <;>
      cases ph : s.phase <;> simp [transition,ph,stage,Serves,grant]
  | _ => cases ph : s.phase <;> simp [transition,ph,stage,Serves]

/-- Weak fairness is required only for a service whose phase persists.
    Other homes and retries may run between any two steps. After consume
    there is no scheduling premise about the native winner. -/
theorem fair_service_eventually_finishes (e : Entry) (kv : Nat → Address → Nat)
    (s : Nat → S) (event : Nat → Op)
    (initial : Valid e kv (s 0))
    (next : ∀ n, s (n+1) = transition e kv (s n) (event n))
    (fair : ∀ n, stage (s n).phase < 5 →
      (∀ m, n ≤ m → stage (s m).phase = stage (s n).phase) →
      ∃ m, n ≤ m ∧ Serves e (stage (s n).phase) (event m)) :
    ∃ n g, (s n).phase = .done g (kv g e.addr) ∧ (s n).entries = 1 ∧ (s n).reads = 1 := by
  have mono : ∀ {n m : Nat}, n ≤ m → stage (s n).phase ≤ stage (s m).phase := by
    intro n m h
    induction h with
    | refl => exact Nat.le_refl _
    | @step m _ ih =>
      exact Nat.le_trans ih (by rw [next m]; exact (stage_step e kv (s m) (event m)).1)
  have later (n : Nat) (openPhase : stage (s n).phase < 5) :
      ∃ m, stage (s n).phase < stage (s m).phase := by
    apply Classical.byContradiction
    intro never
    have stop (m : Nat) : stage (s m).phase ≤ stage (s n).phase :=
      Nat.ge_of_not_lt (fun h => never ⟨m,h⟩)
    have fixed (m : Nat) (hm : n ≤ m) := Nat.le_antisymm (stop m) (mono hm)
    obtain ⟨m,hm,served⟩ := fair n openPhase fixed
    rw [← fixed m hm] at served
    have adv := (stage_step e kv (s m) (event m)).2 served
    rw [← next m] at adv
    exact (Nat.not_lt_of_ge (stop (m+1))) (by rw [← fixed m hm]; exact adv)
  have reaches : ∀ k, k ≤ 5 → ∃ n, k ≤ stage (s n).phase := by
    intro k
    induction k with
    | zero => exact fun _ => ⟨0,Nat.zero_le _⟩
    | succ k ih =>
      intro hk
      obtain ⟨n,hn⟩ := ih (by omega)
      by_cases enough : k+1 ≤ stage (s n).phase
      · exact ⟨n,enough⟩
      · obtain ⟨m,hm⟩ := later n (by omega)
        exact ⟨m,by omega⟩
  have valid (n : Nat) : Valid e kv (s n) := by
    induction n with
    | zero => exact initial
    | succ n ih => rw [next]; exact preserves e kv _ ih _
  obtain ⟨n,hn⟩ := reaches 5 (by decide)
  have ok := valid n
  cases ph : (s n).phase with
  | done g v =>
    rw [Valid,ph] at ok
    obtain ⟨en,r,rfl⟩ := ok
    exact ⟨n,g,ph,en,r⟩
  | _ => simp [ph,stage] at hn

/-- Public in-flight ticket cannot distinguish paused-before-load from
    paused-after-load-before-receipt. Reissuing on timeout is unsafe. -/
def visibleIssued : Phase → Option Nat
  | .issued g | .executed g _ => some g
  | _ => none
theorem ambiguous_retry (retry : Option Nat → Bool) (g v : Nat) :
    ¬ (retry (visibleIssued (.issued g)) = true ∧ retry (visibleIssued (.executed g v)) = false) := by
  simp [visibleIssued]

end Kontinuum.HomeEntryRead
