import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Actor Serving
Supervisor Lifecycle, Pre-Increment Drain-Before-Stop, Exact-Once Replies, and
Zero-Poll Event-Driven Gossip Sentinel
(`dev/proofs/quint/actor_serving_supervisor_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorSupervisor_unbounded_trace_sound` proves across arbitrary `Nat`
   coordinator shards, admitted/running turns, Lane-B queued tasks, and gossip
   proposals that:
   - no coordinator shard observes an unpublished handle (`coordAwake > 0 → supPublished`),
   - zero use-after-close accesses occur (`useAfterCloseCount = 0`),
   - in-flight turn count equals `admittedQueued + runningTurn` at every step,
   - completed/rejected requests match exact-once replies (`totalFinished = totalReplies`),
   - resource teardown occurs strictly after `supClosed`, `poolInFlight = 0`,
     `laneBFlushed`, and `laneBQueued = 0`, and
   - gossip sentinel shutdown incurs zero poll wakeups and drops zero pre-stop
     proposals (`gossipStopped → preStopProposals ≤ gossipIngested`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_serving_supervisor_spec.qnt` directly by path with
   automatic framing over all 18 state variables and injects 5 surgical red-team
   fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorServingSupervisor

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure ActorSupervisorState where
  supPublished : Bool
  coordAwakeCount : Nat
  coordSawUninit : Bool
  supClosed : Bool
  admittedQueued : Nat
  runningTurn : Nat
  poolInFlight : Nat
  totalFinished : Nat
  totalReplies : Nat
  laneBQueued : Nat
  laneBFlushed : Bool
  resourcesClosed : Bool
  useAfterCloseCount : Nat
  gossipSentinelSent : Bool
  gossipStopped : Bool
  gossipPreStopCount : Nat
  gossipIngestedCount : Nat
  gossipPendingPreStop : Nat
  gossipPollWakeups : Nat

inductive ActorSupervisorEffect where
  | publishHandle
  | wakeCoordinator
  | submitTurn
  | workerStartTurn
  | workerFinishNormal
  | workerFinishUnwind
  | initiateStop
  | drainLaneBOne
  | completeLaneBFlush
  | closeResources
  | sendGossipProposal
  | sendGossipStopSentinel
  | gossipIngestPreStop
  | gossipConsumeSentinel

def supervisorInv (s : ActorSupervisorState) : Prop :=
  s.coordSawUninit = false ∧
  (s.coordAwakeCount > 0 → s.supPublished = true) ∧
  s.useAfterCloseCount = 0 ∧
  s.poolInFlight = s.admittedQueued + s.runningTurn ∧
  s.totalFinished = s.totalReplies ∧
  (s.resourcesClosed = true →
    s.supClosed = true ∧ s.poolInFlight = 0 ∧ s.laneBFlushed = true ∧ s.laneBQueued = 0) ∧
  s.gossipPollWakeups = 0 ∧
  (s.gossipStopped = true → s.gossipSentinelSent = true) ∧
  s.gossipPreStopCount ≤ s.gossipIngestedCount + s.gossipPendingPreStop ∧
  (s.gossipStopped = true → s.gossipPendingPreStop = 0 ∧ s.gossipPreStopCount ≤ s.gossipIngestedCount)

def supervisorAuth (s : ActorSupervisorState) : ActorSupervisorEffect → Prop
  | .publishHandle => s.supPublished = false
  | .wakeCoordinator => s.supPublished = true
  | .submitTurn => True
  | .workerStartTurn => s.admittedQueued > 0 ∧ s.resourcesClosed = false
  | .workerFinishNormal => s.runningTurn > 0 ∧ s.resourcesClosed = false
  | .workerFinishUnwind => s.runningTurn > 0 ∧ s.resourcesClosed = false
  | .initiateStop => s.supClosed = false
  | .drainLaneBOne => s.laneBQueued > 0
  | .completeLaneBFlush => s.supClosed = true ∧ s.poolInFlight = 0 ∧ s.laneBQueued = 0
  | .closeResources =>
      s.supClosed = true ∧ s.poolInFlight = 0 ∧ s.laneBFlushed = true ∧ s.laneBQueued = 0
  | .sendGossipProposal => True
  | .sendGossipStopSentinel => s.gossipSentinelSent = false
  | .gossipIngestPreStop => s.gossipStopped = false ∧ s.gossipPendingPreStop > 0
  | .gossipConsumeSentinel =>
      s.gossipStopped = false ∧ s.gossipSentinelSent = true ∧ s.gossipPendingPreStop = 0

def supervisorNext (s : ActorSupervisorState) :
    ActorSupervisorEffect → ActorSupervisorState
  | .publishHandle => { s with supPublished := true }
  | .wakeCoordinator => { s with coordAwakeCount := s.coordAwakeCount + 1 }
  | .submitTurn =>
      if s.supClosed then
        { s with
            totalFinished := s.totalFinished + 1
            totalReplies := s.totalReplies + 1 }
      else
        { s with
            admittedQueued := s.admittedQueued + 1
            poolInFlight := s.poolInFlight + 1 }
  | .workerStartTurn =>
      { s with
          admittedQueued := s.admittedQueued - 1
          runningTurn := s.runningTurn + 1 }
  | .workerFinishNormal =>
      { s with
          runningTurn := s.runningTurn - 1
          poolInFlight := s.poolInFlight - 1
          totalFinished := s.totalFinished + 1
          totalReplies := s.totalReplies + 1
          laneBQueued := if s.supClosed then s.laneBQueued else s.laneBQueued + 1 }
  | .workerFinishUnwind =>
      { s with
          runningTurn := s.runningTurn - 1
          poolInFlight := s.poolInFlight - 1
          totalFinished := s.totalFinished + 1
          totalReplies := s.totalReplies + 1 }
  | .initiateStop => { s with supClosed := true }
  | .drainLaneBOne => { s with laneBQueued := s.laneBQueued - 1 }
  | .completeLaneBFlush => { s with laneBFlushed := true }
  | .closeResources => { s with resourcesClosed := true }
  | .sendGossipProposal =>
      if s.gossipSentinelSent then s
      else
        { s with
            gossipPreStopCount := s.gossipPreStopCount + 1
            gossipPendingPreStop := s.gossipPendingPreStop + 1 }
  | .sendGossipStopSentinel => { s with gossipSentinelSent := true }
  | .gossipIngestPreStop =>
      { s with
          gossipIngestedCount := s.gossipIngestedCount + 1
          gossipPendingPreStop := s.gossipPendingPreStop - 1 }
  | .gossipConsumeSentinel => { s with gossipStopped := true }

@[instance_reducible] def actorSupervisorProtocol :
    Protocol ActorSupervisorState ActorSupervisorEffect where
  inv := supervisorInv
  authorized := supervisorAuth
  transition s e s' := s' = supervisorNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hUninit, hPub, hUac, hFlight, hReply, hClose, hPoll, hStopSent, hPre, hStop⟩
    cases e with
    | publishHandle =>
        exact ⟨hUninit, fun _ => rfl, hUac, hFlight, hReply, hClose, hPoll, hStopSent, hPre, hStop⟩
    | wakeCoordinator =>
        exact ⟨hUninit, fun _ => hAuth, hUac, hFlight, hReply, hClose, hPoll, hStopSent, hPre, hStop⟩
    | submitTurn =>
        dsimp only [supervisorNext, supervisorInv]
        cases hC : s.supClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          refine ⟨hUninit, hPub, hUac, by omega, hReply, ?_, hPoll, hStopSent, hPre, hStop⟩
          intro hR
          have hClosedTrue := (hClose hR).1
          rw [hC] at hClosedTrue; cases hClosedTrue
        · simp only [↓reduceIte]
          refine ⟨hUninit, hPub, hUac, hFlight, by omega, ?_, hPoll, hStopSent, hPre, hStop⟩
          intro hR
          rcases hClose hR with ⟨_, hF0, hFl, hQ0⟩
          exact ⟨trivial, hF0, hFl, hQ0⟩
    | workerStartTurn =>
        dsimp only [supervisorNext, supervisorInv]
        rcases hAuth with ⟨hAdm, hNotClosed⟩
        exact ⟨hUninit, hPub, hUac, by omega, hReply, hClose, hPoll, hStopSent, hPre, hStop⟩
    | workerFinishNormal =>
        dsimp only [supervisorNext, supervisorInv]
        rcases hAuth with ⟨hRun, hNotClosed⟩
        refine ⟨hUninit, hPub, hUac, by omega, by omega, ?_, hPoll, hStopSent, hPre, hStop⟩
        intro hR; rw [hNotClosed] at hR; cases hR
    | workerFinishUnwind =>
        dsimp only [supervisorNext, supervisorInv]
        rcases hAuth with ⟨hRun, hNotClosed⟩
        refine ⟨hUninit, hPub, hUac, by omega, by omega, ?_, hPoll, hStopSent, hPre, hStop⟩
        intro hR; rw [hNotClosed] at hR; cases hR
    | initiateStop =>
        dsimp only [supervisorNext, supervisorInv]
        refine ⟨hUninit, hPub, hUac, hFlight, hReply, ?_, hPoll, hStopSent, hPre, hStop⟩
        intro hR
        rcases hClose hR with ⟨_, hF0, hFl, hQ0⟩
        exact ⟨rfl, hF0, hFl, hQ0⟩
    | drainLaneBOne =>
        dsimp only [supervisorNext, supervisorInv]
        refine ⟨hUninit, hPub, hUac, hFlight, hReply, ?_, hPoll, hStopSent, hPre, hStop⟩
        intro hR
        rcases hClose hR with ⟨hC, hF0, hFl, hQ0⟩
        exact ⟨hC, hF0, hFl, by omega⟩
    | completeLaneBFlush =>
        dsimp only [supervisorNext, supervisorInv]
        rcases hAuth with ⟨hC, hF0, hQ0⟩
        exact ⟨hUninit, hPub, hUac, hFlight, hReply, fun _ => ⟨hC, hF0, rfl, hQ0⟩, hPoll, hStopSent, hPre, hStop⟩
    | closeResources =>
        dsimp only [supervisorNext, supervisorInv]
        exact ⟨hUninit, hPub, hUac, hFlight, hReply, fun _ => hAuth, hPoll, hStopSent, hPre, hStop⟩
    | sendGossipProposal =>
        dsimp only [supervisorNext, supervisorInv]
        cases hS : s.gossipSentinelSent
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hNotStopped : s.gossipStopped = false := by
            cases hSt : s.gossipStopped
            · rfl
            · have := hStopSent hSt; rw [hS] at this; cases this
          exact ⟨hUninit, hPub, hUac, hFlight, hReply, hClose, hPoll,
            by simp [hNotStopped], by omega, by simp [hNotStopped]⟩
        · simp only [↓reduceIte]
          exact ⟨hUninit, hPub, hUac, hFlight, hReply, hClose, hPoll, hStopSent, hPre, hStop⟩
    | sendGossipStopSentinel =>
        exact ⟨hUninit, hPub, hUac, hFlight, hReply, hClose, hPoll, fun _ => rfl, hPre, hStop⟩
    | gossipIngestPreStop =>
        dsimp only [supervisorNext, supervisorInv]
        rcases hAuth with ⟨hNotStop, hPendPos⟩
        refine ⟨hUninit, hPub, hUac, hFlight, hReply, hClose, hPoll, hStopSent, by omega, ?_⟩
        intro hT; rw [hNotStop] at hT; cases hT
    | gossipConsumeSentinel =>
        dsimp only [supervisorNext, supervisorInv]
        rcases hAuth with ⟨_, hSent, hPend0⟩
        exact ⟨hUninit, hPub, hUac, hFlight, hReply, hClose, hPoll, fun _ => hSent, hPre,
          fun _ => ⟨hPend0, by omega⟩⟩

theorem actorSupervisor_unbounded_trace_sound
    {s0 s1 : ActorSupervisorState} {tr : List ActorSupervisorEffect}
    (hInit : actorSupervisorProtocol.inv s0)
    (hTr : AuthorizedTrace actorSupervisorProtocol.toEffectSystem s0 tr s1) :
    supervisorInv s1 :=
  actorSupervisorProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "supPublished", "coordAwake", "coordSawUninit", "supClosed", "poolInFlight",
    "laneBQueued", "laneBFlushed", "resourcesClosed", "useAfterCloseCount",
    "reqState", "replyCount", "gossipQueue", "gossipSentinelSent", "gossipStopped",
    "gossipIngested", "gossipPreStopProposals", "gossipPollWakeups", "nextProposalId" ]

private def faultUninitCoordinatorWake : QntAction :=
  { name := "faultUninitCoordinatorWake"
    guards := [.not (v "supPublished")]
    updates :=
      [ ("coordAwake", QntExpr.union (v "coordAwake") (.setLit [.int 1])),
        ("coordSawUninit", .bool true) ]
    includeInStep := false }

private def faultPrematureResourceTeardown : QntAction :=
  { name := "faultPrematureResourceTeardown"
    guards := [QntExpr.gt (v "poolInFlight") (.int 0)]
    updates := [("resourcesClosed", .bool true)]
    includeInStep := false }

private def faultUseAfterCloseTurn : QntAction :=
  { name := "faultUseAfterCloseTurn"
    guards := [v "resourcesClosed"]
    updates := [("useAfterCloseCount", .add (v "useAfterCloseCount") (.int 1))]
    includeInStep := false }

private def faultDoubleReplyAccounting : QntAction :=
  { name := "faultDoubleReplyAccounting"
    guards := []
    updates := [("replyCount", QntExpr.set (v "replyCount") (.int 1) (.int 2))]
    includeInStep := false }

private def faultGossipPollWakeupLeak : QntAction :=
  { name := "faultGossipPollWakeupLeak"
    guards := []
    updates := [("gossipPollWakeups", .add (v "gossipPollWakeups") (.int 1))]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultUninitCoordinatorWake,
          faultPrematureResourceTeardown,
          faultUseAfterCloseTurn,
          faultDoubleReplyAccounting,
          faultGossipPollWakeupLeak ],
      QntSpec.addRuns
        [ { name := "actorSupervisorFullDrainAndGossipTest"
            steps :=
              [ .call "publishSupervisorHandle" [],
                .call "wakeCoordinatorShard" [.int 1],
                .call "sendGossipProposal" [],
                .call "submitTurn" [.int 1],
                .call "workerStartTurn" [.int 1],
                .call "workerFinishTurnNormal" [.int 1],
                .call "initiateSupervisorStop" [],
                .call "submitTurn" [.int 2],
                .call "sendGossipStopSentinel" [],
                .call "gossipActorTakeOne" [],
                .call "gossipActorTakeOne" [],
                .call "drainLaneBOne" [],
                .call "completeLaneBFlush" [],
                .call "closeSupervisorResources" [],
                .expect (.conj
                  [ v "invAllSafe",
                    v "resourcesClosed",
                    v "gossipStopped",
                    .eq (v "gossipPollWakeups") (.int 0) ]) ] },
          { name := "faultUninitCoordinatorWakeRefutedTest"
            steps :=
              [ .call "faultUninitCoordinatorWake" [],
                .expect (.not (v "invAllSafe")) ] },
          { name := "faultPrematureResourceTeardownRefutedTest"
            steps :=
              [ .call "publishSupervisorHandle" [],
                .call "wakeCoordinatorShard" [.int 1],
                .call "submitTurn" [.int 1],
                .call "faultPrematureResourceTeardown" [],
                .expect (.not (v "invAllSafe")) ] },
          { name := "faultUseAfterCloseTurnRefutedTest"
            steps :=
              [ .call "publishSupervisorHandle" [],
                .call "initiateSupervisorStop" [],
                .call "completeLaneBFlush" [],
                .call "closeSupervisorResources" [],
                .call "faultUseAfterCloseTurn" [],
                .expect (.not (v "invAllSafe")) ] },
          { name := "faultDoubleReplyAccountingRefutedTest"
            steps :=
              [ .call "faultDoubleReplyAccounting" [],
                .expect (.not (v "invAllSafe")) ] },
          { name := "faultGossipPollWakeupLeakRefutedTest"
            steps :=
              [ .call "faultGossipPollWakeupLeak" [],
                .expect (.not (v "invAllSafe")) ] } ] ]
    (QntSpec.inheritFromFile
      "actor_serving_supervisor_adversarial"
      "./actor_serving_supervisor_spec"
      "actor_serving_supervisor_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_serving_supervisor_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorServingSupervisorSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Serving Supervisor."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorServingSupervisor
