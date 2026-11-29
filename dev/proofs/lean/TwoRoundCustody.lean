-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationSchedule

namespace Kontinuum.TwoRoundCustody
open ContinuationSchedule

/-- P denotes allocation versions. A domain is a queue *incarnation*.
Positive epochs within each FIFO domain are increasing and never reused. -/
structure Issue (P : Type) where
  domain : Nat
  epoch : Nat
  pages : List P

abbrev Marks (P : Type) := P → Nat → Nat
abbrev Frontier := Nat → Nat

def mark [DecidableEq P] : List (Issue P) → Marks P
  | [], _, _ => 0
  | t :: ts, p, q => max (if t.domain = q ∧ p ∈ t.pages then t.epoch else 0) (mark ts p q)

def held [DecidableEq P] (history : List (Issue P)) (p : P) (f : Frontier) : Prop :=
  ∃ t ∈ history, p ∈ t.pages ∧ f t.domain < t.epoch

def observed (m : Marks P) (p : P) (f : Frontier) := ∃ q, f q < m p q

theorem last_epoch_exact [DecidableEq P] (history : List (Issue P)) (p : P) (f : Frontier) :
    held history p f ↔ observed (mark history) p f := by
  induction history with
  | nil => simp [held, observed, mark]
  | cons t ts ih =>
    have step : held (t::ts) p f ↔ (p ∈ t.pages ∧ f t.domain < t.epoch) ∨ held ts p f := by
      simp [held]
    rw [step, ih]
    constructor
    · rintro (⟨hp,ht⟩ | ⟨q,hq⟩)
      · exact ⟨t.domain,by simp [mark,hp]; omega⟩
      · exact ⟨q,Nat.lt_of_lt_of_le hq (Nat.le_max_right ..)⟩
    · rintro ⟨q,hq⟩
      simp only [mark] at hq
      split at hq
      · obtain ⟨rfl,hp⟩ := ‹_ ∧ _›
        by_cases any : f t.domain < t.epoch
        · exact Or.inl ⟨hp,any⟩
        · exact Or.inr ⟨t.domain,by omega⟩
      · exact Or.inr ⟨q,by omega⟩

/-- Crossing a cut or cancelling its child keeps the old physical holds.
New round submissions can share pages with retired or still-active tickets. -/
theorem across_rounds [DecidableEq P] (old fresh : List (Issue P)) (p : P) (q : Nat) :
    mark (old ++ fresh) p q = max (mark old p q) (mark fresh p q) := by
  induction old with
  | nil => simp [mark]
  | cons _ _ ih => simp [mark,ih,Nat.max_assoc]

def residual (m : Marks P) (floor : Frontier) : Marks P :=
  fun p q => if floor q < m p q then m p q else 0

/-- Coarsest information up to encoding for all per-page pin queries and all
future independent FIFO prefixes. A scoped action menu may distinguish less.
The separating probe drains each domain only as far as a known epoch or floor. -/
theorem minimal_live_signature (m n : Marks P) (floor : Frontier) :
    (∀ p f, (∀ q, floor q ≤ f q) → (observed m p f ↔ observed n p f)) ↔
    residual m floor = residual n floor := by
  constructor
  · intro indist
    have upper (x y : Marks P)
        (h : ∀ p f, (∀ q, floor q ≤ f q) → (observed x p f → observed y p f)) (p : P) (q : Nat) :
        x p q ≤ max (floor q) (y p q) := by
      let f := fun j => max (floor j) (y p j)
      apply Nat.le_of_not_gt
      intro fail
      obtain ⟨j,hj⟩ := h p f (fun _ => Nat.le_max_left ..) ⟨q,fail⟩
      dsimp [f] at hj
      omega
    funext p q
    have a := upper m n (fun p f h => (indist p f h).mp) p q
    have b := upper n m (fun p f h => (indist p f h).mpr) p q
    simp only [residual]; split <;> split <;> omega
  · intro eq p f hf
    have same (x : Marks P) : observed x p f ↔ observed (residual x floor) p f := by
      constructor <;> rintro ⟨q,h⟩ <;> refine ⟨q,?_⟩
      · have := hf q; simp [residual,show floor q < x p q by omega,h]
      · simp only [residual] at h; split at h <;> omega
    rw [same m,same n,eq]

/-- Epoch 1 in two independent domains has different release conditions. -/
theorem domain_witness :
    let left : List (Issue Nat) := [⟨0,1,[8]⟩]
    let right : List (Issue Nat) := [⟨1,1,[8]⟩]
    let f : Frontier := fun q => if q = 0 then 1 else 0
    max (mark left 8 0) (mark left 8 1) = max (mark right 8 0) (mark right 8 1) ∧
    ¬ held left 8 f ∧ held right 8 f := by simp [mark,held]

/-- If a device instead releases each ticket out of order, finishing ticket 2
can free page 8 while the contiguous frontier is still zero. -/
theorem unordered_release_witness :
    let one : Issue Nat := ⟨0,1,[1]⟩
    let two : Issue Nat := ⟨0,2,[8]⟩
    held [one,two] 8 (fun _ => 0) ∧ ¬ held [one] 8 (fun _ => 0) := by simp [held]

inductive Action | pair | serial | replay deriving Repr, DecidableEq

-- An already-paid seven-page checkpoint plus an immutable one-page anchor.
-- Three new COW pages coexist with it. Round two has a free execution lane.
def cut : List Nat := [1,2,3,4,5,6,7]
def externalPages : List Nat := [8,9,10]
def oldPages : List Nat := [1,2,3,8,9,10]

def subsets : List Nat → List (List Nat)
  | [] => [[]]
  | x::xs => let rest := subsets xs; rest ++ rest.map (x :: ·)

def worlds := (subsets oldPages).filter (fun x => x.length == 3)
def firstPages (late : List Nat) := oldPages.filter (fun p => !(late.contains p))
def oldTickets (late : List Nat) : List (Issue Nat) := [⟨0,1,firstPages late⟩,⟨0,2,late⟩]
def frontier (t : Nat) : Frontier :=
  fun q => if q != 0 then 0 else if t < 2 then 0 else if t < 16 then 1 else 2

def roots : Action → List Nat | .replay => [0] | _ => 0::cut
def scratch : Action → Nat | .pair => 2 | .serial => 1 | .replay => 4
def eligible (late : List Nat) (a : Action) (t : Nat) : Bool :=
  let pinned := oldPages.filter (fun p => frontier t 0 < mark (oldTickets late) p 0)
  (roots a ++ pinned).eraseDups.length + scratch a ≤ 11

def profile : Profile := { exampleProfile 11 with savedPages := 7 }
def work : Action → Nat
  | .pair => ticks profile .keep (siblings 0) .paired
  | .serial => ticks profile .keep (siblings 0) .serial
  | .replay => ticks profile .replay (siblings 0) .serial

/-- Earliest start at or after the decision tick. After the second retirement
all three profiles fit. No new old submissions occur. -/
def start (late : List Nat) (a : Action) (now : Nat) : Nat :=
  if eligible late a now then now else if now < 2 && eligible late a 2 then 2 else max now 16
def finish (late : List Nat) (a : Action) (now := 0) := start late a now + work a

def outside (late : List Nat) := (late.filter (fun p => externalPages.contains p)).length
def best (late : List Nat) : Action :=
  if outside late ≤ 1 then .pair else if outside late = 2 then .serial else .replay

/-- Same custody, independent of the clock: the middle frontier is the only
layout-dependent admission test. Ticks 0,2,16 here name the three prefixes. -/
theorem capacity_classes : ∀ w ∈ worlds, ∀ a : Action,
    eligible w a 0 = (a == .replay) ∧
    eligible w a 2 = (match a with | .pair => decide (outside w ≤ 1)
                                     | .serial => decide (outside w ≤ 2) | .replay => true) ∧
    eligible w a 16 = true := by
  have cert : worlds.all (fun w => [Action.pair,.serial,.replay].all (fun a =>
    eligible w a 0 == (a == .replay) &&
    eligible w a 2 == (match a with | .pair => decide (outside w ≤ 1)
                                    | .serial => decide (outside w ≤ 2) | .replay => true) &&
    eligible w a 16)) = true := by decide
  intro w hw a
  have ha : a ∈ [Action.pair,.serial,.replay] := by cases a <;> simp
  have row := List.all_eq_true.mp (List.all_eq_true.mp cert w hw) a ha
  simpa [and_assoc] using row

/-- u and v are the two known FIFO retirement ticks from handoff, with u ≤ v.
When events coincide both retirements occur before admission. -/
def timed (w : List Nat) (a : Action) (u v : Nat) :=
  (if eligible w a 0 then 0 else if eligible w a 2 then u else v) + work a

theorem optimal_clock_regions (w : List Nat) (hw : w ∈ worlds) (u v : Nat) (_order : u ≤ v) :
    let cost := fun a => timed w a u v
    (outside w ≤ 1 → (cost .pair ≤ cost .serial ∧ cost .pair ≤ cost .replay ↔ u ≤ 13)) ∧
    (outside w = 2 → (cost .serial ≤ cost .pair ∧ cost .serial ≤ cost .replay ↔
                        u+5 ≤ v ∧ u ≤ 8)) ∧
    (outside w = 3 → (cost .replay ≤ cost .pair ∧ cost .replay ≤ cost .serial ↔ 13 ≤ v)) := by
  have workP : work .pair = 7 := rfl
  have workS : work .serial = 12 := rfl
  have workR : work .replay = 20 := rfl
  simp only [timed,(capacity_classes w hw _).1,(capacity_classes w hw _).2.1,
    workP,workS,workR]
  constructor
  · intro h
    have hs : outside w ≤ 2 := by omega
    simp [h,hs] <;> omega
  constructor <;> intro h <;> simp [h] <;> omega

theorem unique_choice : worlds.all (fun w => [Action.pair,.serial,.replay].all (fun a =>
    a == best w || finish w (best w) < finish w a)) = true := by decide

/-- In any representation supporting a fixed optimal decision, equal tags
must imply the same decision. Conversely decisions factor through any such tag. -/
theorem decision_quotient (tag : W → T) (choice : W → Action) :
    (∃ f : T → Action, ∀ w, f (tag w) = choice w) ↔
    ∀ a b, tag a = tag b → choice a = choice b := by
  constructor
  · rintro ⟨f,h⟩ a b eq; rw [← h a,← h b,eq]
  · classical
    intro h
    let f := fun t => if ht : ∃ w, tag w = t then choice (Classical.choose ht) else .serial
    refine ⟨f,fun w => ?_⟩
    have hw : ∃ v, tag v = tag w := ⟨w,rfl⟩
    simp only [f,dite_eq_left hw]
    exact h _ _ (Classical.choose_spec hw)

def marginals (w : List Nat) :=
  ((oldTickets w).map (fun t => t.pages.length),
   oldPages.map (fun p => ((oldTickets w).filter (fun t => t.pages.contains p)).length))

theorem equal_marginals :
    worlds.all (fun w => decide (marginals w = ([3,3],[1,1,1,1,1,1]))) = true ∧
    (best [1,2,8],best [1,8,9],best [8,9,10]) = (.pair,.serial,.replay) := by decide

def least3 (f : Action → Nat) := min (f .pair) (min (f .serial) (f .replay))
def defer (w : List Nat) := least3 (fun a => finish w a 2)

/-- One bit before the first retirement suffices when the live capacity can
be read at tick 2. Waiting until 2 cannot achieve 20 in the all-external case. -/
theorem adaptive_bit : worlds.all (fun w =>
    let now := finish w .replay
    let wait := defer w
    if outside w == 3 then now < wait && now == finish w (best w)
    else wait < now && wait == finish w (best w)) = true := by decide

def roomAtTwo (w : List Nat) := (eligible w .pair 2, eligible w .serial 2)
def fromRoom (room : Bool × Bool) : Action :=
  if room.1 then .pair else if room.2 then .serial else .replay

/-- At times 0 and 1 the aggregate observer sees the same headroom on every
world. Replay is its only admissible submission. At the first retirement it
can check both widths and retain the option to replay. -/
theorem observation_profile : worlds.all (fun w =>
    [0,1].all (fun t => !eligible w .pair t && !eligible w .serial t && eligible w .replay t) &&
    finish w (fromRoom (roomAtTwo w)) 2 == defer w) = true := by decide

inductive BlindPolicy
  | early (delay : Fin 2)
  | wait (choose : Bool × Bool → Action)

def BlindPolicy.cost : BlindPolicy → List Nat → Nat
  | .early delay, _ => delay.val + work .replay
  | .wait choose, w => finish w (choose (roomAtTwo w)) 2

theorem defer_lower (w : List Nat) (a : Action) : defer w ≤ finish w a 2 := by
  cases a <;> simp [defer,least3] <;> omega

private theorem sum_mono (xs : List α) (f g : α → Nat) (h : ∀ x, f x ≤ g x) :
    (xs.map f).sum ≤ (xs.map g).sum := by
  induction xs with
  | nil => simp
  | cons x xs ih => simpa using Nat.add_le_add (h x) ih

theorem optimal_blind :
    (worlds.map (BlindPolicy.wait fromRoom).cost).sum = 238 ∧
    ∀ policy : BlindPolicy, 238 ≤ (worlds.map policy.cost).sum := by
  constructor
  · decide
  · intro policy
    cases policy with
    | early d =>
      have lower := sum_mono worlds (fun _ => work .replay)
        (BlindPolicy.early d).cost (fun _ => Nat.le_add_left ..)
      exact Nat.le_trans (by decide) lower
    | wait choose =>
      have lower := sum_mono worlds defer (BlindPolicy.wait choose).cost
        (fun w => defer_lower w _)
      exact Nat.le_trans (by decide) lower

-- Multiplicities below are counts of traces, never assumed probabilities.
structure Mix where
  paired : Nat
  serial : Nat
  redo : Nat
def Mix.count (m : Mix) := m.paired+m.serial+m.redo
def Mix.cheap (m : Mix) := 9*m.paired+14*m.serial+20*m.redo
def Mix.blind (m : Mix) := min (20*m.count) (9*m.paired+14*m.serial+22*m.redo)

theorem recoverable_margin (m : Mix) :
    m.blind = m.cheap + min (11*m.paired+6*m.serial) (2*m.redo) := by
  unfold Mix.blind Mix.cheap Mix.count; omega

theorem population :
    worlds.length = 20 ∧ (worlds.filter (fun w => best w == .pair)).length = 10 ∧
    (worlds.filter (fun w => best w == .serial)).length = 9 ∧
    (worlds.filter (fun w => best w == .replay)).length = 1 ∧
    (worlds.map (fun w => finish w (best w))).sum = 236 ∧
    (worlds.map defer).sum = 238 := by decide

/-- Incremental index cost across both rounds, including final drain.
The strategy being priced mirrors every touched page per ticket. Separate
positive prices can also charge root links, lookups, and frontier advances. -/
structure Rates where
  rootLink : Nat         -- one insertion or removal in the seven-page cut
  setMark : Nat
  clearMark : Nat
  advance : Nat
  probe : Nat            -- one external page's last epoch
  queryBase : Nat        -- fixed query work beyond the three probes

def newTickets : Action → Nat | .pair => 1 | _ => 2
def newEdges (a : Action) := newTickets a * ((roots a).length + scratch a)
def fee (r : Rates) (a : Action) :=
  14*r.rootLink + (6+newEdges a)*(r.setMark+r.clearMark) +
  (2+newTickets a)*r.advance + 3*r.probe+r.queryBase
def charged (scale : Nat) (r : Rates) (w : List Nat) (a : Action) :=
  scale*finish w a + fee r a

theorem accounting :
    (newEdges .pair,newEdges .serial,newEdges .replay) = (10,18,10) := by decide

theorem priced_serial (r : Rates) (scale : Nat) :
    let w := [1,8,9]
    (charged scale r w .serial ≤ charged scale r w .replay ∧
     charged scale r w .serial ≤ charged scale r w .pair) ↔
      8*(r.setMark+r.clearMark) ≤ 6*scale ∧
      8*(r.setMark+r.clearMark)+r.advance ≤ 9*scale := by
  change (scale*14 + fee r .serial ≤ scale*20 + fee r .replay ∧
          scale*14 + fee r .serial ≤ scale*23 + fee r .pair) ↔ _
  simp only [fee,newEdges,newTickets,roots,scratch,cut,List.length_cons,List.length_nil]
  omega

def bill (r : Rates) :=
  280*r.rootLink + 392*(r.setMark+r.clearMark) + 70*r.advance + 60*r.probe + 20*r.queryBase

theorem raw_winners_net (r : Rates) (scale : Nat) :
    236*scale + 10*fee r .pair + 9*fee r .serial + fee r .replay < 238*scale ↔
    bill r < 2*scale := by
  simp only [bill,fee,newEdges,newTickets,roots,scratch,cut,List.length_cons,List.length_nil]
  omega

def allRates (p : Nat) : Rates := ⟨p,p,p,p,p,p⟩

/-- The three choices can also be compared after pricing each action's own
maintenance. A total over this indexed observer is attainable by choosing the
least charged action for each of the three distinct timing rows. -/
def indexedTotal (scale : Nat) (r : Rates) :=
  (worlds.map (fun w => least3 (charged scale r w))).sum

theorem priced_examples :
    bill (allRates 1) = 1214 ∧ indexedTotal 1000 (allRates 1) = 237214 ∧
    indexedTotal 1000 (allRates 2) = 238428 ∧
    (let r : Rates := ⟨0,8,0,0,0,0⟩
     let price := charged 10 r [1,8,9]
     (price .pair,price .serial,price .replay) = (358,332,328)) := by decide

/-- Costs incremental to an existing safe allocator and checkpoint. A
specialized tag is stored when the last old ticket is issued and consumed once.
Observe charges one ordinary capacity decision at tick 2 (two width tests if
needed). Other common costs cancel. This policy uses that decision on 19 rows. -/
structure BitRates where
  classify : Nat
  insert : Nat
  readTag : Nat
  eraseTag : Nat
  observe : Nat

def bitFee (r : BitRates) := 3*r.classify + r.insert + r.readTag + r.eraseTag

theorem bit_net (r : BitRates) (scale : Nat) :
    236*scale + 20*bitFee r + 19*r.observe <
      min (400*scale) (238*scale + 20*r.observe) ↔
    (20*bitFee r + 19*r.observe < 164*scale ∧ 20*bitFee r < 2*scale+r.observe) := by
  omega

/-- Wall-clock sensitivity with no other maintenance blocking the device.
If the tag is ready by the first old retirement, its latency is hidden only
on the 19 traces which were already waiting. -/
theorem query_latency : [0,1,2].all (fun lag =>
    (worlds.map (fun w => finish w (best w) lag)).sum == 236+lag) = true := by decide

end Kontinuum.TwoRoundCustody
