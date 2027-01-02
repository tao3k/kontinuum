import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Actor
Direct-Forward Dispatch & Drain-Before-Stop Protocol
(`dev/proofs/quint/actor_direct_forward_dispatch_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorDirectForwardDispatch_unbounded_trace_sound` proves across arbitrary
   `Nat` callers, persistent worker counts, and downstream `LocalActor` targets
   that:
   - `poolInFlight = poolQueued + poolRunning` and
     `poolInFlight + poolSettledOk + poolSettledErr = poolAdmitted`,
   - drain completion posts strictly after `poolClosed` and `poolInFlight = 0`,
   - stop sentinels and worker joins never occur before drain completes
     (`workersJoined ≤ workersStopSent`, `workersStopSent > 0 → poolDrainPosted`),
   - zero extra threads are spawned on proxy forward (`fwdThreadSpawns = 0`), and
   - every `DirectReplyPeer` target settles at most once (`fwdDeliveredCnt t ≤ 1`
     and `fwdHandledCas t = true ↔ fwdDeliveredCnt t = 1`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_direct_forward_dispatch_spec.qnt` directly by path
   with automatic framing over all 21 state variables and injects 5 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorDirectForwardDispatch

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure DirectForwardState where
  poolClosed : Bool
  poolQueued : Nat
  poolRunning : Nat
  poolInFlight : Nat
  poolDrainPosted : Bool
  poolAdmitted : Nat
  poolSettledOk : Nat
  poolSettledErr : Nat
  poolRejectedClosed : Nat
  workersStopSent : Nat
  workersJoined : Nat
  fwdExpectedSeq : Nat → Nat
  fwdHandledCas : Nat → Bool
  fwdDeliveredCnt : Nat → Nat
  fwdThreadSpawns : Nat

inductive DirectForwardEffect where
  | callerSubmit
  | workerDequeue
  | workerFinishReply (faulted : Bool)
  | closerSetClosedBit
  | closerSendStop
  | closerJoinWorker
  | directForwardCallback (target : Nat) (seqno : Nat)

def directForwardInv (s : DirectForwardState) : Prop :=
  s.poolInFlight = s.poolQueued + s.poolRunning ∧
  s.poolInFlight + s.poolSettledOk + s.poolSettledErr = s.poolAdmitted ∧
  (s.poolDrainPosted = true → s.poolClosed = true ∧ s.poolInFlight = 0) ∧
  (s.workersStopSent > 0 → s.poolDrainPosted = true) ∧
  s.workersJoined ≤ s.workersStopSent ∧
  s.fwdThreadSpawns = 0 ∧
  (∀ t, s.fwdDeliveredCnt t ≤ 1 ∧
    (s.fwdHandledCas t = true → s.fwdDeliveredCnt t = 1) ∧
    (s.fwdHandledCas t = false → s.fwdDeliveredCnt t = 0))

def directForwardAuth (s : DirectForwardState) : DirectForwardEffect → Prop
  | .callerSubmit => True
  | .workerDequeue => s.poolQueued > 0
  | .workerFinishReply _ => s.poolRunning > 0
  | .closerSetClosedBit => s.poolClosed = false
  | .closerSendStop => s.poolDrainPosted = true
  | .closerJoinWorker => s.workersJoined < s.workersStopSent
  | .directForwardCallback _ _ => True

def directForwardNext (s : DirectForwardState) :
    DirectForwardEffect → DirectForwardState
  | .callerSubmit =>
      if s.poolClosed then
        { s with poolRejectedClosed := s.poolRejectedClosed + 1 }
      else
        { s with
            poolQueued := s.poolQueued + 1
            poolInFlight := s.poolInFlight + 1
            poolAdmitted := s.poolAdmitted + 1 }
  | .workerDequeue =>
      { s with
          poolQueued := s.poolQueued - 1
          poolRunning := s.poolRunning + 1 }
  | .workerFinishReply faulted =>
      let nextInFlight := s.poolInFlight - 1
      { s with
          poolRunning := s.poolRunning - 1
          poolInFlight := nextInFlight
          poolSettledOk := if faulted then s.poolSettledOk else s.poolSettledOk + 1
          poolSettledErr := if faulted then s.poolSettledErr + 1 else s.poolSettledErr
          poolDrainPosted := s.poolDrainPosted || (s.poolClosed && (nextInFlight == 0)) }
  | .closerSetClosedBit =>
      { s with
          poolClosed := true
          poolDrainPosted := s.poolDrainPosted || (s.poolInFlight == 0) }
  | .closerSendStop =>
      { s with workersStopSent := s.workersStopSent + 1 }
  | .closerJoinWorker =>
      { s with workersJoined := s.workersJoined + 1 }
  | .directForwardCallback target seqno =>
      if seqno != s.fwdExpectedSeq target then s
      else if s.fwdHandledCas target then s
      else
        { s with
            fwdHandledCas := fun t => if t == target then true else s.fwdHandledCas t
            fwdDeliveredCnt := fun t => if t == target then s.fwdDeliveredCnt t + 1 else s.fwdDeliveredCnt t }

def directForwardInitState (expectedSeq : Nat → Nat) : DirectForwardState where
  poolClosed := false
  poolQueued := 0
  poolRunning := 0
  poolInFlight := 0
  poolDrainPosted := false
  poolAdmitted := 0
  poolSettledOk := 0
  poolSettledErr := 0
  poolRejectedClosed := 0
  workersStopSent := 0
  workersJoined := 0
  fwdExpectedSeq := expectedSeq
  fwdHandledCas := fun _ => false
  fwdDeliveredCnt := fun _ => 0
  fwdThreadSpawns := 0

theorem directForwardInit_valid (expectedSeq : Nat → Nat) :
    directForwardInv (directForwardInitState expectedSeq) := by
  dsimp only [directForwardInv, directForwardInitState]
  refine ⟨rfl, rfl, (fun h => by cases h), (fun h => by omega), Nat.le_refl 0, rfl,
    fun _ => ⟨Nat.zero_le 1, (fun h => by cases h), fun _ => rfl⟩⟩

@[instance_reducible]
def actorDirectForwardDispatchProtocol :
    Protocol DirectForwardState DirectForwardEffect where
  inv := directForwardInv
  authorized := directForwardAuth
  transition := fun s e s' => s' = directForwardNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hFlight, hAdm, hDrain, hStopDrain, hJoinLe, hSpawns, hFwd⟩
    cases e with
    | callerSubmit =>
        dsimp only [directForwardNext, directForwardInv]
        cases hC : s.poolClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hNotDrain : s.poolDrainPosted = false := by
            cases hD : s.poolDrainPosted
            · rfl
            · have := (hDrain hD).1; rw [hC] at this; cases this
          exact ⟨(by omega), (by omega), (by simp [hNotDrain]),
            (fun hS => by have := hStopDrain hS; rw [hNotDrain] at this; cases this),
            hJoinLe, hSpawns, hFwd⟩
        · simp only [↓reduceIte]
          exact ⟨hFlight, hAdm, fun hD => ⟨trivial, (hDrain hD).2⟩, hStopDrain, hJoinLe, hSpawns, hFwd⟩
    | workerDequeue =>
        dsimp only [directForwardNext, directForwardInv]
        dsimp only [directForwardAuth] at hAuth
        exact ⟨(by omega), hAdm, hDrain, hStopDrain, hJoinLe, hSpawns, hFwd⟩
    | workerFinishReply faulted =>
        dsimp only [directForwardNext, directForwardInv]
        dsimp only [directForwardAuth] at hAuth
        have hNotDrain : s.poolDrainPosted = false := by
          cases hD : s.poolDrainPosted
          · rfl
          · have := (hDrain hD).2; omega
        have hStop0 : s.workersStopSent = 0 := by
          cases hS : s.workersStopSent with
          | zero => rfl
          | succ k =>
              have := hStopDrain (by omega)
              rw [hNotDrain] at this; cases this
        refine ⟨(by omega), (by cases faulted <;> simp <;> omega), ?_,
          (fun hS => by omega), hJoinLe, hSpawns, hFwd⟩
        intro hOr
        simp only [hNotDrain, Bool.false_or, Bool.and_eq_true, beq_iff_eq] at hOr
        exact hOr
    | closerSetClosedBit =>
        dsimp only [directForwardNext, directForwardInv]
        dsimp only [directForwardAuth] at hAuth
        have hNotDrain : s.poolDrainPosted = false := by
          cases hD : s.poolDrainPosted
          · rfl
          · have := (hDrain hD).1; rw [hAuth] at this; cases this
        have hStop0 : s.workersStopSent = 0 := by
          cases hS : s.workersStopSent with
          | zero => rfl
          | succ k =>
              have := hStopDrain (by omega)
              rw [hNotDrain] at this; cases this
        refine ⟨hFlight, hAdm, ?_, (fun hS => by omega), hJoinLe, hSpawns, hFwd⟩
        intro hOr
        simp only [hNotDrain, Bool.false_or, beq_iff_eq] at hOr
        exact ⟨rfl, hOr⟩
    | closerSendStop =>
        dsimp only [directForwardNext, directForwardInv]
        dsimp only [directForwardAuth] at hAuth
        exact ⟨hFlight, hAdm, hDrain, fun _ => hAuth, (by omega), hSpawns, hFwd⟩
    | closerJoinWorker =>
        dsimp only [directForwardNext, directForwardInv]
        dsimp only [directForwardAuth] at hAuth
        exact ⟨hFlight, hAdm, hDrain, hStopDrain, (by omega), hSpawns, hFwd⟩
    | directForwardCallback target seqno =>
        dsimp only [directForwardNext, directForwardInv]
        by_cases hNe : (seqno != s.fwdExpectedSeq target) = true
        · simp only [hNe, ↓reduceIte]
          exact ⟨hFlight, hAdm, hDrain, hStopDrain, hJoinLe, hSpawns, hFwd⟩
        · simp only [hNe, Bool.false_eq_true, ↓reduceIte]
          cases hH : s.fwdHandledCas target
          · simp only [Bool.false_eq_true, ↓reduceIte]
            refine ⟨hFlight, hAdm, hDrain, hStopDrain, hJoinLe, hSpawns, fun t => ?_⟩
            by_cases hEq : t == target
            · have htt : t = target := eq_of_beq hEq
              subst htt
              have hCnt0 : s.fwdDeliveredCnt t = 0 := (hFwd t).2.2 hH
              simp [hCnt0]
            · simp only [hEq, Bool.false_eq_true, ↓reduceIte]
              exact hFwd t
          · simp only [↓reduceIte]
            exact ⟨hFlight, hAdm, hDrain, hStopDrain, hJoinLe, hSpawns, hFwd⟩

theorem actorDirectForwardDispatch_unbounded_trace_sound
    {s0 s1 : DirectForwardState} {tr : List DirectForwardEffect}
    (hInit : actorDirectForwardDispatchProtocol.inv s0)
    (hTr : AuthorizedTrace actorDirectForwardDispatchProtocol.toEffectSystem s0 tr s1) :
    directForwardInv s1 :=
  actorDirectForwardDispatchProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "callerState", "callerWorker", "workerState", "workerQueue",
    "workerRunningReq", "workerStopSent", "poolClosed", "poolInFlight",
    "poolDrainPosted", "poolAdmitted", "poolSettledOk", "poolSettledErr",
    "poolRejectedClosed", "rrCursor", "fwdState", "fwdExpectedSeq",
    "fwdHandledCas", "fwdDeliveredCnt", "fwdDupSuppressed",
    "fwdStaleRejected", "fwdThreadSpawns" ]

private def faultAccountingInFlightDrift : QntAction :=
  { name := "faultAccountingInFlightDrift"
    guards := []
    updates := [("poolInFlight", .add (v "poolInFlight") (.int 1))]
    includeInStep := false }

private def faultStopWorkerBeforeDrain : QntAction :=
  { name := "faultStopWorkerBeforeDrain"
    guards := [.not (v "poolDrainPosted")]
    updates := [("workerStopSent", QntExpr.set (v "workerStopSent") (.int 0) (.bool true))]
    includeInStep := false }

private def faultJoinWorkerWithPendingWork : QntAction :=
  { name := "faultJoinWorkerWithPendingWork"
    guards := [.gt (.length (.get (v "workerQueue") (.int 0))) (.int 0)]
    updates := [("workerState", QntExpr.set (v "workerState") (.int 0) (.str "joined"))]
    includeInStep := false }

private def faultDirectForwardDoubleDelivery : QntAction :=
  { name := "faultDirectForwardDoubleDelivery"
    guards := [.get (v "fwdHandledCas") (.int 0)]
    updates := [("fwdDeliveredCnt", QntExpr.set (v "fwdDeliveredCnt") (.int 0) (.int 2))]
    includeInStep := false }

private def faultDirectForwardThreadSpawnLeak : QntAction :=
  { name := "faultDirectForwardThreadSpawnLeak"
    guards := []
    updates := [("fwdThreadSpawns", .add (v "fwdThreadSpawns") (.int 1))]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultAccountingInFlightDrift,
          faultStopWorkerBeforeDrain,
          faultJoinWorkerWithPendingWork,
          faultDirectForwardDoubleDelivery,
          faultDirectForwardThreadSpawnLeak ],
      QntSpec.addRuns
        [ { name := "actorDirectForwardFullConvergenceTest"
            steps :=
              [ .call "callerSubmit" [.int 0],
                .call "closerSetClosedBit" [],
                .call "callerSubmit" [.int 1],
                .call "workerDequeue" [.int 0],
                .call "workerFinishReply" [.int 0, .bool false],
                .call "closerSendStop" [.int 0],
                .call "closerSendStop" [.int 1],
                .call "closerJoinWorker" [.int 0],
                .call "closerJoinWorker" [.int 1],
                .call "routerDirectForward" [.int 0],
                .call "directForwardCallback" [.int 0, .int 999, .bool false],
                .call "directForwardCallback" [.int 0, .int 10, .bool false],
                .call "directForwardCallback" [.int 0, .int 10, .bool true],
                .expect (.conj
                  [ v "invAll",
                    v "poolDrainPosted",
                    .eq (v "poolInFlight") (.int 0),
                    .eq (v "poolRejectedClosed") (.int 1),
                    .eq (.get (v "fwdDeliveredCnt") (.int 0)) (.int 1),
                    .eq (v "fwdThreadSpawns") (.int 0) ]) ] },
          { name := "faultAccountingInFlightDriftRefutedTest"
            steps :=
              [ .call "faultAccountingInFlightDrift" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultStopWorkerBeforeDrainRefutedTest"
            steps :=
              [ .call "callerSubmit" [.int 0],
                .call "faultStopWorkerBeforeDrain" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultJoinWorkerWithPendingWorkRefutedTest"
            steps :=
              [ .call "callerSubmit" [.int 0],
                .call "faultJoinWorkerWithPendingWork" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultDirectForwardDoubleDeliveryRefutedTest"
            steps :=
              [ .call "routerDirectForward" [.int 0],
                .call "directForwardCallback" [.int 0, .int 10, .bool false],
                .call "faultDirectForwardDoubleDelivery" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultDirectForwardThreadSpawnLeakRefutedTest"
            steps :=
              [ .call "faultDirectForwardThreadSpawnLeak" [],
                .expect (.not (v "invAll")) ] } ] ]
    (QntSpec.inheritFromFile
      "actor_direct_forward_dispatch_adversarial"
      "./actor_direct_forward_dispatch_spec"
      "actor_direct_forward_dispatch_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_direct_forward_dispatch_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorDirectForwardDispatchSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Direct-Forward Dispatch."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorDirectForwardDispatch
