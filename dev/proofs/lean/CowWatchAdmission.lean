-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowTimerWatch

namespace Kontinuum.CowWatchAdmission
open CowWakeHelp (Offer)
open CowTimerWatch (Watch)
open Slice3B2AtomicsChaseLev (AtomicBoxState atomicExchange)

structure Intent where
  epoch : Nat
  offer : Offer
  consumed : Nat
  deadline : Nat
  deriving DecidableEq

/-- Each registered home is the sole writer of its lane in this shard epoch.
    The arena is the projection of immutable FIFO snapshots. The shard owns
    its independent read cursor. No timer slot or shared append CAS is used. -/
structure Lane where
  home : Nat
  epoch : Nat
  root : AtomicBoxState
  arena : Nat → Option (List Intent)

def visible (s : Lane) := (s.arena s.root.slot).getD []
def unused (s : Lane) (rootId : Nat) := rootId ≠ s.root.slot ∧ s.arena rootId = none
instance (s : Lane) (rootId : Nat) : Decidable (unused s rootId) := by unfold unused; infer_instance
def post (s : Lane) (fresh : Nat) (r : Intent) : Lane :=
  if r.offer.wait.home = s.home ∧ r.epoch = s.epoch ∧ unused s fresh ∧
      ¬(visible s).any (fun p => p.offer.wait == r.offer.wait) then
    {s with
      root := (atomicExchange s.root fresh).1
      arena := fun id => if id = fresh then some (visible s ++ [r]) else s.arena id}
  else s

theorem home_retains (s : Lane) (r : Intent) (here : r.offer.wait.home = s.home)
    (epoch : r.epoch = s.epoch) (fresh : unused s rootId)
    (newWait : ¬(visible s).any (fun p => p.offer.wait == r.offer.wait)) :
    visible (post s rootId r) = visible s ++ [r] := by
  unfold post
  rw [ite_eq_left ⟨here,epoch,fresh,newWait⟩]
  simp [visible,atomicExchange]

theorem retry_keeps_ordinal (s : Lane) (r : Intent)
    (known : (visible s).any (fun p => p.offer.wait == r.offer.wait)) :
    post s rootId r = s := by simp [post,known]

/-- If the request still needs its home actor turn, reuse the protected
    carrier boundary proof. This counts dispatch boundaries rather than
    slot returns occurring concurrently on the shard. -/
theorem scheduled_home_posts (s : PoolAdmissionWake.Ready Lane) (waiting : s.ran = false)
    (work : Nat → Nat) (arrivals : Nat → List Nat) (r : Intent)
    (here : r.offer.wait.home = s.engine.home) (epoch : r.epoch = s.engine.epoch)
    (fresh : unused s.engine rootId)
    (newWait : ¬(visible s.engine).any (fun p => p.offer.wait == r.offer.wait)) :
    let steps := PoolAdmissionWake.schedule work arrivals (PoolAdmissionWake.distance s)
    let done := steps.foldl (PoolAdmissionWake.onCarrier (fun lane => post lane rootId r)) s
    done.ran = true ∧ visible done.engine = visible s.engine ++ [r] := by
  dsimp only
  rw [PoolAdmissionWake.finite_hot_slices]
  have h := PoolAdmissionWake.lands (fun lane => post lane rootId r) arrivals s waiting
  exact ⟨h.1,h.2.1 ▸ home_retains s.engine r here epoch fresh newWait⟩

structure Vacancy where
  index : Nat
  tag : Nat -- fresh identity for the new lease

def bind (v : Vacancy) (r : Intent) : Watch :=
  ⟨r.epoch,v.index,v.tag,r.offer,r.consumed,r.deadline⟩

/-- Reads are sequential and can see different cuts. The cold home is d
    positions ahead. Only the first nonempty preceding lane may win. -/
def firstBefore : Nat → (Nat → Option Intent) → Option (Nat × Intent)
  | 0, _ => none
  | d+1, read => match read 0 with
    | some r => some (0,r)
    | none => (firstBefore d (fun i => read (i+1))).map (fun (i,r) => (i+1,r))

theorem before_lt (d : Nat) (read : Nat → Option Intent)
    (found : firstBefore d read = some (i,r)) : i < d := by
  induction d generalizing read i with
  | zero => simp [firstBefore] at found
  | succ d ih =>
    cases e : read 0 with
    | some x => simp [firstBefore,e] at found; omega
    | none =>
      cases h : firstBefore d (fun j => read (j+1)) with
      | none => simp [firstBefore,e,h] at found
      | some pair =>
        obtain ⟨j,u⟩ := pair
        simp [firstBefore,e,h] at found
        obtain ⟨rfl,rfl⟩ := found
        have := ih _ h
        omega

structure ReturnTurn where
  vacancy : Vacancy
  read : Nat → Option Intent -- each earlier remote lane's acquired FIFO head
  later : List Intent -- concurrent tail appends on the target lane

/-- Full bank at the starting cut. The single owner holds a validated
    vacancy through selection, binding and advancing the chosen lane cursor.
    For a nonempty target FIFO this visit needs at most one lap. -/
def grants (lanes : Nat) (gap : Nat) (q : List Intent) : List ReturnTurn → List Watch
  | [] => []
  | e :: rest =>
    let pending := q ++ e.later
    match firstBefore gap e.read with
    | some (i,other) => bind e.vacancy other :: grants lanes (gap-(i+1)) pending rest
    | none => match pending with
      | [] => []
      | head :: tail => bind e.vacancy head :: grants lanes (lanes-1) tail rest

def bound (lanes gap older : Nat) := gap+1+older*lanes

theorem whole_laps_bound (valid : gap < lanes) :
    bound lanes gap older ≤ (older+1)*lanes := by
  simp only [bound,Nat.add_mul,Nat.one_mul]
  omega

theorem cursor_projection (valid : pos < lanes) (home : target < lanes) :
    if pos = target then CowTimerWatch.ahead lanes (CowTimerWatch.following lanes pos) target = lanes-1
    else CowTimerWatch.ahead lanes (CowTimerWatch.following lanes pos) target + 1 =
      CowTimerWatch.ahead lanes pos target := by
  split <;> simp only [CowTimerWatch.ahead,CowTimerWatch.following] <;> split <;> split <;>
    first | omega | (split <;> omega)

/-- For arbitrary observations of hot lanes and arbitrary later appends,
    a return within the given prefix binds this exact request. -/
theorem admitted (r : Intent) (events : List ReturnTurn) (older later : List Intent)
    (gap lanes : Nat) (valid : gap < lanes)
    (enough : bound lanes gap older.length ≤ events.length) :
    ∃ e ∈ events, bind e.vacancy r ∈ grants lanes gap (older ++ r :: later) events := by
  induction events generalizing gap older later with
  | nil => simp [bound] at enough
  | cons e rest ih =>
    simp only [List.length_cons] at enough
    cases h : firstBefore gap e.read with
    | some p =>
      obtain ⟨i,other⟩ := p
      have lt := before_lt gap e.read h
      obtain ⟨u,mem,win⟩ := ih (older := older) (later := later ++ e.later)
        (gap := gap-(i+1)) (by omega) (by unfold bound at enough ⊢; omega)
      exact ⟨u,List.mem_cons_of_mem _ mem,by simpa [grants,h,List.append_assoc] using Or.inr win⟩
    | none =>
      cases older with
      | nil => exact ⟨e,by simp,by simp [grants,h]⟩
      | cons head tail =>
        obtain ⟨u,mem,win⟩ := ih (older := tail) (later := later ++ e.later)
          (gap := lanes-1) (by omega) (by simp [bound,Nat.add_mul] at enough ⊢; omega)
        exact ⟨u,List.mem_cons_of_mem _ mem,by simpa [grants,h,List.append_assoc] using Or.inr win⟩

/-- If the next remote lane is always busy, each earlier home head spends a
    full lap. Even one fewer qualified return may leave this request waiting. -/
theorem saturated_no_earlier (r : Intent) (events : List ReturnTurn) (older later : List Intent)
    (gap lanes : Nat) (valid : gap < lanes)
    (other : ∀ p ∈ older, p.offer ≠ r.offer)
    (busy : ∀ e ∈ events, ∃ h, e.read 0 = some h ∧ h.offer ≠ r.offer)
    (short : events.length < bound lanes gap older.length) :
    ∀ w ∈ grants lanes gap (older ++ r :: later) events, w.offer ≠ r.offer := by
  induction events generalizing gap older later with
  | nil => simp [grants]
  | cons e rest ih =>
    have ongoing := fun a (ha : a ∈ rest) => busy a (List.mem_cons_of_mem _ ha)
    cases gap with
    | succ g =>
      obtain ⟨h,read,diff⟩ := busy e (by simp)
      have tail := ih older (later ++ e.later) g (by omega) other ongoing
        (by simp [bound] at short ⊢; omega)
      simpa [grants,firstBefore,read,bind,List.append_assoc] using And.intro diff tail
    | zero =>
      cases older with
      | nil => simp [bound] at short
      | cons h t =>
        have tail := ih t (later ++ e.later) (lanes-1) (by omega)
          (fun p hp => other p (by simp [hp])) ongoing
          (by simp [bound,Nat.add_mul] at short ⊢; omega)
        simpa [grants,firstBefore,bind,List.append_assoc] using And.intro (other h (by simp)) tail

/-- Splice the actual home publication and the shard cursor together.
    consumedPrefix has already been served. The remaining old entries,
    independent of timer bank width, determine the bound. -/
theorem posted_admitted (s : Lane) (r : Intent) (prefixDone older : List Intent)
    (snapshot : visible s = prefixDone ++ older) (here : r.offer.wait.home = s.home)
    (epoch : r.epoch = s.epoch) (fresh : unused s rootId)
    (newWait : ¬(visible s).any (fun p => p.offer.wait == r.offer.wait))
    (events : List ReturnTurn) (valid : gap < lanes)
    (enough : bound lanes gap older.length ≤ events.length) :
    ∃ e ∈ events, bind e.vacancy r ∈ grants lanes gap
      ((visible (post s rootId r)).drop prefixDone.length) events := by
  rw [home_retains s r here epoch fresh newWait,snapshot,List.append_assoc,List.drop_left]
  exact admitted r events older [] gap lanes valid enough

/-- Bypass policy: a fresh hot request goes straight to each returned seat.
    Keep the real target FIFO. No round removes any request from it. -/
def bypass (q : List Intent) : List (Vacancy × Intent) → List Intent × List Watch
  | [] => (q,[])
  | (v,hot)::rest => let (pending,out) := bypass q rest; (pending,bind v hot :: out)

theorem hot_bypass_starves (q : List Intent) (r : Intent) (xs : List (Vacancy × Intent))
    (pending : r ∈ q) (hot : ∀ x ∈ xs, x.2.offer ≠ r.offer) :
    r ∈ (bypass q xs).1 ∧ (bypass q xs).2.length = xs.length ∧
      ∀ w ∈ (bypass q xs).2, w.offer ≠ r.offer := by
  induction xs with
  | nil => simp [bypass,pending]
  | cons e rest ih =>
    obtain ⟨v,h⟩ := e
    obtain ⟨retained,n,absent⟩ := ih (fun x hx => hot x (by simp [hx]))
    exact ⟨retained,by simp [bypass,n],by simpa [bypass,bind] using (And.intro (hot (v,h) (by simp)) absent)⟩

/-- Prefixes of one infinite stream alternate the two occupied seats and
    use fresh lease tags. At every cut the original ordinal is unread. -/
theorem two_seats_forever (r : Intent) (hot : Nat → Intent)
    (remote : ∀ i, (hot i).offer.wait.home ≠ r.offer.wait.home) (n : Nat) :
    let xs := (List.range n).map (fun i => ((⟨i%2,i+2⟩ : Vacancy),hot i))
    r ∈ (bypass [r] xs).1 ∧ (bypass [r] xs).2.length = n ∧
      ∀ w ∈ (bypass [r] xs).2, w.offer ≠ r.offer := by
  dsimp only
  have diff : ∀ x ∈ (List.range n).map (fun i => ((⟨i%2,i+2⟩ : Vacancy),hot i)),
      x.2.offer ≠ r.offer := by
    intro x hx eq
    obtain ⟨i,_,rfl⟩ := List.mem_map.mp hx
    exact remote i (congrArg (fun o : Offer => o.wait.home) eq)
  simpa using hot_bypass_starves [r] r _ (by simp) diff

end Kontinuum.CowWatchAdmission
