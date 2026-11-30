-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import DirectMaskReservation

namespace Kontinuum.MaskWorkerCrew
open ActorServiceClock DirectMaskReservation
open StructuredBatch.Delivery (ServiceWindows bVisit trace settle)

/-- Ordered next claim times of k+1 leased workers, including the caller of
    parallel-for. The earliest offer gets the next atomic range. Costs cover
    dispatch through the shard release and the next claim opportunity. For
    the final publication we can stop before its advisory notification. -/
inductive Times : Nat → Type
  | one (atTime : Nat) : Times 0
  | more (atTime : Nat) (rest : Times k) : Times (k+1)

def insertTime (t : Nat) : Times k → Times (k+1)
  | .one h => .more (min t h) (.one (max t h))
  | .more h r => .more (min t h) (insertTime (max t h) r)

def claim (cost : Nat) : Times k → Times k
  | .one h => .one (h+cost)
  | .more h tail => insertTime (h+cost) tail

def lastTime : Times k → Nat
  | .one h => h
  | .more _ tail => lastTime tail

def schedule (s : Times k) (work : List Nat) := work.foldl (fun old cost => claim cost old) s

def firstTime : Times k → Nat
  | .one t | .more t _ => t

def shardEnds (s : Times k) : List Nat → List Nat
  | [] => []
  | cost :: rest => (firstTime s + cost) :: shardEnds (claim cost s) rest

private theorem insert_last (t : Nat) (s : Times k) :
    t ≤ lastTime (insertTime t s) ∧ lastTime s ≤ lastTime (insertTime t s) := by
  induction s generalizing t with
  | one h => exact ⟨Nat.le_max_left ..,Nat.le_max_right ..⟩
  | more h tail ih =>
    have bound := ih (max t h)
    simp only [lastTime,insertTime] at *
    omega

private theorem claim_last (s : Times k) (cost : Nat) :
    firstTime s + cost ≤ lastTime (claim cost s) ∧ lastTime s ≤ lastTime (claim cost s) := by
  cases s with
  | one => simp [firstTime,claim,lastTime]
  | more h tail => exact insert_last (h+cost) tail

private theorem tail_bound (s : Times k) (jobs : List Nat) :
    lastTime s ≤ lastTime (schedule s jobs) ∧
    ∀ e ∈ shardEnds s jobs, e ≤ lastTime (schedule s jobs) := by
  induction jobs generalizing s with
  | nil => simp [schedule,shardEnds]
  | cons cost rest ih =>
    obtain ⟨later,others⟩ := ih (claim cost s)
    change lastTime s ≤ lastTime (schedule (claim cost s) rest) ∧ _
    refine ⟨Nat.le_trans (claim_last s cost).2 later,?_⟩
    intro e h
    rcases List.mem_cons.mp h with rfl | mem
    · exact Nat.le_trans (claim_last s cost).1 later
    · exact others _ mem

inductive Within : Times k → Times k → Prop
  | one (le : a ≤ b) : Within (.one a) (.one b)
  | more (le : a ≤ b) (rest : Within aTail bTail) : Within (.more a aTail) (.more b bTail)

private theorem insert_le {a b : Times k} (h : Within a b) {t u : Nat} (hTime : t ≤ u) :
    Within (insertTime t a) (insertTime u b) := by
  induction h generalizing t u with
  | one le => exact .more (by omega) (.one (by omega))
  | more le _ ih => exact .more (by omega) (ih (by omega))

private theorem claim_le {a b : Times k} (h : Within a b) {x y : Nat} (cost : x ≤ y) :
    Within (claim x a) (claim y b) := by
  cases h with
  | one le => exact .one (Nat.add_le_add le cost)
  | more le tail => exact insert_le tail (Nat.add_le_add le cost)

inductive CostsFit : List Nat → List Nat → Prop
  | nil : CostsFit [] []
  | cons (cost : a ≤ b) (tail : CostsFit xs ys) : CostsFit (a :: xs) (b :: ys)

/-- For any number of logical ranges and workers, using their individual
    upper bounds is sound even if a different lane wins the next claim. -/
theorem schedule_le {a b : Times k} {actual budget : List Nat}
    (supply : Within a b) (costs : CostsFit actual budget) :
    Within (schedule a actual) (schedule b budget) := by
  induction costs generalizing a b with
  | nil => exact supply
  | cons h _ ih => exact ih (claim_le supply h)

private theorem last_le {a b : Times k} (h : Within a b) : lastTime a ≤ lastTime b := by
  induction h with
  | one le => exact le
  | more _ _ ih => exact ih

def uniform (t : Nat) : (k : Nat) → Times k
  | 0 => .one t
  | k+1 => .more t (uniform t k)

theorem three_shards (t a b c : Nat) :
    lastTime (schedule (uniform t 0) [a,b,c]) = t+a+b+c ∧
    lastTime (schedule (uniform t 1) [a,b,c]) = t+max (max a b) (min a b+c) ∧
    lastTime (schedule (uniform t 2) [a,b,c]) = t+max (max a b) c := by
  simp [schedule,uniform,claim,insertTime,lastTime]
  omega

/-- The slot-independent host staging route. Shard costs and ready-to-claim
    offsets are relative to the row grant. The final publish is visible by
    the stated propagation bound. The recurring scan does not join the crew. -/
def staged (c : Clock) (s : Times k) (costs : List Nat) (propagation : Nat) (service : Costs) : Offer :=
  ⟨lastTime (schedule s costs)+propagation+9*c.gap, service⟩

theorem publication_in_budget {a b : Times k} {actual budget : List Nat}
    (supply : Within a b) (costs : CostsFit actual budget) (grant last : Nat)
    (published : ∃ e ∈ shardEnds a actual, last ≤ grant+e) :
    last ≤ grant+lastTime (schedule b budget) := by
  obtain ⟨e,member,byEnd⟩ := published
  exact Nat.le_trans byEnd (Nat.add_le_add_left
    (Nat.le_trans ((tail_bound a actual).2 e member) (last_le (schedule_le supply costs))) grant)

theorem scanned (c : Clock) {a b : Times k} {actual budget : List Nat}
    (supply : Within a b) (costs : CostsFit actual budget)
    (grant last visible : Nat) (service : Costs)
    (published : ∃ e ∈ shardEnds a actual, last ≤ grant+e) :
    doneBy c (last+visible) .scan ≤ grant+(staged c b budget visible service).build := by
  have timing := publication_in_budget supply costs grant last published
  have scan := (visit_bounds c (last+visible) .scan).2
  simp only [period] at scan
  simp only [staged]
  omega

theorem elastic_seal (c : Clock) {a b : Times k} {actual budget : List Nat}
    (supply : Within a b) (costs : CostsFit actual budget)
    (grant last visible charged gpu older deadline : Nat) (slot0 slot1 : Option Nat)
    (service : Costs) (published : ∃ e ∈ shardEnds a actual, last ≤ grant+e)
    (approved : let o := staged c b budget visible service
      choose c gpu older grant deadline charged (k+1) slot0 slot1 false o o = some .staged) :
    ∃ slot, firstSlot slot0 slot1 = some slot ∧ charged+(k+1) ≤ 7 ∧
      ∀ (actualBoard : Frontier) (actualService : Costs), actualBoard.Within ⟨slot,gpu,older⟩ →
        actualService.Within service →
        sealedAt c actualBoard actualService (doneBy c (last+visible) .scan) ≤ deadline := by
  let o := staged c b budget visible service
  obtain ⟨slot,free,_,room,_,run⟩ := accepted_seals c gpu older grant deadline charged
    (k+1) slot0 slot1 false o o .staged approved
  exact ⟨slot,free,room,fun board work hb hw => run board work _ hb hw
    (scanned c supply costs grant last visible service published)⟩

/-- Conservative whole-crew leases. With all seven permits charged, the
    reviewer needs a bounded *physical exit* or another protected return. -/
def reviewWait (charged width minRetireAge : Nat) (drainBound : Option Nat) : Option Nat :=
  if charged+width < 7 then some 0 else drainBound.map (·-minRetireAge)

/-- The least sufficient residual, for every allowed retirement and scope
    exit. A device service upper bound cannot establish a minimum age. -/
theorem review_delay_exact (charged width minAge cap delay : Nat) :
    (∀ published retired exited : Nat, published+minAge ≤ retired → exited ≤ published+cap →
      (if charged+width < 7 then retired else max retired exited) ≤ retired+delay) ↔
    (if charged+width < 7 then 0 else cap-minAge) ≤ delay := by
  by_cases spare : charged+width < 7
  · simp [spare]
  · simp only [spare,ite_false]
    constructor
    · intro h
      have worst := h 0 minAge cap (by omega) (by omega)
      omega
    · intro bound pub retired exited age doneExit
      omega

theorem unbounded_join (retired limit : Nat) :
    ∃ exit, (if 5+2 < 7 then retired else max retired exit) > retired+limit :=
  ⟨retired+limit+1,by simp; omega⟩

/-- Each completed scan, fence observation and FIFO retirement consumes
    at least one tick of this strictly advancing actor calendar. -/
theorem publish_to_retirement (c : Clock) (f : Frontier) (p : Costs) (last visible : Nat) :
    last+3 ≤ rowRetiredAt c f p (doneBy c (last+visible) .scan) := by
  let wake := doneBy c (last+visible) .scan
  let issue := starts c (max wake f.slotFree) .submit + p.pack
  let callback := max issue f.deviceFree + p.gpu + p.notice
  have scan := (not_before_ready c (last+visible) .scan).2
  have submit := (not_before_ready c (max wake f.slotFree) .submit).1
  have observe := (not_before_ready c callback .fence).2
  have retire := (not_before_ready c (max (doneBy c callback .fence) f.olderRetired) .retire).2
  change last+3 ≤ doneBy c (max (doneBy c callback .fence) f.olderRetired) .retire
  dsimp only [callback,issue,wake] at *
  omega

/-- A protected staged submission evaluates each width at its own certified
    dispatch and range costs. The remaining service terms charge both the
    existing review overhead and any wait for a physical worker credit. -/
structure Window where
  clock : Clock
  charged : Nat
  grant : Nat
  deadline : Nat
  gpu : Nat
  older : Nat
  slot : Option Nat
  joinDelay : Option Nat
  visibility : Nat
  service : Costs

def eligible (w : Window) (dispatch : Nat → Nat) (jobs : Nat → List Nat) (helpers : Nat) : Bool :=
  let width := helpers+1
  match reviewWait w.charged width 3 w.joinDelay with
  | none => false
  | some delay =>
    let o := staged w.clock (uniform (dispatch width) helpers) (jobs width) w.visibility
      { w.service with workerCredit := w.service.workerCredit+delay }
    decide (width ≤ (jobs width).length ∧
      choose w.clock w.gpu w.older w.grant w.deadline w.charged width none w.slot false o o = some .staged)

def selectHelpers (w : Window) (dispatch : Nat → Nat) (jobs : Nat → List Nat) :=
  (List.range 7).find? (eligible w dispatch jobs)

theorem selected_crew (w : Window) (dispatch : Nat → Nat) (jobs : Nat → List Nat) (h : Nat) :
    selectHelpers w dispatch jobs = some h ↔
    h < 7 ∧ eligible w dispatch jobs h = true ∧ ∀ i < h, eligible w dispatch jobs i = false := by
  simp [selectHelpers,List.find?_range_eq_some]
  grind

private theorem selected_budget (w : Window) (dispatch : Nat → Nat) (jobs : Nat → List Nat)
    (picked : selectHelpers w dispatch jobs = some h)
    (s : Times h) (supply : Within s (uniform (dispatch (h+1)) h)) (actual : List Nat)
    (costs : CostsFit actual (jobs (h+1))) (last : Nat)
    (published : ∃ e ∈ shardEnds s actual, last ≤ w.grant+e) :
    ∃ slot delay, w.slot = some slot ∧ w.charged+(h+1) ≤ 7 ∧
      reviewWait w.charged (h+1) 3 w.joinDelay = some delay ∧
      ∀ (board : Frontier) (work : Costs), board.Within ⟨slot,w.gpu,w.older⟩ →
        work.Within { w.service with workerCredit := w.service.workerCredit+delay } →
        sealedAt w.clock board work (doneBy w.clock (last+w.visibility) .scan) ≤ w.deadline := by
  have admitted := ((selected_crew w dispatch jobs h).mp picked).2.1
  cases credit : reviewWait w.charged (h+1) 3 w.joinDelay with
  | none => simp [eligible,credit] at admitted
  | some delay =>
    simp only [eligible,credit,decide_eq_true_eq] at admitted
    obtain ⟨slot,free,room,run⟩ := elastic_seal w.clock supply costs w.grant last w.visibility
      w.charged w.gpu w.older w.deadline none w.slot _ published admitted.2
    exact ⟨slot,delay,free,room,rfl,run⟩

theorem selected_seals (w : Window) (dispatch : Nat → Nat) (jobs : Nat → List Nat)
    (picked : selectHelpers w dispatch jobs = some h)
    (s : Times h) (supply : Within s (uniform (dispatch (h+1)) h)) (actual : List Nat)
    (costs : CostsFit actual (jobs (h+1))) (last : Nat)
    (published : ∃ e ∈ shardEnds s actual, last ≤ w.grant+e) :
    ∃ slot, w.slot = some slot ∧ w.charged+(h+1) ≤ 7 ∧
      ∀ (board : Frontier) (base : Costs) (exited : Option Nat), board.Within ⟨slot,w.gpu,w.older⟩ →
        base.Within w.service →
        (∀ cap, w.charged+(h+1) = 7 → w.joinDelay = some cap → ∃ t, exited = some t ∧ t ≤ last+cap) →
        let wake := doneBy w.clock (last+w.visibility) .scan
        let retired := rowRetiredAt w.clock board base wake
        ∃ d, reviewWait w.charged (h+1) retired exited = some d ∧
          let cutTime := sealedAt w.clock board { base with workerCredit := base.workerCredit+d } wake
          cutTime ≤ w.deadline ∧ ∀ (n : Nat) (frame : List UInt8) (bytes flushes : Nat → Nat),
            ServiceWindows bytes → ServiceWindows flushes →
            let firstTurn := first w.clock cutTime
            let available := fun u => bVisit bytes (firstTurn+u)
            ∃ u, cutTime ≤ w.clock.stamp (firstTurn+u) ∧ (trace frame available u).accepted = frame ∧
              settle n (trace frame available u) (decide (0 < bVisit flushes (firstTurn+u))) =
                StructuredBatch.advance ⟨n,.write⟩ := by
  obtain ⟨slot,delay,free,room,credit,run⟩ := selected_budget w dispatch jobs picked s supply actual costs last published
  refine ⟨slot,free,room,?_⟩
  intro board base exited hb hw release
  dsimp only
  let retired := rowRetiredAt w.clock board base (doneBy w.clock (last+w.visibility) .scan)
  have elapsed := publish_to_retirement w.clock board base last w.visibility
  change last+3 ≤ retired at elapsed
  have leftover : ∃ d, reviewWait w.charged (h+1) retired exited = some d ∧ d ≤ delay := by
    by_cases spare : w.charged+(h+1) < 7
    · exact ⟨0,by simp [reviewWait,spare],Nat.zero_le _⟩
    · cases capEq : w.joinDelay with
      | none => simp [reviewWait,spare,capEq] at credit
      | some cap =>
        obtain ⟨t,rfl,drained⟩ := release cap (by omega) capEq
        simp [reviewWait,spare,capEq] at credit
        exact ⟨t-retired,by simp [reviewWait,spare],by omega⟩
  obtain ⟨d,observed,waitBound⟩ := leftover
  refine ⟨d,observed,run board _ hb ⟨hw.1,hw.2.1,hw.2.2.1,Nat.add_le_add hw.2.2.2.1 waitBound,hw.2.2.2.2⟩,?_⟩
  exact sealed_to_local_flush w.clock board { base with workerCredit := base.workerCredit+d } _

private def window (deadline : Nat) (drain : Option Nat) : Window :=
  ⟨unit,5,0,deadline,0,0,some 0,drain,0,{ bCost with pack := 4 }⟩
example : let pick := fun d exit => selectHelpers (window d exit) (fun _ => 0) (fun _ => [5,5,5])
    pick 89 (some 3) = some 1 ∧ pick 88 (some 3) = none ∧
    pick 89 none = none ∧ pick 94 none = some 0 ∧ pick 89 (some 4) = none := by decide

#print axioms selected_seals
end Kontinuum.MaskWorkerCrew
