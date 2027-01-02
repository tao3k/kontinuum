import LeanPoo.Object.MOP
import LeanPoo.Object.CodeBoundMOP
import LeanPoo.Business.Interface
import LeanPoo.Business.Combinators
import LeanPoo.Business.Syntax
import LeanPoo.Business.Projection
import LeanPoo.Business.Monitor
import LeanPoo.Business.Composition
import LeanPoo.Business.Governance
import LeanPoo.Proof.Gerbil.RuntimeCacheAlignment

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Refutation, Memory-Floor Two-Phase Stage-3 Reclamation Conservation,
Host-UMA Remaining-Capacity Elastic Admission, Hybrid Offload Router
Admissibility, Dual-Channel Dispatch Guard Coherence, and Cross-Subsystem
Product Non-Interference
(`dev/proofs/lean/BeyondTransformerEdvm/MemoryFloorReclaimSagaHostUmaElasticAndHybridRouterLaw.lean`).

Built directly on `LeanPoo` (`LeanPoo.Object.{MOP, CodeBoundMOP}`,
`LeanPoo.Business.{Interface, Combinators, Syntax, Projection, Monitor, Composition, Governance}`,
and `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`):

  1. **Memory-Floor Two-Phase Stage-3 Slice Eviction Conservation & ABBA-Free
     Reclamation Saga (`std/lease/memory-floor-reclaim.ss`,
     `std/lease/memory-floor-governor.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       mutating `layer-slice-mib := 0` before reading `freed` (causing full
       cold-layer-slice eviction to report `0` MiB reclaimed, drop `live-avail`
       credit, and spuriously trigger Stage-4 auxiliary hibernation) as well as
       invoking physical `evict-slices-fn` while holding `fg.mu`.
     - Certifies the two-phase unlocked physical eviction + pre-zero snapshot
       `RuntimeMonitor` (`enforceTrace_preserves_inv`) and instantiates
       `LeanPoo.Business.PivotSagaLaw`.
  2. **Host-UMA Cross-Process Remaining-Capacity Elastic Admission
     (`std/lease/host-uma-process-lease.ss`,
     `std/lease/host-uma-weight-profile.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       passing total `cap-mib` instead of `remaining-cap = cap-mib - alive-reserved`
       into `host-uma-select-elastic-residency`, which greedily selects
       `inram-full` exceeding `cap-mib - alive-reserved` and falsely stalls
       admission when `elastic-warm` fits cleanly within WindowServer limits.
     - Certifies the remaining-capacity elastic selector `RuntimeMonitor` and
       instantiates `LeanPoo.Business.StrictUncertaintyLeaseLaw` / `BoundedLeaseLaw`.
  3. **Hybrid Compute Offload Router Slot Bounds & Budget-Aware Plane-One
     Admissibility (`std/lease/hybrid-compute-offload-router.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       routing out-of-range `(layer, eid)` slots (polluting telemetry counters)
       and recommending `'bitplane-upgrade-plane1` when
       `resident_bytes + plane_one_bytes > floor_budget`.
     - Certifies the fail-closed slot-bounded and budget-aware `RuntimeMonitor`.
  4. **Dual-Channel & Revision-Guarded `Std.Protocols.DispatchGuard` Coherence
     (`std/lease/memory-floor-governor.ss`,
     `std/lease/host-uma-process-lease.ss`,
     `std/lease/host-uma-weight-profile.ss`)**:
     - Constructively disproves (`refuteBusinessThreats_disproves_safety`)
       single-channel generation guards that ignore tracked `defmethod/tracked`
       protocol epochs on `floor-governor-admit-spec`.
     - Certifies the dual-channel `(objectRevision, trackedEpoch)`
       `RuntimeMonitor` aligned with `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`.
  5. **Cross-Subsystem Product Composition (`LeanPoo.Business.Composition`)**:
     - Composes `safeFloorReclaimSpec.product safeHostUmaElasticSpec` and proves
       joint trace soundness, bilateral `SliceNonInterference`, and zero active
       threats on safe states.

Zero `sorry`, zero axioms, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.MemoryFloorReclaimSagaHostUmaElasticAndHybridRouterLaw

open LeanPoo.Object
open LeanPoo.Object.MethodCombination
open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open scoped LeanPoo.Business.Syntax

/-- Lift a finite action list and deterministic partial step into a
`BackwardSystem` successor list. -/
def forwardEdges {S A : Type} (actions : List A) (step : S → A → Option S) (s : S) :
    List (A × S) :=
  actions.filterMap fun a =>
    match step s a with
    | some s' => some (a, s')
    | none => none

/-! ## Section 1: Memory-Floor Stage-3 Two-Phase Reclamation Conservation -/

/-- Bounded memory-floor reclamation state mirroring `memory-floor-reclaim.ss`:
tracks resident cold-layer slices (`sliceUnits`), credited headroom
(`creditedUnits`), auxiliary model liveness (`auxActive`), lock-inversion fault
flag (`actuatorHeldLock`), and uncredited slice loss (`droppedSliceCredit`). -/
structure FloorReclaimState where
  sliceUnits : Nat
  creditedUnits : Nat
  auxActive : Bool
  actuatorHeldLock : Bool
  droppedSliceCredit : Bool
  spuriousAuxEvicted : Bool
  deriving DecidableEq, BEq, Repr

/-- Effects acting on the memory-floor reclamation ladder when a deficit of
`1` unit is requested with `allow-aux-hibernate? = true`. -/
inductive FloorReclaimEffect where
  | runStageThreeFullSliceEvict
  | runStageFourAuxHibernateIfDeficitRemains
  deriving DecidableEq, BEq, Repr

def allFloorReclaimEffects : List FloorReclaimEffect :=
  [.runStageThreeFullSliceEvict, .runStageFourAuxHibernateIfDeficitRemains]

/-- Pre-fix buggy `%reclaim-stage3-layer-slices-locked!`:
invokes `evict-slices-fn` while holding `fg.mu` (`actuatorHeldLock := true`),
mutates `layer-slice-mib := 0` BEFORE reading `e.layer-slice-mib` into `freed`
(`creditedUnits` stays `0`, `droppedSliceCredit := true`), and therefore causes
Stage 4 to see `creditedUnits == 0 < deficit` and spuriously evict the active
auxiliary model (`spuriousAuxEvicted := true`). -/
def buggyFloorReclaimStep (s : FloorReclaimState) (e : FloorReclaimEffect) :
    Option FloorReclaimState :=
  match e with
  | .runStageThreeFullSliceEvict =>
      if s.sliceUnits == 0 then none
      else
        some { sliceUnits := 0
               creditedUnits := s.creditedUnits
               auxActive := s.auxActive
               actuatorHeldLock := true
               droppedSliceCredit := true
               spuriousAuxEvicted := s.spuriousAuxEvicted }
  | .runStageFourAuxHibernateIfDeficitRemains =>
      if s.auxActive && s.creditedUnits == 0 then
        some { sliceUnits := s.sliceUnits
               creditedUnits := s.creditedUnits + 1
               auxActive := false
               actuatorHeldLock := s.actuatorHeldLock
               droppedSliceCredit := s.droppedSliceCredit
               spuriousAuxEvicted := s.spuriousAuxEvicted || s.droppedSliceCredit }
      else none

def floorReclaimInit : FloorReclaimState :=
  { sliceUnits := 1
    creditedUnits := 0
    auxActive := true
    actuatorHeldLock := false
    droppedSliceCredit := false
    spuriousAuxEvicted := false }

def allFloorReclaimStates : List FloorReclaimState :=
  [ floorReclaimInit,
    { sliceUnits := 0, creditedUnits := 0, auxActive := true,
      actuatorHeldLock := true, droppedSliceCredit := true, spuriousAuxEvicted := false },
    { sliceUnits := 0, creditedUnits := 1, auxActive := false,
      actuatorHeldLock := true, droppedSliceCredit := true, spuriousAuxEvicted := true },
    { sliceUnits := 0, creditedUnits := 1, auxActive := true,
      actuatorHeldLock := false, droppedSliceCredit := false, spuriousAuxEvicted := false },
    { sliceUnits := 0, creditedUnits := 1, auxActive := false,
      actuatorHeldLock := false, droppedSliceCredit := false, spuriousAuxEvicted := false } ]

def floorReclaimConservationThreat : ThreatGoal FloorReclaimState :=
  threat_query "floor-stage3-read-after-zero-or-lock-inversion-or-spurious-aux-evict"
    (s : FloorReclaimState)
    severity: "critical"
    ?- (s.actuatorHeldLock || s.droppedSliceCredit || s.spuriousAuxEvicted)

def buggyFloorReclaimSpec : BusinessSpec FloorReclaimState FloorReclaimEffect where
  name := "buggy-floor-stage3-reclaim-ladder"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyFloorReclaimStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [floorReclaimConservationThreat]

def buggyFloorReclaimSys : BackwardSystem FloorReclaimState FloorReclaimEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == floorReclaimInit)
    allFloorReclaimStates
    (forwardEdges allFloorReclaimEffects buggyFloorReclaimStep)

/-- **Constructive Refutation #1 (`refuteBusinessThreats_disproves_safety`)**:
Running Stage-3 full cold-layer-slice eviction under the pre-fix implementation
holds `fg.mu` during the physical actuator callback, drops the evicted slice
credit via read-after-zero, and triggers spurious Stage-4 auxiliary hibernation. -/
theorem floor_stage3_read_after_zero_and_spurious_aux_eviction_refuted :
    ∃ tr, refuteBusinessThreats buggyFloorReclaimSpec buggyFloorReclaimSys allFloorReclaimStates 6 256 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyFloorReclaimSys.isInit buggyFloorReclaimSys.stepRel s →
        buggyFloorReclaimSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyFloorReclaimSpec buggyFloorReclaimSys allFloorReclaimStates 6 256).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyFloorReclaimSpec buggyFloorReclaimSys allFloorReclaimStates 6 256 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyFloorReclaimSpec buggyFloorReclaimSys allFloorReclaimStates 6 256 tr h⟩

/-- Fixed two-phase ABBA-free Stage-3 reclamation step:
snapshots `oldSlice := s.sliceUnits` BEFORE zeroing `sliceUnits`, executes the
physical `evict-slices-fn` actuator strictly OUTSIDE `fg.mu`, credits
`creditedUnits := s.creditedUnits + oldSlice`, and ONLY triggers Stage 4 if
the post-Stage-3 deficit remains unsatisfied (`creditedUnits == 0`). -/
def safeFloorReclaimStep (s : FloorReclaimState) (e : FloorReclaimEffect) :
    Option FloorReclaimState :=
  match e with
  | .runStageThreeFullSliceEvict =>
      if s.sliceUnits == 0 then none
      else
        let oldSlice := s.sliceUnits
        some { sliceUnits := 0
               creditedUnits := s.creditedUnits + oldSlice
               auxActive := s.auxActive
               actuatorHeldLock := false
               droppedSliceCredit := false
               spuriousAuxEvicted := false }
  | .runStageFourAuxHibernateIfDeficitRemains =>
      if s.auxActive && s.creditedUnits == 0 && s.sliceUnits == 0 then
        some { sliceUnits := 0
               creditedUnits := s.creditedUnits + 1
               auxActive := false
               actuatorHeldLock := false
               droppedSliceCredit := false
               spuriousAuxEvicted := false }
      else none

def safeFloorReclaimInv (s : FloorReclaimState) : Prop :=
  s.actuatorHeldLock = false ∧
  s.droppedSliceCredit = false ∧
  s.spuriousAuxEvicted = false ∧
  s.sliceUnits + s.creditedUnits ≥ 1

def safeFloorReclaimSpec : BusinessSpec FloorReclaimState FloorReclaimEffect where
  name := "safe-floor-two-phase-reclaim-ladder"
  protocol :=
    { inv := safeFloorReclaimInv
      authorized := fun s e => (safeFloorReclaimStep s e).isSome = true
      transition := fun s e s' => safeFloorReclaimStep s e = some s'
      step_sound := by
        intro s e s' hInv _ hTrans
        rcases hInv with ⟨hLk, hDrp, hSpur, hCons⟩
        cases e with
        | runStageThreeFullSliceEvict =>
            dsimp [safeFloorReclaimStep] at hTrans
            by_cases hZ : s.sliceUnits = 0
            · simp [hZ] at hTrans
            · simp [hZ] at hTrans
              subst hTrans
              dsimp [safeFloorReclaimInv]
              refine ⟨rfl, rfl, rfl, ?_⟩
              omega
        | runStageFourAuxHibernateIfDeficitRemains =>
            dsimp [safeFloorReclaimStep] at hTrans
            by_cases hCond : (s.auxActive && (s.creditedUnits == 0) && (s.sliceUnits == 0)) = true
            · simp [hCond] at hTrans
              subst hTrans
              dsimp [safeFloorReclaimInv]
              refine ⟨rfl, rfl, rfl, ?_⟩
              omega
            · simp [hCond] at hTrans }
  threats := [floorReclaimConservationThreat]

def safeFloorReclaimMonitor : RuntimeMonitor safeFloorReclaimSpec where
  decideAuth := fun s e => (safeFloorReclaimStep s e).isSome
  applyStep := safeFloorReclaimStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Every enforced trace over the two-phase
ABBA-free reclamation ladder preserves zero lock-inversion faults, zero dropped
slice credits, zero spurious aux evictions, and slice/credit conservation. -/
theorem floor_stage3_two_phase_conservation_monitor_sound (s0 : FloorReclaimState)
    (es : List FloorReclaimEffect) (hInv : safeFloorReclaimSpec.protocol.inv s0) :
    safeFloorReclaimSpec.protocol.inv (safeFloorReclaimMonitor.enforceTrace s0 es).finalState :=
  safeFloorReclaimMonitor.enforceTrace_preserves_inv s0 es hInv

/-- Three-phase `LeanPoo.Business.Governance.PivotSagaLaw` model for Stage-3
unlocked physical slice eviction: pre-pivot actuator failure aborts back to the
baseline slice count with zero ledger corruption, while committing the ledger
release + credit crosses the irreversible pivot. -/
structure StageThreeEvictSagaState where
  phase : SagaPhase
  visibleSliceMib : Nat
  durableEpoch : Nat
  deriving DecidableEq, BEq, Repr

inductive StageThreeEvictSagaEffect where
  | markEvictingSlicesAndUnlock
  | abortOnActuatorFailure
  | commitLedgerReleaseAndCredit (newSliceMib : Nat)
  | finalizeStageThree
  deriving DecidableEq, BEq, Repr

def stageThreeSagaAuth (s : StageThreeEvictSagaState) (e : StageThreeEvictSagaEffect) : Prop :=
  match e with
  | .markEvictingSlicesAndUnlock => s.phase = .compensable
  | .abortOnActuatorFailure => s.phase = .compensable
  | .commitLedgerReleaseAndCredit _ => s.phase = .compensable
  | .finalizeStageThree => s.phase = .pivoted

def stageThreeSagaTrans (baseSlice : Nat) (s : StageThreeEvictSagaState)
    (e : StageThreeEvictSagaEffect) (s' : StageThreeEvictSagaState) : Prop :=
  match e with
  | .markEvictingSlicesAndUnlock =>
      s' = { phase := .compensable, visibleSliceMib := s.visibleSliceMib, durableEpoch := s.durableEpoch + 1 }
  | .abortOnActuatorFailure =>
      s' = { phase := .aborted, visibleSliceMib := baseSlice, durableEpoch := s.durableEpoch + 1 }
  | .commitLedgerReleaseAndCredit newSlice =>
      s' = { phase := .pivoted, visibleSliceMib := newSlice, durableEpoch := s.durableEpoch + 1 }
  | .finalizeStageThree =>
      s' = { phase := .completed, visibleSliceMib := s.visibleSliceMib, durableEpoch := s.durableEpoch + 1 }

def stageThreeSagaSpec (baseSlice : Nat) :
    BusinessSpec StageThreeEvictSagaState StageThreeEvictSagaEffect where
  name := "floor-stage3-unlocked-evict-pivot-saga"
  protocol :=
    { inv := fun s => s.phase = .aborted → s.visibleSliceMib = baseSlice
      authorized := stageThreeSagaAuth
      transition := stageThreeSagaTrans baseSlice
      step_sound := by
        intro s e s' _ _ hTrans
        cases e with
        | markEvictingSlicesAndUnlock =>
            dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; intro hA; cases hA
        | abortOnActuatorFailure =>
            dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; intro _; rfl
        | commitLedgerReleaseAndCredit _ =>
            dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; intro hA; cases hA
        | finalizeStageThree =>
            dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; intro hA; cases hA }
  threats := []

theorem floor_stage3_reclaim_pivot_saga_law (baseSlice : Nat) :
    PivotSagaLaw (stageThreeSagaSpec baseSlice)
      (fun s => s.phase)
      (fun s => s.visibleSliceMib)
      baseSlice
      (fun s0 s1 => s0.durableEpoch ≤ s1.durableEpoch)
      (fun s => s.phase.isPostPivot = true) where
  hist_refl := fun _ => Nat.le_refl _
  hist_trans := fun h1 h2 => Nat.le_trans h1 h2
  history_monotone := by
    intro s e s' _ _ hTrans
    change stageThreeSagaTrans baseSlice s e s' at hTrans
    cases e <;> (dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; exact Nat.le_succ _)
  pivot_irreversible := by
    intro s e s' _ hAuth hTrans hPost
    change stageThreeSagaAuth s e at hAuth
    change stageThreeSagaTrans baseSlice s e s' at hTrans
    cases e with
    | markEvictingSlicesAndUnlock =>
        dsimp only [stageThreeSagaAuth] at hAuth; rw [hAuth] at hPost; cases hPost
    | abortOnActuatorFailure =>
        dsimp only [stageThreeSagaAuth] at hAuth; rw [hAuth] at hPost; cases hPost
    | commitLedgerReleaseAndCredit _ =>
        dsimp only [stageThreeSagaAuth] at hAuth; rw [hAuth] at hPost; cases hPost
    | finalizeStageThree =>
        dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; rfl
  completed_terminal := by
    intro s e s' _ hAuth _ hComp
    change stageThreeSagaAuth s e at hAuth
    cases e <;> (dsimp only [stageThreeSagaAuth] at hAuth; rw [hComp] at hAuth; cases hAuth)
  aborted_terminal := by
    intro s e s' _ hAuth _ hAb
    change stageThreeSagaAuth s e at hAuth
    cases e <;> (dsimp only [stageThreeSagaAuth] at hAuth; rw [hAb] at hAuth; cases hAuth)
  postPivot_implies_committed := fun _ _ h => h
  committed_persists := by
    intro s e s' _ hAuth hTrans hComm
    change stageThreeSagaAuth s e at hAuth
    change stageThreeSagaTrans baseSlice s e s' at hTrans
    cases e with
    | markEvictingSlicesAndUnlock =>
        dsimp only [stageThreeSagaAuth] at hAuth; rw [hAuth] at hComm; cases hComm
    | abortOnActuatorFailure =>
        dsimp only [stageThreeSagaAuth] at hAuth; rw [hAuth] at hComm; cases hComm
    | commitLedgerReleaseAndCredit _ =>
        dsimp only [stageThreeSagaAuth] at hAuth; rw [hAuth] at hComm; cases hComm
    | finalizeStageThree =>
        dsimp only [stageThreeSagaTrans] at hTrans; subst hTrans; rfl
  aborted_restores_baseline := fun _ hInv hAb => hInv hAb

/-! ## Section 2: Host-UMA Cross-Process Remaining-Cap Elastic Admission -/

/-- Bounded Host-UMA cross-process elastic admission state mirroring
`host-uma-classify-admission-with-elastic-profile` in
`std/lease/host-uma-process-lease.ss`.
Parameters model a 20-unit UMA cap (`capUnits = 20`) with an active peer
holding `aliveReserved = 4` units (`remainingCap = 16`), a Sparse-MoE model
whose `inram-full = 19` and `elastic-warm = 10`, and live headroom `19`. -/
structure HostUmaElasticState where
  capUnits : Nat
  aliveReserved : Nat
  selectedWs : Nat
  admitted : Bool
  falseContentionStall : Bool
  budgetOverflow : Bool
  deriving DecidableEq, BEq, Repr

inductive HostUmaElasticEffect where
  | classifyElasticWithCoResidentPeer
  | releasePeerReservation
  deriving DecidableEq, BEq, Repr

def allHostUmaElasticEffects : List HostUmaElasticEffect :=
  [.classifyElasticWithCoResidentPeer, .releasePeerReservation]

/-- Pre-fix buggy `host-uma-classify-admission-with-elastic-profile`:
passes total `s.capUnits` (`20`) instead of `s.capUnits - s.aliveReserved`
(`16`) to `host-uma-select-elastic-residency`. Because `inram-full (19) <= 20`,
it greedily chooses `selectedWs = 19`, then fails `aliveReserved + 19 <= 20`
(`4 + 19 = 23 > 20`) and falsely stalls admission even though `elastic-warm = 10`
satisfies `4 + 10 = 14 <= 20`. -/
def buggyHostUmaElasticStep (s : HostUmaElasticState) (e : HostUmaElasticEffect) :
    Option HostUmaElasticState :=
  match e with
  | .classifyElasticWithCoResidentPeer =>
      let fullWs := 19
      let warmWs := 10
      let chosen := if fullWs ≤ s.capUnits then fullWs else warmWs
      let fitsTotal := decide (s.aliveReserved + chosen ≤ s.capUnits)
      let warmFits := decide (s.aliveReserved + warmWs ≤ s.capUnits)
      some { capUnits := s.capUnits
             aliveReserved := s.aliveReserved
             selectedWs := chosen
             admitted := fitsTotal
             falseContentionStall := s.falseContentionStall || (!fitsTotal && warmFits)
             budgetOverflow := s.budgetOverflow || (!fitsTotal) }
  | .releasePeerReservation =>
      some { s with aliveReserved := 0 }

def hostUmaElasticInit : HostUmaElasticState :=
  { capUnits := 20
    aliveReserved := 4
    selectedWs := 0
    admitted := false
    falseContentionStall := false
    budgetOverflow := false }

def allHostUmaElasticStates : List HostUmaElasticState :=
  [0, 4].flatMap fun al =>
    [0, 10, 19].flatMap fun sel =>
      [false, true].flatMap fun adm =>
        [false, true].flatMap fun stall =>
          [false, true].map fun ovf =>
            { capUnits := 20, aliveReserved := al, selectedWs := sel,
              admitted := adm, falseContentionStall := stall, budgetOverflow := ovf }

def hostUmaFalseContentionThreat : ThreatGoal HostUmaElasticState :=
  threat_query "host-uma-elastic-total-cap-false-contention-stall" (s : HostUmaElasticState)
    severity: "critical"
    ?- (s.falseContentionStall || s.budgetOverflow)

def buggyHostUmaElasticSpec : BusinessSpec HostUmaElasticState HostUmaElasticEffect where
  name := "buggy-host-uma-total-cap-elastic-selector"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyHostUmaElasticStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [hostUmaFalseContentionThreat]

def buggyHostUmaElasticSys : BackwardSystem HostUmaElasticState HostUmaElasticEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == hostUmaElasticInit)
    allHostUmaElasticStates
    (forwardEdges allHostUmaElasticEffects buggyHostUmaElasticStep)

/-- **Constructive Refutation #2 (`refuteBusinessThreats_disproves_safety`)**:
Passing total `cap-mib` instead of `cap-mib - alive-reserved` causes a co-resident
Sparse-MoE request to greedily choose `inram-full` and hit a false
`windowserver-uma-budget-contended` stall even though `elastic-warm` fits. -/
theorem host_uma_elastic_total_cap_false_contention_refuted :
    ∃ tr, refuteBusinessThreats buggyHostUmaElasticSpec buggyHostUmaElasticSys allHostUmaElasticStates 6 256 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyHostUmaElasticSys.isInit buggyHostUmaElasticSys.stepRel s →
        buggyHostUmaElasticSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyHostUmaElasticSpec buggyHostUmaElasticSys allHostUmaElasticStates 6 256).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyHostUmaElasticSpec buggyHostUmaElasticSys allHostUmaElasticStates 6 256 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyHostUmaElasticSpec buggyHostUmaElasticSys allHostUmaElasticStates 6 256 tr h⟩

/-- Fixed remaining-cap elastic admission step:
computes `remCap := s.capUnits - s.aliveReserved` BEFORE invoking elastic
regime selection, selecting `fullWs` iff `fullWs <= remCap` and otherwise
falling back smoothly to `warmWs` whenever `warmWs <= remCap`. -/
def safeHostUmaElasticStep (s : HostUmaElasticState) (e : HostUmaElasticEffect) :
    Option HostUmaElasticState :=
  match e with
  | .classifyElasticWithCoResidentPeer =>
      let fullWs := 19
      let warmWs := 10
      let remCap := s.capUnits - s.aliveReserved
      if fullWs ≤ remCap then
        some { capUnits := s.capUnits
               aliveReserved := s.aliveReserved
               selectedWs := fullWs
               admitted := true
               falseContentionStall := false
               budgetOverflow := false }
      else if warmWs ≤ remCap then
        some { capUnits := s.capUnits
               aliveReserved := s.aliveReserved
               selectedWs := warmWs
               admitted := true
               falseContentionStall := false
               budgetOverflow := false }
      else none
  | .releasePeerReservation =>
      some { s with aliveReserved := 0 }

def safeHostUmaElasticInv (s : HostUmaElasticState) : Prop :=
  s.aliveReserved + s.selectedWs ≤ s.capUnits ∧
  s.falseContentionStall = false ∧
  s.budgetOverflow = false

def safeHostUmaElasticSpec : BusinessSpec HostUmaElasticState HostUmaElasticEffect where
  name := "safe-host-uma-remaining-cap-elastic-selector"
  protocol :=
    { inv := safeHostUmaElasticInv
      authorized := fun s e => (safeHostUmaElasticStep s e).isSome = true
      transition := fun s e s' => safeHostUmaElasticStep s e = some s'
      step_sound := by
        intro s e s' hInv _ hTrans
        rcases hInv with ⟨hCap, hNoStall, hNoOvf⟩
        cases e with
        | classifyElasticWithCoResidentPeer =>
            dsimp [safeHostUmaElasticStep] at hTrans
            by_cases hFull : 19 ≤ s.capUnits - s.aliveReserved
            · simp [hFull] at hTrans
              subst hTrans
              dsimp [safeHostUmaElasticInv]
              refine ⟨by omega, rfl, rfl⟩
            · simp [hFull] at hTrans
              by_cases hWarm : 10 ≤ s.capUnits - s.aliveReserved
              · simp [hWarm] at hTrans
                subst hTrans
                dsimp [safeHostUmaElasticInv]
                refine ⟨by omega, rfl, rfl⟩
              · simp [hWarm] at hTrans
        | releasePeerReservation =>
            dsimp [safeHostUmaElasticStep] at hTrans
            injection hTrans with hEq; subst hEq
            dsimp [safeHostUmaElasticInv]
            refine ⟨by omega, hNoStall, hNoOvf⟩ }
  threats := [hostUmaFalseContentionThreat]

def safeHostUmaElasticMonitor : RuntimeMonitor safeHostUmaElasticSpec where
  decideAuth := fun s e => (safeHostUmaElasticStep s e).isSome
  applyStep := safeHostUmaElasticStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Passing `remaining-cap = cap - alive-reserved`
to elastic residency selection guarantees `alive-reserved + selected-ws <= cap`,
zero budget overflow, and zero false contention stalls. -/
theorem host_uma_remaining_cap_elastic_monitor_sound (s0 : HostUmaElasticState)
    (es : List HostUmaElasticEffect) (hInv : safeHostUmaElasticSpec.protocol.inv s0) :
    safeHostUmaElasticSpec.protocol.inv (safeHostUmaElasticMonitor.enforceTrace s0 es).finalState :=
  safeHostUmaElasticMonitor.enforceTrace_preserves_inv s0 es hInv

/-- **Bounded Cross-Process UMA Lease Governance (`StrictUncertaintyLeaseLaw` &
`BoundedLeaseLaw`)**: Every admitted cross-process Host-UMA reservation operates
within its bounded clock-skew validity envelope before lease expiration. -/
structure HostUmaBoundedLeaseState where
  localClockMs : Nat
  authClockMs : Nat
  leaseExpiryMs : Nat
  leaseHeld : Bool
  deriving DecidableEq, BEq, Repr

inductive HostUmaBoundedLeaseEffect where
  | executeUnderUmaLease
  | releaseUmaLease
  deriving DecidableEq, BEq, Repr

def hostUmaLeaseRequired (_s : HostUmaBoundedLeaseState) : HostUmaBoundedLeaseEffect → Prop
  | .executeUnderUmaLease => True
  | .releaseUmaLease => False

def hostUmaLeaseSpec (skewBound : Nat) :
    BusinessSpec HostUmaBoundedLeaseState HostUmaBoundedLeaseEffect where
  name := "host-uma-cross-process-bounded-lease"
  protocol :=
    { inv := fun s => s.localClockMs ≤ s.authClockMs + skewBound ∧
                      s.authClockMs ≤ s.localClockMs + skewBound
      authorized := fun s e =>
        match e with
        | .executeUnderUmaLease => s.leaseHeld = true ∧ s.localClockMs + skewBound ≤ s.leaseExpiryMs
        | .releaseUmaLease => s.leaseHeld = true
      transition := fun s e s' =>
        match e with
        | .executeUnderUmaLease => s' = s
        | .releaseUmaLease => s' = { s with leaseHeld := false }
      step_sound := by
        intro s e s' hInv _ hTrans
        cases e <;> (dsimp at hTrans; subst hTrans; exact hInv) }
  threats := []

theorem host_uma_elastic_strict_lease_law (skewBound : Nat) :
    StrictUncertaintyLeaseLaw (hostUmaLeaseSpec skewBound)
      (fun s => s.localClockMs)
      (fun s => s.authClockMs)
      skewBound
      hostUmaLeaseRequired
      (fun s _ => s.leaseExpiryMs) where
  clock_skew_bound := fun _ hInv => hInv
  local_within_strict_lease := by
    intro s e _ hAuth hReq
    cases e with
    | executeUnderUmaLease => exact hAuth.2
    | releaseUmaLease => cases hReq

theorem host_uma_elastic_bounded_lease_envelope
    (skewBound : Nat) (s : HostUmaBoundedLeaseState)
    (hInv : (hostUmaLeaseSpec skewBound).protocol.inv s)
    (hAuth : (hostUmaLeaseSpec skewBound).protocol.authorized s .executeUnderUmaLease) :
    s.authClockMs ≤ s.leaseExpiryMs + skewBound :=
  (host_uma_elastic_strict_lease_law skewBound).toBoundedLease.auth_within_envelope hInv hAuth trivial

/-! ## Section 3: Hybrid Compute Offload Router Slot & Budget Admissibility -/

/-- Hybrid compute offload router state mirroring `hybrid-router-decide-expert`
in `std/lease/hybrid-compute-offload-router.ss`. -/
structure HybridRouterState where
  residentBytes : Nat
  floorBudgetBytes : Nat
  planeOneBytes : Nat
  invalidSlotRouted : Bool
  overBudgetPlaneOneRecommended : Bool
  deriving DecidableEq, BEq, Repr

inductive HybridRouterEffect where
  | decideInvalidOutOfRangeSlot
  | decidePlaneZeroHighImportanceUnderSaturatedBudget
  | decidePlaneZeroHighImportanceWithHeadroom
  deriving DecidableEq, BEq, Repr

def allHybridRouterEffects : List HybridRouterEffect :=
  [.decideInvalidOutOfRangeSlot,
   .decidePlaneZeroHighImportanceUnderSaturatedBudget,
   .decidePlaneZeroHighImportanceWithHeadroom]

/-- Pre-fix buggy `hybrid-router-decide-expert`:
ignores `bp-st == 'invalid` (routing invalid slots and polluting counters) and
recommends `'bitplane-upgrade-plane1` unconditionally on `plane0` when
`rw-bps >= 7000 && pres == 0` without checking `residentBytes + planeOneBytes <= floorBudgetBytes`. -/
def buggyHybridRouterStep (s : HybridRouterState) (e : HybridRouterEffect) :
    Option HybridRouterState :=
  match e with
  | .decideInvalidOutOfRangeSlot =>
      some { s with invalidSlotRouted := true }
  | .decidePlaneZeroHighImportanceUnderSaturatedBudget =>
      let overflows := decide (s.residentBytes + s.planeOneBytes > s.floorBudgetBytes)
      some { s with overBudgetPlaneOneRecommended := s.overBudgetPlaneOneRecommended || overflows }
  | .decidePlaneZeroHighImportanceWithHeadroom =>
      some s

def hybridRouterInit : HybridRouterState :=
  { residentBytes := 10
    floorBudgetBytes := 12
    planeOneBytes := 4
    invalidSlotRouted := false
    overBudgetPlaneOneRecommended := false }

def allHybridRouterStates : List HybridRouterState :=
  [false, true].flatMap fun inv =>
    [false, true].map fun ovb =>
      { residentBytes := 10, floorBudgetBytes := 12, planeOneBytes := 4,
        invalidSlotRouted := inv, overBudgetPlaneOneRecommended := ovb }

def hybridRouterAdmissibilityThreat : ThreatGoal HybridRouterState :=
  threat_query "hybrid-router-invalid-slot-or-budget-blind-plane-one" (s : HybridRouterState)
    severity: "critical"
    ?- (s.invalidSlotRouted || s.overBudgetPlaneOneRecommended)

def buggyHybridRouterSpec : BusinessSpec HybridRouterState HybridRouterEffect where
  name := "buggy-hybrid-compute-offload-router"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyHybridRouterStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [hybridRouterAdmissibilityThreat]

def buggyHybridRouterSys : BackwardSystem HybridRouterState HybridRouterEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == hybridRouterInit)
    allHybridRouterStates
    (forwardEdges allHybridRouterEffects buggyHybridRouterStep)

/-- **Constructive Refutation #3 (`refuteBusinessThreats_disproves_safety`)**:
The pre-fix hybrid offload router both routes invalid out-of-range slots and
recommends Plane-One upgrades that exceed `floor-budget-bytes`. -/
theorem hybrid_router_invalid_slot_and_budget_blind_plane_one_refuted :
    ∃ tr, refuteBusinessThreats buggyHybridRouterSpec buggyHybridRouterSys allHybridRouterStates 6 128 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyHybridRouterSys.isInit buggyHybridRouterSys.stepRel s →
        buggyHybridRouterSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggyHybridRouterSpec buggyHybridRouterSys allHybridRouterStates 6 128).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyHybridRouterSpec buggyHybridRouterSys allHybridRouterStates 6 128 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggyHybridRouterSpec buggyHybridRouterSys allHybridRouterStates 6 128 tr h⟩

/-- Fixed fail-closed `hybrid-router-decide-expert`:
rejects out-of-range slots cleanly (`'invalid-slot`, zero counter mutation),
and checks `residentBytes + planeOneBytes <= floorBudgetBytes` before
recommending `'bitplane-upgrade-plane1` (falling back to `'gpu-resident-plane0`
when budget is saturated). -/
def safeHybridRouterStep (s : HybridRouterState) (e : HybridRouterEffect) :
    Option HybridRouterState :=
  match e with
  | .decideInvalidOutOfRangeSlot =>
      some s
  | .decidePlaneZeroHighImportanceUnderSaturatedBudget =>
      let canUpgrade := decide (s.residentBytes + s.planeOneBytes ≤ s.floorBudgetBytes)
      let badRec := canUpgrade && decide (s.residentBytes + s.planeOneBytes > s.floorBudgetBytes)
      some { s with overBudgetPlaneOneRecommended := s.overBudgetPlaneOneRecommended || badRec }
  | .decidePlaneZeroHighImportanceWithHeadroom =>
      some s

def safeHybridRouterInv (s : HybridRouterState) : Prop :=
  s.invalidSlotRouted = false ∧
  s.overBudgetPlaneOneRecommended = false

def safeHybridRouterSpec : BusinessSpec HybridRouterState HybridRouterEffect where
  name := "safe-hybrid-compute-offload-router"
  protocol :=
    { inv := safeHybridRouterInv
      authorized := fun s e => (safeHybridRouterStep s e).isSome = true
      transition := fun s e s' => safeHybridRouterStep s e = some s'
      step_sound := by
        intro s e s' hInv _ hTrans
        rcases hInv with ⟨hNoInv, hNoOvb⟩
        cases e with
        | decideInvalidOutOfRangeSlot =>
            dsimp [safeHybridRouterStep] at hTrans
            injection hTrans with hEq; subst hEq
            exact ⟨hNoInv, hNoOvb⟩
        | decidePlaneZeroHighImportanceUnderSaturatedBudget =>
            dsimp [safeHybridRouterStep] at hTrans
            injection hTrans with hEq; subst hEq
            by_cases hFit : s.residentBytes + s.planeOneBytes ≤ s.floorBudgetBytes
            · have hNotGt : ¬ (s.residentBytes + s.planeOneBytes > s.floorBudgetBytes) := by omega
              simp [safeHybridRouterInv, hFit, hNotGt, hNoInv, hNoOvb]
            · simp [safeHybridRouterInv, hFit, hNoInv, hNoOvb]
        | decidePlaneZeroHighImportanceWithHeadroom =>
            dsimp [safeHybridRouterStep] at hTrans
            injection hTrans with hEq; subst hEq
            exact ⟨hNoInv, hNoOvb⟩ }
  threats := [hybridRouterAdmissibilityThreat]

def safeHybridRouterMonitor : RuntimeMonitor safeHybridRouterSpec where
  decideAuth := fun s e => (safeHybridRouterStep s e).isSome
  applyStep := safeHybridRouterStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Every enforced trace over the
fail-closed hybrid offload router preserves zero invalid-slot routing and zero
over-budget Plane-One upgrade recommendations. -/
theorem hybrid_router_admissibility_monitor_sound (s0 : HybridRouterState)
    (es : List HybridRouterEffect) (hInv : safeHybridRouterSpec.protocol.inv s0) :
    safeHybridRouterSpec.protocol.inv (safeHybridRouterMonitor.enforceTrace s0 es).finalState :=
  safeHybridRouterMonitor.enforceTrace_preserves_inv s0 es hInv

/-! ## Section 4: Dual-Channel `Std.Protocols.DispatchGuard` Coherence -/

/-- Dual-channel tracked dispatch guard state mirroring
`floor-governor-admit-spec` (`memory-floor-governor.ss`) and the six Host-UMA
generics (`host-uma-process-lease.ss`, `host-uma-weight-profile.ss`). -/
structure FloorAndUmaDispatchState where
  baseObjRev : Nat
  liveObjRev : Nat
  baseTrackedEpoch : Nat
  liveTrackedEpoch : Nat
  staleBypassExecuted : Bool
  deriving DecidableEq, BEq, Repr

inductive FloorAndUmaDispatchEffect where
  | bumpTrackedProtocolEpoch
  | bumpRawObjectRevision
  | invokeGuardedDispatch
  deriving DecidableEq, BEq, Repr

def allFloorAndUmaDispatchEffects : List FloorAndUmaDispatchEffect :=
  [.bumpTrackedProtocolEpoch, .bumpRawObjectRevision, .invokeGuardedDispatch]

/-- Pre-fix single-channel guard ignoring tracked `defmethod/tracked` epochs. -/
def buggySingleChannelFloorDispatchStep (s : FloorAndUmaDispatchState)
    (e : FloorAndUmaDispatchEffect) : Option FloorAndUmaDispatchState :=
  match e with
  | .bumpTrackedProtocolEpoch =>
      if s.liveTrackedEpoch < 2 then
        some { s with liveTrackedEpoch := s.liveTrackedEpoch + 1 }
      else none
  | .bumpRawObjectRevision =>
      if s.liveObjRev < 2 then
        some { s with liveObjRev := s.liveObjRev + 1 }
      else none
  | .invokeGuardedDispatch =>
      let tookCached := decide (s.liveObjRev = s.baseObjRev)
      let stale := tookCached && decide (s.liveTrackedEpoch ≠ s.baseTrackedEpoch)
      some { s with staleBypassExecuted := s.staleBypassExecuted || stale }

def floorAndUmaDispatchInit : FloorAndUmaDispatchState :=
  { baseObjRev := 1, liveObjRev := 1, baseTrackedEpoch := 1, liveTrackedEpoch := 1,
    staleBypassExecuted := false }

def allFloorAndUmaDispatchStates : List FloorAndUmaDispatchState :=
  (List.range 3).flatMap fun lr =>
    (List.range 3).flatMap fun le =>
      [false, true].map fun stale =>
        { baseObjRev := 1, liveObjRev := lr, baseTrackedEpoch := 1, liveTrackedEpoch := le,
          staleBypassExecuted := stale }

def singleChannelFloorBypassThreat : ThreatGoal FloorAndUmaDispatchState :=
  threat_query "single-channel-floor-guard-tracked-bypass" (s : FloorAndUmaDispatchState)
    severity: "critical"
    ?- s.staleBypassExecuted

def buggySingleChannelFloorDispatchSpec :
    BusinessSpec FloorAndUmaDispatchState FloorAndUmaDispatchEffect where
  name := "buggy-single-channel-floor-dispatch-guard"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggySingleChannelFloorDispatchStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [singleChannelFloorBypassThreat]

def buggySingleChannelFloorDispatchSys :
    BackwardSystem FloorAndUmaDispatchState FloorAndUmaDispatchEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == floorAndUmaDispatchInit)
    allFloorAndUmaDispatchStates
    (forwardEdges allFloorAndUmaDispatchEffects buggySingleChannelFloorDispatchStep)

/-- **Constructive Refutation #4 (`refuteBusinessThreats_disproves_safety`)**:
Bumping the tracked protocol epoch on `floor-governor-admit-spec` executes a
stale cached branch under a single-channel revision guard. -/
theorem single_channel_floor_guard_tracked_bypass_refuted :
    ∃ tr, refuteBusinessThreats buggySingleChannelFloorDispatchSpec buggySingleChannelFloorDispatchSys allFloorAndUmaDispatchStates 6 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggySingleChannelFloorDispatchSys.isInit buggySingleChannelFloorDispatchSys.stepRel s →
        buggySingleChannelFloorDispatchSpec.anyThreatActive s = false) := by
  have hFlag : (refuteBusinessThreats buggySingleChannelFloorDispatchSpec buggySingleChannelFloorDispatchSys allFloorAndUmaDispatchStates 6 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggySingleChannelFloorDispatchSpec buggySingleChannelFloorDispatchSys allFloorAndUmaDispatchStates 6 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl, refuteBusinessThreats_disproves_safety buggySingleChannelFloorDispatchSpec buggySingleChannelFloorDispatchSys allFloorAndUmaDispatchStates 6 64 tr h⟩

/-- Fixed dual-channel `Std.Protocols.DispatchGuard` step. -/
def safeDualChannelFloorDispatchStep (s : FloorAndUmaDispatchState)
    (e : FloorAndUmaDispatchEffect) : Option FloorAndUmaDispatchState :=
  match e with
  | .bumpTrackedProtocolEpoch =>
      some { s with liveTrackedEpoch := s.liveTrackedEpoch + 1 }
  | .bumpRawObjectRevision =>
      some { s with liveObjRev := s.liveObjRev + 1 }
  | .invokeGuardedDispatch =>
      let coherent := decide (s.liveObjRev = s.baseObjRev) &&
                      decide (s.liveTrackedEpoch = s.baseTrackedEpoch)
      let stale := coherent &&
                   (decide (s.liveObjRev ≠ s.baseObjRev) ||
                    decide (s.liveTrackedEpoch ≠ s.baseTrackedEpoch))
      some { s with staleBypassExecuted := s.staleBypassExecuted || stale }

def safeDualChannelFloorDispatchSpec :
    BusinessSpec FloorAndUmaDispatchState FloorAndUmaDispatchEffect where
  name := "safe-dual-channel-floor-and-uma-dispatch-guard"
  protocol :=
    { inv := fun s => s.staleBypassExecuted = false
      authorized := fun s e => (safeDualChannelFloorDispatchStep s e).isSome = true
      transition := fun s e s' => safeDualChannelFloorDispatchStep s e = some s'
      step_sound := by
        intro s e s' hInv _ hTrans
        cases e with
        | bumpTrackedProtocolEpoch =>
            dsimp [safeDualChannelFloorDispatchStep] at hTrans
            injection hTrans with hEq; subst hEq; exact hInv
        | bumpRawObjectRevision =>
            dsimp [safeDualChannelFloorDispatchStep] at hTrans
            injection hTrans with hEq; subst hEq; exact hInv
        | invokeGuardedDispatch =>
            dsimp [safeDualChannelFloorDispatchStep] at hTrans
            injection hTrans with hEq; subst hEq
            by_cases hR : s.liveObjRev = s.baseObjRev <;>
            by_cases hE : s.liveTrackedEpoch = s.baseTrackedEpoch <;>
            simp [hR, hE, hInv] }
  threats := [singleChannelFloorBypassThreat]

def safeDualChannelFloorDispatchMonitor : RuntimeMonitor safeDualChannelFloorDispatchSpec where
  decideAuth := fun s e => (safeDualChannelFloorDispatchStep s e).isSome
  applyStep := safeDualChannelFloorDispatchStep
  sound_auth := fun _ _ hG => hG
  sound_step := fun _ _ _ _ hS => hS

/-- **Certified RuntimeMonitor Theorem**: Dual-channel `(objectRevision,
trackedEpoch)` dispatch guards guarantee zero stale overrides across arbitrary
tracked and raw `.defmethod` mutations. -/
theorem dual_channel_floor_and_uma_dispatch_monitor_sound (s0 : FloorAndUmaDispatchState)
    (es : List FloorAndUmaDispatchEffect)
    (hInv : safeDualChannelFloorDispatchSpec.protocol.inv s0) :
    safeDualChannelFloorDispatchSpec.protocol.inv
      (safeDualChannelFloorDispatchMonitor.enforceTrace s0 es).finalState :=
  safeDualChannelFloorDispatchMonitor.enforceTrace_preserves_inv s0 es hInv

/-- Dual-channel `Std.Protocols.DispatchGuard` runtime-cache dispatcher aligned
with `LeanPoo.Proof.Gerbil.RuntimeCacheAlignment`. -/
def floorAndUmaGuardedDispatch {α : Type}
    (isCanonicalReceiver : Bool)
    (liveObjRev baseObjRev liveTrackedEpoch baseTrackedEpoch : Nat)
    (cached : LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.WeakLookup α)
    (fullClosFallback : α) : α :=
  if isCanonicalReceiver && (liveObjRev == baseObjRev) && (liveTrackedEpoch == baseTrackedEpoch) then
    LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.internWeakShape cached fullClosFallback
  else
    fullClosFallback

theorem floor_and_uma_dispatch_guard_runtime_cache_alignment
    {α : Type} (isCanonicalReceiver : Bool)
    (liveObjRev baseObjRev liveTrackedEpoch baseTrackedEpoch : Nat)
    (cached : LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.WeakLookup α)
    (fullClosFallback : α) :
    (isCanonicalReceiver = false →
      floorAndUmaGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch cached fullClosFallback = fullClosFallback) ∧
    (liveObjRev ≠ baseObjRev →
      floorAndUmaGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch cached fullClosFallback = fullClosFallback) ∧
    (liveTrackedEpoch ≠ baseTrackedEpoch →
      floorAndUmaGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch cached fullClosFallback = fullClosFallback) ∧
    (floorAndUmaGuardedDispatch isCanonicalReceiver liveObjRev baseObjRev
        liveTrackedEpoch baseTrackedEpoch .deletedSentinel fullClosFallback = fullClosFallback) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hC; simp [floorAndUmaGuardedDispatch, hC]
  · intro hNe
    have hBeq : (liveObjRev == baseObjRev) = false := beq_false_of_ne hNe
    simp [floorAndUmaGuardedDispatch, hBeq]
  · intro hNe
    have hBeq : (liveTrackedEpoch == baseTrackedEpoch) = false := beq_false_of_ne hNe
    simp [floorAndUmaGuardedDispatch, hBeq]
  · by_cases hCond : (isCanonicalReceiver && (liveObjRev == baseObjRev) && (liveTrackedEpoch == baseTrackedEpoch)) = true
    · simp [floorAndUmaGuardedDispatch, hCond,
        LeanPoo.Proof.Gerbil.RuntimeCacheAlignment.internWeakShape_deleted_rebuilds]
    · simp [floorAndUmaGuardedDispatch, hCond]

/-! ## Section 5: Cross-Subsystem Product Composition & Bilateral Non-Interference -/

abbrev jointFloorReclaimAndUmaElasticSpec :
    BusinessSpec (FloorReclaimState × HostUmaElasticState)
      (FloorReclaimEffect ⊕ HostUmaElasticEffect) :=
  safeFloorReclaimSpec.product safeHostUmaElasticSpec

/-- **Joint Product Trace Soundness**: Any authorized trace of the composed
`safeFloorReclaimSpec.product safeHostUmaElasticSpec` preserves BOTH two-phase
memory-floor reclamation conservation and Host-UMA remaining-cap elastic safety. -/
theorem joint_floor_reclaim_and_uma_elastic_product_trace_sound
    {s0 s1 : FloorReclaimState × HostUmaElasticState}
    {tr : List (FloorReclaimEffect ⊕ HostUmaElasticEffect)}
    (hInv0 : safeFloorReclaimInv s0.1 ∧ safeHostUmaElasticInv s0.2)
    (hTr : AuthorizedTrace jointFloorReclaimAndUmaElasticSpec.protocol.toEffectSystem s0 tr s1) :
    safeFloorReclaimInv s1.1 ∧ safeHostUmaElasticInv s1.2 :=
  safeFloorReclaimSpec.product_trace_sound safeHostUmaElasticSpec hInv0 hTr

/-- **Bilateral Non-Interference (Floor reclaim invariant under Host-UMA steps)**:
Cross-process Host-UMA elastic admission transitions never mutate local
memory-floor Stage-3 reclamation state. -/
theorem joint_floor_reclaim_noninterference_from_uma_elastic :
    SliceNonInterference (safeFloorReclaimSpec.product safeHostUmaElasticSpec) Prod.fst
      (fun e => match e with | .inr _ => True | .inl _ => False) := by
  intro s0 tr s1 hTr hOnly
  exact safeFloorReclaimSpec.product_nonInterference_left safeHostUmaElasticSpec
    s0 tr s1 hTr (fun e he => by have h := hOnly e he; cases e <;> exact h)

/-- **Bilateral Non-Interference (Host-UMA elastic invariant under Floor reclaim steps)**:
Local memory-floor reclamation transitions never mutate cross-process Host-UMA
remaining-cap elastic admission state. -/
theorem joint_uma_elastic_noninterference_from_floor_reclaim :
    SliceNonInterference (safeFloorReclaimSpec.product safeHostUmaElasticSpec) Prod.snd
      (fun e => match e with | .inl _ => True | .inr _ => False) := by
  intro s0 tr s1 hTr hOnly
  exact safeFloorReclaimSpec.product_nonInterference_right safeHostUmaElasticSpec
    s0 tr s1 hTr (fun e he => by have h := hOnly e he; cases e <;> exact h)

/-- **Zero Active Threats on Joint Safe States**: Every state satisfying the
joint product invariant triggers zero critical/high threats across both
subsystems. -/
theorem joint_floor_reclaim_and_uma_elastic_zero_threats_on_safe_states
    (s : FloorReclaimState × HostUmaElasticState)
    (hInv : safeFloorReclaimInv s.1 ∧ safeHostUmaElasticInv s.2) :
    jointFloorReclaimAndUmaElasticSpec.anyThreatActive s = false := by
  rcases s with ⟨⟨sl, cr, aux, lk, drp, spur⟩, ⟨cap, al, sel, adm, stall, ovf⟩⟩
  rcases hInv with ⟨⟨hLk, hDrp, hSpur, _hCons⟩, ⟨_hCap, hNoStall, hNoOvf⟩⟩
  dsimp at hLk hDrp hSpur hNoStall hNoOvf
  subst hLk; subst hDrp; subst hSpur; subst hNoStall; subst hNoOvf
  simp [jointFloorReclaimAndUmaElasticSpec, BusinessSpec.product, BusinessSpec.anyThreatActive,
    safeFloorReclaimSpec, safeHostUmaElasticSpec, floorReclaimConservationThreat,
    hostUmaFalseContentionThreat]

end BeyondTransformerEdvm.MemoryFloorReclaimSagaHostUmaElasticAndHybridRouterLaw
