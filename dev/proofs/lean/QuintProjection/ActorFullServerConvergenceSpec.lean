import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Actor Full
Server Convergence Protocol (`dev/proofs/quint/actor_full_server_convergence_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorFullServerConvergence_unbounded_trace_sound` proves across arbitrary
   `Nat` concurrent config-actor CAS racers, HTTP connections, wavefront
   burst-drain submissions, and ping-pong prefetch layers that:
   - zero post-close rogue clients ever enter,
   - gateway stopped state guarantees closed listener, stopped accept loop,
     closed pool, `poolInFlight = 0`, and `liveConfigActors = 0`,
   - while non-stopped, `liveConfigActors = configPublished + configPendingRacers`
     (hence quiescent config actor count equals `configPublished ≤ 1`),
   - wavefront exact item conservation holds
     (`wfFlushedTotal + wfStagedLen + wfInboxLen = wfSubmittedAccepted`), with
     zero post-close admissions, zero completion mixups, and zero residual
     items or pending completions once stopped, and
   - ping-pong completion producer-consumer incurs zero deadlocks and zero
     leaked producers (`ppCleaned → ¬ppProducerAlive`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_full_server_convergence_spec.qnt` directly by path
   with automatic framing over all 24 state variables and injects 6 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorFullServerConvergence

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure FullServerState where
  gwStopped : Bool
  listenerOpen : Bool
  acceptAlive : Bool
  poolClosed : Bool
  poolInFlight : Nat
  postCloseRogueClients : Nat
  configPublished : Nat
  liveConfigActors : Nat
  configPendingRacers : Nat
  wfAlive : Bool
  wfClosed : Bool
  wfInboxLen : Nat
  wfStagedLen : Nat
  wfFlushedTotal : Nat
  wfSubmittedAccepted : Nat
  wfPostCloseAccepted : Nat
  wfPendingComps : Nat
  wfCompMixup : Nat
  ppCleaned : Bool
  ppProducerAlive : Bool
  ppConsumerDeadlocked : Bool
  ppProducerLeaked : Bool

inductive FullServerEffect where
  | gwStart
  | gwConfigStartBegin
  | gwConfigStartCasResolve
  | gwAcceptDispatch
  | gwClientFinish
  | gwStopCloseListener
  | gwStopJoinAccept
  | gwStopDrainPoolAndConfig
  | wfSubmit
  | wfBurstDrain (take : Nat)
  | wfRequestFlush
  | wfCompleteFlush
  | wfRequestStop
  | wfCompleteStop
  | ppStart
  | ppFinallyStopAndJoin

def fullServerInv (s : FullServerState) : Prop :=
  s.postCloseRogueClients = 0 ∧
  s.configPublished ≤ 1 ∧
  (s.gwStopped = true →
    s.listenerOpen = false ∧ s.acceptAlive = false ∧
    s.poolClosed = true ∧ s.poolInFlight = 0 ∧ s.liveConfigActors = 0) ∧
  (s.gwStopped = false →
    s.liveConfigActors = s.configPublished + s.configPendingRacers) ∧
  s.wfFlushedTotal + s.wfStagedLen + s.wfInboxLen = s.wfSubmittedAccepted ∧
  s.wfPostCloseAccepted = 0 ∧
  s.wfCompMixup = 0 ∧
  (s.wfAlive = false → s.wfInboxLen = 0 ∧ s.wfStagedLen = 0 ∧ s.wfPendingComps = 0) ∧
  s.ppConsumerDeadlocked = false ∧
  s.ppProducerLeaked = false ∧
  (s.ppCleaned = true → s.ppProducerAlive = false)

def fullServerAuth (s : FullServerState) : FullServerEffect → Prop
  | .gwStart => s.gwStopped = false ∧ s.listenerOpen = false
  | .gwConfigStartBegin => s.gwStopped = false
  | .gwConfigStartCasResolve => s.gwStopped = false ∧ s.configPendingRacers > 0
  | .gwAcceptDispatch => s.acceptAlive = true ∧ s.gwStopped = false
  | .gwClientFinish => s.poolInFlight > 0
  | .gwStopCloseListener => s.gwStopped = false ∧ s.listenerOpen = true
  | .gwStopJoinAccept => s.gwStopped = false ∧ s.listenerOpen = false
  | .gwStopDrainPoolAndConfig =>
      s.gwStopped = false ∧ s.listenerOpen = false ∧ s.acceptAlive = false ∧
      s.poolClosed = true ∧ s.poolInFlight = 0 ∧ s.configPendingRacers = 0
  | .wfSubmit => s.wfAlive = true
  | .wfBurstDrain take => s.wfAlive = true ∧ take ≤ s.wfInboxLen
  | .wfRequestFlush => s.wfAlive = true ∧ s.wfClosed = false
  | .wfCompleteFlush => s.wfAlive = true ∧ s.wfPendingComps > 0
  | .wfRequestStop => s.wfAlive = true
  | .wfCompleteStop => s.wfAlive = true ∧ s.wfClosed = true
  | .ppStart => s.ppCleaned = false
  | .ppFinallyStopAndJoin => True

def fullServerNext (s : FullServerState) : FullServerEffect → FullServerState
  | .gwStart =>
      if s.configPublished == 0 then
        { s with
            listenerOpen := true
            acceptAlive := true
            poolClosed := false
            configPublished := 1
            liveConfigActors := s.liveConfigActors + 1 }
      else
        { s with
            listenerOpen := true
            acceptAlive := true
            poolClosed := false }
  | .gwConfigStartBegin =>
      { s with
          configPendingRacers := s.configPendingRacers + 1
          liveConfigActors := s.liveConfigActors + 1 }
  | .gwConfigStartCasResolve =>
      if s.configPublished == 0 then
        { s with
            configPendingRacers := s.configPendingRacers - 1
            configPublished := 1 }
      else
        { s with
            configPendingRacers := s.configPendingRacers - 1
            liveConfigActors := s.liveConfigActors - 1 }
  | .gwAcceptDispatch =>
      if s.poolClosed then s
      else { s with poolInFlight := s.poolInFlight + 1 }
  | .gwClientFinish =>
      { s with poolInFlight := s.poolInFlight - 1 }
  | .gwStopCloseListener =>
      { s with listenerOpen := false }
  | .gwStopJoinAccept =>
      { s with acceptAlive := false, poolClosed := true }
  | .gwStopDrainPoolAndConfig =>
      { s with
          gwStopped := true
          configPublished := 0
          liveConfigActors := 0 }
  | .wfSubmit =>
      if s.wfClosed then s
      else
        { s with
            wfInboxLen := s.wfInboxLen + 1
            wfSubmittedAccepted := s.wfSubmittedAccepted + 1 }
  | .wfBurstDrain take =>
      { s with
          wfInboxLen := s.wfInboxLen - take
          wfStagedLen := s.wfStagedLen + take }
  | .wfRequestFlush =>
      { s with wfPendingComps := s.wfPendingComps + 1 }
  | .wfCompleteFlush =>
      { s with
          wfFlushedTotal := s.wfFlushedTotal + s.wfStagedLen + s.wfInboxLen
          wfInboxLen := 0
          wfStagedLen := 0
          wfPendingComps := s.wfPendingComps - 1 }
  | .wfRequestStop =>
      if s.wfClosed then s
      else { s with wfClosed := true, wfPendingComps := s.wfPendingComps + 1 }
  | .wfCompleteStop =>
      { s with
          wfFlushedTotal := s.wfFlushedTotal + s.wfStagedLen + s.wfInboxLen
          wfInboxLen := 0
          wfStagedLen := 0
          wfAlive := false
          wfPendingComps := 0 }
  | .ppStart =>
      { s with ppProducerAlive := true }
  | .ppFinallyStopAndJoin =>
      { s with ppCleaned := true, ppProducerAlive := false }

def fullServerInitState : FullServerState where
  gwStopped := false
  listenerOpen := false
  acceptAlive := false
  poolClosed := false
  poolInFlight := 0
  postCloseRogueClients := 0
  configPublished := 0
  liveConfigActors := 0
  configPendingRacers := 0
  wfAlive := true
  wfClosed := false
  wfInboxLen := 0
  wfStagedLen := 0
  wfFlushedTotal := 0
  wfSubmittedAccepted := 0
  wfPostCloseAccepted := 0
  wfPendingComps := 0
  wfCompMixup := 0
  ppCleaned := false
  ppProducerAlive := false
  ppConsumerDeadlocked := false
  ppProducerLeaked := false

theorem fullServerInit_valid : fullServerInv fullServerInitState := by
  refine ⟨rfl, Nat.zero_le 1, (fun h => by cases h), fun _ => rfl, rfl, rfl, rfl,
    (fun h => by cases h), rfl, rfl, (fun h => by cases h)⟩

@[instance_reducible]
def actorFullServerConvergenceProtocol :
    Protocol FullServerState FullServerEffect where
  inv := fullServerInv
  authorized := fullServerAuth
  transition := fun s e s' => s' = fullServerNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
      hWfDead, hNoDl, hNoLeak, hPpClean⟩
    cases e with
    | gwStart =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hNotStop, _⟩
        have hLiveEq := hLiveCfg hNotStop
        by_cases h0 : (s.configPublished == 0) = true
        · have hPub0 : s.configPublished = 0 := beq_iff_eq.mp h0
          simp only [h0, ↓reduceIte]
          exact ⟨hRogue, Nat.le_refl 1, (fun h => by rw [hNotStop] at h; cases h),
            (fun _ => by omega), hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
        · simp only [h0, Bool.false_eq_true, ↓reduceIte]
          exact ⟨hRogue, hCfgLe, (fun h => by rw [hNotStop] at h; cases h),
            (fun _ => hLiveEq), hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwConfigStartBegin =>
        dsimp only [fullServerNext, fullServerInv]
        dsimp only [fullServerAuth] at hAuth
        have hLiveEq := hLiveCfg hAuth
        exact ⟨hRogue, hCfgLe, (fun h => by rw [hAuth] at h; cases h),
          (fun _ => by omega), hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwConfigStartCasResolve =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hNotStop, hPendPos⟩
        have hLiveEq := hLiveCfg hNotStop
        by_cases h0 : (s.configPublished == 0) = true
        · have hPub0 : s.configPublished = 0 := beq_iff_eq.mp h0
          simp only [h0, ↓reduceIte]
          exact ⟨hRogue, Nat.le_refl 1, (fun h => by rw [hNotStop] at h; cases h),
            (fun _ => by omega), hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
        · simp only [h0, Bool.false_eq_true, ↓reduceIte]
          exact ⟨hRogue, hCfgLe, (fun h => by rw [hNotStop] at h; cases h),
            (fun _ => by omega), hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwAcceptDispatch =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨_, hNotStop⟩
        cases s.poolClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact ⟨hRogue, hCfgLe, (fun h => by rw [hNotStop] at h; cases h),
            hLiveCfg, hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
        · simp only [↓reduceIte]
          exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
            hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwClientFinish =>
        dsimp only [fullServerNext, fullServerInv]
        dsimp only [fullServerAuth] at hAuth
        have hNotStop : s.gwStopped = false := by
          cases hG : s.gwStopped
          · rfl
          · have := (hStop hG).2.2.2.1; omega
        exact ⟨hRogue, hCfgLe, (fun h => by rw [hNotStop] at h; cases h),
          hLiveCfg, hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwStopCloseListener =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hNotStop, _⟩
        exact ⟨hRogue, hCfgLe, (fun h => by rw [hNotStop] at h; cases h),
          hLiveCfg, hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwStopJoinAccept =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hNotStop, _⟩
        exact ⟨hRogue, hCfgLe, (fun h => by rw [hNotStop] at h; cases h),
          hLiveCfg, hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | gwStopDrainPoolAndConfig =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨_, hLis, hAcc, hPool, hIn0, _⟩
        exact ⟨hRogue, Nat.zero_le 1,
          fun _ => ⟨hLis, hAcc, hPool, hIn0, rfl⟩,
          (fun h => by cases h), hCons, hPostCl, hMix, hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | wfSubmit =>
        dsimp only [fullServerNext, fullServerInv]
        dsimp only [fullServerAuth] at hAuth
        cases s.wfClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, (by omega), hPostCl, hMix,
            (fun h => by rw [hAuth] at h; cases h), hNoDl, hNoLeak, hPpClean⟩
        · simp only [↓reduceIte]
          exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
            hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | wfBurstDrain take =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hAlive, hTakeLe⟩
        exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, (by omega), hPostCl, hMix,
          (fun h => by rw [hAlive] at h; cases h), hNoDl, hNoLeak, hPpClean⟩
    | wfRequestFlush =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hAlive, _⟩
        exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
          (fun h => by rw [hAlive] at h; cases h), hNoDl, hNoLeak, hPpClean⟩
    | wfCompleteFlush =>
        dsimp only [fullServerNext, fullServerInv]
        rcases hAuth with ⟨hAlive, _⟩
        exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, (by omega), hPostCl, hMix,
          (fun h => by rw [hAlive] at h; cases h), hNoDl, hNoLeak, hPpClean⟩
    | wfRequestStop =>
        dsimp only [fullServerNext, fullServerInv]
        dsimp only [fullServerAuth] at hAuth
        cases s.wfClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
            (fun h => by rw [hAuth] at h; cases h), hNoDl, hNoLeak, hPpClean⟩
        · simp only [↓reduceIte]
          exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
            hWfDead, hNoDl, hNoLeak, hPpClean⟩
    | wfCompleteStop =>
        dsimp only [fullServerNext, fullServerInv]
        exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, (by omega), hPostCl, hMix,
          fun _ => ⟨rfl, rfl, rfl⟩, hNoDl, hNoLeak, hPpClean⟩
    | ppStart =>
        dsimp only [fullServerNext, fullServerInv]
        dsimp only [fullServerAuth] at hAuth
        exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
          hWfDead, hNoDl, hNoLeak, (fun h => by rw [hAuth] at h; cases h)⟩
    | ppFinallyStopAndJoin =>
        dsimp only [fullServerNext, fullServerInv]
        exact ⟨hRogue, hCfgLe, hStop, hLiveCfg, hCons, hPostCl, hMix,
          hWfDead, hNoDl, hNoLeak, fun _ => rfl⟩

theorem actorFullServerConvergence_unbounded_trace_sound
    {s0 s1 : FullServerState} {tr : List FullServerEffect}
    (hInit : actorFullServerConvergenceProtocol.inv s0)
    (hTr : AuthorizedTrace actorFullServerConvergenceProtocol.toEffectSystem s0 tr s1) :
    fullServerInv s1 :=
  actorFullServerConvergenceProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "gwPhase", "listenerOpen", "acceptAlive", "poolState", "poolInFlight",
    "postCloseRogueClients", "configPublished", "liveConfigActors",
    "configStartPending", "wfAlive", "wfClosed", "wfInboxLen", "wfStagedLen",
    "wfFlushedTotal", "wfSubmittedAccepted", "wfPostCloseAccepted",
    "wfCompState", "wfCompMixup", "ppState", "ppProducerAlive", "ppLayer",
    "ppCompState", "ppConsumerDeadlocked", "ppProducerLeaked" ]

private def faultPostCloseRogueClient : QntAction :=
  { name := "faultPostCloseRogueClient"
    guards := []
    updates := [("postCloseRogueClients", .add (v "postCloseRogueClients") (.int 1))]
    includeInStep := false }

private def faultGatewayStoppedWithInFlight : QntAction :=
  { name := "faultGatewayStoppedWithInFlight"
    guards := [.gt (v "poolInFlight") (.int 0)]
    updates := [("gwPhase", .str "stopped")]
    includeInStep := false }

private def faultLeakedDuplicateConfigActor : QntAction :=
  { name := "faultLeakedDuplicateConfigActor"
    guards := [.eq (v "configPublished") (.int 1)]
    updates := [("liveConfigActors", .int 2)]
    includeInStep := false }

private def faultWavefrontDroppedItem : QntAction :=
  { name := "faultWavefrontDroppedItem"
    guards := [.gt (v "wfInboxLen") (.int 0)]
    updates := [("wfInboxLen", .sub (v "wfInboxLen") (.int 1))]
    includeInStep := false }

private def faultWavefrontExitWithPendingCompletion : QntAction :=
  { name := "faultWavefrontExitWithPendingCompletion"
    guards := [.eq (.get (v "wfCompState") (.int 0)) (.str "pending_flush")]
    updates := [("wfAlive", .bool false)]
    includeInStep := false }

private def faultPingPongCleanedProducerLeak : QntAction :=
  { name := "faultPingPongCleanedProducerLeak"
    guards := [v "ppProducerAlive"]
    updates := [("ppState", .str "cleaned")]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultPostCloseRogueClient,
          faultGatewayStoppedWithInFlight,
          faultLeakedDuplicateConfigActor,
          faultWavefrontDroppedItem,
          faultWavefrontExitWithPendingCompletion,
          faultPingPongCleanedProducerLeak ],
      QntSpec.addRuns
        [ { name := "actorFullServerThreeRaceConvergenceTest"
            steps :=
              [ .call "gwConfigStartBegin" [.int 0],
                .call "gwConfigStartBegin" [.int 1],
                .call "gwConfigStartCasResolve" [.int 1],
                .call "gwConfigStartCasResolve" [.int 0],
                .call "gwStart" [],
                .call "gwAcceptDispatch" [],
                .call "gwStopStepCloseListener" [],
                .call "gwStopStepJoinAccept" [],
                .call "gwClientFinish" [],
                .call "gwStopStepDrainPoolAndConfig" [],
                .call "wfSubmit" [],
                .call "wfSubmit" [],
                .call "wfBurstDrain" [],
                .call "wfRequestFlush" [.int 0],
                .call "wfRequestStop" [.int 1],
                .call "wfSubmit" [],
                .call "wfCompleteStop" [],
                .call "ppStart" [],
                .call "ppSendPrefetch" [],
                .call "ppProducerPostErr" [],
                .call "ppConsumerWaitCompletion" [],
                .call "ppFinallyStopAndJoin" [],
                .expect (.conj
                  [ v "allInvariants",
                    .eq (v "gwPhase") (.str "stopped"),
                    .not (v "wfAlive"),
                    .eq (v "wfFlushedTotal") (.int 2),
                    .eq (v "ppState") (.str "cleaned"),
                    .not (v "ppProducerAlive") ]) ] },
          { name := "faultPostCloseRogueClientRefutedTest"
            steps :=
              [ .call "faultPostCloseRogueClient" [],
                .expect (.not (v "allInvariants")) ] },
          { name := "faultGatewayStoppedWithInFlightRefutedTest"
            steps :=
              [ .call "gwStart" [],
                .call "gwAcceptDispatch" [],
                .call "faultGatewayStoppedWithInFlight" [],
                .expect (.not (v "allInvariants")) ] },
          { name := "faultLeakedDuplicateConfigActorRefutedTest"
            steps :=
              [ .call "gwStart" [],
                .call "faultLeakedDuplicateConfigActor" [],
                .expect (.not (v "allInvariants")) ] },
          { name := "faultWavefrontDroppedItemRefutedTest"
            steps :=
              [ .call "wfSubmit" [],
                .call "faultWavefrontDroppedItem" [],
                .expect (.not (v "allInvariants")) ] },
          { name := "faultWavefrontExitWithPendingCompletionRefutedTest"
            steps :=
              [ .call "wfRequestFlush" [.int 0],
                .call "faultWavefrontExitWithPendingCompletion" [],
                .expect (.not (v "allInvariants")) ] },
          { name := "faultPingPongCleanedProducerLeakRefutedTest"
            steps :=
              [ .call "ppStart" [],
                .call "faultPingPongCleanedProducerLeak" [],
                .expect (.not (v "allInvariants")) ] } ] ]
    (QntSpec.inheritFromFile
      "actor_full_server_convergence_adversarial"
      "./actor_full_server_convergence_spec"
      "actor_full_server_convergence_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_full_server_convergence_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorFullServerConvergenceSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Full Server Convergence."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorFullServerConvergence
