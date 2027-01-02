-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PrefillService.ResourceAdmission

namespace Kontinuum.PrefillService.ResourceAdmission
open LeanPoo.Functional.ComponentPublication
open LeanPoo.Functional.Transformation

namespace CursorReserve

/-- The registry selects one of these paths at suffix admission. -/
inductive Family where
  | mixed | sequential
  deriving DecidableEq

def profile (f : Family) (capacity : Nat) (bStart : Nat := 21) (inputs : Nat := 3) : Lane :=
  { toy with arena := capacity, bStart := bStart, inputs := inputs, path := match f with
    | .mixed => toy.path
    | .sequential => separate.path }

def rounds : Family → Nat | .mixed => 3 | .sequential => 9

/-- Use the earlier ten-page example to locate the last live or owed B write.
    The universal proof below checks that the smaller result funds every step
    for every permitted reading and that a smaller arena can fail. -/
def reference (f : Family) := run (profile f toy.arena) 2 sample

def minimum (f : Family) : Nat :=
  let p := profile f toy.arena
  let beforeLast := reference f (rounds f - 1)
  need p p.otherMax p.cowMax beforeLast.ledger.bServed

theorem lastGrant (f : Family) :
    (∀ i : Fin (rounds f), 0 < (reference f i).ledger.remaining) ∧
    (reference f (rounds f)).ledger.remaining = 0 ∧
    toy.bStart + (reference f (rounds f - 1)).ledger.bServed =
      (match f with | .mixed => 23 | .sequential => 27) ∧
    (reference f (rounds f)).fresh = (match f with | .mixed => true | .sequential => false) := by
  cases f <;> decide

theorem cursorMinima : minimum .mixed = 8 ∧ minimum .sequential = 9 := by decide

def InBounds (r : Reading) : Prop :=
  r.other ≤ 2 ∧ r.cow ≤ 1 ∧ r.size ≤ 1 ∧ r.queued ≤ 1 ∧ r.legal = true

/-- Check each live B write, including the promised B after a last A-only
    grant. A last mixed grant already includes its B. Capacity after the
    suffix and its outstanding reservation is outside this certificate. -/
def FundedFinish (p : Lane) (read : Nat → Reading) : Prop :=
  ∃ n, (run p 2 read n).ledger.remaining = 0 ∧ ∀ i < n,
    need p (read i).other (read i).cow (run p 2 read i).ledger.bServed ≤ p.arena

def Guarantees (f : Family) (capacity : Nat) : Prop :=
  ∀ read, (∀ i < rounds f, InBounds (read i)) → FundedFinish (profile f capacity) read

/-- At each reachable ledger the full set of allowed readings agrees on the
    retirement. The sequential opening can have two different quotes. -/
theorem transitionTable (f : Family) :
    ∀ (i : Fin (rounds f)) (o : Fin 3) (c sz q : Fin 2),
    let r : Reading := ⟨o,c,sz,q,true⟩
    let p := profile f (minimum f)
    let s := reference f i
    need p r.other r.cow s.ledger.bServed ≤ minimum f ∧
      s.step p 2 r = reference f (i.val+1) := by
  cases f <;> decide

theorem fundedStep (f : Family) (cap : Nat) (large : minimum f ≤ cap)
    (s : Round) (r : Reading)
    (fits : need (profile f (minimum f)) r.other r.cow s.ledger.bServed ≤ minimum f) :
    s.step (profile f cap) 2 r = s.step (profile f (minimum f)) 2 r := by
  have fitsCap := Nat.le_trans fits large
  have eqReady : ready (profile f cap) r s.ledger.bServed s.fresh ↔
      ready (profile f (minimum f)) r s.ledger.bServed s.fresh := by
    constructor
    · rintro ⟨hf,hl,_,ht⟩; exact ⟨hf,hl,fits,ht⟩
    · rintro ⟨hf,hl,_,ht⟩; exact ⟨hf,hl,fitsCap,ht⟩
  simp only [Round.step,quote,eqReady]
  rfl

theorem transition (f : Family) {cap i : Nat} (large : minimum f ≤ cap)
    (hi : i < rounds f) (r : Reading) (hr : InBounds r) :
    let p := profile f cap
    let s := reference f i
    need p r.other r.cow s.ledger.bServed ≤ cap ∧ s.step p 2 r = reference f (i+1) := by
  obtain ⟨o,c,sz,q,l⟩ := r
  obtain ⟨ho,hc,hs,hq,rfl⟩ := hr
  dsimp only at ho hc hs hq
  obtain ⟨fits,step⟩ := transitionTable f ⟨i,hi⟩ ⟨o,by omega⟩ ⟨c,by omega⟩
    ⟨sz,by omega⟩ ⟨q,by omega⟩
  exact ⟨Nat.le_trans fits large,(fundedStep f cap large _ _ fits).trans step⟩

theorem followsCursor (f : Family) {cap : Nat} (large : minimum f ≤ cap)
    (read : Nat → Reading) (n : Nat) (hn : n ≤ rounds f)
    (valid : ∀ i < n, InBounds (read i)) :
    run (profile f cap) 2 read n = reference f n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    change (run _ 2 read n).step _ 2 (read n) = _
    rw [ih (by omega) (fun i hi => valid i (by omega))]
    exact (transition f large (by omega) _ (valid n (by omega))).2

theorem enough (f : Family) {cap : Nat} (large : minimum f ≤ cap) :
    Guarantees f cap := by
  intro read valid
  have same (i : Nat) (hi : i ≤ rounds f) :=
    followsCursor f large read i hi (fun t ht => valid t (by omega))
  refine ⟨rounds f,?_,?_⟩
  · rw [same _ (Nat.le_refl _)]
    exact (lastGrant f).2.1
  · intro i hi
    rw [same i (by omega)]
    exact (transition f large hi _ (valid i hi)).1

theorem maximumLoad (i : Nat) : InBounds (sample i) := by
  dsimp [InBounds,sample]; decide

theorem entryFloor (f : Family) {cap : Nat}
    (finish : FundedFinish (profile f cap) sample) : 8 ≤ cap := by
  obtain ⟨n,done,paid⟩ := finish
  cases n with
  | zero => contradiction
  | succ n =>
    have initial := paid 0 (Nat.zero_lt_succ _)
    simpa [need,profile,run,startRound,sample,toy,pages] using initial

/-- With eight occupied pages, the sequential prefix has two A inputs left
    when B first needs position 24. No funded continuation can cross it. -/
theorem sequentialEightFails : ¬ FundedFinish (profile .sequential 8) sample := by
  intro ⟨n,done,paid⟩
  by_cases h : n < 5
  · have pending : ∀ i : Fin 5, (run (profile .sequential 8) 2 sample i).ledger.remaining ≠ 0 := by decide
    exact pending ⟨n,h⟩ done
  · have atOpening := paid 4 (by omega)
    change 9 ≤ 8 at atOpening
    omega

/-- Executable lower-bound witness. All four preceding commands fit, and
    position 24 is the next actual B write with two A inputs still pending. -/
theorem sequentialOpening :
    let p := profile .sequential 8
    let s := run p 2 sample 4
    (∀ i : Fin 4, need p 2 1 (run p 2 sample i).ledger.bServed ≤ 8) ∧
    s.ledger.remaining = 2 ∧ p.bStart + s.ledger.bServed = 24 ∧
    boundary p s.ledger.bServed ∧ need p 2 1 s.ledger.bServed = 9 := by decide

theorem guarantee_iff (f : Family) (cap : Nat) : Guarantees f cap ↔ minimum f ≤ cap := by
  refine ⟨?_,enough f⟩
  intro certified
  have finish := certified sample (fun i _ => maximumLoad i)
  have floor := entryFloor f finish
  cases f with
  | mixed => exact floor
  | sequential =>
    change 9 ≤ cap
    by_cases h : cap = 8
    · subst cap; exact False.elim (sequentialEightFails finish)
    · omega

theorem eitherPath_iff (cap : Nat) : (∀ f, Guarantees f cap) ↔ 9 ≤ cap := by
  constructor
  · intro both; exact (guarantee_iff .sequential cap).mp (both .sequential)
  · intro h f
    apply (guarantee_iff f cap).mpr
    cases f <;> simp only [cursorMinima.1,cursorMinima.2] <;> omega

/-- With no queue at an opening, three mixed grants write three B positions.
    Three standalone A grants each follow two B services and the last owes B. -/
def span : Family → Nat | .mixed => 3 | .sequential => 7

def minimumAt (f : Family) (bStart : Nat) := 5 + pages (bStart + span f) 8

def guaranteesAt (f : Family) (bStart cap : Nat) : Prop :=
  ∀ read, (∀ i < rounds f + 1, InBounds (read i)) → FundedFinish (profile f cap bStart) read

def initial : Round := ⟨⟨0,3,0,0⟩,true⟩

/-- Project a funded dispatch onto its page offset. Use the actual quote,
    chooser and retirement at the same size and queue, with enough space for
    this one command. The induction below discharges that space obligation. -/
def offsetStep (f : Family) (offset : Nat) (s : Round) (size queued : Nat) :=
  let cap := need (profile f 0 offset) 0 0 s.ledger.bServed
  s.step (profile f cap offset) 2 ⟨0,0,size,queued,true⟩

theorem projectStep (f : Family) (bStart cap : Nat) (s : Round) (r : Reading)
    (live : r.legal = true)
    (fits : need (profile f cap bStart) r.other r.cow s.ledger.bServed ≤ cap) :
    s.step (profile f cap bStart) 2 r = offsetStep f (bStart % 8) s r.size r.queued := by
  let offset := bStart % 8
  let refCap := need (profile f 0 offset) 0 0 s.ledger.bServed
  let ref := profile f refCap offset
  let clean : Reading := ⟨0,0,r.size,r.queued,true⟩
  have phase : boundary (profile f cap bStart) s.ledger.bServed ↔ boundary ref s.ledger.bServed := by
    change (bStart + _) % 8 = 0 ↔ (bStart % 8 + _) % 8 = 0
    rw [Nat.mod_add_mod]
  have ok : ready (profile f cap bStart) r s.ledger.bServed s.fresh ↔
      ready ref clean s.ledger.bServed s.fresh := by
    unfold ready
    simp only [phase]
    constructor
    · rintro ⟨fresh,_,_,time⟩; exact ⟨fresh,rfl,Nat.le_refl _,time⟩
    · rintro ⟨fresh,_,_,time⟩; exact ⟨fresh,live,fits,time⟩
  change s.step _ 2 r = s.step ref 2 clean
  simp only [Round.step,quote,ok,phase]
  rfl

def successors (f : Family) (offset : Nat) (s : Round) : List Round :=
  [offsetStep f offset s 0 0, offsetStep f offset s 0 1,
   offsetStep f offset s 1 0, offsetStep f offset s 1 1].eraseDups

theorem successorMem (f : Family) (offset : Nat) (s : Round)
    (r : Reading) (valid : InBounds r) :
    offsetStep f offset s r.size r.queued ∈ successors f offset s := by
  obtain ⟨_,_,hs,hq,_⟩ := valid
  rcases (show r.size = 0 ∨ r.size = 1 by omega) with hs|hs <;>
    rcases (show r.queued = 0 ∨ r.queued = 1 by omega) with hq|hq <;>
    simp [successors,List.mem_eraseDups,hs,hq]

/-- Check the peak before every grant. Terminate as soon as A finishes.
    At each new round both queue values are available again. -/
def covered (f : Family) (offset : Nat) : Nat → Round → Bool
  | 0, s => decide (s.ledger.remaining = 0)
  | k+1, s => decide (s.ledger.remaining = 0) ||
      (decide (5 + pages (offset+s.ledger.bServed+1) 8 ≤ minimumAt f offset) &&
       (successors f offset s).all (covered f offset k))

theorem allOffsetsCovered (f : Family) :
    ∀ o : Fin 8, covered f o (rounds f + 1) initial = true := by
  cases f <;> decide

theorem profileNeed (f : Family) (cap bStart other cow b : Nat) :
    need (profile f cap bStart) other cow b = other+cow+2+pages (bStart+b+1) 8 := by
  simp [need,profile,toy,pages]

theorem liftRoom (f : Family) (bStart cap b : Nat) (r : Reading) (valid : InBounds r)
    (large : minimumAt f bStart ≤ cap)
    (room : 5 + pages (bStart % 8 + b + 1) 8 ≤ minimumAt f (bStart % 8)) :
    need (profile f cap bStart) r.other r.cow b ≤ cap := by
  obtain ⟨ho,hc,_,_,_⟩ := valid
  rw [profileNeed]
  simp only [minimumAt,pages] at room large ⊢
  omega

theorem coveredFinishes (f : Family) (bStart cap : Nat) (large : minimumAt f bStart ≤ cap)
    (read : Nat → Reading) (valid : ∀ i < rounds f + 1, InBounds (read i)) (fuel t : Nat)
    (ht : t + fuel ≤ rounds f + 1)
    (cover : covered f (bStart % 8) fuel (run (profile f cap bStart) 2 read t) = true) :
    ∃ n, t ≤ n ∧ n ≤ t+fuel ∧ (run (profile f cap bStart) 2 read n).ledger.remaining = 0 ∧
      ∀ i, t ≤ i → i < n → need (profile f cap bStart) (read i).other (read i).cow
        (run (profile f cap bStart) 2 read i).ledger.bServed ≤ cap := by
  induction fuel generalizing t with
  | zero =>
    exact ⟨t,by omega,by omega,of_decide_eq_true cover,by intros; omega⟩
  | succ fuel ih =>
    simp only [covered,Bool.or_eq_true,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true] at cover
    rcases cover with done | ⟨room,children⟩
    · exact ⟨t,by omega,by omega,done,by intros; omega⟩
    · have vr := valid t (by omega)
      have paid := liftRoom f bStart cap _ _ vr large room
      have next := children _ (successorMem f (bStart % 8) _ _ vr)
      rw [← projectStep f bStart cap _ _ vr.2.2.2.2 paid] at next
      obtain ⟨n,hn,limit,done,fees⟩ := ih (t+1) (by omega) next
      refine ⟨n,by omega,by omega,done,?_⟩
      intro i first last
      by_cases now : i = t
      · subst i; exact paid
      · exact fees i (by omega) last

def zeroQueue (f : Family) (offset : Nat) : Nat → Round
  | 0 => initial
  | n+1 => offsetStep f offset (zeroQueue f offset n) 1 0

theorem witnessPrefix (f : Family) :
    ∀ o : Fin 8, (∀ i : Fin (rounds f), (zeroQueue f o i).ledger.remaining ≠ 0) ∧
      (zeroQueue f o (rounds f)).ledger.remaining = 0 ∧
      (zeroQueue f o (rounds f - 1)).ledger.bServed + 1 = span f := by
  cases f <;> decide

def peakLoad (_ : Nat) : Reading := ⟨2,1,1,0,true⟩

theorem witnessFloor (f : Family) (bStart cap : Nat)
    (finish : FundedFinish (profile f cap bStart) peakLoad) : minimumAt f bStart ≤ cap := by
  obtain ⟨n,done,paid⟩ := finish
  let o : Fin 8 := ⟨bStart % 8,Nat.mod_lt _ (by decide)⟩
  have same (i : Nat) (hi : i ≤ n) :
      run (profile f cap bStart) 2 peakLoad i = zeroQueue f o i := by
    induction i with
    | zero => rfl
    | succ i ih =>
      change (run _ 2 peakLoad i).step _ 2 (peakLoad i) = _
      rw [projectStep f bStart cap _ _ rfl (paid i (by omega)),ih (by omega)]
      rfl
  obtain ⟨pending,_,writes⟩ := witnessPrefix f o
  have last : rounds f - 1 < n := by
    have enoughRounds : rounds f ≤ n := by
      apply Nat.le_of_not_lt
      intro h
      exact pending ⟨n,by omega⟩ (same n (by omega) ▸ done)
    have pos : 0 < rounds f := by cases f <;> decide
    omega
  have charge := paid (rounds f - 1) last
  rw [same _ (by omega)] at charge
  rw [profileNeed, Nat.add_assoc bStart, writes] at charge
  exact charge

/-- Exact total arena for every starting cursor and independently changing
    in-envelope readings. One zero-queue, peak-occupancy trace proves necessity. -/
theorem guaranteeAt_iff (f : Family) (bStart cap : Nat) :
    guaranteesAt f bStart cap ↔ minimumAt f bStart ≤ cap := by
  constructor
  · intro h; exact witnessFloor f bStart cap (h peakLoad (fun _ _ => by dsimp [InBounds,peakLoad]; decide))
  · intro large read valid
    obtain ⟨n,_,_,done,fees⟩ := coveredFinishes f bStart cap large read valid (rounds f + 1) 0 (by omega)
      (allOffsetsCovered f ⟨bStart % 8,Nat.mod_lt _ (by decide)⟩)
    exact ⟨n,done,fun i hi => fees i (Nat.zero_le _) hi⟩

/-- The base page number translates the total one-for-one. The next page is
    required at offsets 6–7 for mixed and 2–7 for sequential service. -/
theorem minimumByOffset (f : Family) (bStart : Nat) :
    minimumAt f bStart = bStart / 8 + 6 +
      (if bStart % 8 ≥ (match f with | .mixed => 6 | .sequential => 2) then 1 else 0) := by
  cases f <;> simp only [minimumAt,span,pages] <;> split <;> omega

theorem cursor23Opening :
    let p := profile .mixed 9 23
    let free := run p 2 peakLoad
    let busy := run p 2 sample
    (free 2).ledger.remaining = 1 ∧ (free 3).ledger.remaining = 0 ∧
    (busy 2).ledger.remaining = 2 ∧ (busy 3).ledger.remaining = 1 ∧
    (busy 4).ledger.remaining = 0 ∧
    (free 3).ledger.bServed = 3 ∧ (busy 4).ledger.bServed = 4 ∧
    let solo := run (profile .sequential 9 23) 2 sample 9
    solo.ledger.remaining = 0 ∧ solo.fresh = false ∧ 23 + solo.ledger.bServed = 29 := by decide


end CursorReserve
end Kontinuum.PrefillService.ResourceAdmission
