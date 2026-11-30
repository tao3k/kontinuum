-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import FiberChannelCloseAndCrossSchedWakeRefinement
import FiberChannelDekkerCrossSchedNurseryRefinement
import ComposableAndEffectResumeDynwindBarrierRefinement
import EffectUnwindAndMultishotFreezeRefinement
import Srfi226LockFreeOneShotRefinement
import FiberNurseryFinallyUnwindAndCloseAbaRefinement
import TwoPhaseWindingGuardAndGenFaultRefinement
import Srfi226BarrierFullExtentAndOneshotPrecheckRefinement
import NurseryCasCloseContinuableFinallyAndParkerSeqRefinement
import ModalCapabilityRegionAndLifoResumeRefinement
import ParallelEffectsAndDynamicThreadsRefinement
import ScopeMatchedTailElisionAndFiberCtxRefinement

namespace Kontinuum.GambitActorHandoff
open FiberChannelCloseAndCrossSchedWake (routeTarget routeWake wake_always_targets_owning_scheduler)
open FiberChannelDekkerCrossSchedNursery (ScOrder dekkerOutcome dekker_seq_cst_no_lost_wakeup)
open Srfi226LockFreeOneShot (CellState stepInvoke consumed_is_absorbing)
open ComposableAndEffectResumeDynwindBarrier
open FiberNurseryFinallyUnwindRefinement
open EffectUnwindAndMultishotFreeze (EcState casState)

def effectState : Srfi226LockFreeOneShot.OneShotState → EcState
  | .live => .live
  | .consumed => .consumed
  | .multishot => .multishot

theorem effect_CAS_matches_cell_state (c : CellState) :
    let cas := casState (effectState c.st) .live .consumed
    (cas.1 = .live ↔ c.st = .live) ∧ cas.2 = effectState (stepInvoke c).1.st := by
  cases h : c.st <;> simp [h,casState,effectState,stepInvoke]

structure WaitKey where
  actor : Nat
  program : Nat
  branch : Nat
  incarnation : Nat
  generation : Nat
  cut : Nat
  waitId : Nat
  prompt : Nat
  deriving DecidableEq

structure RowOrigin where
  queue : Nat
  slot : Nat
  epoch : Nat
  ordinal : Nat
  maskVersion : Nat
  attempt : Nat
  deriving DecidableEq

structure Binding where
  key : WaitKey
  row : RowOrigin
  deriving DecidableEq

structure Parked where
  current : Binding
  home : Nat
  cell : CellState
  revoked : Bool

/-- A fiber-backed wait can observe data during the park recheck or receive a wake.
    The public local-actor Completion route does not require a fiber enqueue. -/
inductive Notice where
  | observedAtPark (home : Nat)
  | enqueued (route : FiberChannelCloseAndCrossSchedWake.WakeRoute)
  deriving DecidableEq

def notice (order : ScOrder) (carrier : Option Nat) (p : Parked) : Option Notice :=
  if (dekkerOutcome order).2 then some (.observedAtPark p.home)
  else if (dekkerOutcome order).1 then some (.enqueued (routeWake carrier p.home))
  else none

def noticeTarget : Notice → Nat
  | .observedAtPark home => home
  | .enqueued route => routeTarget route

theorem notice_reaches_home (order : ScOrder) (carrier : Option Nat) (p : Parked) :
    (notice order carrier p).map noticeTarget = some p.home := by
  have seen := dekker_seq_cst_no_lost_wakeup order
  unfold notice
  by_cases h : (dekkerOutcome order).2 = true
  · simp [h, noticeTarget]
  · have sent : (dekkerOutcome order).1 = true := seen.resolve_right h
    simp [h, sent, noticeTarget, wake_always_targets_owning_scheduler]

/-- Consume the per-wait one-shot in a serialized, authenticated owner turn.
    The second component is permission to adopt the already checked row at
    this cut. Dynamic-wind can still abort after the one-shot CAS wins. -/
def actorTurn (p : Parked) (self : Nat) (reply : Binding) (ctx : CtrlState)
    (d : ComposedDelta) (sameWind afterThrows : Bool) : CellState × Option CtrlState :=
  if self = p.current.key.actor ∧ reply = p.current ∧ p.revoked = false ∧ p.cell.st = .live then
    let result := stepInvoke p.cell
    match transactionalCompose ctx d sameWind afterThrows with
    | .enteredTarget _ target => (result.1, some target)
    | .afterAborted _ _ => (result.1, none)
  else (p.cell, none)

theorem foreign_stale_or_revoked (p : Parked) (self : Nat) (r : Binding) (ctx d w ex)
    (reject : self ≠ p.current.key.actor ∨ r ≠ p.current ∨ p.revoked = true) :
    actorTurn p self r ctx d w ex = (p.cell, none) := by
  rcases reject with h | h | h <;> simp [actorTurn,h]

theorem promoted_replay_has_no_branch_authority (p : Parked) (ctx d w ex)
    (promoted : p.cell.st = .multishot) :
    (stepInvoke p.cell).2 = true ∧
    actorTurn p p.current.key.actor p.current ctx d w ex = (p.cell, none) := by
  simp [actorTurn,stepInvoke,promoted]

theorem successful_wake_and_replay (order : ScOrder) (carrier : Option Nat) (p : Parked)
    (ctx d) (wind : Bool) (live : p.cell.st = .live) (active : p.revoked = false) :
    let turn := actorTurn p p.current.key.actor p.current ctx d wind false
    (notice order carrier p).map noticeTarget = some p.home ∧
    turn.2 = some (composeState ctx d) ∧ (stepInvoke turn.1).2 = false ∧
    (composeState ctx d).barriers = ctx.barriers := by
  have routed := notice_reaches_home order carrier p
  have spent : (stepInvoke p.cell).1.st = .consumed := by simp [stepInvoke,live]
  have cannotInvoke := (consumed_is_absorbing _ spent).1
  cases wind <;> simp [actorTurn, live, active, transactionalCompose, routed, cannotInvoke, composeState]

theorem abort_after_claim_cannot_adopt_or_retry (p : Parked) (ctx d)
    (live : p.cell.st = .live) (active : p.revoked = false) :
    let failed := actorTurn p p.current.key.actor p.current ctx d false true
    failed.2 = none ∧ failed.1.st = .consumed ∧
    (actorTurn { p with cell := failed.1 } p.current.key.actor p.current ctx d true false).2 = none := by
  simp [actorTurn, active, live, winding_after_throw_preserves_caller_state, stepInvoke]

/-- For a fiber-backed delivery, consume the original wait's cell on the
    owner turn. Re-read the branch at landing before using the row, since
    winding can execute application code. The returned cell belongs to p. -/
def deliverFiberRow (order : ScOrder) (carrier : Option Nat) (p landing : Parked)
    (self : Nat) (r : Binding) (ctx : CtrlState) (d : ComposedDelta) (w ex : Bool) : CellState × Option CtrlState :=
  if (notice order carrier p).map noticeTarget = some p.home then
    let turn := actorTurn p self r ctx d w ex
    (turn.1, if landing.current = p.current ∧ landing.revoked = false then turn.2 else none)
  else (p.cell, none)

theorem delivery_refines_owner_turn (order : ScOrder) (carrier : Option Nat)
    (p : Parked) (self : Nat) (r : Binding) (ctx d w ex) (active : p.revoked = false) :
    deliverFiberRow order carrier p p self r ctx d w ex = actorTurn p self r ctx d w ex := by
  simp [deliverFiberRow, notice_reaches_home, active]

theorem landing_revocation_or_reuse_blocks_cut (order : ScOrder) (carrier : Option Nat)
    (p landing : Parked) (self : Nat) (r : Binding) (ctx d w ex)
    (lost : landing.current ≠ p.current ∨ landing.revoked = true) :
    (deliverFiberRow order carrier p landing self r ctx d w ex).2 = none := by
  rcases lost with h | h <;> simp [deliverFiberRow, notice_reaches_home, h]

/-- A device pin remains in custody until its original fence, including while
    an outer effect suspends the fiber nursery or its CPU children unwind. -/
structure Custody where
  scope : Nursery
  pins : List RowOrigin

def hostExit (s : Custody) (phase : UnwindPhase) : Custody :=
  { s with scope := nurseryUnwindHook phase s.scope }

theorem suspend_or_unwind_with_kernel_in_flight (s : Custody) (active : s.scope.joined = false) :
    (hostExit s .suspend).scope = s.scope ∧ (hostExit s .suspend).pins = s.pins ∧
    (hostExit s .unwind).scope.joined = true ∧ (hostExit s .unwind).pins = s.pins :=
  ⟨(nursery_suspend_preserves_liveness _).1, rfl,
    (nursery_unwind_cancels_joins_and_closes _ active).2.2, rfl⟩

open GambitSMP.TwoPhaseWindingGuard

/-- When a producer uses the generator adapter, pair its Phase-1 outcome
    with the matching nursery hook. Only the device fence settles row pins. -/
theorem generator_producer_exit (s : Custody) (active : s.scope.joined = false) :
    (phase1GenGuardAfter false true .running, hostExit s .suspend) = (.running,s) ∧
    (phase1GenGuardAfter false false .running, (hostExit s .unwind).scope.joined,
      (hostExit s .unwind).pins) = (.done,true,s.pins) := by
  obtain ⟨preserved,_,joined,pins⟩ := suspend_or_unwind_with_kernel_in_flight s active
  have unchanged : hostExit s .suspend = s := by cases s; simp_all [hostExit]
  rw [phase1_suspending_effect_preserves_gen_running, unchanged,
      phase1_caller_after_raise_transitions_gen_to_done,joined,pins]
  exact ⟨rfl,rfl⟩

open Srfi226NoncompLcaDiffAndOneshotPrecheckRefinement
open NurseryCasFinallyParkerRefinement

/-- A barrier-blocked or missing-prompt invocation against a live branch wait
    one-shot cell MUST reject non-destructively, leaving the cell strictly live
    (discharges `PrevalidatedOneShotNextState` in `dev/sysml/runtime/continuation/resumption.sysml`). -/
theorem prevalidated_barrier_reject_preserves_wait_cell
    (c : OneShotCell) (barrierBlocked promptActive : Bool)
    (hLive : c.state = OscState.live)
    (hReject : barrierBlocked = true ∨ promptActive = false) :
    let (c', jumped) := invokeOneShot c barrierBlocked promptActive
    jumped = false ∧ c'.state = OscState.live ∧ c'.jumps = c.jumps :=
  rejected_oneshot_preserves_live_state c barrierBlocked promptActive hLive hReject

/-- Once a structured thread or actor nursery reaches `active = 0`, any late
    spawn refill CAS is strictly absorbing and spawns zero orphaned threads
    (discharges `NurseryRefillAllowed` in `dev/sysml/runtime/thread-scheduler/thread-actor.sysml`). -/
theorem closed_nursery_refill_spawns_zero_orphans
    (s : NurseryCasFinallyParkerRefinement.NurseryState) (delta : Nat)
    (hZero : s.active = 0) (hOrph : s.orphans = 0) :
    let (s', ok) := nurseryRefillCas s delta
    ok = false ∧ s'.active = 0 ∧ s'.orphans = 0 :=
  zero_active_absorbing_no_orphan s delta hZero hOrph

/-- The nursery may publish timing data. Only the actor in its live modal
    region may spend the current branch's reserved submit opportunity.
    Declining a hold confers no right to submit a cancelled branch. -/
def mayHoldOnOwner (p : Parked) (receipt : Binding) (actor tc : Nat)
    (region : GambitSMP.C62.CapRegion) (timeQualified : Bool) : Bool :=
  GambitSMP.C62.canPerformCap region tc && timeQualified &&
    decide (actor = p.current.key.actor ∧ receipt = p.current ∧
      p.revoked = false ∧ p.cell.st = .live)

theorem planner_cannot_spend_owner_turn (p : Parked) (r : Binding)
    (actor ownerTc workerTc : Nat) (different : ownerTc ≠ workerTc) :
    mayHoldOnOwner p r actor workerTc (GambitSMP.C62.enterCap ownerTc) true = false := by
  simp [mayHoldOnOwner, GambitSMP.C62.cross_thread_tail_cap_perform_strictly_rejected _ _ different]

theorem restored_owner_still_needs_current_receipt (p : Parked) (r : Binding)
    (oldTc newTc : Nat) (different : oldTc ≠ newTc) (live : p.cell.st = .live)
    (active : p.revoked = false) :
    let suspended := GambitSMP.C62.suspendCap (GambitSMP.C62.enterCap oldTc)
    let restored := GambitSMP.C62.restoreCap suspended newTc
    mayHoldOnOwner p r p.current.key.actor oldTc suspended true = false ∧
    mayHoldOnOwner p r p.current.key.actor oldTc restored true = false ∧
    mayHoldOnOwner p r p.current.key.actor newTc restored true = decide (r = p.current) := by
  obtain ⟨asleep,awake,old⟩ := GambitSMP.C62.affine_suspend_restore_transfers_exclusive_owner_tc
    oldTc newTc different
  simp [mayHoldOnOwner,asleep,awake,old,active,live]

#print axioms restored_owner_still_needs_current_receipt

/-- A clean replay worker can inherit dynamic context. It may notify a
    parked subscriber, whose branch adoption is rechecked on its home turn. -/
theorem family_worker_notice (parent : GambitSMP.C63.ThreadCtx) (worker : Nat)
    (p landing : Parked) (r : Binding) (order : FiberChannelDekkerCrossSchedNursery.ScOrder) (ctx d w ex)
    (different : parent.tcId ≠ worker) (lost : landing.current ≠ p.current ∨ landing.revoked = true) :
    let child := GambitSMP.C63.installOnWorker ⟨worker,[],[],[]⟩ (GambitSMP.C63.captureParallelCtx parent)
    GambitSMP.C63.canSuspendToPrompt child p.current.key.prompt = false ∧
    mayHoldOnOwner p r p.current.key.actor worker (GambitSMP.C62.enterCap parent.tcId) true = false ∧
    (notice order (some worker) p).map noticeTarget = some p.home ∧
    (deliverFiberRow order (some worker) p landing p.current.key.actor r ctx d w ex).2 = none :=
  ⟨GambitSMP.C63.worker_suspend_to_parent_prompt_strictly_rejected ..,
   planner_cannot_spend_owner_turn _ _ _ _ _ different,
   notice_reaches_home .., landing_revocation_or_reuse_blocks_cut _ _ _ _ _ _ _ _ _ _ lost⟩

#print axioms family_worker_notice

open ScopeMatchedTailElisionAndFiberCtx

/-- A scope-matched tail perform on the notification path can elide one
    cleanup allocation even when a new wait revokes adoption at landing. -/
theorem tail_notice_after_reuse (s : RuntimeScope) (frame : s.frameEh > 0)
    (eh : s.curEh = s.frameEh) (dw : s.curDw = s.frameDw)
    (p landing : Parked) (order : FiberChannelDekkerCrossSchedNursery.ScOrder)
    (carrier : Option Nat) (ctx d w ex)
    (lost : landing.current ≠ p.current ∨ landing.revoked = true) :
    evalSlowNormal s = .normal s.handlers 1 ∧ evalFastNormal s = .normal s.handlers 0 ∧
    (notice order carrier p).map noticeTarget = some p.home ∧
    (deliverFiberRow order carrier p landing p.current.key.actor p.current ctx d w ex).2 = none :=
  ⟨rfl, (elided_tail_perform_matches_slow_path_on_normal_and_escaping_exit s frame eh dw).1,
    notice_reaches_home .., landing_revocation_or_reuse_blocks_cut _ _ _ _ _ _ _ _ _ _ lost⟩

/-- A held row binding cannot supply the dynamic scope to an Ascent plan.
    Under the same binding a fresh wind frame changes cleanup eligibility. -/
theorem binding_alone_cannot_select_elision (key : Binding) (choose : Binding → Bool) :
    ¬ (∀ s : RuntimeScope, choose key = canElide s) := by
  intro all
  let direct : RuntimeScope := ⟨1,4,1,4,0,0,3,1⟩
  let nested := {direct with curDw := 5}
  have x : choose key = true := all direct
  have y : choose key = false := all nested
  simp [x] at y

#print axioms tail_notice_after_reuse
#print axioms binding_alone_cannot_select_elision
end Kontinuum.GambitActorHandoff
