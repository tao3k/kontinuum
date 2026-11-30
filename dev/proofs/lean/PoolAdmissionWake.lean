-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TwoQueueReceiptMerge
import QuiescenceRootGuardFusedSwitchRefinement

namespace Kontinuum.PoolAdmissionWake
open FiberChannelDekkerCrossSchedNursery (ScOrder dekkerOutcome parkerDekkerOutcome)
open FiberChannelCloseAndCrossSchedWake (routeWake WakeRoute)
open TwoQueueReceiptMerge (Merge Arrivals Lane)
open MetalReceiptCustody ShardTicketPublication

/-- A non-reused wait generation is shared by a registered park and its
    producer. Only its first claimant can place the activation on the home FIFO. -/
structure Claim where
  generation : Nat
  queued : Bool
  deriving DecidableEq

def claim (s : Claim) (generation : Nat) (seen : Bool) : Claim :=
  if generation = s.generation && seen then {s with queued := true} else s

def handshake (s : Claim) (order : ScOrder) : Claim :=
  let seen := dekkerOutcome order
  claim (claim s s.generation seen.1) s.generation seen.2

theorem handoff (g home : Nat) (actorOrder carrierOrder : ScOrder) :
    (handshake ⟨g,false⟩ actorOrder).queued = true ∧
    routeWake none home = WakeRoute.globalQueue home ∧
    ((parkerDekkerOutcome carrierOrder).1 = true ∨ (parkerDekkerOutcome carrierOrder).2 = true) := by
  have h := FiberChannelDekkerCrossSchedNursery.dekker_seq_cst_no_lost_wakeup actorOrder
  refine ⟨?_,FiberChannelCloseAndCrossSchedWake.external_os_thread_never_uses_local_lifo home,
    FiberChannelDekkerCrossSchedNursery.parker_dekker_seq_cst_no_missed_work carrierOrder⟩
  change (dekkerOutcome actorOrder).1 = true ∨ (dekkerOutcome actorOrder).2 = true at h
  cases a : (dekkerOutcome actorOrder).1 <;> cases b : (dekkerOutcome actorOrder).2 <;>
    simp_all [handshake,claim]

theorem duplicate_or_old (g : Nat) (seen : Bool) :
    claim ⟨g,true⟩ g seen = ⟨g,true⟩ ∧ claim ⟨g+1,false⟩ g true = ⟨g+1,false⟩ := by
  cases seen <;> simp [claim]

/-- A marked entry partitions a finite owning-scheduler FIFO. New jobs have
    no priority over it. Local hot work is chosen at *every* unprotected tick.
    A target dequeued by another qualified carrier can only advance this cut.
    The projection counts effective dispatch boundaries of a serving carrier. -/
structure Ready (α : Type) where
  delay : Nat
  ahead : List Nat
  behind : List Nat
  ran : Bool
  engine : α

def phase (tick : Nat) := 31 - tick % 32

theorem source_clock (tick : Nat) :
    phase tick < 32 ∧ (phase tick = 0 ↔ tick % 32 = 31) ∧
    phase (tick+1) = (if phase tick = 0 then 31 else phase tick - 1) := by
  unfold phase
  split <;> omega

theorem cannot_skip_linked_entry (ahead behind observed : Nat)
    (visible : ahead + 1 + behind ≤ observed) : observed ≠ 0 := by
  intro empty
  have := QuiescenceRootGuardFusedSwitch.global_pending_zero_skip_exact _ _ visible empty
  omega

def boundary (serve : α → α) (arrivals : List Nat) (s : Ready α) : Ready α :=
  if s.ran then s else
    let tail := s.behind ++ arrivals
    match s.delay, s.ahead with
    | n+1,_ => {s with delay := n, behind := tail}
    | 0,_ :: older => {s with delay := 31, ahead := older, behind := tail}
    | 0,[] => {s with delay := 31, behind := tail, ran := true, engine := serve s.engine}

def drive (serve : α → α) (arrivals : Nat → List Nat) (s : Ready α) : Nat → Ready α
  | 0 => s
  | n+1 => drive serve (fun i => arrivals (i+1)) (boundary serve (arrivals 0) s) n

def distance (s : Ready α) := 32*s.ahead.length+s.delay+1

theorem fifo_deadline (tick : Nat) (older : List Nat) (engine : α) :
    distance ⟨phase tick,older,[],false,engine⟩ ≤ 32*(older.length+1) := by
  have := (source_clock tick).1
  simp [distance, Nat.mul_add]
  omega

/-- Each boundary consumes exactly one unit of rank while the pooled actor
    waits. No fairness of an individual actor is a premise. -/
private theorem lands_at (serve : α → α) (fuel : Nat) (arrivals : Nat → List Nat)
    (s : Ready α) (waiting : s.ran = false) (steps : distance s = fuel) :
    let endState := drive serve arrivals s fuel
    endState.ran = true ∧ endState.engine = serve s.engine ∧ endState.delay = 31 := by
  induction fuel generalizing s arrivals with
  | zero => simp [distance] at steps
  | succ fuel ih =>
    obtain ⟨left,older,tail,ran,engine⟩ := s
    change ran = false at waiting
    subst ran
    cases left with
    | succ n =>
      apply ih (fun i => arrivals (i+1)) ⟨n,older,tail ++ arrivals 0,false,engine⟩ rfl
      simp [distance] at steps ⊢
      omega
    | zero =>
      cases older with
      | nil =>
        simp [distance] at steps
        subst fuel
        simp [drive,boundary]
      | cons a rest =>
        apply ih (fun i => arrivals (i+1)) ⟨31,rest,tail ++ arrivals 0,false,engine⟩ rfl
        simp [distance] at steps ⊢
        omega

theorem lands (serve : α → α) (arrivals : Nat → List Nat) (s : Ready α) (waiting : s.ran = false) :
    let endState := drive serve arrivals s (distance s)
    endState.ran = true ∧ endState.engine = serve s.engine ∧ endState.delay = 31 :=
  lands_at serve _ arrivals s waiting rfl

/-- A home carrier can spend a different finite amount of work in every
    hot turn. Expand the rank proof onto these CPU steps; no fixed quantum
    or periodic allocation of time to the admission actor is needed. -/
inductive CarrierStep where
  | hot
  | dispatch (arrivals : List Nat)

def onCarrier (serve : α → α) (s : Ready α) : CarrierStep → Ready α
  | .hot => s
  | .dispatch xs => boundary serve xs s

def schedule (work : Nat → Nat) (arrivals : Nat → List Nat) : Nat → List CarrierStep
  | 0 => []
  | n+1 => List.replicate (work 0) .hot ++ .dispatch (arrivals 0) ::
            schedule (fun i => work (i+1)) (fun i => arrivals (i+1)) n

private theorem local_steps (serve : α → α) (s : Ready α) (n : Nat) :
    (List.replicate n CarrierStep.hot).foldl (onCarrier serve) s = s := by
  induction n with
  | zero => rfl
  | succ n ih => simpa [List.replicate_succ,onCarrier] using ih

theorem finite_hot_slices (serve : α → α) (s : Ready α) (work : Nat → Nat)
    (arrivals : Nat → List Nat) (n : Nat) :
    (schedule work arrivals n).foldl (onCarrier serve) s = drive serve arrivals s n := by
  induction n generalizing s work arrivals with
  | zero => rfl
  | succ n ih =>
    simp [schedule,List.foldl_append,local_steps,onCarrier,drive,ih]

structure Engine where
  merge : Merge
  queue : OrderedPoolRetirement.Queue

def pending (s : Engine) : Bool :=
  !(s.merge.watched.isEmpty && s.merge.peer.isEmpty && s.queue.due.isEmpty)

def ownerTurn (s : Engine) : Engine :=
  let arrived := (TwoQueueReceiptMerge.sample s.merge).toList.map Receipt.original
  ⟨TwoQueueReceiptMerge.visit s.merge {}, OrderedPoolRetirement.publishHead s.queue ⟨arrived,1⟩⟩

/-- The one bounded visit re-enrols its activation at the tail only if work
    remains. A fresh wake does not have to arrive to service the other lane. -/
def service (s : Ready Engine) (work : Nat → Nat) (arrivals : Nat → List Nat) : Ready Engine :=
  let first := (schedule work arrivals (distance s)).foldl (onCarrier ownerTurn) s
  if pending first.engine then
    let second : Ready Engine := ⟨first.delay,first.behind,[],false,first.engine⟩
    (schedule (fun i => work (i+distance s)) (fun i => arrivals (i+distance s)) (distance second)).foldl
      (onCarrier ownerTurn) second
  else first

/-- After the sole claimant completes its home-FIFO link, a carrier woken
    by the parker or one which sees work at recheck can start dispatching.
    A failed handshake leaves the ledger untouched. -/
def fromWait (claimed sawOrWoken : Bool) (s : Ready Engine) (work : Nat → Nat) (hot : Nat → List Nat) : Engine :=
  if claimed && sawOrWoken then (service s work hot).engine else s.engine

private theorem lone_receipt (r : Receipt) (lane : Lane) :
    let e : Engine := ⟨⟨[r],[],lane,[]⟩,⟨[],[]⟩⟩
    let one := ownerTurn e
    (if pending one then ownerTurn one else one).queue.paid = [r.original] := by
  cases lane <;> rfl

/-- Refine the selected original in the dispatch trace to the physical pool
    directory. Replaying the same terminal input cannot release it again. -/
def ExactPayment (e : Engine) (idx : Index) (t : Ticket) (k : GambitActorHandoff.RowOrigin)
    (x : Exit) : Prop :=
  e.queue.paid = [t] ∧ ∀ (d : PoolIssuerRestart.Directory) (n : PoolIssuerRestart.Node),
    d.nodes[d.root.cdr]? = some n → d.root.car = (n.parent.map (·.1+1)).getD 0 →
    t.owner.pool = n.state.active.issuer.pool → t ∈ n.state.image.live → t ∉ n.state.done → n.state.image.safe →
    ∃ next h, (e.queue.paid.head?.bind fun key =>
      PoolRetirementProgress.ownerTurn d n.state.active (drainedIndex idx t k x) key .issue) =
      some (next,.installed (d.root.car+1,h)) ∧
      PoolIssuerRestart.read next = some (PoolIssuerRestart.settled n.state t) ∧
      (∀ p ∈ t.pages, ((PoolIssuerRestart.settled n.state t).image.available.map Prod.fst).count p.1 = 1) ∧
      PoolIssuerRestart.change (PoolIssuerRestart.settled n.state t) (d.root.car+2) (.terminal t (some t)) = none

private theorem exact_payment (e : Engine) (idx : Index) (t : Ticket) (k : GambitActorHandoff.RowOrigin)
    (x : Exit) (paid : e.queue.paid = [t]) : ExactPayment e idx t k x := by
  refine ⟨paid,?_⟩
  intro d n entry coherent pool live unpaid safe
  obtain ⟨next,h,installed,read,once,_⟩ :=
    PoolRetirementProgress.hot_installs_original d n idx t k x entry coherent pool live unpaid safe
  exact ⟨next,h,by simpa [paid] using installed,read,once,
    (PoolIssuerRestart.historical_return_once n.state t (d.root.car+1) pool live unpaid).2.1⟩

/-- For the two-empty-queues cut, join the native receipt, both SC handoffs,
    the actual finite dispatch slices and the merge/settlement turns. Hot
    actor jobs can arrive at every tick; the second slice starts at the new
    FIFO rank. Both cuts use the same original ticket. -/
theorem parked_pool_settles (idx : Index) (t : Ticket) (k : GambitActorHandoff.RowOrigin)
    (x : Exit) (lane : Lane) (g home tick : Nat) (ao po : ScOrder)
    (older : List Nat) (work : Nat → Nat) (arrivals : Nat → List Nat) :
    ∃ next, TwoQueueReceiptMerge.onDrain ⟨[],[],lane,[]⟩ .watched k (drainedIndex idx t k x) t = some next ∧
      (handshake ⟨g,false⟩ ao).queued = true ∧
      ((parkerDekkerOutcome po).1 = true ∨ (parkerDekkerOutcome po).2 = true) ∧
      let s : Ready Engine := ⟨phase tick,older,[],false,⟨next,⟨[],[]⟩⟩⟩
      ExactPayment (fromWait (handshake ⟨g,false⟩ ao).queued
        ((parkerDekkerOutcome po).1 || (parkerDekkerOutcome po).2) s work arrivals) idx t k x := by
  obtain ⟨r,original,_,cut,_⟩ := TwoQueueReceiptMerge.native_cut_is_local ⟨[],[],lane,[]⟩ idx t k x home
  have hw := handoff g home ao po
  refine ⟨_,cut,hw.1,hw.2.2,?_⟩
  let s : Ready Engine := ⟨phase tick,older,[],false,⟨⟨[r],[],lane,[]⟩,⟨[],[]⟩⟩⟩
  have awake : ((parkerDekkerOutcome po).1 || (parkerDekkerOutcome po).2) = true :=
    Bool.or_eq_true_iff.mpr hw.2.2
  apply exact_payment
  simp only [fromWait, hw.1, awake, Bool.and_self, ↓reduceIte]
  change (service s work arrivals).engine.queue.paid = [t]
  have h := (lands ownerTurn arrivals s rfl).2.1
  have result := lone_receipt r lane
  change (if pending (ownerTurn s.engine) then ownerTurn (ownerTurn s.engine)
          else ownerTurn s.engine).queue.paid = [r.original] at result
  simp only [service,finite_hot_slices]
  split
  next due =>
    rw [(lands ownerTurn _ _ rfl).2.1,h]
    rw [h] at due
    simpa [due,original] using result
  next idle =>
    rw [h]
    rw [h] at idle
    simpa [idle,original] using result

/-- A never-yielding hot call can perform CPU work forever without executing
    a single scheduler boundary. A local-only chooser can also burn actual
    ticks indefinitely. Both keep the linked target and the unpaid ledger. -/
structure HotRun where
  cpuSteps : Nat
  tick : Nat
  entry : Ready Engine

def hotOnly (crossesBoundary : Bool) (s : HotRun) : Nat → HotRun
  | 0 => s
  | n+1 => let prev := hotOnly crossesBoundary s n
           {prev with cpuSteps := prev.cpuSteps+1, tick := prev.tick + (if crossesBoundary then 1 else 0)}

theorem hot_starves (r : Receipt) (lane : Lane) (tick n : Nat) (yields : Bool) :
    let e : Engine := ⟨⟨[r],[],lane,[]⟩,⟨[],[]⟩⟩
    let initial : HotRun := ⟨0,tick,⟨phase tick,[],[],false,e⟩⟩
    let last := hotOnly yields initial n
    last.cpuSteps = n ∧ last.tick = tick + (if yields then n else 0) ∧
      last.entry.ran = false ∧ last.entry.engine.merge.watched = [r] ∧ last.entry.engine.queue.paid = [] := by
  induction n with
  | zero => cases yields <;> simp [hotOnly]
  | succ n ih => cases yields <;> simp_all [hotOnly,Nat.add_assoc]

/-- Edge-only notification delivered before the receiver registers; the old
    empty read is trusted at park. Even an awake and serviced home cannot run
    an activation that was never made ready. -/
theorem unregistered_edge_lost (g tick : Nat) (r : Receipt) (work : Nat → Nat) (hot : Nat → List Nat) :
    let e : Engine := ⟨⟨[r],[],.watched,[]⟩,⟨[],[]⟩⟩
    let missed := claim (claim ⟨g,false⟩ g false) g false
    let last := fromWait missed.queued true ⟨phase tick,[],[],false,e⟩ work hot
    missed.queued = false ∧ last.merge.watched = [r] ∧ last.queue.paid = [] := by
  simp [claim,fromWait]

end Kontinuum.PoolAdmissionWake
