-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowSealDiscovery

namespace Kontinuum.CowJoinPark
open CowSealDiscovery (Reader Root publish)
open SealedCowOutbox (Image)
open FiberChannelDekkerCrossSchedNursery (ScOrder dekkerOutcome parkerDekkerOutcome)
open FiberChannelCloseAndCrossSchedWake (routeWake WakeRoute)

structure WaitKey where
  scope : CowDispatchJoin.Scope
  actorIncarnation : Nat
  home : Nat
  generation : Nat
  deriving DecidableEq

inductive Side where | receiver | custodian deriving DecidableEq
inductive Phase where
  | preparing | armed | parked | claimed (bySide : Side) | linked
  deriving DecidableEq

def claim (side : Side) : Phase → Phase
  | .armed | .parked => .claimed side
  | p => p

def park : Phase → Phase
  | .armed => .parked
  | p => p

/-- The claimant finishes one non-droppable home enqueue, including the
    carrier parker handoff, before issuing a receipt. The second component
    counts new home entries. A second call is an observable no-op. -/
def complete (side : Side) (p : Phase) : Phase × Nat :=
  if p = .claimed side then (.linked,1) else (p,0)

def forWait (current message : WaitKey) (p : Phase) (action : Phase → Phase) :=
  if message = current then action p else p

theorem stale_cannot_change (h : message ≠ current) :
    forWait current message p action = p := by simp [forWait,h]

theorem park_after_claim (side : Side) : park (.claimed side) = .claimed side := rfl

theorem one_home_entry (side later : Side) :
    complete side (.claimed side) = (.linked,1) ∧ complete later .linked = (.linked,0) := by
  cases side <;> cases later <;> decide

/-- Refine the supplying Gambit two-store SC order. Actual rechecks can both
    succeed. Each upstream winner is a valid observer of the real publication
    or registration, using the program order of the following probes. -/
theorem observes_at_least_one (armAt checkAt pubAt probeAt : Nat)
    (receiver : armAt < checkAt) (publisher : pubAt < probeAt) :
    let ord : ScOrder := if pubAt < armAt then .senderFirst else .recvFirst
    ((dekkerOutcome ord).1 = true ∧ armAt < probeAt) ∨
    ((dekkerOutcome ord).2 = true ∧ pubAt < checkAt) := by
  dsimp
  split <;> simp [dekkerOutcome] <;> omega

/-- No wire packets in this machine. The initial empty sample precedes both
    programs. 'changed' is a newly published fact relative to that sample. -/
structure Race where
  phase : Phase := .preparing
  changed : Bool := false
  inspected : Bool := false
  observed : Bool := false
  links : Nat := 0
  exited : Bool := false
  deriving DecidableEq

def tracked : Phase → Bool
  | .armed | .parked | .claimed _ => true
  | _ => false

/-- A probe delayed across dequeue can see the *next* generation. Offer the
    publication only if its revision is newer than that wait's consumed cut. -/
def probeEligible (p : Phase) (consumed published : Nat) : Bool :=
  tracked p && decide (consumed < published)

theorem old_publication_skips_new_wait (seen : published ≤ consumed) :
    probeEligible p consumed published = false := by
  simp [probeEligible,Nat.not_lt_of_ge seen]

def postHome (s : Race) (side : Side) : Race :=
  let (p,n) := complete side s.phase
  {s with phase := p, links := s.links+n}

def mayReturn (s : Race) := s.changed && s.inspected && (!s.observed || s.phase == .linked)

inductive Op where | arm | recheck | suspend | finishRx | commit | probe | offer | finishPub | leave
  deriving DecidableEq

def step (s : Race) : Op → Race
  | .arm => {s with phase := if s.phase = .preparing then .armed else s.phase}
  | .recheck => if s.changed then {s with phase := claim .receiver s.phase} else s
  | .suspend => {s with phase := park s.phase}
  | .finishRx => postHome s .receiver
  | .commit => {s with changed := true}
  | .probe => {s with inspected := true, observed := probeEligible s.phase 0 1}
  | .offer => if s.observed then {s with phase := claim .custodian s.phase} else s
  | .finishPub => postHome s .custodian
  | .leave => {s with exited := s.exited || mayReturn s}

/-- All order-preserving interleavings of the two finite programs. -/
private def merges : List Op → List Op → List (List Op)
  | [], ys => [ys]
  | x::xs, [] => [x::xs]
  | x::xs, y::ys =>
    ((merges xs (y::ys)).map (x::·)) ++ ((merges (x::xs) ys).map (y::·))
termination_by xs ys => xs.length + ys.length

def races : List (List Op) := merges [.arm,.recheck,.suspend,.finishRx]
  [.commit,.probe,.offer,.finishPub,.leave]

/-- A blocked normal return can reread the home receipt after the sole receiver
    claimant finishes. It never has to deliver FORK or END. -/
private def covered (ops : List Op) : Bool :=
  let s := ops.foldl step {}
  s.phase == .linked && s.links == 1 && (step s .leave).exited &&
    (List.range (ops.length+1)).all (fun i =>
      let cut := (ops.take i).foldl step {}
      cut.links ≤ 1 && (!cut.exited || mayReturn cut))

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3500000 in
theorem all_races : races.length = 126 ∧ races.all covered = true := by cbv

theorem completed_race (valid : ops ∈ races) :
    (ops.foldl step {}).phase = .linked ∧ (ops.foldl step {}).links = 1 ∧
    (step (ops.foldl step {}) .leave).exited = true := by
  have ok := List.all_eq_true.mp all_races.2 ops valid
  simp only [covered,Bool.and_eq_true,beq_iff_eq] at ok
  exact ⟨ok.1.1.1,ok.1.1.2,ok.1.2⟩

theorem genuinely_idle :
    ([Op.arm,.recheck,.suspend,.finishRx].foldl step {}).phase = .parked ∧
    ([Op.arm,.recheck,.suspend,.finishRx].foldl step {}).links = 0 := by decide

theorem cannot_exit_mid_handoff :
    let s := [Op.arm,.recheck,.suspend,.commit,.probe,.offer,.leave].foldl step {}
    s.phase = .claimed .custodian ∧ s.links = 0 ∧ s.exited = false := by decide

/-- With no receiver recheck, the sole publisher can legitimately see no
    waiter and exit before arm. Even a fair home then has nothing to run. -/
theorem dropped_recheck_strands :
    let s := [Op.commit,.probe,.offer,.finishPub,.leave,.arm,.suspend,.finishRx].foldl step {}
    s.changed = true ∧ s.exited = true ∧ s.phase = .parked ∧ s.links = 0 := by decide

theorem commit_changes_sample (d : Root) (im : Image) (same : im.key.scope = d.scope)
    (fresh : d.position im.key.producer = none) :
    (publish d im).log.size = d.log.size+1 ∧
    CowSealDiscovery.depart (publish d im) d.log.size im = true := by
  exact ⟨by simp [publish,same,fresh],
    CowSealDiscovery.exit_iff_custody.mpr (CowSealDiscovery.publishes_before_exit same fresh)⟩

/-- Compose the *actual* retained directory slot with an actor and worker
    handoff and an effective FIFO dispatch. Only the serviced owner reads and
    advances the cursor. The opaque activation cannot authorize a submission. -/
theorem serviced_seal (d : Root) (im : Image) (same : im.key.scope = d.scope)
    (fresh : d.position im.key.producer = none) (home tick : Nat)
    (ops : List Op) (ordered : ops ∈ races) (workerOrder : ScOrder) (ahead : List Nat) (hot : Nat → Nat)
    (arrivals : Nat → List Nat) :
    let r : Reader := ⟨publish d im,d.log.size⟩
    let q : PoolAdmissionWake.Ready Reader := ⟨PoolAdmissionWake.phase tick,ahead,[],false,r⟩
    let endState := ops.foldl step {}
    let ready := CowSealDiscovery.depart r.root r.cursor im && (step endState .leave).exited &&
      (endState.phase == .linked) &&
      ((parkerDekkerOutcome workerOrder).1 || (parkerDekkerOutcome workerOrder).2)
    let served := if ready then
        (PoolAdmissionWake.schedule hot arrivals (PoolAdmissionWake.distance q)).foldl
          (PoolAdmissionWake.onCarrier CowSealDiscovery.advance) q else q
    routeWake none home = WakeRoute.globalQueue home ∧
      r.root.log[r.cursor]? = some im ∧ served.ran = true ∧ served.engine.cursor = r.cursor+1 := by
  dsimp only
  have observed := completed_race ordered
  have published := (commit_changes_sample d im same fresh).2
  have awake : ((parkerDekkerOutcome workerOrder).1 || (parkerDekkerOutcome workerOrder).2) = true :=
    Bool.or_eq_true_iff.mpr
    (FiberChannelDekkerCrossSchedNursery.parker_dekker_seq_cst_no_missed_work workerOrder)
  simp only [published,observed.1,observed.2.2,awake,beq_self_eq_true,Bool.and_self,↓reduceIte]
  have slot := (CowSealDiscovery.publishes_before_exit same fresh).2
  have progressed := CowSealDiscovery.linked_visit_runs
    (s := ⟨PoolAdmissionWake.phase tick,ahead,[],false,⟨publish d im,d.log.size⟩⟩) rfl hot arrivals
  refine ⟨FiberChannelCloseAndCrossSchedWake.external_os_thread_never_uses_local_lifo home,
    slot,progressed.1,?_⟩
  rw [progressed.2]
  have lt := (Array.getElem?_eq_some_iff.mp slot).1
  simp [CowSealDiscovery.advance,lt]

end Kontinuum.CowJoinPark
