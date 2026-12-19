-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PrefillService.CursorReserve

namespace Kontinuum.PrefillService.ResourceAdmission.CursorReserve
open LeanPoo.Functional.ComponentPublication
open LeanPoo.Functional.Transformation

namespace Suffix

/-- Last possible grant position. At a busy opening the next position is
    ordinary. After a grant the next eligible position is one or two ahead. -/
def late (x : Nat) := if x % 8 = 0 then x+1 else x
def stride : Family → Nat | .mixed => 1 | .sequential => 2
def last (f : Family) : Nat → Nat → Nat
  | 0, candidate => late candidate
  | k+1, candidate => last f k (late candidate + stride f)

def unpaidSkips (f : Family) (skipped : Nat) : Nat :=
  match f with | .mixed => 0 | .sequential => 2-skipped

/-- k counts the inputs after the first. The final sequential reservation
    includes B at the last grant position, even before B consumes it. -/
def minimumPages (f : Family) (b k : Nat) :=
  3 + pages (12+(k+1)) 8 + pages (last f k (b+unpaidSkips f 0)+1) 8

private theorem late_ge (x : Nat) : x ≤ late x := by simp [late]; split <;> omega
private theorem late_mono {x y : Nat} (h : x ≤ y) : late x ≤ late y := by
  by_cases eq : x = y
  · simp [eq]
  · unfold late; split <;> split <;> omega

private theorem last_ge (f : Family) (k x : Nat) : x ≤ last f k x := by
  induction k generalizing x with
  | zero => exact late_ge x
  | succ k ih => exact Nat.le_trans (by have := late_ge x; omega) (ih (late x + stride f))

private theorem last_mono (f : Family) (k : Nat) {x y : Nat} (h : x ≤ y) :
    last f k x ≤ last f k y := by
  induction k generalizing x y with
  | zero => exact late_mono h
  | succ k ih => exact ih (Nat.add_le_add_right (late_mono h) _)

private theorem last_delay (f : Family) (k x : Nat) (edge : x % 8 = 0) :
    last f k (x+1) = last f k x := by
  have off : (x+1) % 8 ≠ 0 := by omega
  cases k <;> simp [last,late,off,edge]

private def pos (b : Nat) (s : Round) := b + s.ledger.bServed
private def frontier (f : Family) (b : Nat) (s : Round) :=
  match s.ledger.remaining with
  | 0 => match f with | .mixed => pos b s - 1 | .sequential => pos b s
  | k+1 => last f k (pos b s + unpaidSkips f s.ledger.skipped)

private def coherent (f : Family) (s : Round) : Prop :=
  s.fresh = true ∨ (f = .sequential ∧ s.ledger.skipped = 0)

private def bOnly (s : Round) : Round :=
  ⟨⟨s.ledger.epoch+1,s.ledger.remaining,min 2 (s.ledger.skipped+1),s.ledger.bServed+1⟩,true⟩
private def grant (f : Family) (s : Round) : Round :=
  ⟨⟨s.ledger.epoch+1,s.ledger.remaining-1,0,
    s.ledger.bServed + (match f with | .mixed => 1 | .sequential => 0)⟩,
    match f with | .mixed => true | .sequential => false⟩

private theorem dispatch (f : Family) (cap b n : Nat) (s : Round) (r : Reading)
    (pending : s.ledger.remaining ≠ 0) (coh : coherent f s) (valid : InBounds r)
    (paid : need (profile f cap b n) r.other r.cow s.ledger.bServed ≤ cap) :
    s.step (profile f cap b n) 2 r =
      (if unpaidSkips f s.ledger.skipped = 0 ∧ (pos b s % 8 ≠ 0 ∨ r.queued = 0)
        then grant f s else bOnly s) := by
  let p := profile f cap b n
  let z := pos b s
  have ticks : p.path.ticks r.size = 8 := by
    cases f <;> simp [p,profile,toy,separate,Path.ticks,fixedCost,ResourceContract.compose,AffineBound.apply]
  have on : ready p r s.ledger.bServed s.fresh ↔
      s.fresh = true ∧ (z % 8 ≠ 0 ∨ r.queued = 0) := by
    unfold ready
    rw [ticks]
    change (_ ∧ _ ∧ _ ∧ r.queued+8+(if z % 8 = 0 then 2 else 0) ≤ 10) ↔ _
    have hq := valid.2.2.2.1
    have fits : need p r.other r.cow s.ledger.bServed ≤ p.arena := paid
    simp only [valid.2.2.2.2,fits,true_and]
    split <;> simp_all <;> omega
  change s.step p 2 r = _
  by_cases hr : ready p r s.ledger.bServed s.fresh
  · obtain ⟨_,timely⟩ := on.mp hr
    have safe := (quote_ok p r s.ledger.bServed s.ledger.remaining s.fresh hr (by omega))
    cases f with
    | mixed =>
      have unit : (quote p r s.ledger.bServed s.fresh).mixed = 1 := by
        simp only [quote,hr,↓reduceIte]; rfl
      change pos b s % 8 ≠ 0 ∨ r.queued = 0 at timely
      simp [Round.step,commit,install,advance,choose,unit,pending,grant,applyGrant,
        unpaidSkips,show 1 ≤ s.ledger.remaining by omega,timely]
    | sequential =>
      have noMixed : (quote p r s.ledger.bServed s.fresh).mixed = 0 := by simp only [quote,hr,↓reduceIte]; rfl
      have solo : soloOK (quote p r s.ledger.bServed s.fresh) = true := by simpa [opportunity,noMixed] using safe
      change pos b s % 8 ≠ 0 ∨ r.queued = 0 at timely
      have due : 2 - s.ledger.skipped = 0 ↔ 2 ≤ s.ledger.skipped := by omega
      by_cases age : 2 ≤ s.ledger.skipped <;>
        simp [Round.step,commit,install,advance,choose,noMixed,solo,pending,age,unpaidSkips,
          due,timely,applyGrant,grant,bOnly]
  · have off : ¬ (unpaidSkips f s.ledger.skipped = 0 ∧ (z % 8 ≠ 0 ∨ r.queued = 0)) := by
      rintro ⟨due,timely⟩
      apply hr
      apply on.mpr
      refine ⟨?_,timely⟩
      rcases coh with fresh | ⟨rfl,age⟩
      · exact fresh
      · simp [unpaidSkips,age] at due
    change ¬ (unpaidSkips f s.ledger.skipped = 0 ∧ (pos b s % 8 ≠ 0 ∨ r.queued = 0)) at off
    simp [Round.step,commit,install,advance,choose,quote,hr,pending,soloOK,off,applyGrant,bOnly]

private theorem current_le (f : Family) (b : Nat) (s : Round) (pending : s.ledger.remaining ≠ 0) :
    pos b s ≤ frontier f b s := by
  cases h : s.ledger.remaining with
  | zero => contradiction
  | succ k =>
    simp only [frontier,h]
    exact Nat.le_trans (Nat.le_add_right ..) (last_ge ..)

private theorem moveGrant (f : Family) (b : Nat) (s : Round)
    (pending : s.ledger.remaining ≠ 0) (due : unpaidSkips f s.ledger.skipped = 0) :
    frontier f b (grant f s) ≤ frontier f b s ∧
    (pos b s % 8 ≠ 0 → frontier f b (grant f s) = frontier f b s) ∧
    ((grant f s).ledger.remaining = 0 → frontier f b (grant f s) = pos b s) := by
  cases h : s.ledger.remaining with
  | zero => contradiction
  | succ k =>
    cases k with
    | zero =>
      have finalPos : frontier f b (grant f s) = pos b s := by
        cases f <;> simp [frontier,grant,h,pos]
      have old : frontier f b s = late (pos b s) := by simp [frontier,h,due,last]
      rw [finalPos,old]
      exact ⟨late_ge _,fun off => by simp [late,off],fun _ => rfl⟩
    | succ k =>
      have next : frontier f b (grant f s) = last f k (pos b s + stride f) := by
        cases f <;> simp [frontier,grant,h,pos,stride,unpaidSkips,Nat.add_assoc]
      rw [next]
      simp only [frontier,h,due,Nat.add_zero,last]
      exact ⟨last_mono f k (Nat.add_le_add_right (late_ge _) _),
        fun off => by simp [late,off],by simp [grant,h]⟩

private theorem moveB (f : Family) (b : Nat) (s : Round) (pending : s.ledger.remaining ≠ 0)
    (miss : unpaidSkips f s.ledger.skipped ≠ 0 ∨ pos b s % 8 = 0) :
    frontier f b (bOnly s) = frontier f b s := by
  cases h : s.ledger.remaining with
  | zero => contradiction
  | succ k =>
    have hb : (bOnly s).ledger.remaining = k+1 := h
    simp only [frontier,hb,h]
    by_cases due : unpaidSkips f s.ledger.skipped = 0
    · have edge := miss.resolve_left (by simpa using due)
      have due' : unpaidSkips f (bOnly s).ledger.skipped = 0 := by
        cases f <;> simp [unpaidSkips,bOnly] at * <;> omega
      simp only [due,due',Nat.add_zero]
      have next : pos b (bOnly s) = pos b s + 1 := by simp [pos,bOnly,Nat.add_assoc]
      rw [next,last_delay f k _ edge]
    · congr 1
      cases f <;> simp [unpaidSkips,pos,bOnly] at * <;> omega

private def credits (f : Family) (remaining : Nat) : Nat :=
  match f with | .mixed => 1 | .sequential => remaining

private structure Movement (f : Family) (b q : Nat) (s next : Round) : Prop where
  valid : coherent f next
  bound : frontier f b next ≤ frontier f b s
  tight : q = 1 → frontier f b next = frontier f b s
  finalPos : next.ledger.remaining = 0 → frontier f b next = pos b s
  clock : credits f next.ledger.remaining + pos b s + 1 = credits f s.ledger.remaining + pos b next

private theorem movement (f : Family) (cap b n : Nat) (s : Round) (r : Reading)
    (pending : s.ledger.remaining ≠ 0) (coh : coherent f s) (valid : InBounds r)
    (paid : need (profile f cap b n) r.other r.cow s.ledger.bServed ≤ cap) :
    Movement f b r.queued s (s.step (profile f cap b n) 2 r) := by
  rw [dispatch f cap b n s r pending coh valid paid]
  split
  · rename_i yes
    obtain ⟨bound,tight,finish⟩ := moveGrant f b s pending yes.1
    refine ⟨?_,bound,fun busy => tight (yes.2.resolve_right (by omega)),finish,?_⟩
    · cases f <;> simp [coherent,grant]
    · cases f <;> simp [credits,grant,pos] <;> omega
  · rename_i no
    have miss : unpaidSkips f s.ledger.skipped ≠ 0 ∨ pos b s % 8 = 0 := by
      by_cases due : unpaidSkips f s.ledger.skipped = 0
      · right; apply Decidable.byContradiction; intro off; exact no ⟨due,Or.inl off⟩
      · exact Or.inl due
    have same := moveB f b s pending miss
    exact ⟨Or.inl rfl,Nat.le_of_eq same,fun _ => same,fun h => False.elim (pending h),
      by simp [bOnly,pos,Nat.add_assoc]⟩

def total (f : Family) (b : Nat) : Nat → Nat
  | 0 => 0
  | k+1 => minimumPages f b k

/-- Worst successful retirement count through the final A grant. -/
def horizon (f : Family) (b : Nat) : Nat → Nat
  | 0 => 0
  | k+1 => last f k (b+unpaidSkips f 0) + credits f (k+1) - b

def GuaranteesAll (f : Family) (b n cap : Nat) : Prop :=
  ∀ read, (∀ t < horizon f b n, InBounds (read t)) → FundedFinish (profile f cap b n) read

private theorem funded (f : Family) (cap b k : Nat) (large : minimumPages f b k ≤ cap)
    (r : Reading) (vr : InBounds r) (s : Round)
    (fits : pos b s ≤ last f k (b+unpaidSkips f 0)) :
    need (profile f cap b (k+1)) r.other r.cow s.ledger.bServed ≤ cap := by
  obtain ⟨ho,hc,_,_,_⟩ := vr
  change r.other+r.cow+pages (12+(k+1)) 8+pages (pos b s+1) 8 ≤ cap
  unfold minimumPages at large
  have hp : pages (pos b s+1) 8 ≤ pages (last f k (b+unpaidSkips f 0)+1) 8 :=
    Nat.div_le_div_right (by omega)
  omega

theorem completesBy (f : Family) (b k cap : Nat) (large : minimumPages f b k ≤ cap)
    (read : Nat → Reading) (valid : ∀ t < horizon f b (k+1), InBounds (read t)) :
    ∃ t, t ≤ horizon f b (k+1) ∧ (run (profile f cap b (k+1)) 2 read t).ledger.remaining = 0 ∧
      ∀ i < t, (run (profile f cap b (k+1)) 2 read i).ledger.remaining ≠ 0 ∧
      need (profile f cap b (k+1)) (read i).other (read i).cow
        (run (profile f cap b (k+1)) 2 read i).ledger.bServed ≤ cap := by
  let p := profile f cap b (k+1)
  let trace := run p 2 read
  let goal := last f k (b+unpaidSkips f 0)
  have walk (fuel t : Nat) (budget : t+fuel ≤ horizon f b (k+1))
      (rank : goal+credits f (trace t).ledger.remaining - pos b (trace t) ≤ fuel)
      (coh : coherent f (trace t)) (bound : frontier f b (trace t) ≤ goal)
      (paid : ∀ i < t, (trace i).ledger.remaining ≠ 0 ∧
        need p (read i).other (read i).cow (trace i).ledger.bServed ≤ cap) :
      ∃ u, u ≤ horizon f b (k+1) ∧ (trace u).ledger.remaining = 0 ∧ ∀ i < u,
        (trace i).ledger.remaining ≠ 0 ∧ need p (read i).other (read i).cow (trace i).ledger.bServed ≤ cap := by
    induction fuel generalizing t with
    | zero =>
      by_cases done : (trace t).ledger.remaining = 0
      · exact ⟨t,by omega,done,paid⟩
      · have atPos := Nat.le_trans (current_le f b _ done) bound
        have positive : 0 < credits f (trace t).ledger.remaining := by cases f <;> simp [credits] <;> omega
        omega
    | succ fuel ih =>
      by_cases done : (trace t).ledger.remaining = 0
      · exact ⟨t,by omega,done,paid⟩
      have atPos := Nat.le_trans (current_le f b _ done) bound
      have vr := valid t (by omega)
      have room := funded f cap b k large _ vr _ atPos
      have step : Movement f b (read t).queued (trace t) (trace (t+1)) := movement f cap b _ _ _ done coh vr room
      apply ih (t+1) (by omega) (by have := step.clock; omega) step.valid (Nat.le_trans step.bound bound)
      intro i hi
      by_cases now : i = t
      · subst i; exact ⟨done,room⟩
      · exact paid i (by omega)
  exact walk (horizon f b (k+1)) 0 (by simp) (by simp [horizon,trace,p,run,startRound,profile,toy,pos,goal])
    (Or.inl rfl) (by simp [frontier,trace,p,run,startRound,profile,toy,pos,goal]) (by intros; omega)

private theorem necessary (f : Family) (b k cap : Nat)
    (finish : FundedFinish (profile f cap b (k+1)) sample) : minimumPages f b k ≤ cap := by
  let p := profile f cap b (k+1)
  let trace := run p 2 sample
  let goal := last f k (b+unpaidSkips f 0)
  obtain ⟨n,done,paid⟩ := finish
  have follow (i : Nat) (hi : i ≤ n) : minimumPages f b k ≤ cap ∨
      (coherent f (trace i) ∧ frontier f b (trace i) = goal ∧ (trace i).ledger.remaining ≠ 0) := by
    induction i with
    | zero =>
      exact Or.inr ⟨Or.inl rfl,by simp [frontier,trace,p,run,startRound,profile,toy,pos,goal],Nat.succ_ne_zero _⟩
    | succ i ih =>
      obtain result | ⟨coh,eq,pending⟩ := ih (by omega)
      · exact Or.inl result
      have room := paid i (by omega)
      have step : Movement f b 1 (trace i) (trace (i+1)) :=
        movement f cap b _ _ (sample i) pending coh (maximumLoad _) room
      have next := (step.tight rfl).trans eq
      by_cases finalA : (trace (i+1)).ledger.remaining = 0
      · have atLast := (step.finalPos finalA).symm.trans next
        change 3+pages (12+(k+1)) 8+pages (pos b (trace i)+1) 8 ≤ cap at room
        rw [atLast] at room
        exact Or.inl room
      · exact Or.inr ⟨step.valid,next,finalA⟩
  exact (follow n (Nat.le_refl _)).resolve_right (fun h => h.2.2 done)

/-- Exact reservation over every legal schedule, at every length and phase.
    For an empty suffix there is no command or owed B in this admission. -/
theorem capacity_iff (f : Family) (b n cap : Nat) : GuaranteesAll f b n cap ↔ total f b n ≤ cap := by
  cases n with
  | zero => exact ⟨fun _ => Nat.zero_le _,fun _ _ _ => ⟨0,rfl,by intros; omega⟩⟩
  | succ k =>
    refine ⟨fun h => necessary f b k cap (h sample (fun t _ => maximumLoad t)),?_⟩
    intro large read valid
    obtain ⟨t,_,done,paid⟩ := completesBy f b k cap large read valid
    exact ⟨t,done,fun i hi => (paid i hi).2⟩

/-- Count ordinary positions strictly before x, then invert their rank. -/
def ordinaryBefore (x : Nat) := x - (x+7)/8
def ordinaryAt (rank : Nat) := rank + rank/7 + 1

theorem mixedLast (k x : Nat) :
    last .mixed k x = ordinaryAt (ordinaryBefore x + k) := by
  induction k generalizing x with
  | zero =>
    simp only [last,Nat.add_zero,ordinaryBefore,ordinaryAt,late]
    split <;> omega
  | succ k ih =>
    have next : ordinaryBefore (late x+1) = ordinaryBefore x+1 := by
      unfold ordinaryBefore late; split <;> omega
    simp only [last,stride,ih,next]
    congr 1; omega

/-- A missed eligible even position shifts every later sequential candidate
    to odd. Before that shift the k+1 candidates are x,x+2,...,x+2k. -/
def sequentialDelay (k x : Nat) :=
  if x%2 = 0 ∧ (x+7)/8 ≤ (x+2*k)/8 then 1 else 0

theorem sequentialLast (k x : Nat) :
    last .sequential k x = x+2*k+sequentialDelay k x := by
  induction k generalizing x with
  | zero =>
    simp only [last,late,sequentialDelay,Nat.mul_zero,Nat.add_zero]
    split <;> split <;> omega
  | succ k ih =>
    simp only [last,stride,ih,late,sequentialDelay]
    split <;> split <;> split <;> omega

theorem sequentialPages (b k : Nat) :
    minimumPages .sequential b k =
    3 + pages (12+(k+1)) 8 + pages (b+2*(k+1)+1) 8 := by
  simp only [minimumPages,unpaidSkips,Nat.sub_zero,sequentialLast,sequentialDelay,pages]
  split <;> omega

def mixedDelay (b n : Nat) := (n - (8-b%8)%8 + 6)/7

theorem mixedPages (b k : Nat) :
    minimumPages .mixed b k = 3 + pages (12+(k+1)) 8 +
      pages (b+(k+1)+mixedDelay b (k+1)) 8 := by
  simp only [minimumPages,unpaidSkips,Nat.add_zero,mixedLast,ordinaryAt,ordinaryBefore,mixedDelay]
  congr 2 <;> omega

theorem roundsByPath (b k : Nat) :
    horizon .mixed b (k+1) = k+1+mixedDelay b (k+1) ∧
    horizon .sequential b (k+1) = 3*(k+1)+sequentialDelay k (b+2) := by
  simp only [horizon,unpaidSkips,Nat.sub_zero,Nat.add_zero,credits,mixedLast,sequentialLast,
    ordinaryAt,ordinaryBefore,mixedDelay]
  constructor <;> omega

/-- The legal maximum-occupancy, one-tick queue realizes the last possible
    retirement at any funded capacity. -/
theorem busyAttainsHorizon (f : Family) (b k cap : Nat) (large : minimumPages f b k ≤ cap) :
    let trace := run (profile f cap b (k+1)) 2 sample
    (trace (horizon f b (k+1))).ledger.remaining = 0 ∧
    ∀ i < horizon f b (k+1), (trace i).ledger.remaining ≠ 0 := by
  let trace := run (profile f cap b (k+1)) 2 sample
  let goal := last f k (b+unpaidSkips f 0)
  obtain ⟨t,_,done,paid⟩ := completesBy f b k cap large sample (fun i _ => maximumLoad i)
  have follow (i : Nat) (hi : i ≤ t) : coherent f (trace i) ∧ frontier f b (trace i) = goal ∧
      i + credits f (trace i).ledger.remaining + b = credits f (k+1) + pos b (trace i) := by
    induction i with
    | zero => exact ⟨Or.inl rfl,by simp [frontier,trace,run,startRound,profile,toy,pos,goal],
        by simp [trace,run,startRound,profile,toy,pos]⟩
    | succ i ih =>
      obtain ⟨coh,eq,time⟩ := ih (by omega)
      obtain ⟨pending,room⟩ := paid i (by omega)
      have step : Movement f b 1 (trace i) (trace (i+1)) :=
        movement f cap b _ _ (sample i) pending coh (maximumLoad _) room
      exact ⟨step.valid,(step.tight rfl).trans eq,by have := step.clock; omega⟩
  obtain ⟨_,eq,time⟩ := follow t (Nat.le_refl _)
  change (trace t).ledger.remaining = 0 at done
  have positive : t ≠ 0 := by intro zero; subst t; exact Nat.succ_ne_zero k done
  have finishTime : t = horizon f b (k+1) := by
    change t = goal + credits f (k+1) - b
    cases f <;> simp only [frontier,done,credits] at eq time ⊢ <;> omega
  exact ⟨finishTime ▸ done,fun i hi => (paid i (by omega)).1⟩

theorem threeInputSpecialization (f : Family) (b : Nat) : total f b 3 = minimumAt f b := by
  cases f with
  | mixed =>
    rw [total,mixedPages]
    simp only [minimumAt,span,mixedDelay,pages]
    omega
  | sequential =>
    rw [total,sequentialPages]
    simp only [minimumAt,span,pages]

set_option maxRecDepth 8192 in
theorem tenAcrossOpenings :
    let mixed := profile .mixed 11 22 10
    let solo := profile .sequential 12 22 10
    let m := run mixed 2 sample
    let s := run solo 2 sample
    total .mixed 22 10 = 11 ∧ total .sequential 22 10 = 12 ∧
    pages 12 8 = 2 ∧ pages 22 8 = 3 ∧
    (m 2).ledger.remaining = 8 ∧ (m 3).ledger.remaining = 8 ∧
    (m 10).ledger.remaining = 1 ∧ (m 11).ledger.remaining = 1 ∧ (m 12).ledger.remaining = 0 ∧
    (run mixed 2 peakLoad 10).ledger.remaining = 0 ∧
    (run solo 2 peakLoad 30).ledger.remaining = 0 ∧
    (s 30).ledger.remaining = 1 ∧ (s 31).ledger.remaining = 0 ∧
    22+(s 31).ledger.bServed = 43 ∧ (s 31).fresh = false := by decide

namespace PlanAdmission

/-- Interned values at the compiler/runtime handoff. Dispatch identifies the
    backend, operator, weight and activation dtypes, determinism and ABI revision. -/
structure Key where
  executable : Nat
  family : Nat
  selectionFacts : Nat
  dispatch : Nat
  layout : Nat
  path : Family
  deriving DecidableEq

structure Evidence where
  issuedFor : Key
  denseWidthEight : Bool
  unitServiceQualified : Bool  -- partial/final outputs, fixed quotes, deadline and bounded retirement
  maxALength : Nat
  maxBPosition : Nat          -- inclusive, including the B owed after standalone A

def Applies (e : Evidence) (key : Key) (b k : Nat) : Prop :=
  e.issuedFor = key ∧ e.denseWidthEight = true ∧ e.unitServiceQualified = true ∧
  12+(k+1) ≤ e.maxALength ∧ last key.path k (b + unpaidSkips key.path 0) ≤ e.maxBPosition

instance (e : Evidence) (key : Key) (b k : Nat) : Decidable (Applies e key b k) := by
  unfold Applies; infer_instance

/-- Positive suffix admission, after the runtime has validated its live
    grants and occupancy envelope. Returning none leaves the owner to reselect. -/
def admit (e : Evidence) (key : Key) (b k cap : Nat) : Option Nat :=
  if Applies e key b k ∧ minimumPages key.path b k ≤ cap then some (horizon key.path b (k+1)) else none

theorem admits_iff (e : Evidence) (key : Key) (b k cap time : Nat) :
    admit e key b k cap = some time ↔ Applies e key b k ∧
      GuaranteesAll key.path b (k+1) cap ∧ time = horizon key.path b (k+1) := by
  rw [capacity_iff]
  simp only [admit,total]
  split <;> simp_all [eq_comm]
  intro applicable fits
  have short := ‹Applies e key b k → cap < minimumPages key.path b k› applicable
  omega

theorem stale (e : Evidence) (key : Key) (b k cap : Nat) (changed : e.issuedFor ≠ key) :
    admit e key b k cap = none := by simp [admit,Applies,changed]

private def fixtureKey : Key := ⟨11,12,13,14,15,.mixed⟩
private def fixture : Evidence := ⟨fixtureKey,true,true,22,33⟩

theorem planBoundary :
    admit fixture fixtureKey 22 9 11 = some 12 ∧
    admit fixture fixtureKey 22 9 10 = none ∧
    admit fixture {fixtureKey with dispatch := 16} 22 9 20 = none ∧
    admit fixture {fixtureKey with executable := 16} 22 9 20 = none ∧
    admit fixture {fixtureKey with layout := 16} 22 9 20 = none ∧
    admit fixture {fixtureKey with path := .sequential} 22 9 20 = none ∧
    admit {fixture with denseWidthEight := false} fixtureKey 22 9 20 = none ∧
    admit {fixture with unitServiceQualified := false} fixtureKey 22 9 20 = none ∧
    admit {fixture with maxBPosition := 32} fixtureKey 22 9 20 = none ∧
    admit {fixture with maxALength := 21} fixtureKey 22 9 20 = none ∧
    let next := {fixtureKey with dispatch := 16, path := .sequential}
    admit {fixture with issuedFor := next, maxBPosition := 42} next 22 9 12 = none ∧
    admit {fixture with issuedFor := next, maxBPosition := 43} next 22 9 12 = some 31 := by decide

end PlanAdmission
end Suffix
end Kontinuum.PrefillService.ResourceAdmission.CursorReserve

#print axioms Kontinuum.PrefillService.duplicate_round
#print axioms Kontinuum.PrefillService.no_opportunities
#print axioms Kontinuum.PrefillService.recurringB
#print axioms Kontinuum.PrefillService.eventuallyA
#print axioms Kontinuum.PrefillService.boundedA
#print axioms Kontinuum.PrefillService.ResourceAdmission.derivedWindow
#print axioms Kontinuum.PrefillService.ResourceAdmission.completionFromResources
#print axioms Kontinuum.PrefillService.ResourceAdmission.excluded
#print axioms Kontinuum.PrefillService.ResourceAdmission.threeInputsFinish
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.guarantee_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.eitherPath_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.guaranteeAt_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.Suffix.capacity_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.Suffix.busyAttainsHorizon
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.Suffix.PlanAdmission.admits_iff
