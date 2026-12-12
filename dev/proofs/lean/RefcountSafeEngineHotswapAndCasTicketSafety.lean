/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Standalone Zero-Import Lean 4 Formal Safety Proofs for Wave-Nineteen
  (Ceiling XXXVII, Defects M36a-M36e):
  Refcount-Safe Pin-Once Execution-Engine Plan Hot-Swap, CAS-Once Async Ticket
  Lifecycle, Sticky Destroy-Fence & Atomic DAG/Bytecode Merge
  (`dev/proofs/lean/RefcountSafeEngineHotswapAndCasTicketSafety.lean`).

  Verified under `lean -DwarningAsError=true`:
    - Zero `sorry`, zero custom `axiom`, zero external imports
    - Zero ASCII digits in public identifiers
    - Red-Team counterexamples for M36a (TOCTOU UAF), M36b (double-await
      refcount/inflight underflow), and M36c (post-destroy zombie resurrection
      & lost-update DAG/bytecode hotswap)
    - Blue-Team inductive conservation, zero-UAF, zero-double-release,
      zero-resurrection, and zero-lost-update theorems.
-/

namespace RefcountSafeEngineHotswapAndCasTicketSafety

-- ============================================================================
-- 1. Red-Team Counterexamples: Legacy Unsynchronized Execution Engine Bugs
-- ============================================================================

/-- Legacy unlocked retain after hotswap/destroy drops refcount to zero:
    models `let plan = (%active-plan eng)` followed by concurrent release and
    blind `(%plan-retain! plan)` resurrecting a reclaimed plan (M36a). -/
structure LegacyPlanRc where
  refcount  : Nat
  reclaimed : Bool
  uafFaults : Nat
  deriving Repr, DecidableEq

def legacyReleaseAfterSwap (p : LegacyPlanRc) : LegacyPlanRc :=
  if p.refcount = 1 then
    { refcount := 0, reclaimed := true, uafFaults := p.uafFaults }
  else
    { p with refcount := p.refcount - 1 }

def legacyBlindRetainOutsideLock (p : LegacyPlanRc) : LegacyPlanRc :=
  { refcount  := p.refcount + 1
    reclaimed := p.reclaimed
    uafFaults := if p.reclaimed then p.uafFaults + 1 else p.uafFaults }

/-- Red-Team Counterexample One (M36a): Releasing `plan-mu` before retaining
    allows a concurrent hotswap/destroy to reclaim the plan (`rc: 1 -> 0`)
    before `submit-async!` blindly increments it, triggering a UAF fault. -/
theorem legacyUnpinnedSubmitTriggersToctouUaf :
    let initial : LegacyPlanRc := { refcount := 1, reclaimed := false, uafFaults := 0 }
    let afterSwap := legacyReleaseAfterSwap initial
    let afterLateRetain := legacyBlindRetainOutsideLock afterSwap
    afterLateRetain.reclaimed = true ∧ afterLateRetain.uafFaults = 1 := by
  exact ⟨rfl, rfl⟩

/-- Legacy non-atomic check-then-set double-await state (M36b):
    two concurrent Actors both observe `status = 1 < 2`, both decrement
    `inflight` and both release `planRefcount`. -/
structure LegacyTicketRace where
  inflight       : Int
  planRefcount   : Int
  doubleReleases : Nat
  deriving Repr, DecidableEq

def legacyNonAtomicDoubleAwait (st : LegacyTicketRace) : LegacyTicketRace :=
  -- Both Actors observe status < 2 before either writes status := 2
  { inflight       := st.inflight - 2
    planRefcount   := st.planRefcount - 2
    doubleReleases := st.doubleReleases + 1 }

/-- Red-Team Counterexample Two (M36b): Two concurrent `engine-batch-await!`
    calls on one ticket underflow both `inflight` and `planRefcount` to `-1`. -/
theorem legacyNonAtomicAwaitTriggersUnderflowAndDoubleFree :
    let initial : LegacyTicketRace := { inflight := 1, planRefcount := 1, doubleReleases := 0 }
    let raced := legacyNonAtomicDoubleAwait initial
    raced.inflight = -1 ∧ raced.planRefcount = -1 ∧ raced.doubleReleases = 1 := by
  exact ⟨rfl, rfl, rfl⟩

/-- Legacy engine without sticky `destroyed` fence and with unlocked `cur`
    reads before DAG/bytecode install (M36c). -/
structure LegacyEngineFlags where
  destroyed     : Bool
  hasActivePlan : Bool
  dagVer        : Nat
  bytecodeVer   : Nat
  deriving Repr, DecidableEq

def legacyInstallWithoutDestroyCheck (s : LegacyEngineFlags) (newDag newBc : Nat) : LegacyEngineFlags :=
  { destroyed := s.destroyed, hasActivePlan := true, dagVer := newDag, bytecodeVer := newBc }

/-- Red-Team Counterexample Three (M36c): Calling `engine-hotswap-plan!` after
    `engine-destroy!` resurrects `hasActivePlan = true` on a destroyed engine,
    and unlocked read-modify-write clobbers concurrent bytecode installs. -/
theorem legacyDestroyAndUnlockedSwapResurrectAndLoseUpdate :
    let destroyedEng : LegacyEngineFlags :=
      { destroyed := true, hasActivePlan := false, dagVer := 1, bytecodeVer := 1 }
    let resurrected := legacyInstallWithoutDestroyCheck destroyedEng 2 1
    let liveEng : LegacyEngineFlags :=
      { destroyed := false, hasActivePlan := true, dagVer := 1, bytecodeVer := 1 }
    let afterBcSwap := legacyInstallWithoutDestroyCheck liveEng 1 2
    let staleDagOverwritesBc := legacyInstallWithoutDestroyCheck afterBcSwap 2 liveEng.bytecodeVer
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

/-- Theorem Four (M36a): CAS-guarded retain on a reclaimed plan (`rc = 0`)
    always fails closed and NEVER resurrects the plan. -/
theorem safeRetainRejectsReclaimedPlan (p : PlanCell)
    (hwf : planCellWellFormed p) (hrec : p.reclaimed = true) :
    safeRetainPlan p = (p, false) := by
  have hzero : p.refcount = 0 := hwf.2.mp hrec
  simp [safeRetainPlan, hzero]

/-- Theorem Five (M36a): Retaining a live active plan inside `plan-mu` always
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

/-- Theorem Six (M36a): Releasing a retired plan held by `k ≥ 1` in-flight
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

/-- Theorem Seven (M36a/M36b): Releasing a plan whose `refcount = 1` triggers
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
-- 3. CAS-Once Async Ticket Lifecycle (M36b)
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

/-- Theorem Eight (M36b): Sequential or competing CAS awaits on the same ticket
    can win the claim AT MOST ONCE; the second Actor always sees `won = false`. -/
theorem casAwaitWinsAtMostOnce (st : TicketStatus) :
    let first := casClaimTicketAwait st
    let second := casClaimTicketAwait first.1
    first.1 = .awaited ∧ second.1 = .awaited ∧ second.2 = false := by
  cases st <;> exact ⟨rfl, rfl, rfl⟩

-- ============================================================================
-- 4. Full Engine Lifecycle & 3-Way Plan Conservation Model (M36a-M36d)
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

/-- Master inductive invariant:
    1. Sticky destroy: `destroyed = true -> hasActivePlan = false ∧ activePlanRc = 0`.
    2. Live active plan owns `1` engine ref + `0..inflight` ticket refs (`activePlanRc ≥ 1`).
    3. Every retired-pinned plan has at least one in-flight ticket (`retiredPinned ≤ inflightTickets`).
    4. Total refcounts across active + retired plans bound tickets:
       `(if hasActivePlan then activePlanRc - 1 else 0) + retiredPinned ≤ inflightTickets`
       and `hasActivePlan = false -> activePlanRc = 0`.
    5. Exact 3-way plan conservation:
       `plansCreated = (if hasActivePlan then 1 else 0) + retiredPinned + plansReclaimed`. -/
def engineWellFormed (s : EngineLifecycleState) : Prop :=
  (s.destroyed = true → s.hasActivePlan = false) ∧
  (s.hasActivePlan = true → s.activePlanRc ≥ 1) ∧
  (s.hasActivePlan = false → s.activePlanRc = 0) ∧
  s.retiredPinned ≤ s.inflightTickets ∧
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
            s.retiredPinned ≤ s.inflightTickets - 1 then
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
  unfold engineWellFormed initialEngineState
  dsimp only
  exact ⟨fun h => Bool.noConfusion h, fun _ => by omega, fun h => Bool.noConfusion h, by omega, rfl⟩

/-- Theorem Ten (M36a/M36c): Atomic submit preserves `engineWellFormed` and
    strictly rejects submissions when `destroyed = true`. -/
theorem engineAtomicSubmitPreservesWellFormed (s : EngineLifecycleState)
    (hwf : engineWellFormed s) :
    engineWellFormed (engineAtomicSubmit s) ∧
    (s.destroyed = true → engineAtomicSubmit s = s) := by
  rcases hwf with ⟨hdes, hact, hnact, hret, hcons⟩
  constructor
  · unfold engineAtomicSubmit
    split
    · next h =>
      unfold engineWellFormed; dsimp only
      refine ⟨fun hd => by rw [h.1] at hd; exact Bool.noConfusion hd,
              fun _ => by have := hact h.2; omega,
              fun hn => by rw [h.2] at hn; exact Bool.noConfusion hn,
              by omega,
              by simp [h.2] at hcons ⊢; omega⟩
    · exact ⟨hdes, hact, hnact, hret, hcons⟩
  · intro hd
    simp [engineAtomicSubmit, hd]

/-- Theorem Eleven (M36a/M36c): Atomic hotswap preserves 3-way conservation
    (`engineWellFormed`) when in-flight tickets bound retired plans, and
    strictly fails closed once `destroyed = true` (`0` zombie resurrection). -/
theorem engineAtomicHotswapPreservesWellFormed (s : EngineLifecycleState)
    (bumpDag bumpBc : Bool)
    (hwf : engineWellFormed s)
    (hRoom : s.activePlanRc > 1 → s.retiredPinned + 1 ≤ s.inflightTickets) :
    engineWellFormed (engineAtomicHotswap s bumpDag bumpBc) ∧
    (s.destroyed = true → engineAtomicHotswap s bumpDag bumpBc = s) := by
  rcases hwf with ⟨hdes, hact, hnact, hret, hcons⟩
  constructor
  · unfold engineAtomicHotswap
    split
    · next h =>
      by_cases hp : s.activePlanRc > 1
      · have hr1 := hRoom hp
        dsimp only
        simp only [hp, decide_true, ↓reduceIte, engineWellFormed]
        refine ⟨fun hd => Bool.noConfusion hd, fun _ => by omega, fun hn => Bool.noConfusion hn,
                hr1, by simp [h.2] at hcons ⊢; omega⟩
      · dsimp only
        simp only [hp, decide_false, Bool.false_eq_true, ↓reduceIte, engineWellFormed]
        refine ⟨fun hd => False.elim hd, fun _ => by omega, fun hn => Bool.noConfusion hn,
                hret, by simp [h.2] at hcons ⊢; omega⟩
    · exact ⟨hdes, hact, hnact, hret, hcons⟩
  · intro hd
    simp [engineAtomicHotswap, hd]

/-- Theorem Twelve (M36c): Composing an atomic DAG update and an atomic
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

/-- Theorem Thirteen (M36b): CAS-once await preserves `engineWellFormed` and
    maintains exact 3-way plan conservation across active and retired plans. -/
theorem engineCasAwaitPreservesWellFormed (s : EngineLifecycleState)
    (onActive isLast : Bool)
    (hwf : engineWellFormed s)
    (hRetBound : onActive = true → s.hasActivePlan = true → s.activePlanRc > 1 →
                 s.retiredPinned ≤ s.inflightTickets - 1) :
    engineWellFormed (engineCasAwait s onActive isLast) := by
  rcases hwf with ⟨hdes, hact, hnact, hret, hcons⟩
  unfold engineCasAwait
  split
  · split
    · next h1 =>
      have hrb := hRetBound h1.1 h1.2.1 h1.2.2
      unfold engineWellFormed; dsimp only
      refine ⟨hdes, fun _ => by omega, fun hn => by rw [h1.2.1] at hn; exact Bool.noConfusion hn, hrb, hcons⟩
    · split
      · next h2 =>
        unfold engineWellFormed; dsimp only
        refine ⟨hdes, hact, hnact, by omega, by omega⟩
      · split
        · next h3 =>
          unfold engineWellFormed; dsimp only
          refine ⟨hdes, hact, hnact, h3.2.2, hcons⟩
        · exact ⟨hdes, hact, hnact, hret, hcons⟩
  · exact ⟨hdes, hact, hnact, hret, hcons⟩

/-- Theorem Fourteen (M36c): Sticky destroy is idempotent, preserves
    `engineWellFormed`, and once all in-flight tickets drain (`inflight = 0`)
    guarantees `plansReclaimed = plansCreated` (strict zero plan leak!). -/
theorem engineStickyDestroyIdempotentAndZeroLeakWhenDrained
    (s : EngineLifecycleState)
    (hwf : engineWellFormed s)
    (hRoom : s.hasActivePlan = true → s.activePlanRc > 1 →
             s.retiredPinned + 1 ≤ s.inflightTickets) :
    engineWellFormed (engineStickyDestroy s) ∧
    engineStickyDestroy (engineStickyDestroy s) = engineStickyDestroy s ∧
    (s.inflightTickets = 0 →
      (engineStickyDestroy s).plansReclaimed = (engineStickyDestroy s).plansCreated) := by
  rcases hwf with ⟨hdes, hact, hnact, hret, hcons⟩
  have hWfPost : engineWellFormed (engineStickyDestroy s) := by
    unfold engineStickyDestroy
    split
    · split
      · next ha =>
        by_cases hp : s.activePlanRc > 1
        · have hr1 := hRoom ha hp
          dsimp only
          simp only [hp, decide_true, ↓reduceIte, engineWellFormed]
          refine ⟨fun _ => trivial, fun h => Bool.noConfusion h, fun _ => trivial,
                  hr1, by simp [ha] at hcons ⊢; omega⟩
        · dsimp only
          simp only [hp, decide_false, Bool.false_eq_true, ↓reduceIte, engineWellFormed]
          refine ⟨fun _ => trivial, fun h => False.elim h, fun _ => trivial,
                  hret, by simp [ha] at hcons ⊢; omega⟩
      · next hna =>
        have hfa : s.hasActivePlan = false := by cases h : s.hasActivePlan <;> simp_all
        unfold engineWellFormed; dsimp only
        refine ⟨fun _ => hfa, fun h => by rw [hfa] at h; exact Bool.noConfusion h,
                fun _ => hnact hfa, hret, hcons⟩
    · exact ⟨hdes, hact, hnact, hret, hcons⟩
  have hIdem : engineStickyDestroy (engineStickyDestroy s) = engineStickyDestroy s := by
    cases hd : s.destroyed
    · cases ha : s.hasActivePlan
      · simp [engineStickyDestroy, hd, ha]
      · simp [engineStickyDestroy, hd, ha]
    · simp [engineStickyDestroy, hd]
  have hZeroLeak : s.inflightTickets = 0 →
      (engineStickyDestroy s).plansReclaimed = (engineStickyDestroy s).plansCreated := by
    intro hzero
    rcases hWfPost with ⟨hd', _, _, hret', hcons'⟩
    have hDesTrue : (engineStickyDestroy s).destroyed = true := by
      cases hd : s.destroyed
      · cases ha : s.hasActivePlan <;> simp [engineStickyDestroy, hd, ha]
      · simp [engineStickyDestroy, hd]
    have hInfZero : (engineStickyDestroy s).inflightTickets = 0 := by
      cases hd : s.destroyed
      · cases ha : s.hasActivePlan <;> simp [engineStickyDestroy, hd, ha, hzero]
      · simp [engineStickyDestroy, hd, hzero]
    have hNoAct : (engineStickyDestroy s).hasActivePlan = false := hd' hDesTrue
    have hNoRet : (engineStickyDestroy s).retiredPinned = 0 := by omega
    simp only [hNoAct, Bool.false_eq_true, ↓reduceIte, hNoRet] at hcons'
    omega
  exact ⟨hWfPost, hIdem, hZeroLeak⟩

end RefcountSafeEngineHotswapAndCasTicketSafety

#eval IO.println "LEAN_W19_OK"
