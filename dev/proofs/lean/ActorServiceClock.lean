-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import StructuredBatchService
import LineageAttention

namespace Kontinuum.ActorServiceClock
open StructuredBatch (Gate visitIndex)
open LineageAttention.Admission (Gates Route finish dispatch)

/-- Wall time at each reserved control turn. The maximum consecutive gap
    includes OS dispatch, pauses, transfer to the logical actor and its
    bounded nonblocking turn body. It is a deployment input. -/
structure Clock where
  stamp : Nat → Nat
  gap : Nat
  origin : stamp 0 = 0
  advances : ∀ n, stamp n < stamp (n+1)
  bounded : ∀ n, stamp (n+1) ≤ stamp n + gap

/-- Account for one reserved turn. Dispatch includes the carrier and actor
    handoff; checks are individual cell/envelope inspections; body includes
    other inline work through yield. Parked IO and GPU time are charged to
    their own resources. -/
structure TurnWork where
  dispatchTime : Nat
  inspections : List Nat
  body : Nat

def TurnWork.duration (w : TurnWork) := w.dispatchTime+w.inspections.sum+w.body

structure TurnBudget where
  dispatchTime : Nat
  maxInspections : Nat
  perInspection : Nat
  body : Nat

def TurnBudget.limit (b : TurnBudget) := b.dispatchTime+b.maxInspections*b.perInspection+b.body
def TurnBudget.covers (b : TurnBudget) (w : TurnWork) :=
  0 < w.duration ∧ w.dispatchTime ≤ b.dispatchTime ∧ w.inspections.length ≤ b.maxInspections ∧
  (∀ cost ∈ w.inspections, cost ≤ b.perInspection) ∧ w.body ≤ b.body

private theorem scan_cost (xs : List Nat) (b : Nat) (h : ∀ x ∈ xs, x ≤ b) :
    xs.sum ≤ xs.length*b := by
  induction xs with
  | nil => simp
  | cons v vs ih =>
    have vBound := h v (by simp)
    have tail := ih (fun x hx => h x (by simp [hx]))
    simp only [List.length_cons,List.sum_cons,Nat.succ_mul]
    omega

def TurnBudget.clock (b : TurnBudget) (work : Nat → TurnWork) (bounded : ∀ n, b.covers (work n)) : Clock :=
  let stamp : Nat → Nat := Nat.rec 0 (fun n prev => prev+(work n).duration)
  { stamp, gap := b.limit, origin := rfl
    advances := by
      intro n; change stamp n < stamp n + (work n).duration
      have pos := (bounded n).1
      omega
    bounded := by
      intro n
      rcases bounded n with ⟨_,dispatchBound,count,perCell,body⟩
      have inspect := Nat.le_trans (scan_cost _ _ perCell) (Nat.mul_le_mul_right b.perInspection count)
      change stamp n + (work n).duration ≤ stamp n + b.limit
      unfold TurnWork.duration TurnBudget.limit
      omega }

/-- First observation at a control-turn boundary at or after wall time t. -/
def first (c : Clock) : Nat → Nat
  | 0 => 0
  | t+1 => let i := first c t; if c.stamp i ≤ t then i+1 else i

theorem observation (c : Clock) (t : Nat) :
    t ≤ c.stamp (first c t) ∧ c.stamp (first c t) ≤ t+c.gap := by
  induction t with
  | zero => simp [first,c.origin]
  | succ t ih =>
    have up := c.advances (first c t)
    have cap := c.bounded (first c t)
    simp only [first]; split <;> omega

theorem elapsed (c : Clock) (i n : Nat) : c.stamp (i+n) ≤ c.stamp i + n*c.gap := by
  induction n with
  | zero => simp
  | succ n ih =>
    have cap := c.bounded (i+n)
    rw [Nat.succ_mul, ← Nat.add_assoc]; omega

/-- One protected coalescer position. At the owner gate alternate A/B,
    giving B the slot at phase 14. The other gates inspect both bounded row
    cells or the reserved FIFO head. -/
def period : Gate → Nat | .owner | .writer => 16 | _ => 8
def phase (g : Gate) : Nat := match g with
  | .owner | .writer => 8+visitIndex g
  | _ => visitIndex g
def offset (i : Nat) (g : Gate) := (phase g + period g - i % period g) % period g
def turn (i : Nat) (g : Gate) := i+offset i g

theorem first_gate (i : Nat) (g : Gate) : offset i g < period g ∧
    turn i g % period g = phase g ∧
    ∀ j, i ≤ j → j % period g = phase g → turn i g ≤ j := by
  constructor
  · cases g <;> simp [offset,phase,period,visitIndex] <;> omega
  constructor
  · cases g <;> simp [turn,offset,phase,period,visitIndex] <;> omega
  · intro j hij congr
    cases g <;> simp [turn,offset,phase,period,visitIndex] at congr ⊢ <;> omega

def starts (c : Clock) (t : Nat) (g : Gate) := c.stamp (turn (first c t) g)
def doneBy (c : Clock) (t : Nat) (g : Gate) := c.stamp (turn (first c t) g+1)

private theorem increasing (f : Nat → Nat) (step : ∀ n, f n ≤ f (n+1))
    {a b : Nat} (h : a ≤ b) : f a ≤ f b := by
  obtain ⟨d,rfl⟩ := Nat.exists_eq_add_of_le h
  clear h
  induction d with
  | zero => exact Nat.le_refl _
  | succ n ih => exact Nat.le_trans ih (step (a+n))

theorem visits_monotone (c : Clock) (g : Gate) {t u : Nat} (h : t ≤ u) :
    starts c t g ≤ starts c u g ∧ doneBy c t g ≤ doneBy c u g := by
  have samples := increasing (first c) (by intro n; simp only [first]; split <;> omega) h
  have lower : first c t ≤ turn (first c u) g := by unfold turn; omega
  have visits := (first_gate (first c t) g).2.2 _ lower (first_gate (first c u) g).2.1
  have stampMono := fun {a b : Nat} (h : a ≤ b) =>
    increasing c.stamp (fun i => Nat.le_of_lt (c.advances i)) h
  exact ⟨stampMono visits,stampMono (Nat.succ_le_succ visits)⟩

theorem not_before_ready (c : Clock) (t : Nat) (g : Gate) : t ≤ starts c t g ∧ t < doneBy c t g := by
  have afterObs := increasing c.stamp (fun i => Nat.le_of_lt (c.advances i))
    (by unfold turn; omega : first c t ≤ turn (first c t) g)
  have begins := Nat.le_trans (observation c t).1 afterObs
  exact ⟨begins,Nat.lt_of_le_of_lt begins (c.advances _)⟩

theorem visit_bounds (c : Clock) (t : Nat) (g : Gate) :
    starts c t g ≤ t + period g*c.gap ∧ doneBy c t g ≤ t + (period g+1)*c.gap := by
  let i := first c t
  have obs := (observation c t).2
  have h := Nat.mul_le_mul_right c.gap (Nat.succ_le_of_lt (first_gate i g).1)
  rw [Nat.succ_mul] at h
  have cap := elapsed c i (offset i g)
  have last := c.bounded (turn i g)
  change c.stamp i ≤ t+c.gap at obs
  change c.stamp (turn i g) ≤ c.stamp i + offset i g*c.gap at cap
  unfold starts doneBy
  rw [Nat.succ_mul]
  change c.stamp (turn i g) ≤ _ ∧ c.stamp (turn i g + 1) ≤ _
  omega

structure Prior where
  gpu : Nat        -- remaining ordered device service
  notice : Nat     -- device completion to persistent authentic callback

inductive Occupancy | empty | one (a : Prior) | two (a b : Prior)

structure Frontier where
  slotFree : Nat
  deviceFree : Nat
  olderRetired : Nat
  deriving DecidableEq

def retireAt (c : Clock) (callback previousHead : Nat) :=
  doneBy c (max (doneBy c callback .fence) previousHead) .retire

private theorem maxMono {a b x y : Nat} (h : a ≤ x) (k : b ≤ y) : max a b ≤ max x y := by omega

theorem retire_monotone (c : Clock) {a b prev upper : Nat} (h : a ≤ b) (k : prev ≤ upper) :
    retireAt c a prev ≤ retireAt c b upper := by
  have seen := (visits_monotone c .fence h).2
  exact (visits_monotone c .retire (maxMono seen k)).2

theorem retirement_waits_for_both (c : Clock) (callback previous : Nat) :
    callback < retireAt c callback previous ∧ previous < retireAt c callback previous := by
  have fence := (not_before_ready c callback .fence).2
  have reap := (not_before_ready c (max (doneBy c callback .fence) previous) .retire).2
  unfold retireAt
  omega

/-- At reservation, at most two tickets are ahead of B. No new ticket may
    take B's reserved position. One head is reaped per retirement turn. -/
def frontierUsing (reap : Nat → Nat → Nat) (reserve : Nat) : Occupancy → Frontier
  | .empty => ⟨reserve,reserve,reserve⟩
  | .one a =>
    let endA := reserve+a.gpu
    ⟨reserve,endA,reap (endA+a.notice) reserve⟩
  | .two a b =>
    let endA := reserve+a.gpu
    let head := reap (endA+a.notice) reserve
    let endB := endA+b.gpu
    ⟨head,endB,reap (endB+b.notice) head⟩

def frontier (c : Clock) := frontierUsing (retireAt c)
def retirementLimit (gap callback previousHead : Nat) := max (callback+9*gap) previousHead + 9*gap
def upperFrontier (gap : Nat) := frontierUsing (retirementLimit gap)

def Prior.Within (a b : Prior) := a.gpu ≤ b.gpu ∧ a.notice ≤ b.notice
def Occupancy.Within : Occupancy → Occupancy → Prop
  | .empty,.empty => True
  | .one a,.one b => a.Within b
  | .two a b,.two x y => a.Within x ∧ b.Within y
  | _,_ => False

def Frontier.Within (a b : Frontier) :=
  a.slotFree ≤ b.slotFree ∧ a.deviceFree ≤ b.deviceFree ∧ a.olderRetired ≤ b.olderRetired

theorem callback_budget (c : Clock) (cb : Nat) {prev limit : Nat} (h : prev ≤ limit) :
    retireAt c cb prev ≤ retirementLimit c.gap cb limit := by
  have seen := (visit_bounds c cb .fence).2
  have reaped := (visit_bounds c (max (doneBy c cb .fence) prev) .retire).2
  simp only [period] at seen reaped
  unfold retireAt retirementLimit
  omega

/-- Only primitive latency budgets and queue contents are needed to issue
    this certificate. The future sequence of turn timestamps is unknown. -/
theorem frontier_for_every_clock (c : Clock) (t : Nat) (q : Occupancy) :
    (frontier c t q).Within (upperFrontier c.gap t q) := by
  cases q with
  | empty => exact ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
  | one a => exact ⟨Nat.le_refl _,Nat.le_refl _,callback_budget c _ (Nat.le_refl t)⟩
  | two a b =>
    have h := callback_budget c (t+a.gpu+a.notice) (Nat.le_refl t)
    exact ⟨h,Nat.le_refl _,callback_budget _ _ h⟩

theorem prior_costs_bound_frontier (c : Clock) (t : Nat) {actual budget : Occupancy}
    (h : actual.Within budget) : (frontier c t actual).Within (frontier c t budget) := by
  cases actual <;> cases budget <;> simp_all [Occupancy.Within,Prior.Within,frontier,frontierUsing,Frontier.Within]
  · exact retire_monotone c (by omega) (Nat.le_refl _)
  · rename_i a b x y
    have head := retire_monotone c (a := t+a.gpu+a.notice) (b := t+x.gpu+x.notice)
      (by omega) (Nat.le_refl t)
    exact ⟨head,by omega,retire_monotone c (by omega) head⟩

structure Costs where
  pack : Nat
  gpu : Nat
  notice : Nat
  workerCredit : Nat  -- time until B can reserve a checking worker after retirement
  check : Nat         -- worker execution to publication of B's verified result

def gates (c : Clock) (f : Frontier) : Gates :=
  ⟨8*c.gap, f.slotFree, f.deviceFree, f.olderRetired⟩

def route (c : Clock) (p : Costs) : Route :=
  ⟨p.pack,p.gpu,p.notice+p.workerCredit+p.check+53*c.gap⟩

def rowRetiredAt (c : Clock) (f : Frontier) (p : Costs) (wake : Nat) :=
  let issued := starts c (max wake f.slotFree) .submit + p.pack
  let gpuDone := max issued f.deviceFree + p.gpu
  retireAt c (gpuDone+p.notice) f.olderRetired

/-- At the start of the submit turn B owns a reusable slot. The fence gate
    observes a durable callback, retirement keeps FIFO order, and the worker
    and branch owner's actual turns precede sealing. -/
def sealedAt (c : Clock) (f : Frontier) (p : Costs) (wake : Nat) :=
  let retired := rowRetiredAt c f p wake
  let admitted := doneBy c (retired+p.workerCredit) .workerBudget
  let checked := doneBy c (admitted+p.check) .worker
  doneBy c checked .owner

def Costs.Within (a b : Costs) := a.pack ≤ b.pack ∧ a.gpu ≤ b.gpu ∧ a.notice ≤ b.notice ∧
  a.workerCredit ≤ b.workerCredit ∧ a.check ≤ b.check

/-- A callback or worker that finishes sooner cannot move the sealed cut
    later on the same reserved calendar, despite quantization to gate turns. -/
theorem actual_seals_by_budget (c : Clock) {a b : Frontier} {p q : Costs} {t u : Nat}
    (prior : a.Within b) (work : p.Within q) (wake : t ≤ u) :
    sealedAt c a p t ≤ sealedAt c b q u := by
  rcases prior with ⟨slot,gpu,head⟩
  rcases work with ⟨pack,runGpu,cb,credit,check⟩
  have submit := (visits_monotone c .submit (maxMono wake slot)).1
  have issued := Nat.add_le_add submit pack
  have signal := Nat.add_le_add (Nat.add_le_add (maxMono issued gpu) runGpu) cb
  have reaped := retire_monotone c signal head
  have worker := (visits_monotone c .workerBudget (Nat.add_le_add reaped credit)).2
  have returned := (visits_monotone c .worker (Nat.add_le_add worker check)).2
  exact (visits_monotone c .owner returned).2

theorem calendar_refines_admission (c : Clock) (f : Frontier) (p : Costs) (t : Nat) :
    sealedAt c f p t ≤ finish (gates c f) (route c p) t := by
  let issued := starts c (max t f.slotFree) .submit + p.pack
  let callback := max issued f.deviceFree + p.gpu + p.notice
  let seen := doneBy c callback .fence
  let retired := doneBy c (max seen f.olderRetired) .retire
  let admitted := doneBy c (retired+p.workerCredit) .workerBudget
  let checked := doneBy c (admitted+p.check) .worker
  have h0 := (visit_bounds c (max t f.slotFree) .submit).1
  have h1 := (visit_bounds c callback .fence).2
  have h2 := (visit_bounds c (max seen f.olderRetired) .retire).2
  have h3 := (visit_bounds c (retired+p.workerCredit) .workerBudget).2
  have h4 := (visit_bounds c (admitted+p.check) .worker).2
  have h5 := (visit_bounds c checked .owner).2
  simp only [period] at h0 h1 h2 h3 h4 h5
  change doneBy c checked .owner ≤ _
  unfold finish gates route
  dsimp only
  dsimp only [checked,admitted,retired,seen,callback,issued] at *
  omega

/-- One older command on the physical GPU queue. B already owns the other
    slot, its host buffer and its service turns. A context owns its retirement
    FIFO. Work on the shared GPU delays both contexts. -/
def oneContextAhead (c : Clock) (reserve olderInstance ownerInstance : Nat) (older : Prior) : Frontier :=
  if olderInstance = ownerInstance then frontier c reserve (.one older)
  else ⟨reserve,reserve+older.gpu,reserve⟩

/-- With an older foreign ticket, B's seal bound holds for every lag of
    that ticket's host notification. On the same context a sufficiently
    late notification can postpone even B's retirement beyond that bound. -/
theorem context_notice_boundary (c : Clock) (reserve gpu wake : Nat) (p : Costs)
    (older owner : Nat) (different : older ≠ owner) :
    let deadline := finish (gates c ⟨reserve,reserve+gpu,reserve⟩) (route c p) wake
    (∀ lag, sealedAt c (oneContextAhead c reserve older owner ⟨gpu,lag⟩) p wake ≤ deadline) ∧
    ∃ lag, deadline < rowRetiredAt c (oneContextAhead c reserve owner owner ⟨gpu,lag⟩) p wake := by
  dsimp only
  constructor
  · intro lag
    simpa [oneContextAhead,different] using calendar_refines_admission c ⟨reserve,reserve+gpu,reserve⟩ p wake
  · let d := finish (gates c ⟨reserve,reserve+gpu,reserve⟩) (route c p) wake
    refine ⟨d,?_⟩
    let cb := max (starts c (max wake reserve) .submit+p.pack) (reserve+gpu)+p.gpu+p.notice
    have late := (retirement_waits_for_both c (reserve+gpu+d) reserve).1
    have fifo := (retirement_waits_for_both c cb (retireAt c (reserve+gpu+d) reserve)).2
    change d < rowRetiredAt c (oneContextAhead c reserve owner owner ⟨gpu,d⟩) p wake
    simpa [oneContextAhead,frontier,frontierUsing,rowRetiredAt,cb] using
      (show d < retireAt c cb (retireAt c (reserve+gpu+d) reserve) by omega)

/-- For any arrival history, a protected solo reservation survives the
    decision to wait or group. The selected route reaches B's sealed cut. -/
theorem any_arrivals_seal (c : Clock) (q : Occupancy) (reserve t horizon deadline : Nat)
    (solo group : Costs) (peers : Nat → Bool)
    (fits : finish (gates c (upperFrontier c.gap reserve q)) (route c solo) t ≤ deadline) :
    let f := upperFrontier c.gap reserve q
    let pick := dispatch (gates c f) (route c solo) (route c group) deadline peers horizon t
    ∃ p, (p = solo ∨ p = group) ∧ route c p = pick.2 ∧
      sealedAt c (frontier c reserve q) p pick.1 ≤ deadline := by
  let f := upperFrontier c.gap reserve q
  have cert (p : Costs) (u : Nat) :
      sealedAt c (frontier c reserve q) p u ≤ finish (gates c f) (route c p) u := by
    have same : p.Within p := by simp [Costs.Within]
    exact Nat.le_trans (actual_seals_by_budget c (frontier_for_every_clock ..) same (Nat.le_refl _))
      (calendar_refines_admission ..)
  have member (n u : Nat) :
      let pick := dispatch (gates c f) (route c solo) (route c group) deadline peers n u
      pick.2 = route c solo ∨ pick.2 = route c group := by
    induction n generalizing u with
    | zero => simp only [dispatch]; split <;> simp
    | succ n ih =>
      simp only [dispatch]; split
      · simp
      · split
        · exact ih (u+1)
        · simp
  have timely := (LineageAttention.Admission.any_arrivals (gates c f)
    (route c solo) (route c group) deadline peers horizon t fits).2.2
  rcases member horizon t with h | h
  · rw [h] at timely
    exact ⟨solo,Or.inl rfl,h.symm,Nat.le_trans (cert ..) timely⟩
  · rw [h] at timely
    exact ⟨group,Or.inr rfl,h.symm,Nat.le_trans (cert ..) timely⟩

open StructuredBatch.Delivery (ServiceWindows bVisit served_in_rotation trace settle eventual_local_write)

namespace MaskNotification

/-- Sequence observations in Gerbil's open, capacity-one Vyukov ring.
    Positions are decoded from the head and tail words. -/
def full (tail seq : Nat) := seq < 2*tail
def readable (head seq : Nat) := seq = 2*head+1

theorem producer_reserved (p : Nat) :
    full (p+1) (2*p) ∧ ¬ readable p (2*p) := by
  unfold full readable; omega

theorem consumer_claimed (p : Nat) :
    full (p+1) (2*p+1) ∧ ¬ readable (p+1) (2*p+1) := by
  unfold full readable; omega

/-- An acquire observation after shard, eligibility and extent checks.
    An absent or rejected result projects to none. The control actor
    compares the complete original row binding at adoption. -/
def collect [DecidableEq Key] (current : Key) : Option (Key × Payload) → Option Payload
  | none => none
  | some (key, mask) => if key = current then some mask else none

theorem stale_cell [DecidableEq Key] {key current : Key} (changed : key ≠ current) (mask : Payload) :
    collect current (some (key,mask)) = none := by simp [collect,changed]

/-- The mask scan has its own recurring turn, independent of the channel
    consumer and of any producer between tail CAS and publication. The
    mask remains current and acquire-visible until this visit. -/
theorem mask_by_scan [DecidableEq Key] (c : Clock) (t : Nat) (key : Key) (mask : Payload)
    (cell : Nat → Option (Key × Payload))
    (latched : ∀ u, t ≤ u → u ≤ starts c t .scan → cell u = some (key,mask)) :
    collect key (cell (starts c t .scan)) = some mask ∧
    t < doneBy c t .scan ∧ doneBy c t .scan ≤ t + 9*c.gap := by
  have seen := latched _ (not_before_ready c t .scan).1 (Nat.le_refl _)
  exact ⟨by simp [seen,collect], (not_before_ready c t .scan).2, (visit_bounds c t .scan).2⟩

/-- At the last token of a committable cut, reserve the solo decode from
    the latest scan completion. This supplies the missing mask-ready time
    to the FIFO, peer-arrival, worker and owner clock theorem. -/
theorem published_mask_to_seal [DecidableEq Key] (c : Clock) (q : Occupancy)
    (reserve t horizon deadline : Nat) (solo group : Costs) (peers : Nat → Bool)
    (key : Key) (mask : Payload) (cell : Nat → Option (Key × Payload))
    (latched : ∀ u, t ≤ u → u ≤ starts c t .scan → cell u = some (key,mask))
    (fits : finish (gates c (upperFrontier c.gap reserve q)) (route c solo) (t+9*c.gap) ≤ deadline) :
    let ready := doneBy c t .scan
    let f := upperFrontier c.gap reserve q
    let pick := dispatch (gates c f) (route c solo) (route c group) deadline peers horizon ready
    collect key (cell (starts c t .scan)) = some mask ∧
      ∃ p, (p = solo ∨ p = group) ∧ route c p = pick.2 ∧
        sealedAt c (frontier c reserve q) p pick.1 ≤ deadline := by
  have ⟨found,_,limit⟩ := mask_by_scan c t key mask cell latched
  have timely : finish (gates c (upperFrontier c.gap reserve q)) (route c solo) (doneBy c t .scan) ≤ deadline := by
    unfold finish at fits ⊢
    omega
  exact ⟨found, any_arrivals_seal c q reserve (doneBy c t .scan) horizon deadline solo group peers timely⟩

end MaskNotification

/-- The stream writer uses the same absolute rotation after sealing. If the
    cut appears just before B's existing visit, the writer can already use it.
    A parked writer owns its image through byte acceptance and local flush. -/
theorem sealed_to_local_flush (c : Clock) (f : Frontier) (p : Costs) (t n : Nat)
    (frame : List UInt8) (bytes flushes : Nat → Nat)
    (bw : ServiceWindows bytes) (fw : ServiceWindows flushes) :
    let sealTime := sealedAt c f p t
    let base := first c sealTime
    let capacity := fun u => bVisit bytes (base+u)
    ∃ u, sealTime ≤ c.stamp (base+u) ∧ (trace frame capacity u).accepted = frame ∧
      settle n (trace frame capacity u) (decide (0 < bVisit flushes (base+u))) =
        StructuredBatch.advance ⟨n,.write⟩ := by
  let atTime := sealedAt c f p t
  let base := first c atTime
  have recurrent (supply : Nat → Nat) (hs : ServiceWindows supply) (i : Nat) :
      ∃ d, 0 < bVisit supply (base+(i+d)) := by
    simpa only [Nat.add_assoc] using served_in_rotation supply hs (base+i)
  obtain ⟨u, accepted, doneWrite⟩ := eventual_local_write n frame
    (fun u => bVisit bytes (base+u)) (recurrent bytes bw)
    (flush := fun u => decide (0 < bVisit flushes (base+u))) (by
      intro i _
      obtain ⟨d,h⟩ := recurrent flushes fw i
      exact ⟨d,by simpa using h⟩)
  have later := increasing c.stamp (fun i => Nat.le_of_lt (c.advances i)) (Nat.le_add_right base u)
  exact ⟨u,Nat.le_trans (observation c atTime).1 later,accepted,doneWrite⟩

def uniform (cost : Nat) (pos : 0 < cost) : Clock where
  stamp := fun i => i*cost
  gap := cost
  origin := by simp
  advances := by intro i; rw [Nat.succ_mul]; omega
  bounded := by intro i; simp [Nat.succ_mul]

def unit := uniform 1 (by decide)
def earlyPoll : Clock where
  stamp := fun n => 2*n-1
  gap := 2
  origin := rfl
  advances := by intro n; omega
  bounded := by intro n; omega

-- Both calendars allow a gap of two. A faster early turn can miss a
-- wall-timed publication and see it only at the following submit phase.
example : starts (uniform 2 (by decide)) 6 .submit = 6 ∧ starts earlyPoll 6 .submit = 21 := by decide
def bCost : Costs := ⟨1,2,1,0,2⟩
example : frontier unit 0 (.one ⟨3,9⟩) = ⟨0,3,14⟩ ∧
    sealedAt unit (frontier unit 0 (.one ⟨3,9⟩)) bCost 0 = 47 := by decide
example : frontier unit 0 (.two ⟨4,5⟩ ⟨2,0⟩) = ⟨14,6,22⟩ ∧
    starts unit 14 .submit = 19 ∧
    sealedAt unit (frontier unit 0 (.two ⟨4,5⟩ ⟨2,0⟩)) bCost 0 = 47 := by decide
example : let f := upperFrontier 1 0 (.two ⟨4,5⟩ ⟨2,0⟩)
    f = ⟨27,6,36⟩ ∧ finish (gates unit f) (route unit bCost) 0 = 94 := by decide

/-- Every gate still recurs on this clock, however large the proposed
    bound. Rotation alone cannot promise a wall-time limit. -/
theorem fair_without_uniform_latency (limit : Nat) :
    limit < starts (uniform (limit+1) (by omega)) 0 .submit := by
  simp [starts,uniform,turn,offset,phase,period,visitIndex,first]
  omega

/-- Even with bounded CPU turns and zero remaining GPU work, a finite but
    arbitrarily late authentic head notice defeats any fixed seal deadline. -/
theorem no_deadline_from_eventual_callback (limit : Nat) :
    limit < sealedAt unit (frontier unit 0 (.one ⟨0,limit⟩)) bCost 0 := by
  let f := frontier unit 0 (.one ⟨0,limit⟩)
  have head : limit < f.olderRetired := by
    simpa [f,frontier,frontierUsing] using (retirement_waits_for_both unit limit 0).1
  let cb := max (starts unit (max 0 f.slotFree) .submit+bCost.pack) f.deviceFree+bCost.gpu+bCost.notice
  let retired := retireAt unit cb f.olderRetired
  let admitted := doneBy unit (retired+bCost.workerCredit) .workerBudget
  let verified := doneBy unit (admitted+bCost.check) .worker
  have b : f.olderRetired < retired := (retirement_waits_for_both unit cb f.olderRetired).2
  have worker : retired+bCost.workerCredit < admitted := (not_before_ready unit _ .workerBudget).2
  have checked : admitted+bCost.check < verified := (not_before_ready unit _ .worker).2
  have owner := (not_before_ready unit verified .owner).2
  change limit < doneBy unit verified .owner
  omega

namespace Cohort

/-- Both functions see the same absolute time at which the older GPU work
    completes. `limit` includes the eager B cut and the agreed deadline. -/
def covers (cost limit : Nat → Nat) (lo : Nat) : Nat → Bool
  | 0 => decide (cost lo ≤ limit lo)
  | n+1 =>
    let hi := lo+n+1
    if cost hi ≤ limit lo then true
    else if limit hi < cost hi ∨ limit lo < cost lo then false
    else covers cost limit lo (n/2) &&
      covers cost limit (lo+n/2+1) (n-n/2)
termination_by width => width

/-- Every accepted interval is safe even between its endpoint samples.
    In a mixed interval subdivision preserves a failing interior phase. -/
theorem covers_exact (cost limit : Nat → Nat)
    (hc : ∀ a b, a ≤ b → cost a ≤ cost b) (hl : ∀ a b, a ≤ b → limit a ≤ limit b)
    (lo width : Nat) :
    covers cost limit lo width = true ↔ ∀ q, lo ≤ q → q ≤ lo+width → cost q ≤ limit q := by
  induction width using Nat.strongRecOn generalizing lo with
  | ind width ih =>
    cases width with
    | zero =>
      simp only [covers,decide_eq_true_eq,Nat.add_zero]
      constructor
      · intro ok q l r
        have eq : q = lo := by omega
        simpa [eq] using ok
      · intro all; exact all lo (by omega) (by omega)
    | succ n =>
      rw [covers]
      split
      · rename_i ok
        exact ⟨fun _ q l r => Nat.le_trans (hc _ _ (by omega : q ≤ lo+n+1))
          (Nat.le_trans ok (hl _ _ l)),fun _ => rfl⟩
      · split
        · rename_i bad
          constructor
          · intro h; contradiction
          · intro all
            have l := all lo (by omega) (by omega)
            have r := all (lo+n+1) (by omega) (by omega)
            omega
        · rw [Bool.and_eq_true,ih (n/2) (by omega), ih (n-n/2) (by omega)]
          constructor
          · rintro ⟨left,right⟩ q l r
            by_cases cut : q ≤ lo+n/2
            · exact left q l cut
            · exact right q (by omega) (by omega)
          · intro all
            exact ⟨fun q l r => all q l (by omega), fun q l r => all q (by omega) (by omega)⟩

def cutTime (c : Clock) (slot older : Nat) (p : Costs) (wake q : Nat) :=
  sealedAt c ⟨slot,q,older⟩ p wake

theorem seal_mono (c : Clock) (slot older : Nat) (p : Costs) (wake a b : Nat) (h : a ≤ b) :
    cutTime c slot older p wake a ≤ cutTime c slot older p wake b :=
  actual_seals_by_budget c (by exact ⟨Nat.le_refl _,h,Nat.le_refl _⟩)
    (by exact ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩) (Nat.le_refl _)

/-- If the peer fails revalidation or never publishes, the same reserved
    wake must still serve B alone. Compare those two outcomes to eager B
    in each possible world, preserving the absolute deadline as well. -/
def canHold (c : Clock) (slot older : Nat) (eagerLower solo group : Costs)
    (eager wake due lo width : Nat) :=
  let fast := cutTime c slot older eagerLower eager
  let single := cutTime c slot older solo wake
  let pair := cutTime c slot older group wake
  covers (fun q => max (single q) (pair q)) (fun q => min (fast q) due) lo width

theorem hold_exact (c : Clock) (slot older : Nat) (eagerLower solo group : Costs)
    (eager wake due lo width : Nat) :
    canHold c slot older eagerLower solo group eager wake due lo width = true ↔
    ∀ q, lo ≤ q → q ≤ lo+width →
      let target := min (cutTime c slot older eagerLower eager q) due
      cutTime c slot older solo wake q ≤ target ∧ cutTime c slot older group wake q ≤ target := by
  unfold canHold
  rw [covers_exact]
  · simp only [Nat.max_le]
  · intro a b h
    have hs := seal_mono c slot older solo wake a b h
    have hg := seal_mono c slot older group wake a b h
    omega
  · intro a b h
    have hs := seal_mono c slot older eagerLower eager a b h
    omega

/-- An earlier peer wake may take the group; a missing or stale peer uses
    the singleton. A slower eager quote would give the wrong comparison. -/
theorem actual_pick (c : Clock) (slot older : Nat) (low single pair eagerUsed used : Costs)
    (eager wake due lo width q actualWake : Nat)
    (permit : canHold c slot older low single pair eager wake due lo width = true)
    (world : lo ≤ q ∧ q ≤ lo+width) (inTime : actualWake ≤ wake)
    (fast : low.Within eagerUsed) (bound : used.Within single ∨ used.Within pair) :
    cutTime c slot older used actualWake q ≤ min (cutTime c slot older eagerUsed eager q) due := by
  have limits := (hold_exact c slot older low single pair eager wake due lo width).mp permit q world.1 world.2
  have same : Frontier.Within ⟨slot,q,older⟩ ⟨slot,q,older⟩ := ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
  have eagerBound : cutTime c slot older low eager q ≤ cutTime c slot older eagerUsed eager q :=
    actual_seals_by_budget c same fast (Nat.le_refl _)
  rcases bound with s | p
  · have h : cutTime c slot older used actualWake q ≤ cutTime c slot older single wake q :=
      actual_seals_by_budget c same s inTime
    have := limits.1
    omega
  · have h : cutTime c slot older used actualWake q ≤ cutTime c slot older pair wake q :=
      actual_seals_by_budget c same p inTime
    have := limits.2
    omega

#print axioms covers_exact
#print axioms hold_exact
#print axioms actual_pick

/-- Earlier GPU work in the same physical queue precedes the protected
    position. The next independent booking starts at otherStart. -/
def gpuEnd (c : Clock) (slot : Nat) (p : Costs) (wake q : Nat) :=
  max (starts c (max wake slot) .submit + p.pack) q + p.gpu

theorem gpu_room_exact (c : Clock) (slot : Nat) (single pair : Costs)
    (wake lo hi otherStart : Nat) (valid : lo ≤ hi) :
    max (gpuEnd c slot single wake hi) (gpuEnd c slot pair wake hi) ≤ otherStart ↔
      ∀ q, lo ≤ q → q ≤ hi → ∀ t, t ≤ wake →
        gpuEnd c slot single t q ≤ otherStart ∧ gpuEnd c slot pair t q ≤ otherStart := by
  constructor
  · intro fits q _ qHi t tWake
    have slotBound : max t slot ≤ max wake slot := by omega
    have submit := (visits_monotone c .submit slotBound).1
    unfold gpuEnd at *
    omega
  · intro all
    have both := all hi valid (Nat.le_refl _) wake (Nat.le_refl _)
    omega

#print axioms gpu_room_exact

theorem earlier_hold (c : Clock) (slot older : Nat) (low single pair : Costs)
    (eager t wake due lo width : Nat) (h : t ≤ wake)
    (ok : canHold c slot older low single pair eager wake due lo width = true) :
    canHold c slot older low single pair eager t due lo width = true := by
  apply (hold_exact c slot older low single pair eager t due lo width).mpr
  intro q l r
  have limits := (hold_exact c slot older low single pair eager wake due lo width).mp ok q l r
  have same : Frontier.Within ⟨slot,q,older⟩ ⟨slot,q,older⟩ := ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
  have before (p : Costs) : cutTime c slot older p t q ≤ cutTime c slot older p wake q :=
    actual_seals_by_budget c same (by exact ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩) h
  exact ⟨Nat.le_trans (before single) limits.1,Nat.le_trans (before pair) limits.2⟩

#print axioms earlier_hold

/-- On a protected calendar, host readiness and foreign GPU occupancy meet
    only at device start. The subsequent FIFO, checking and owner gates
    preserve order. Either the host arm or the queue arm sets the cut. -/
theorem cut_separates (c : Clock) (slot older : Nat) (p : Costs) (wake q : Nat) :
    cutTime c slot older p wake q =
      max (cutTime c slot older p wake 0) (cutTime c slot older p 0 q) := by
  let encode := fun t => starts c (max t slot) .submit + p.pack
  let afterStart := fun start =>
    let retired := retireAt c (start+p.gpu+p.notice) older
    let worker := doneBy c (retired+p.workerCredit) .workerBudget
    doneBy c (doneBy c (worker+p.check) .worker) .owner
  have host := (visits_monotone c .submit (show max 0 slot ≤ max wake slot by omega)).1
  have ordered : encode 0 ≤ encode wake := Nat.add_le_add_right host p.pack
  have zeroGate : cutTime c slot older p 0 q ≤ cutTime c slot older p wake q :=
    actual_seals_by_budget c ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
      ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩ (Nat.zero_le _)
  have zeroQueue := seal_mono c slot older p wake 0 q (Nat.zero_le _)
  have equal (a b x y : Nat) (h : max (encode a) x = max (encode b) y) :
      cutTime c slot older p a x = cutTime c slot older p b y := congrArg afterStart h
  by_cases backlog : q ≤ encode wake
  · have same := equal wake wake q 0 (by omega)
    omega
  · have same := equal wake 0 q q (by omega)
    omega

/-- Qualify the entire queue interval once. Each candidate wake then
    needs only its two host arms against the smallest eager target.
    No per-wake interval search remains in this predicate. -/
theorem cached_window_exact (c : Clock) (slot older : Nat) (low single pair : Costs)
    (eager wake due lo width : Nat) :
    canHold c slot older low single pair eager wake due lo width = true ↔
    canHold c slot older low single pair eager 0 due lo width = true ∧
      max (cutTime c slot older single wake 0) (cutTime c slot older pair wake 0) ≤
        min (cutTime c slot older low eager lo) due := by
  constructor
  · intro ok
    refine ⟨earlier_hold c slot older low single pair eager 0 wake due lo width (Nat.zero_le _) ok,?_⟩
    obtain ⟨hs,hp⟩ := (hold_exact c slot older low single pair eager wake due lo width).mp ok lo (by omega) (by omega)
    have s := seal_mono c slot older single wake 0 lo (Nat.zero_le _)
    have p := seal_mono c slot older pair wake 0 lo (Nat.zero_le _)
    omega
  · rintro ⟨base,host⟩
    apply (hold_exact c slot older low single pair eager wake due lo width).mpr
    intro q l r
    obtain ⟨hs,hp⟩ := (hold_exact c slot older low single pair eager 0 due lo width).mp base q l r
    have target := seal_mono c slot older low eager lo q l
    rw [cut_separates c slot older single wake q,cut_separates c slot older pair wake q]
    omega

#print axioms cut_separates
#print axioms cached_window_exact

/-- A control turn starts on its absolute reservation or after the prior
    turn yields. Costs cover lookup, issue or fallback, and dispatch. -/
def busyUntil (c : Clock) (work : Nat → Nat) : Nat → Nat
  | 0 => 0
  | n+1 => max (busyUntil c work n) (c.stamp n) + work n

theorem reservations_kept (c : Clock) (work : Nat → Nat)
    (within : ∀ i, c.stamp i + work i ≤ c.stamp (i+1)) (n : Nat) :
    busyUntil c work n ≤ c.stamp n := by
  induction n with
  | zero => simp [busyUntil]
  | succ n ih => simpa [busyUntil,Nat.max_eq_right ih] using within n

/-- Inverse stages on the unit service calendar. An issue visit consumes
    zero *additional* ticks before pack; a completed host visit publishes
    at its following boundary. -/
inductive Stage | release (atTime : Nat) | charge (ticks : Nat) | visit (g : Gate) (tail : Nat)

def Stage.run : Stage → Nat → Nat
  | .release r,t => max r t
  | .charge k,t => t+k
  | .visit g k,t => turn t g+k

def Stage.latest : Stage → Nat → Option Nat
  | .release r,d => if r ≤ d then some d else none
  | .charge k,d => if k ≤ d then some (d-k) else none
  | .visit g k,d =>
    if phase g+k ≤ d then some (phase g + (d-k-phase g) / period g * period g) else none

def withinCut (t : Nat) : Option Nat → Prop
  | none => False
  | some d => t ≤ d

theorem stage_inverse (s : Stage) (t d : Nat) : withinCut t (s.latest d) ↔ s.run t ≤ d := by
  cases s with
  | release r => simp only [Stage.latest,Stage.run]; split <;> simp [withinCut] <;> omega
  | charge k => simp only [Stage.latest,Stage.run]; split <;> simp [withinCut] <;> omega
  | visit g k =>
    have phased := (first_gate t g).2.1
    have afterT : t ≤ turn t g := Nat.le_add_right _ _
    by_cases fits : phase g+k ≤ d
    · simp only [Stage.latest,Stage.run,ite_eq_left fits,withinCut]
      let last := phase g+(d-k-phase g)/period g*period g
      have atLast : last % period g = phase g := by
        have valid : phase g < period g := by cases g <;> decide
        simp [last,Nat.add_mod,Nat.mod_eq_of_lt valid]
      have affordable : last+k ≤ d := by
        dsimp [last]; cases g <;> simp only [phase,period,visitIndex] at * <;> omega
      constructor
      · intro ok
        have chosen := (first_gate t g).2.2 last ok atLast
        omega
      · intro ok
        change t ≤ last
        have bound : turn t g ≤ last := by
          dsimp [last]; cases g <;> simp only [phase,period,visitIndex] at * <;> omega
        omega
    · simp only [Stage.latest,Stage.run,ite_eq_right fits,withinCut,false_iff]
      have earliest : phase g ≤ turn t g := phased ▸ Nat.mod_le _ _
      omega

def arrival (ops : List Stage) (t : Nat) := ops.foldl (fun x s => s.run x) t
def latestArrival (ops : List Stage) (due : Nat) :=
  ops.foldr (fun s last => last.bind s.latest) (some due)

theorem latest_arrival_exact (ops : List Stage) (due t : Nat) :
    withinCut t (latestArrival ops due) ↔ arrival ops t ≤ due := by
  induction ops generalizing t with
  | nil => simp [latestArrival,arrival,withinCut]
  | cons x xs ih =>
    change withinCut t ((latestArrival xs due).bind x.latest) ↔ arrival xs (x.run t) ≤ due
    rw [← ih]
    cases h : latestArrival xs due with
    | none => rfl
    | some v => exact stage_inverse x t v

private theorem unit_index (t : Nat) : first unit t = t := by
  induction t with
  | zero => rfl
  | succ t ih => rw [first,ih]; simp [unit,uniform]

private theorem unit_starts (g : Gate) (t : Nat) : starts unit t g = turn t g := by
  rw [starts,unit_index]; simp [unit,uniform]
private theorem unit_done (g : Gate) (t : Nat) : doneBy unit t g = turn t g+1 := by
  rw [doneBy,unit_index]; simp [unit,uniform]

def hostStages (slot older : Nat) (p : Costs) : List Stage :=
  [.release slot,.visit .submit 0,.charge p.pack,.charge p.gpu,.charge p.notice,
   .visit .fence 1,.release older,.visit .retire 1,.charge p.workerCredit,
   .visit .workerBudget 1,.charge p.check,.visit .worker 1,.visit .owner 1]
def deviceStages (slot hi : Nat) (p : Costs) : List Stage :=
  [.release slot,.visit .submit 0,.charge p.pack,.release hi,.charge p.gpu]

theorem host_inverse (slot older : Nat) (p : Costs) (due wake : Nat) :
    withinCut wake (latestArrival (hostStages slot older p) due) ↔
      cutTime unit slot older p wake 0 ≤ due := by
  rw [latest_arrival_exact]
  simp [arrival,hostStages,Stage.run,cutTime,sealedAt,rowRetiredAt,retireAt,
    unit_starts,unit_done,Nat.max_comm]

theorem booking_inverse (slot hi : Nat) (p : Costs) (due wake : Nat) :
    withinCut wake (latestArrival (deviceStages slot hi p) due) ↔
      gpuEnd unit slot p wake hi ≤ due := by
  rw [latest_arrival_exact]
  simp [arrival,deviceStages,Stage.run,gpuEnd,unit_starts,Nat.max_comm]

#print axioms reservations_kept
#print axioms host_inverse
#print axioms booking_inverse

def intersectCut : Option Nat → Option Nat → Option Nat
  | some a,some b => some (min a b)
  | _,_ => none

private theorem in_both (a b : Option Nat) (t : Nat) :
    withinCut t (intersectCut a b) ↔ withinCut t a ∧ withinCut t b := by
  cases a <;> cases b <;> simp [withinCut,intersectCut,Nat.le_min]

/-- The clock profile is computed once on the worker. Each inverse uses
    a fixed list of stages. A present cutoff covers the live pair and
    the still-reserved solo route, including the next device booking. -/
def issuedCut (slot older : Nat) (low single pair : Costs)
    (eager due lo width booking : Nat) : Option Nat :=
  if canHold unit slot older low single pair eager 0 due lo width then
    let target := min (cutTime unit slot older low eager lo) due
    let last (p : Costs) := intersectCut (latestArrival (hostStages slot older p) target)
      (latestArrival (deviceStages slot (lo+width) p) booking)
    intersectCut (last single) (last pair)
  else none

theorem issued_cut_exact (slot older : Nat) (low single pair : Costs)
    (eager wake due lo width booking : Nat) :
    withinCut wake (issuedCut slot older low single pair eager due lo width booking) ↔
      canHold unit slot older low single pair eager wake due lo width = true ∧
      max (gpuEnd unit slot single wake (lo+width)) (gpuEnd unit slot pair wake (lo+width)) ≤ booking := by
  rw [cached_window_exact]
  unfold issuedCut
  split <;> rename_i base
  · simp only [in_both,host_inverse,booking_inverse,Nat.max_le,base,true_and]
    constructor <;> rintro ⟨⟨a,b⟩,c,d⟩ <;> exact ⟨⟨a,c⟩,b,d⟩
  · simp [withinCut,base]

#print axioms issued_cut_exact

/-- An interval for the end of an irrevocable physical predecessor chain.
    Times use the same origin as the protected actor appointments. -/
structure QueueBounds where
  earliest : Nat
  latest : Nat

structure PriorIssue where
  commitTime : QueueBounds
  elapsed : QueueBounds

def QueueBounds.Has (b : QueueBounds) (t : Nat) := b.earliest ≤ t ∧ t ≤ b.latest

def extendQueue (tail : QueueBounds) (issue : PriorIssue) : QueueBounds :=
  ⟨max tail.earliest issue.commitTime.earliest + issue.elapsed.earliest,
   max tail.latest issue.commitTime.latest + issue.elapsed.latest⟩

/-- For this exact ordered chain the elapsed bounds cover the time from
    both commit and predecessor finish through physical completion, including
    dispatch gaps. A native status observation alone cannot supply them. -/
inductive QueueExecution : Nat → List PriorIssue → Nat → Prop where
  | stop (t) : QueueExecution t [] t
  | next {t r d finish i rest} (committed : i.commitTime.Has r) (cost : i.elapsed.Has d)
      (suffix : QueueExecution (max t r + d) rest finish) :
      QueueExecution t (i :: rest) finish

theorem queue_envelope {tail : QueueBounds} {start finish : Nat} {issues : List PriorIssue}
    (run : QueueExecution start issues finish) (origin : tail.Has start) :
    (issues.foldl extendQueue tail).Has finish := by
  induction run generalizing tail with
  | stop => exact origin
  | next committed cost _ ih =>
    apply ih
    simp only [QueueBounds.Has, extendQueue] at *
    omega

/-- Compose provenance of both endpoints with the previous same-world
    choice, including the delayed singleton and the next device booking. -/
theorem queue_cut_safe {tail : QueueBounds} {start finish : Nat} {issues : List PriorIssue}
    (run : QueueExecution start issues finish) (origin : tail.Has start)
    (slot older eager wake due booking : Nat) (low solo pair : Costs)
    (permit : let b := issues.foldl extendQueue tail
              withinCut wake (issuedCut slot older low solo pair eager due b.earliest
                (b.latest-b.earliest) booking)) :
    let target := min (cutTime unit slot older low eager finish) due
    cutTime unit slot older solo wake finish ≤ target ∧
    cutTime unit slot older pair wake finish ≤ target ∧
    max (gpuEnd unit slot solo wake finish) (gpuEnd unit slot pair wake finish) ≤ booking := by
  let b := issues.foldl extendQueue tail
  have hb : b.Has finish := queue_envelope run origin
  obtain ⟨hlo,hhi⟩ := hb
  have last : b.earliest + (b.latest-b.earliest) = b.latest := by omega
  obtain ⟨hold,device⟩ := (issued_cut_exact ..).mp permit
  have inRange : finish ≤ b.earliest + (b.latest-b.earliest) := by rw [last]; exact hhi
  obtain ⟨one,two⟩ := (hold_exact ..).mp hold finish hlo inRange
  refine ⟨one,two,?_⟩
  change max (gpuEnd unit slot solo wake (b.earliest + (b.latest-b.earliest)))
      (gpuEnd unit slot pair wake (b.earliest + (b.latest-b.earliest))) ≤ booking at device
  rw [last] at device
  unfold gpuEnd at device ⊢
  omega

#print axioms queue_envelope
#print axioms queue_cut_safe

/-- B is ready at turn 3; A will first be available at 11. Even an ideal
    instantaneous poll of both committed originals cannot distinguish these
    two futures. Among the two choices, any status-only policy that protects
    the early world's cut must give up waiting in the late world as well. -/
theorem pending_pair_indistinguishable (chooseHold : Bool × Bool → Bool)
    (safeEarly :
      (if chooseHold (decide (3 < 4), decide (3 < 7))
       then cutTime unit 0 0 ⟨2,5,1,0,2⟩ 11 7 else cutTime unit 0 0 ⟨1,4,1,0,2⟩ 3 7)
        ≤ cutTime unit 0 0 ⟨1,4,1,0,2⟩ 3 7) :
    chooseHold (decide (3 < 7), decide (3 < 15)) = false := by
  change chooseHold (true,true) = false
  change (if chooseHold (true,true) then _ else _) ≤ _ at safeEarly
  cases h : chooseHold (true,true) with
  | false => rfl
  | true =>
    rw [h] at safeEarly
    exact False.elim ((by decide : ¬ (cutTime unit 0 0 ⟨2,5,1,0,2⟩ 11 7
      ≤ cutTime unit 0 0 ⟨1,4,1,0,2⟩ 3 7)) safeEarly)

#print axioms pending_pair_indistinguishable
end Cohort
end Kontinuum.ActorServiceClock
