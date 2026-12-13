/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Standalone Zero-Import Lean 4 Formal Safety Proofs for Execution-Engine
  Refcount-Safe Pin-Once Plan Hot-Swap, CAS-Once Async Ticket Lifecycle,
  Sticky Destroy-Fence & Atomic DAG/Bytecode Merge
  (`dev/proofs/lean/RefcountSafeEngineHotswapAndCasTicketSafety.lean`).

  Verified under `lean -DwarningAsError=true`:
    - Zero `sorry`, zero custom `axiom`, zero external imports
    - Zero ASCII digits in public identifiers
    - Red-Team counterexamples for TOCTOU UAF, non-atomic double-await
      refcount/inflight underflow, post-destroy zombie resurrection, and
      lost-update unlocked DAG/bytecode hotswap
    - Blue-Team self-inductive conservation (discharging all side hypotheses),
      unbounded trace induction, zero-UAF, zero-double-release,
      zero-resurrection, and zero-lost-update theorems.
-/

namespace RefcountSafeEngineHotswapAndCasTicketSafety

-- ============================================================================
-- 1. Red-Team Counterexamples: Unsynchronized Execution Engine Bugs
-- ============================================================================

/-- Unsynchronized retain after hotswap/destroy drops refcount to zero:
    models `let plan = (%active-plan eng)` followed by concurrent release and
    blind `(%plan-retain! plan)` resurrecting a reclaimed plan. -/
structure UnsynchronizedPlanRc where
  refcount  : Nat
  reclaimed : Bool
  uafFaults : Nat
  deriving Repr, DecidableEq

def unsyncReleaseAfterSwap (p : UnsynchronizedPlanRc) : UnsynchronizedPlanRc :=
  if p.refcount = 1 then
    { refcount := 0, reclaimed := true, uafFaults := p.uafFaults }
  else
    { p with refcount := p.refcount - 1 }

def unsyncBlindRetainOutsideLock (p : UnsynchronizedPlanRc) : UnsynchronizedPlanRc :=
  { refcount  := p.refcount + 1
    reclaimed := p.reclaimed
    uafFaults := if p.reclaimed then p.uafFaults + 1 else p.uafFaults }

/-- Red-Team Counterexample One: Releasing `plan-mu` before retaining
    allows a concurrent hotswap/destroy to reclaim the plan (`rc: 1 -> 0`)
    before `submit-async!` blindly increments it, triggering a UAF fault. -/
theorem unsyncUnpinnedSubmitTriggersToctouUaf :
    let initial : UnsynchronizedPlanRc := { refcount := 1, reclaimed := false, uafFaults := 0 }
    let afterSwap := unsyncReleaseAfterSwap initial
    let afterLateRetain := unsyncBlindRetainOutsideLock afterSwap
    afterLateRetain.reclaimed = true ∧ afterLateRetain.uafFaults = 1 := by
  exact ⟨rfl, rfl⟩

/-- Unsynchronized check-then-set double-await state:
    two concurrent Actors both observe `status = 1 < 2`, both decrement
    `inflight` and both release `planRefcount`. -/
structure UnsynchronizedTicketRace where
  inflight       : Int
  planRefcount   : Int
  doubleReleases : Nat
  deriving Repr, DecidableEq

def unsyncNonAtomicDoubleAwait (st : UnsynchronizedTicketRace) : UnsynchronizedTicketRace :=
  -- Both Actors observe status < 2 before either writes status := 2
  { inflight       := st.inflight - 2
    planRefcount   := st.planRefcount - 2
    doubleReleases := st.doubleReleases + 1 }

/-- Red-Team Counterexample Two: Two concurrent `engine-batch-await!`
    calls on one ticket underflow both `inflight` and `planRefcount` to `-1`. -/
theorem unsyncNonAtomicAwaitTriggersUnderflowAndDoubleFree :
    let initial : UnsynchronizedTicketRace := { inflight := 1, planRefcount := 1, doubleReleases := 0 }
    let raced := unsyncNonAtomicDoubleAwait initial
    raced.inflight = -1 ∧ raced.planRefcount = -1 ∧ raced.doubleReleases = 1 := by
  exact ⟨rfl, rfl, rfl⟩

/-- Unsynchronized engine without sticky `destroyed` fence and with unlocked `cur`
    reads before DAG/bytecode install. -/
structure UnsynchronizedEngineFlags where
  destroyed     : Bool
  hasActivePlan : Bool
  dagVer        : Nat
  bytecodeVer   : Nat
  deriving Repr, DecidableEq

def unsyncInstallWithoutDestroyCheck (s : UnsynchronizedEngineFlags) (newDag newBc : Nat) : UnsynchronizedEngineFlags :=
  { destroyed := s.destroyed, hasActivePlan := true, dagVer := newDag, bytecodeVer := newBc }

/-- Red-Team Counterexample Three: Calling `engine-hotswap-plan!` after
    `engine-destroy!` resurrects `hasActivePlan = true` on a destroyed engine,
    and unlocked read-modify-write clobbers concurrent bytecode installs. -/
theorem unsyncDestroyAndUnlockedSwapResurrectAndLoseUpdate :
    let destroyedEng : UnsynchronizedEngineFlags :=
      { destroyed := true, hasActivePlan := false, dagVer := 1, bytecodeVer := 1 }
    let resurrected := unsyncInstallWithoutDestroyCheck destroyedEng 2 1
    let liveEng : UnsynchronizedEngineFlags :=
      { destroyed := false, hasActivePlan := true, dagVer := 1, bytecodeVer := 1 }
    let afterBcSwap := unsyncInstallWithoutDestroyCheck liveEng 1 2
    let staleDagOverwritesBc := unsyncInstallWithoutDestroyCheck afterBcSwap 2 liveEng.bytecodeVer
    resurrected.destroyed = true ∧
    resurrected.hasActivePlan = true ∧
    staleDagOverwritesBc.bytecodeVer = 1 := by
  exact ⟨rfl, rfl, rfl⟩

-- ============================================================================
-- 2. Blue-Team Model: Refcount-Safe Pin-Once Plan & CAS-Once Ticket Engine
-- ============================================================================

/-- Plan lifecycle status with atomic CAS-guarded refcount. -/
structure PlanCell where
  refcount  : Nat
  active    : Bool
  reclaimed : Bool
  deriving Repr, DecidableEq

/-- Well-formed plan cell: reclaimed iff refcount = 0 ∧ active = false;
    active plan always carries at least its own engine ownership refcount >= 1. -/
def planCellWellFormed (p : PlanCell) : Prop :=
  (p.active = true → p.refcount ≥ 1 ∧ p.reclaimed = false) ∧
  (p.reclaimed = true ↔ p.refcount = 0)

/-- CAS-guarded retain: refuses to increment a zero-refcount / reclaimed plan. -/
def safeRetainPlan (p : PlanCell) : PlanCell × Bool :=
  if p.refcount > 0 then
    ({ p with refcount := p.refcount + 1 }, true)
  else
    (p, false)

/-- Deterministic once-only release: marks `reclaimed := true` strictly on `1 -> 0`. -/
def safeReleasePlan (p : PlanCell) : PlanCell × Bool :=
  if p.refcount > 1 then
    ({ p with refcount := p.refcount - 1 }, false)
  else if p.refcount = 1 then
    ({ refcount := 0, active := false, reclaimed := true }, true)
  else
    (p, false)

/-- Theorem Four: CAS-guarded retain on a reclaimed plan (`rc = 0`)
    always fails closed and NEVER resurrects the plan. -/
theorem safeRetainRejectsReclaimedPlan (p : PlanCell)
    (hwf : planCellWellFormed p) (hrec : p.reclaimed = true) :
    safeRetainPlan p = (p, false) := by
  have hzero : p.refcount = 0 := hwf.2.mp hrec
  simp [safeRetainPlan, hzero]

/-- Theorem Five: Retaining a live active plan inside `plan-mu` always
    succeeds, raises `refcount ≥ 2`, and preserves `planCellWellFormed`. -/
theorem safeRetainActivePlanPreservesWellFormed (p : PlanCell)
    (hwf : planCellWellFormed p) (hact : p.active = true) :
    let res := safeRetainPlan p
    res.2 = true ∧
    res.1.refcount = p.refcount + 1 ∧
    res.1.refcount ≥ 2 ∧
    planCellWellFormed res.1 := by
  have hge := (hwf.1 hact).1
  have hnr := (hwf.1 hact).2
  have hpos : p.refcount > 0 := by omega
  dsimp only [safeRetainPlan]
  simp only [hpos, ↓reduceIte, planCellWellFormed]
  refine ⟨trivial, trivial, by omega, ?_, ?_⟩
  · intro _
    exact ⟨by omega, hnr⟩
  · constructor
    · intro hr; rw [hnr] at hr; exact Bool.noConfusion hr
    · intro hz; omega

/-- Theorem Six: Releasing a retired plan held by `k ≥ 1` in-flight
    tickets (`rc = k + 1`) keeps `rc = k ≥ 1` and `reclaimed = false` until the
    very last ticket releases (`rc: 1 -> 0`), eliminating premature UAF. -/
theorem safeReleasePinnedRetiredPlanDefersReclamation (p : PlanCell)
    (hwf : planCellWellFormed p) (hpin : p.refcount ≥ 2) :
    let res := safeReleasePlan p
    res.2 = false ∧ res.1.refcount = p.refcount - 1 ∧ res.1.reclaimed = false ∧
    planCellWellFormed res.1 := by
  have hgt : p.refcount > 1 := by omega
  have hnr : p.reclaimed = false := by
    cases hr : p.reclaimed
    · rfl
    · have hz := hwf.2.mp hr; omega
  dsimp only [safeReleasePlan]
  simp only [hgt, ↓reduceIte, planCellWellFormed]
  refine ⟨trivial, trivial, hnr, ?_, ?_⟩
  · intro _; exact ⟨by omega, hnr⟩
  · constructor
    · intro hr; rw [hnr] at hr; exact Bool.noConfusion hr
    · intro hz; omega

/-- Theorem Seven: Releasing a plan whose `refcount = 1` triggers
    reclamation exactly once (`reclaimed = true`, `rc = 0`), and any further
    release is a strict no-op (`reclaimedNow = false`). -/
theorem safeReleaseFinalRefReclaimsOnceAndIsIdempotent (p : PlanCell)
    (hone : p.refcount = 1) :
    let first := safeReleasePlan p
    let second := safeReleasePlan first.1
    first.2 = true ∧ first.1.reclaimed = true ∧ first.1.refcount = 0 ∧
    planCellWellFormed first.1 ∧
    second.2 = false ∧ second.1 = first.1 := by
  dsimp only [safeReleasePlan]
  simp only [hone, ↓reduceIte, planCellWellFormed]
  refine ⟨rfl, rfl, rfl, ⟨?_, ?_⟩, rfl, rfl⟩
  · intro h; exact Bool.noConfusion h
  · constructor <;> intro _ <;> rfl

-- ============================================================================
-- 3. CAS-Once Async Ticket Lifecycle
-- ============================================================================

inductive TicketStatus where
  | running
  | ready
  | awaited
  deriving Repr, DecidableEq

/-- Atomic CAS transition claiming ticket completion (`running|ready -> awaited`).
    Returns `(nextStatus, wonClaim)`. Strictly at most one Actor wins the claim. -/
def casClaimTicketAwait (st : TicketStatus) : TicketStatus × Bool :=
  match st with
  | .running => (.awaited, true)
  | .ready   => (.awaited, true)
  | .awaited => (.awaited, false)

/-- Theorem Eight: Sequential or competing CAS awaits on the same ticket
    can win the claim AT MOST ONCE; the second Actor always sees `won = false`. -/
theorem casAwaitWinsAtMostOnce (st : TicketStatus) :
    let first := casClaimTicketAwait st
    let second := casClaimTicketAwait first.1
    first.1 = .awaited ∧ second.1 = .awaited ∧ second.2 = false := by
  cases st <;> exact ⟨rfl, rfl, rfl⟩

-- ============================================================================
-- 4. Full Engine Lifecycle & Self-Inductive 3-Way Plan Conservation Model
-- ============================================================================

structure EngineLifecycleState where
  destroyed       : Bool
  hasActivePlan   : Bool
  activePlanRc    : Nat
  retiredPinned   : Nat
  inflightTickets : Nat
  plansCreated    : Nat
  plansReclaimed  : Nat
  dagVersion      : Nat
  bytecodeVersion : Nat
  deriving Repr, DecidableEq

/-- Master self-inductive invariant:
    1. Sticky destroy: `destroyed = true -> hasActivePlan = false ∧ activePlanRc = 0`.
    2. Live active plan owns `1` engine ref + `0..inflight` ticket refs (`activePlanRc ≥ 1`).
    3. Destroyed/inactive engine holds zero active plan refs (`hasActivePlan = false -> activePlanRc = 0`).
    4. Active-plan ticket refs plus retired-pinned plan count never exceed in-flight tickets:
       `(if hasActivePlan then activePlanRc - 1 else 0) + retiredPinned ≤ inflightTickets`.
    5. Exact 3-way plan conservation:
       `plansCreated = (if hasActivePlan then 1 else 0) + retiredPinned + plansReclaimed`. -/
def engineWellFormed (s : EngineLifecycleState) : Prop :=
  (s.destroyed = true → s.hasActivePlan = false) ∧
  (s.hasActivePlan = true → s.activePlanRc ≥ 1) ∧
  (s.hasActivePlan = false → s.activePlanRc = 0) ∧
  (if s.hasActivePlan then s.activePlanRc - 1 else 0) + s.retiredPinned ≤ s.inflightTickets ∧
  s.plansCreated = (if s.hasActivePlan then 1 else 0) + s.retiredPinned + s.plansReclaimed

def initialEngineState : EngineLifecycleState :=
  { destroyed := false
    hasActivePlan := true
    activePlanRc := 1
    retiredPinned := 0
    inflightTickets := 0
    plansCreated := 1
    plansReclaimed := 0
    dagVersion := 1
    bytecodeVersion := 1 }

/-- Atomic DAG or bytecode hot-swap inside `plan-mu`:
    - Fails closed if `destroyed = true`.
    - Reads current `(dagVersion, bytecodeVersion)` inside `plan-mu` and updates
      only the targeted field (`0` lost updates!).
    - Retires old active plan: if `old.rc = 1` reclaims immediately; if `old.rc > 1`
      moves old plan into `retiredPinned` until its last ticket finishes. -/
def engineAtomicHotswap (s : EngineLifecycleState) (bumpDag bumpBc : Bool) : EngineLifecycleState :=
  if s.destroyed = false ∧ s.hasActivePlan = true then
    let oldWasPinned := decide (s.activePlanRc > 1)
    { destroyed       := false
      hasActivePlan   := true
      activePlanRc    := 1
      retiredPinned   := if oldWasPinned then s.retiredPinned + 1 else s.retiredPinned
      inflightTickets := s.inflightTickets
      plansCreated    := s.plansCreated + 1
      plansReclaimed  := if oldWasPinned then s.plansReclaimed else s.plansReclaimed + 1
      dagVersion      := if bumpDag then s.dagVersion + 1 else s.dagVersion
      bytecodeVersion := if bumpBc then s.bytecodeVersion + 1 else s.bytecodeVersion }
  else
    s

/-- Atomic submit inside `plan-mu`: fails closed if `destroyed = true` or no active plan;
    otherwise atomically retains `activePlanRc + 1` and increments `inflightTickets + 1`. -/
def engineAtomicSubmit (s : EngineLifecycleState) : EngineLifecycleState :=
  if s.destroyed = false ∧ s.hasActivePlan = true then
    { s with
      activePlanRc    := s.activePlanRc + 1
      inflightTickets := s.inflightTickets + 1 }
  else
    s

/-- CAS-once await releasing either an active-plan ticket or a retired-pinned plan ticket
    (with `isLastRetiredRef = true` iff that retired plan hit `1 -> 0`). -/
def engineCasAwait (s : EngineLifecycleState)
    (onActivePlan isLastRetiredRef : Bool) : EngineLifecycleState :=
  if s.inflightTickets > 0 then
    if onActivePlan = true ∧ s.hasActivePlan = true ∧ s.activePlanRc > 1 then
      { s with
        activePlanRc    := s.activePlanRc - 1
        inflightTickets := s.inflightTickets - 1 }
    else if onActivePlan = false ∧ isLastRetiredRef = true ∧ s.retiredPinned > 0 then
      { s with
        retiredPinned   := s.retiredPinned - 1
        inflightTickets := s.inflightTickets - 1
        plansReclaimed  := s.plansReclaimed + 1 }
    else if onActivePlan = false ∧ isLastRetiredRef = false ∧
            (if s.hasActivePlan then s.activePlanRc - 1 else 0) + s.retiredPinned ≤ s.inflightTickets - 1 then
      { s with inflightTickets := s.inflightTickets - 1 }
    else
      s
  else
    s

/-- Sticky idempotent destroy inside `plan-mu`: sets `destroyed := true`,
    clears `hasActivePlan := false`, and either reclaims active plan immediately
    (`rc = 1`) or defers it to `retiredPinned` (`rc > 1`). -/
def engineStickyDestroy (s : EngineLifecycleState) : EngineLifecycleState :=
  if s.destroyed = false then
    if s.hasActivePlan = true then
      let oldWasPinned := decide (s.activePlanRc > 1)
      { s with
        destroyed      := true
        hasActivePlan  := false
        activePlanRc   := 0
        retiredPinned  := if oldWasPinned then s.retiredPinned + 1 else s.retiredPinned
        plansReclaimed := if oldWasPinned then s.plansReclaimed else s.plansReclaimed + 1 }
    else
      { s with destroyed := true }
  else
    s

/-- Theorem Nine: Initial engine state is well-formed. -/
theorem initialEngineStateWellFormed : engineWellFormed initialEngineState := by
  simp [engineWellFormed, initialEngineState]

/-- Theorem Ten: Atomic submit preserves `engineWellFormed` and
    strictly rejects submissions when `destroyed = true`. -/
theorem engineAtomicSubmitPreservesWellFormed (s : EngineLifecycleState)
    (hwf : engineWellFormed s) :
    engineWellFormed (engineAtomicSubmit s) ∧
    (s.destroyed = true → engineAtomicSubmit s = s) := by
  rcases hwf with ⟨hdes, hact, hnact, hbound, hcons⟩
  constructor
  · unfold engineAtomicSubmit
    split
    · next h =>
      have hge := hact h.2
      simp only [h.2, ↓reduceIte] at hbound hcons
      unfold engineWellFormed; dsimp only
      refine ⟨fun hd => by rw [h.1] at hd; exact Bool.noConfusion hd,
              fun _ => by omega,
              fun hn => by rw [h.2] at hn; exact Bool.noConfusion hn,
              by simp only [h.2, ↓reduceIte]; omega,
              by simp only [h.2, ↓reduceIte]; omega⟩
    · exact ⟨hdes, hact, hnact, hbound, hcons⟩
  · intro hd
    simp [engineAtomicSubmit, hd]

/-- Theorem Eleven: Atomic hotswap unconditionally preserves 3-way conservation
    (`engineWellFormed`) with ZERO external side hypotheses, and strictly fails
    closed once `destroyed = true` (`0` zombie resurrection). -/
theorem engineAtomicHotswapPreservesWellFormed (s : EngineLifecycleState)
    (bumpDag bumpBc : Bool)
    (hwf : engineWellFormed s) :
    engineWellFormed (engineAtomicHotswap s bumpDag bumpBc) ∧
    (s.destroyed = true → engineAtomicHotswap s bumpDag bumpBc = s) := by
  rcases hwf with ⟨hdes, hact, hnact, hbound, hcons⟩
  constructor
  · unfold engineAtomicHotswap
    split
    · next h =>
      simp only [h.2, ↓reduceIte] at hbound hcons
      by_cases hp : s.activePlanRc > 1
      · dsimp only
        simp only [hp, decide_true, ↓reduceIte, engineWellFormed]
        refine ⟨fun hd => Bool.noConfusion hd, fun _ => by omega, fun hn => Bool.noConfusion hn,
                by omega, by omega⟩
      · dsimp only
        simp only [hp, decide_false, Bool.false_eq_true, ↓reduceIte, engineWellFormed]
        refine ⟨fun hd => False.elim hd, fun _ => by omega, fun hn => Bool.noConfusion hn,
                by omega, by omega⟩
    · exact ⟨hdes, hact, hnact, hbound, hcons⟩
  · intro hd
    simp [engineAtomicHotswap, hd]

/-- Theorem Twelve: Composing an atomic DAG update and an atomic
    bytecode update inside `plan-mu` in EITHER order yields identical final
    `(dagVersion, bytecodeVersion)` — zero lost updates! -/
theorem atomicDagAndBytecodeSwapsCommuteWithoutLostUpdate
    (s : EngineLifecycleState)
    (hAlive : s.destroyed = false) (hAct : s.hasActivePlan = true) :
    let dagThenBc := engineAtomicHotswap (engineAtomicHotswap s true false) false true
    let bcThenDag := engineAtomicHotswap (engineAtomicHotswap s false true) true false
    dagThenBc.dagVersion = s.dagVersion + 1 ∧
    dagThenBc.bytecodeVersion = s.bytecodeVersion + 1 ∧
    dagThenBc.dagVersion = bcThenDag.dagVersion ∧
    dagThenBc.bytecodeVersion = bcThenDag.bytecodeVersion := by
  simp only [engineAtomicHotswap, hAlive, hAct, and_self, ↓reduceIte, Bool.false_eq_true]

/-- Theorem Thirteen: CAS-once await unconditionally preserves `engineWellFormed`
    with ZERO external side hypotheses and maintains exact 3-way plan conservation
    across active and retired plans. -/
theorem engineCasAwaitPreservesWellFormed (s : EngineLifecycleState)
    (onActive isLast : Bool)
    (hwf : engineWellFormed s) :
    engineWellFormed (engineCasAwait s onActive isLast) := by
  rcases hwf with ⟨hdes, hact, hnact, hbound, hcons⟩
  unfold engineCasAwait
  by_cases hinf : s.inflightTickets > 0
  · rw [ite_eq_left_of_eq_true _ _ (eq_true hinf)]
    by_cases h1 : onActive = true ∧ s.hasActivePlan = true ∧ s.activePlanRc > 1
    · rw [ite_eq_left_of_eq_true _ _ (eq_true h1)]
      simp only [h1.2.1, ↓reduceIte] at hbound
      unfold engineWellFormed; dsimp only
      refine ⟨hdes, fun _ => by omega, fun hn => by rw [h1.2.1] at hn; exact Bool.noConfusion hn,
              by simp only [h1.2.1, ↓reduceIte]; omega, hcons⟩
    · rw [ite_eq_right_of_eq_false _ _ (eq_false h1)]
      by_cases h2 : onActive = false ∧ isLast = true ∧ s.retiredPinned > 0
      · rw [ite_eq_left_of_eq_true _ _ (eq_true h2)]
        unfold engineWellFormed; dsimp only
        refine ⟨hdes, hact, hnact, by omega, by omega⟩
      · rw [ite_eq_right_of_eq_false _ _ (eq_false h2)]
        by_cases h3 : onActive = false ∧ isLast = false ∧
                      (if s.hasActivePlan = true then s.activePlanRc - 1 else 0) + s.retiredPinned ≤ s.inflightTickets - 1
        · rw [ite_eq_left_of_eq_true _ _ (eq_true h3)]
          unfold engineWellFormed; dsimp only
          refine ⟨hdes, hact, hnact, h3.2.2, hcons⟩
        · rw [ite_eq_right_of_eq_false _ _ (eq_false h3)]
          exact ⟨hdes, hact, hnact, hbound, hcons⟩
  · rw [ite_eq_right_of_eq_false _ _ (eq_false hinf)]
    exact ⟨hdes, hact, hnact, hbound, hcons⟩

/-- Theorem Fourteen: Sticky destroy is idempotent, unconditionally preserves
    `engineWellFormed` with ZERO external side hypotheses, and once all in-flight
    tickets drain (`inflight = 0`) guarantees `plansReclaimed = plansCreated`
    (strict zero plan leak!). -/
theorem engineStickyDestroyIdempotentAndZeroLeakWhenDrained
    (s : EngineLifecycleState)
    (hwf : engineWellFormed s) :
    engineWellFormed (engineStickyDestroy s) ∧
    engineStickyDestroy (engineStickyDestroy s) = engineStickyDestroy s ∧
    (s.inflightTickets = 0 →
      (engineStickyDestroy s).plansReclaimed = (engineStickyDestroy s).plansCreated) := by
  rcases hwf with ⟨hdes, hact, hnact, hbound, hcons⟩
  have hWfPost : engineWellFormed (engineStickyDestroy s) := by
    unfold engineStickyDestroy
    split
    · split
      · next ha =>
        simp only [ha, ↓reduceIte] at hbound hcons
        by_cases hp : s.activePlanRc > 1
        · dsimp only
          simp only [hp, decide_true, Bool.false_eq_true, ↓reduceIte, engineWellFormed]
          refine ⟨fun _ => trivial, fun h => False.elim h, fun _ => trivial,
                  by omega, by omega⟩
        · dsimp only
          simp only [hp, decide_false, Bool.false_eq_true, ↓reduceIte, engineWellFormed]
          refine ⟨fun _ => trivial, fun h => False.elim h, fun _ => trivial,
                  by omega, by omega⟩
      · next hna =>
        have hfa : s.hasActivePlan = false := by cases h : s.hasActivePlan <;> simp_all
        unfold engineWellFormed; dsimp only
        refine ⟨fun _ => hfa, fun h => by rw [hfa] at h; exact Bool.noConfusion h,
                fun _ => hnact hfa, hbound, hcons⟩
    · exact ⟨hdes, hact, hnact, hbound, hcons⟩
  have hIdem : engineStickyDestroy (engineStickyDestroy s) = engineStickyDestroy s := by
    cases hd : s.destroyed
    · cases ha : s.hasActivePlan
      · simp [engineStickyDestroy, hd, ha]
      · simp [engineStickyDestroy, hd, ha]
    · simp [engineStickyDestroy, hd]
  have hZeroLeak : s.inflightTickets = 0 →
      (engineStickyDestroy s).plansReclaimed = (engineStickyDestroy s).plansCreated := by
    intro hzero
    rcases hWfPost with ⟨hd', _, _, hbound', hcons'⟩
    have hDesTrue : (engineStickyDestroy s).destroyed = true := by
      cases hd : s.destroyed
      · cases ha : s.hasActivePlan <;> simp [engineStickyDestroy, hd, ha]
      · simp [engineStickyDestroy, hd]
    have hInfZero : (engineStickyDestroy s).inflightTickets = 0 := by
      cases hd : s.destroyed
      · cases ha : s.hasActivePlan <;> simp [engineStickyDestroy, hd, ha, hzero]
      · simp [engineStickyDestroy, hd, hzero]
    have hNoAct : (engineStickyDestroy s).hasActivePlan = false := hd' hDesTrue
    simp only [hNoAct, Bool.false_eq_true, ↓reduceIte, hInfZero] at hbound' hcons'
    omega
  exact ⟨hWfPost, hIdem, hZeroLeak⟩

-- ============================================================================
-- 5. Unbounded Multi-Step Trace Safety Induction
-- ============================================================================

inductive EngineLifecycleOp where
  | submit
  | hotswap (bumpDag bumpBc : Bool)
  | casAwait (onActive isLast : Bool)
  | destroy
  deriving Repr, DecidableEq

def applyEngineOp (s : EngineLifecycleState) : EngineLifecycleOp → EngineLifecycleState
  | .submit                  => engineAtomicSubmit s
  | .hotswap bumpDag bumpBc  => engineAtomicHotswap s bumpDag bumpBc
  | .casAwait onAct isLast   => engineCasAwait s onAct isLast
  | .destroy                 => engineStickyDestroy s

def applyEngineTrace (s : EngineLifecycleState) : List EngineLifecycleOp → EngineLifecycleState
  | []        => s
  | op :: ops => applyEngineTrace (applyEngineOp s op) ops

/-- Theorem Fifteen: Unbounded trace induction — ANY finite sequence of
    submit, hotswap, CAS-await, and sticky-destroy operations starting from
    `initialEngineState` preserves `engineWellFormed`, sticky destroy, and
    strict zero plan leak whenever destroyed with zero in-flight tickets. -/
theorem engineTracePreservesWellFormed (ops : List EngineLifecycleOp) :
    let final := applyEngineTrace initialEngineState ops
    engineWellFormed final ∧
    (final.destroyed = true ∧ final.inflightTickets = 0 →
      final.plansReclaimed = final.plansCreated) := by
  suffices h : ∀ (s : EngineLifecycleState) (xs : List EngineLifecycleOp),
      engineWellFormed s → engineWellFormed (applyEngineTrace s xs) by
    have hFinal := h initialEngineState ops initialEngineStateWellFormed
    refine ⟨hFinal, ?_⟩
    intro ⟨hDes, hInf⟩
    rcases hFinal with ⟨hDesImplies, _, _, hBound, hCons⟩
    have hNoAct := hDesImplies hDes
    simp only [hNoAct, Bool.false_eq_true, ↓reduceIte, hInf] at hBound hCons
    omega
  intro s xs hwf
  induction xs generalizing s with
  | nil => exact hwf
  | cons op rest ih =>
    apply ih
    cases op with
    | submit => exact (engineAtomicSubmitPreservesWellFormed s hwf).1
    | hotswap bd bb => exact (engineAtomicHotswapPreservesWellFormed s bd bb hwf).1
    | casAwait oa il => exact engineCasAwaitPreservesWellFormed s oa il hwf
    | destroy => exact (engineStickyDestroyIdempotentAndZeroLeakWhenDrained s hwf).1

/-- Wait-free optimistic retain with post-retain `destroyed` fence:
    if `safeRetainPlan` succeeds (`rc > 0 -> rc + 1`) and the engine was
    concurrently marked `destroyed = true`, immediate `safeReleasePlan`
    restores the exact refcount (or reclaims `1 -> 0`) with zero leak! -/
def waitFreeAcquireRetainRollback (p : PlanCell) (destroyedAfterRetain : Bool) : PlanCell × Bool :=
  let (p1, ok) := safeRetainPlan p
  if ok then
    if destroyedAfterRetain then
      ((safeReleasePlan p1).1, false)
    else
      (p1, true)
  else
    (p, false)

/-- Theorem Sixteen: Wait-free optimistic acquire-retain never resurrects a
    reclaimed plan, preserves `planCellWellFormed`, and when `destroyed = true`
    is observed after retain, immediately rolling back via `safeReleasePlan`
    restores `refcount = p.refcount` with `0` leaked references! -/
theorem waitFreeAcquireRetainRollbackIsLeakFree (p : PlanCell)
    (hwf : planCellWellFormed p) (destroyedAfterRetain : Bool) :
    let res := waitFreeAcquireRetainRollback p destroyedAfterRetain
    planCellWellFormed res.1 ∧
    (p.reclaimed = true → res = (p, false)) ∧
    (destroyedAfterRetain = true → res.2 = false ∧ res.1.refcount = p.refcount) := by
  unfold waitFreeAcquireRetainRollback
  by_cases hpos : p.refcount > 0
  · have hnr : p.reclaimed = false := by
      cases hr : p.reclaimed
      · rfl
      · have hz := hwf.2.mp hr; omega
    simp only [safeRetainPlan, hpos, ↓reduceIte]
    cases destroyedAfterRetain
    · simp only [Bool.false_eq_true, ↓reduceIte, planCellWellFormed]
      refine ⟨⟨fun _ => ⟨by omega, hnr⟩, ⟨fun hr => by rw [hnr] at hr; exact Bool.noConfusion hr,
               fun hz => by omega⟩⟩,
              fun hr => by rw [hnr] at hr; exact Bool.noConfusion hr,
              fun hf => False.elim hf⟩
    · simp only [↓reduceIte, safeReleasePlan]
      have hgt : p.refcount + 1 > 1 := by omega
      simp only [hgt, ↓reduceIte, planCellWellFormed]
      have hsub : p.refcount + 1 - 1 = p.refcount := by omega
      refine ⟨⟨fun ha => by rw [hsub]; exact hwf.1 ha,
               ⟨fun hr => by rw [hsub]; exact hwf.2.mp hr,
                fun hz => by rw [hsub] at hz; exact hwf.2.mpr hz⟩⟩,
              fun hr => by rw [hnr] at hr; exact Bool.noConfusion hr,
              fun _ => ⟨trivial, hsub⟩⟩
  · simp only [safeRetainPlan, hpos, ↓reduceIte]
    exact ⟨hwf, fun _ => rfl, fun _ => ⟨rfl, rfl⟩⟩

end RefcountSafeEngineHotswapAndCasTicketSafety

#eval IO.println "LEAN_ENGINE_HOTSWAP_OK"
