/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorServingSupervisor
  Feature:   NativeActorServingSupervisorProtocol

  Unbounded Universal Safety Proofs for Native Serving Supervisor Convergence,
  Hardware-Adaptive Coordinator & Distiller Shard Sizing, Pre-Enqueue Atomic
  Admission vs. Resource Teardown Ordering (closing pre-increment drain races),
  Modularized Supervisor Facades, and Zero-Poll Event-Driven Gossip Sentinel
  Termination, mechanized directly on `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL four protocol
      tiers, ALL arbitrary-length hot-slot mutation traces, ALL arbitrary host
      hardware topologies and pressure levels for adaptive coordinator &
      distiller shard sizing, ALL unbounded turn admission/unwind/teardown
      traces for pre-enqueue Drain-Before-Close conservation, and ALL unbounded
      event-driven gossip queues before sentinel termination.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      micro-step interleavings across startup publication barriers, racing
      pre-increment drain stops, exception unwinds, background lane flushes,
      and concurrent gossip proposal/sentinel arrivals.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorServingSupervisorProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def nativeServingSupervisorHierarchy : List (String × List String) :=
  [ ("base-native-serving-supervisor",        [])
  , ("hardware-adaptive-coordinator-mesh",    ["base-native-serving-supervisor"])
  , ("serving-supervisor-drain-before-close", ["hardware-adaptive-coordinator-mesh"])
  , ("event-driven-gossip-native-actor",      ["serving-supervisor-drain-before-close"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeServingSupervisorHierarchy "event-driven-gossip-native-actor").toOption ==
  some [ "event-driven-gossip-native-actor"
       , "serving-supervisor-drain-before-close"
       , "hardware-adaptive-coordinator-mesh"
       , "base-native-serving-supervisor" ]

def optServingSupervisorMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeServingSupervisorProtocol
    (gossipOpt drainOpt meshOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optServingSupervisorMethod gossipOpt)
    (Method.compose (optServingSupervisorMethod drainOpt)
      (Method.compose (optServingSupervisorMethod meshOpt) baseSpec.toMethod))

theorem eventDrivenGossipWins
    (v : α)
    (drainOpt meshOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeServingSupervisorProtocol (some (.constant v)) drainOpt meshOpt baseSpec self fallback = v :=
  rfl

theorem drainBeforeCloseWinsOverMesh
    (v : α)
    (meshOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeServingSupervisorProtocol none (some (.constant v)) meshOpt baseSpec self fallback = v :=
  rfl

theorem adaptiveMeshWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeServingSupervisorProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive ServingSupervisorSlot where
  | repoProductionCondvarBudget
  | rawMutexBudget
  | perTurnSupervisorSpawnBudget
  | gossipPollSleepMsBudget
  | maxSupervisorModuleLines
  | preEnqueueInFlightSlot
  | supervisorClosedWordSlot
  | resourcesClosedWordSlot
  deriving DecidableEq, Repr

def ServingSupervisorSlot.isCold : ServingSupervisorSlot → Bool
  | .repoProductionCondvarBudget  => true
  | .rawMutexBudget               => true
  | .perTurnSupervisorSpawnBudget => true
  | .gossipPollSleepMsBudget      => true
  | .maxSupervisorModuleLines     => true
  | .preEnqueueInFlightSlot       => false
  | .supervisorClosedWordSlot     => false
  | .resourcesClosedWordSlot      => false

abbrev SspVal   := fun (_ : ServingSupervisorSlot) => Nat
abbrev SspState := State ServingSupervisorSlot SspVal
abbrev SspPatch := Patch ServingSupervisorSlot SspVal

private def zeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def moduleLineBoundDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≤ 650), display := toString }

private def unrestrictedNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def servingSupervisorRecordDesc : RecordDescription ServingSupervisorSlot SspVal :=
  { name := "KontinuumNativeActorServingSupervisor"
    keys :=
      [ .repoProductionCondvarBudget, .rawMutexBudget
      , .perTurnSupervisorSpawnBudget, .gossipPollSleepMsBudget
      , .maxSupervisorModuleLines
      , .preEnqueueInFlightSlot, .supervisorClosedWordSlot, .resourcesClosedWordSlot ]
    label := fun
      | .repoProductionCondvarBudget  => "repo-production-condvar-budget"
      | .rawMutexBudget               => "raw-mutex-budget"
      | .perTurnSupervisorSpawnBudget => "per-turn-supervisor-spawn-budget"
      | .gossipPollSleepMsBudget      => "gossip-poll-sleep-ms-budget"
      | .maxSupervisorModuleLines     => "max-supervisor-module-lines"
      | .preEnqueueInFlightSlot       => "pre-enqueue-in-flight-slot"
      | .supervisorClosedWordSlot     => "supervisor-closed-word-slot"
      | .resourcesClosedWordSlot      => "resources-closed-word-slot"
    field := fun
      | .repoProductionCondvarBudget  => zeroBudgetDesc      "repo-condvar-budget-zero"
      | .rawMutexBudget               => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .perTurnSupervisorSpawnBudget => zeroBudgetDesc      "per-turn-supervisor-spawn-zero"
      | .gossipPollSleepMsBudget      => zeroBudgetDesc      "gossip-poll-sleep-ms-zero"
      | .maxSupervisorModuleLines     => moduleLineBoundDesc "max-supervisor-module-lines-bound"
      | .preEnqueueInFlightSlot       => unrestrictedNatDesc "pre-enqueue-in-flight-nat"
      | .supervisorClosedWordSlot     => unrestrictedNatDesc "supervisor-closed-word-nat"
      | .resourcesClosedWordSlot      => unrestrictedNatDesc "resources-closed-word-nat" }

theorem hotInFlightUpdatePreservesColdSlots
    (rec : Record ServingSupervisorSlot SspVal)
    (nextInFlight : Nat)
    (hAcc : servingSupervisorRecordDesc.accepts rec = true)
    (other : ServingSupervisorSlot)
    (hNe : other ≠ .preEnqueueInFlightSlot) :
    (servingSupervisorRecordDesc.set rec .preEnqueueInFlightSlot nextInFlight).map
        servingSupervisorRecordDesc.accepts = .ok true ∧
    (servingSupervisorRecordDesc.set rec .preEnqueueInFlightSlot nextInFlight).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : servingSupervisorRecordDesc.keys.any
      (fun candidate => decide (candidate = ServingSupervisorSlot.preEnqueueInFlightSlot)) = true := by
    decide
  have hField : (servingSupervisorRecordDesc.field .preEnqueueInFlightSlot).accepts nextInFlight = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      servingSupervisorRecordDesc rec .preEnqueueInFlightSlot nextInFlight hAcc hDecl hField,
    RecordDescription.set_lookup_other
      servingSupervisorRecordDesc rec .preEnqueueInFlightSlot other nextInFlight hNe hDecl hField
  ⟩

def SspPatch.noop : SspPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldSspPatches (ps : List SspPatch) : SspPatch :=
  ps.foldl Patch.then SspPatch.noop

def HotSspPatch (p : SspPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotSspPatch
    (acc : SspPatch) (ps : List SspPatch)
    (hAcc : HotSspPatch acc)
    (hPs : ∀ p ∈ ps, HotSspPatch p) :
    HotSspPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih
      · intro k hk
        simp [Patch.then] at hk
        rcases hk with hInAcc | hInP
        · exact hAcc k hInAcc
        · exact hPs p (by simp) k hInP
      · intro q hq
        exact hPs q (by simp [hq])

theorem arbitraryHotSspPatchesPreserveAllColdSlots
    (ps : List SspPatch)
    (hHot : ∀ p ∈ ps, HotSspPatch p)
    (st : SspState)
    (slot : ServingSupervisorSlot)
    (hCold : slot.isCold = true) :
    (foldSspPatches ps).apply st slot = st slot := by
  have hAllHot : HotSspPatch (foldSspPatches ps) :=
    foldlHotSspPatch SspPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldSspPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblServingSupervisorZeroSpawnContract : Obligation ServingSupervisorSlot SspVal where
  dependencies :=
    [ .repoProductionCondvarBudget, .rawMutexBudget
    , .perTurnSupervisorSpawnBudget, .gossipPollSleepMsBudget
    , .maxSupervisorModuleLines ]
  holds := fun st =>
    st .repoProductionCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .perTurnSupervisorSpawnBudget = 0 ∧
    st .gossipPollSleepMsBudget = 0 ∧
    st .maxSupervisorModuleLines ≤ 650
  stable := by
    intro before after hAgree hHolds
    have hCv := hAgree .repoProductionCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hSp := hAgree .perTurnSupervisorSpawnBudget (by simp)
    have hGp := hAgree .gossipPollSleepMsBudget (by simp)
    have hMl := hAgree .maxSupervisorModuleLines (by simp)
    rw [← hCv, ← hRm, ← hSp, ← hGp, ← hMl]
    exact hHolds

def hotSspAtomicStepPatch
    (nextInFlight nextClosed nextResClosed : Nat) :
    SspPatch where
  apply := fun st k => match k with
    | .preEnqueueInFlightSlot   => nextInFlight
    | .supervisorClosedWordSlot => nextClosed
    | .resourcesClosedWordSlot  => nextResClosed
    | other                     => st other
  touched := [.preEnqueueInFlightSlot, .supervisorClosedWordSlot, .resourcesClosedWordSlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotSspStepPreservesZeroSpawnObligation
    (st : SspState)
    (nextInFlight nextClosed nextResClosed : Nat)
    (hHolds : oblServingSupervisorZeroSpawnContract.holds st) :
    oblServingSupervisorZeroSpawnContract.holds
      ((hotSspAtomicStepPatch nextInFlight nextClosed nextResClosed).apply st) := by
  apply oblServingSupervisorZeroSpawnContract.stable st
    ((hotSspAtomicStepPatch nextInFlight nextClosed nextResClosed).apply st)
  · intro dep hDep
    simp [oblServingSupervisorZeroSpawnContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: SharedCellRefinement & ComponentPublication Closure -/

theorem sharedSupervisorFacadeSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedSupervisorFacadeWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure ServingSupervisorCert where
  repoProductionCondvarCount  : Nat
  rawMutexCount               : Nat
  perTurnSupervisorSpawnCount : Nat
  gossipPollSleepMs           : Nat
  maxSupervisorModuleLines    : Nat
  deriving DecidableEq, Repr

def servingSupervisorCertAdmissible (c : ServingSupervisorCert) : Bool :=
  decide (c.repoProductionCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.perTurnSupervisorSpawnCount = 0 ∧
          c.gossipPollSleepMs = 0 ∧
          c.maxSupervisorModuleLines ≤ 650)

def publishServingSupervisorOnce
    (currentHead : Option ServingSupervisorCert)
    (cand : ServingSupervisorCert) :
    Result (Option ServingSupervisorCert) :=
  installChecked (none : Option ServingSupervisorCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (servingSupervisorCertAdmissible cand)

theorem componentPublicationRejectsAnyInvalidSupervisorContract
    (currentHead : Option ServingSupervisorCert)
    (cand : ServingSupervisorCert)
    (hInvalid : servingSupervisorCertAdmissible cand = false) :
    publishServingSupervisorOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishServingSupervisorOnce, installChecked, install, hInvalid]

theorem componentPublicationPermanentOnceValidSupervisor
    (existing cand : ServingSupervisorCert) :
    publishServingSupervisorOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishServingSupervisorOnce, installChecked, install]

/-! ## Section D: Unbounded Hardware-Adaptive Coordinator & Distiller Shard Sizing -/

def clampedCap (maxCap : Nat) : Nat :=
  Nat.max 1 maxCap

def pressureMultiplierNum (pressurePct : Nat) : Nat :=
  if pressurePct ≥ 90 then 1
  else if pressurePct ≥ 75 then 2
  else if pressurePct ≥ 50 then 3
  else 4

def adaptiveCoordinatorShards (cores availMiB pressurePct maxCap : Nat) : Nat :=
  let cap := clampedCap maxCap
  let baseCores := Nat.max 1 cores
  let memBound := Nat.max 1 (availMiB / 256)
  let raw := Nat.min baseCores memBound
  let scaled := (raw * pressureMultiplierNum pressurePct) / 4
  Nat.min cap (Nat.max 1 scaled)

def adaptiveDistillerShards (cores availMiB pressurePct maxCap : Nat) : Nat :=
  Nat.max 1 ((adaptiveCoordinatorShards cores availMiB pressurePct maxCap) / 2)

theorem adaptiveCoordinatorShardsPositive (cores availMiB pressurePct maxCap : Nat) :
    1 ≤ adaptiveCoordinatorShards cores availMiB pressurePct maxCap := by
  unfold adaptiveCoordinatorShards clampedCap
  exact Nat.le_min.mpr ⟨Nat.le_max_left 1 maxCap, Nat.le_max_left 1 _⟩

theorem adaptiveCoordinatorShardsBounded (cores availMiB pressurePct maxCap : Nat) :
    adaptiveCoordinatorShards cores availMiB pressurePct maxCap ≤ clampedCap maxCap := by
  unfold adaptiveCoordinatorShards
  exact Nat.min_le_left _ _

theorem adaptiveDistillerShardsPositive (cores availMiB pressurePct maxCap : Nat) :
    1 ≤ adaptiveDistillerShards cores availMiB pressurePct maxCap := by
  unfold adaptiveDistillerShards
  exact Nat.le_max_left 1 _

theorem adaptiveDistillerShardsBoundedByCoord (cores availMiB pressurePct maxCap : Nat) :
    adaptiveDistillerShards cores availMiB pressurePct maxCap ≤
      adaptiveCoordinatorShards cores availMiB pressurePct maxCap := by
  have hGe := adaptiveCoordinatorShardsPositive cores availMiB pressurePct maxCap
  unfold adaptiveDistillerShards
  exact Nat.max_le.mpr ⟨hGe, Nat.div_le_self _ 2⟩

theorem pressureMultiplierNumAntitone {pLow pHigh : Nat} (h : pLow ≤ pHigh) :
    pressureMultiplierNum pHigh ≤ pressureMultiplierNum pLow := by
  unfold pressureMultiplierNum
  by_cases hH90 : pHigh ≥ 90
  · simp only [hH90, ↓reduceIte]
    by_cases hL90 : pLow ≥ 90
    · simp only [hL90, ↓reduceIte]; omega
    · simp only [hL90, ↓reduceIte]
      by_cases hL75 : pLow ≥ 75
      · simp only [hL75, ↓reduceIte]; omega
      · simp only [hL75, ↓reduceIte]
        by_cases hL50 : pLow ≥ 50 <;> simp only [hL50, ↓reduceIte] <;> omega
  · simp only [hH90, ↓reduceIte]
    have hL90 : ¬ (pLow ≥ 90) := by omega
    simp only [hL90, ↓reduceIte]
    by_cases hH75 : pHigh ≥ 75
    · simp only [hH75, ↓reduceIte]
      by_cases hL75 : pLow ≥ 75
      · simp only [hL75, ↓reduceIte]; omega
      · simp only [hL75, ↓reduceIte]
        by_cases hL50 : pLow ≥ 50 <;> simp only [hL50, ↓reduceIte] <;> omega
    · simp only [hH75, ↓reduceIte]
      have hL75 : ¬ (pLow ≥ 75) := by omega
      simp only [hL75, ↓reduceIte]
      by_cases hH50 : pHigh ≥ 50
      · simp only [hH50, ↓reduceIte]
        by_cases hL50 : pLow ≥ 50 <;> simp only [hL50, ↓reduceIte] <;> omega
      · simp only [hH50, ↓reduceIte]
        have hL50 : ¬ (pLow ≥ 50) := by omega
        simp only [hL50, ↓reduceIte]
        omega

theorem adaptiveCoordinatorShardsAntitonePressure
    (cores availMiB maxCap pLow pHigh : Nat) (h : pLow ≤ pHigh) :
    adaptiveCoordinatorShards cores availMiB pHigh maxCap ≤
      adaptiveCoordinatorShards cores availMiB pLow maxCap := by
  have hMul := pressureMultiplierNumAntitone h
  unfold adaptiveCoordinatorShards
  dsimp only
  have hProd :
      Nat.min (Nat.max 1 cores) (Nat.max 1 (availMiB / 256)) *
          pressureMultiplierNum pHigh ≤
      Nat.min (Nat.max 1 cores) (Nat.max 1 (availMiB / 256)) *
          pressureMultiplierNum pLow :=
    Nat.mul_le_mul_left _ hMul
  have hDiv := Nat.div_le_div_right (c := 4) hProd
  have hMax :
      Nat.max 1 ((Nat.min (Nat.max 1 cores) (Nat.max 1 (availMiB / 256)) *
          pressureMultiplierNum pHigh) / 4) ≤
      Nat.max 1 ((Nat.min (Nat.max 1 cores) (Nat.max 1 (availMiB / 256)) *
          pressureMultiplierNum pLow) / 4) :=
    Nat.max_le.mpr ⟨Nat.le_max_left 1 _, Nat.le_trans hDiv (Nat.le_max_right 1 _)⟩
  exact Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) hMax⟩

/-! ## Section E: Unbounded Pre-Enqueue Atomic Admission vs. Teardown Ordering -/

structure SupervisorLifecycleState where
  closed : Bool
  preEnqueueInFlight : Nat
  backgroundFlushed : Bool
  resourcesClosed : Bool
  admittedTotal : Nat
  settledNormal : Nat
  settledUnwind : Nat
  rejectedPostClose : Nat
  deriving DecidableEq, Repr

def SupervisorLifecycleState.initial : SupervisorLifecycleState :=
  { closed := false
    preEnqueueInFlight := 0
    backgroundFlushed := false
    resourcesClosed := false
    admittedTotal := 0
    settledNormal := 0
    settledUnwind := 0
    rejectedPostClose := 0 }

def supervisorLifecycleSafe (s : SupervisorLifecycleState) : Prop :=
  s.admittedTotal = s.preEnqueueInFlight + s.settledNormal + s.settledUnwind ∧
  (s.resourcesClosed = true →
    s.closed = true ∧ s.preEnqueueInFlight = 0 ∧ s.backgroundFlushed = true) ∧
  (s.backgroundFlushed = true → s.closed = true ∧ s.preEnqueueInFlight = 0)

inductive SupervisorLifecycleStep where
  | admitTurn
  | rejectClosedTurn
  | settleNormalTurn
  | settleUnwindTurn
  | markClosing
  | flushBackgroundLane
  | teardownResources
  deriving DecidableEq, Repr

def stepSupervisorLifecycle (s : SupervisorLifecycleState) :
    SupervisorLifecycleStep → SupervisorLifecycleState
  | .admitTurn =>
      if s.closed = false then
        { s with
          preEnqueueInFlight := s.preEnqueueInFlight + 1
          admittedTotal := s.admittedTotal + 1 }
      else
        { s with rejectedPostClose := s.rejectedPostClose + 1 }
  | .rejectClosedTurn =>
      if s.closed = true then
        { s with rejectedPostClose := s.rejectedPostClose + 1 }
      else s
  | .settleNormalTurn =>
      if s.preEnqueueInFlight > 0 then
        { s with
          preEnqueueInFlight := s.preEnqueueInFlight - 1
          settledNormal := s.settledNormal + 1 }
      else s
  | .settleUnwindTurn =>
      if s.preEnqueueInFlight > 0 then
        { s with
          preEnqueueInFlight := s.preEnqueueInFlight - 1
          settledUnwind := s.settledUnwind + 1 }
      else s
  | .markClosing =>
      { s with closed := true }
  | .flushBackgroundLane =>
      if s.closed = true ∧ s.preEnqueueInFlight = 0 then
        { s with backgroundFlushed := true }
      else s
  | .teardownResources =>
      if s.closed = true ∧ s.preEnqueueInFlight = 0 ∧ s.backgroundFlushed = true then
        { s with resourcesClosed := true }
      else s

theorem supervisorLifecycleInitialSafe :
    supervisorLifecycleSafe SupervisorLifecycleState.initial := by
  simp [supervisorLifecycleSafe, SupervisorLifecycleState.initial]

theorem stepSupervisorLifecyclePreservesSafe
    (s : SupervisorLifecycleState) (h : supervisorLifecycleSafe s)
    (op : SupervisorLifecycleStep) :
    supervisorLifecycleSafe (stepSupervisorLifecycle s op) := by
  rcases h with ⟨hCons, hRes, hFlush⟩
  cases op with
  | admitTurn =>
      dsimp only [stepSupervisorLifecycle]
      split
      · rename_i hOpen
        dsimp only [supervisorLifecycleSafe]
        refine ⟨by omega, ?_, ?_⟩
        · intro hRc
          have hPrev := hRes hRc
          rw [hOpen] at hPrev
          cases hPrev.1
        · intro hFl
          have hPrev := hFlush hFl
          rw [hOpen] at hPrev
          cases hPrev.1
      · exact ⟨hCons, hRes, hFlush⟩
  | rejectClosedTurn =>
      dsimp only [stepSupervisorLifecycle]
      split <;> exact ⟨hCons, hRes, hFlush⟩
  | settleNormalTurn =>
      dsimp only [stepSupervisorLifecycle]
      split
      · rename_i hPos
        dsimp only [supervisorLifecycleSafe]
        refine ⟨by omega, ?_, ?_⟩
        · intro hRc
          have hPrev := hRes hRc
          omega
        · intro hFl
          have hPrev := hFlush hFl
          omega
      · exact ⟨hCons, hRes, hFlush⟩
  | settleUnwindTurn =>
      dsimp only [stepSupervisorLifecycle]
      split
      · rename_i hPos
        dsimp only [supervisorLifecycleSafe]
        refine ⟨by omega, ?_, ?_⟩
        · intro hRc
          have hPrev := hRes hRc
          omega
        · intro hFl
          have hPrev := hFlush hFl
          omega
      · exact ⟨hCons, hRes, hFlush⟩
  | markClosing =>
      dsimp only [stepSupervisorLifecycle, supervisorLifecycleSafe]
      refine ⟨hCons, ?_, ?_⟩
      · intro hRc
        have hPrev := hRes hRc
        exact ⟨rfl, hPrev.2.1, hPrev.2.2⟩
      · intro hFl
        have hPrev := hFlush hFl
        exact ⟨rfl, hPrev.2⟩
  | flushBackgroundLane =>
      dsimp only [stepSupervisorLifecycle]
      split
      · rename_i hGate
        dsimp only [supervisorLifecycleSafe]
        refine ⟨hCons, ?_, ?_⟩
        · intro _
          exact ⟨hGate.1, hGate.2, rfl⟩
        · intro _
          exact hGate
      · exact ⟨hCons, hRes, hFlush⟩
  | teardownResources =>
      dsimp only [stepSupervisorLifecycle]
      split
      · rename_i hGate
        dsimp only [supervisorLifecycleSafe]
        refine ⟨hCons, ?_, ?_⟩
        · intro _
          exact hGate
        · intro _
          exact ⟨hGate.1, hGate.2.1⟩
      · exact ⟨hCons, hRes, hFlush⟩

theorem supervisorLifecycleTraceSafe
    (ops : List SupervisorLifecycleStep) :
    supervisorLifecycleSafe (ops.foldl stepSupervisorLifecycle SupervisorLifecycleState.initial) := by
  suffices ∀ s, supervisorLifecycleSafe s →
      supervisorLifecycleSafe (ops.foldl stepSupervisorLifecycle s) from
    this SupervisorLifecycleState.initial supervisorLifecycleInitialSafe
  induction ops with
  | nil =>
      intro s hs
      exact hs
  | cons op rest ih =>
      intro s hs
      exact ih (stepSupervisorLifecycle s op) (stepSupervisorLifecyclePreservesSafe s hs op)

theorem activeTurnNeverObservesClosedResources
    (ops : List SupervisorLifecycleStep)
    (hActive : (ops.foldl stepSupervisorLifecycle SupervisorLifecycleState.initial).preEnqueueInFlight > 0) :
    (ops.foldl stepSupervisorLifecycle SupervisorLifecycleState.initial).resourcesClosed = false := by
  have hSafe := supervisorLifecycleTraceSafe ops
  rcases hSafe with ⟨_, hRes, _⟩
  cases hRc : (ops.foldl stepSupervisorLifecycle SupervisorLifecycleState.initial).resourcesClosed with
  | false => rfl
  | true =>
      have hZero := (hRes hRc).2.1
      omega

/-! ## Section F: Unbounded Event-Driven Gossip Sentinel Drain & Zero-Poll Termination -/

inductive GossipMsg where
  | proposal (pid : Nat)
  | stopSentinel
  deriving DecidableEq, Repr

structure GossipDrainResult where
  ingested : Nat
  stopped : Bool
  pollWakeups : Nat
  deriving DecidableEq, Repr

def drainGossipQueue : List GossipMsg → GossipDrainResult
  | [] => { ingested := 0, stopped := false, pollWakeups := 0 }
  | .stopSentinel :: _ => { ingested := 0, stopped := true, pollWakeups := 0 }
  | .proposal _ :: rest =>
      let r := drainGossipQueue rest
      { ingested := r.ingested + 1, stopped := r.stopped, pollWakeups := r.pollWakeups }

theorem drainGossipQueueZeroPollWakeups (q : List GossipMsg) :
    (drainGossipQueue q).pollWakeups = 0 := by
  induction q with
  | nil => rfl
  | cons m rest ih =>
      cases m with
      | stopSentinel => rfl
      | proposal _ => simp [drainGossipQueue, ih]

theorem drainGossipQueueExactPrefixBeforeSentinel
    (prefixProposals : List Nat) (tail : List GossipMsg) :
    let q := (prefixProposals.map GossipMsg.proposal) ++ (.stopSentinel :: tail)
    (drainGossipQueue q).ingested = prefixProposals.length ∧
    (drainGossipQueue q).stopped = true ∧
    (drainGossipQueue q).pollWakeups = 0 := by
  induction prefixProposals with
  | nil =>
      simp [drainGossipQueue]
  | cons p ps ih =>
      rcases ih with ⟨hIng, hStop, hPoll⟩
      simp [drainGossipQueue, hIng, hStop, hPoll]

end Kontinuum.NativeActorServingSupervisorProtocol
