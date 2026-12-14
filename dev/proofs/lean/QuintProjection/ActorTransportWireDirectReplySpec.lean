import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Actor Transport
Wire Direct-Reply & Dial Nursery Protocol
(`dev/proofs/quint/actor_transport_wire_direct_reply_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorTransportWireDirectReply_unbounded_trace_sound` proves across arbitrary
   `Nat` concurrent RPC waiters, disconnect hooks, and parallel dial lanes that:
   - exact-once wire direct-reply claiming conserves `waiterLive + claimedRpcs = totalRpcs`
     with zero duplicate callback fires (`duplicateCallbackFires = 0`),
   - zero post-close disconnect hook executions occur (`postCloseHookExecs = 0`)
     and `hooksCompleted + disconnectInFlight = hooksAdmitted`,
   - `hostCloseComplete → disconnectInFlight = 0 ∧ hooksCompleted = hooksAdmitted`, and
   - nursery rollback clears every active dial actor, open dial network, and
     open dial channel with zero leaks.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_transport_wire_direct_reply_spec.qnt` directly by
   path with automatic framing over all 18 state variables and injects 5
   surgical red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorTransportWireDirectReply

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure TransportWireState where
  totalRpcs : Nat
  waiterLive : Nat
  claimedRpcs : Nat
  duplicateCallbackFires : Nat
  hostClosedFlag : Bool
  disconnectPoolClosed : Bool
  disconnectInFlight : Nat
  hostCloseComplete : Bool
  postCloseHookExecs : Nat
  hooksAdmitted : Nat
  hooksCompleted : Nat
  nurseryFailed : Bool
  nurseryRolledBack : Bool
  activeDialActors : Nat
  openDialNetworks : Nat
  openDialChannels : Nat

inductive TransportWireEffect where
  | claimRpcOnce
  | submitDisconnectHook
  | executeDisconnectHook
  | hostBeginClose
  | hostFinishCloseAfterDrain
  | dialOpenNetwork
  | dialInstallChannel
  | dialSiblingFail
  | nurseryRollbackAll

def transportWireInv (s : TransportWireState) : Prop :=
  s.duplicateCallbackFires = 0 ∧
  s.waiterLive + s.claimedRpcs = s.totalRpcs ∧
  s.postCloseHookExecs = 0 ∧
  s.hooksCompleted + s.disconnectInFlight = s.hooksAdmitted ∧
  (s.hostCloseComplete = true →
    s.hostClosedFlag = true ∧ s.disconnectPoolClosed = true ∧
    s.disconnectInFlight = 0 ∧ s.hooksCompleted = s.hooksAdmitted) ∧
  (s.nurseryRolledBack = true →
    s.activeDialActors = 0 ∧ s.openDialNetworks = 0 ∧ s.openDialChannels = 0)

def transportWireAuth (s : TransportWireState) : TransportWireEffect → Prop
  | .claimRpcOnce => s.waiterLive > 0
  | .submitDisconnectHook => s.hostClosedFlag = false ∧ s.disconnectPoolClosed = false ∧ s.hostCloseComplete = false
  | .executeDisconnectHook => s.disconnectInFlight > 0 ∧ s.hostCloseComplete = false
  | .hostBeginClose => s.hostClosedFlag = false
  | .hostFinishCloseAfterDrain =>
      s.hostClosedFlag = true ∧ s.disconnectPoolClosed = true ∧ s.disconnectInFlight = 0
  | .dialOpenNetwork => s.nurseryFailed = false ∧ s.nurseryRolledBack = false ∧ s.activeDialActors > 0
  | .dialInstallChannel => s.nurseryFailed = false ∧ s.nurseryRolledBack = false ∧ s.openDialNetworks > 0
  | .dialSiblingFail => s.nurseryRolledBack = false
  | .nurseryRollbackAll => s.nurseryFailed = true

def transportWireNext (s : TransportWireState) : TransportWireEffect → TransportWireState
  | .claimRpcOnce =>
      { s with waiterLive := s.waiterLive - 1, claimedRpcs := s.claimedRpcs + 1 }
  | .submitDisconnectHook =>
      { s with disconnectInFlight := s.disconnectInFlight + 1, hooksAdmitted := s.hooksAdmitted + 1 }
  | .executeDisconnectHook =>
      { s with disconnectInFlight := s.disconnectInFlight - 1, hooksCompleted := s.hooksCompleted + 1 }
  | .hostBeginClose =>
      { s with hostClosedFlag := true, disconnectPoolClosed := true }
  | .hostFinishCloseAfterDrain =>
      { s with hostCloseComplete := true }
  | .dialOpenNetwork =>
      { s with openDialNetworks := s.openDialNetworks + 1 }
  | .dialInstallChannel =>
      { s with openDialChannels := s.openDialChannels + 1 }
  | .dialSiblingFail =>
      { s with nurseryFailed := true }
  | .nurseryRollbackAll =>
      { s with
        nurseryRolledBack := true
        activeDialActors := 0
        openDialNetworks := 0
        openDialChannels := 0 }

@[instance_reducible]
def transportWireProtocol : Protocol TransportWireState TransportWireEffect where
  inv := transportWireInv
  authorized := transportWireAuth
  transition := fun s e s' => s' = transportWireNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hDup, hRpc, hPch, hHooks, hClose, hNurs⟩
    cases e with
    | claimRpcOnce =>
        dsimp only [transportWireAuth] at hAuth
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, (by omega), hPch, hHooks, hClose, hNurs⟩
    | submitDisconnectHook =>
        rcases hAuth with ⟨_, _, hNotDone⟩
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, (by omega), (fun h => by rw [hNotDone] at h; cases h), hNurs⟩
    | executeDisconnectHook =>
        rcases hAuth with ⟨hInF, hNotDone⟩
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, (by omega), (fun h => by rw [hNotDone] at h; cases h), hNurs⟩
    | hostBeginClose =>
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, hHooks,
          (fun h => ⟨rfl, rfl, (hClose h).2.2.1, (hClose h).2.2.2⟩), hNurs⟩
    | hostFinishCloseAfterDrain =>
        rcases hAuth with ⟨hCf, hPc, hIf0⟩
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, hHooks, (fun _ => ⟨hCf, hPc, hIf0, by omega⟩), hNurs⟩
    | dialOpenNetwork =>
        rcases hAuth with ⟨_, hNotRb, _⟩
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, hHooks, hClose, (fun h => by rw [hNotRb] at h; cases h)⟩
    | dialInstallChannel =>
        rcases hAuth with ⟨_, hNotRb, _⟩
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, hHooks, hClose, (fun h => by rw [hNotRb] at h; cases h)⟩
    | dialSiblingFail =>
        exact ⟨hDup, hRpc, hPch, hHooks, hClose, hNurs⟩
    | nurseryRollbackAll =>
        unfold transportWireInv
        dsimp only [transportWireNext]
        exact ⟨hDup, hRpc, hPch, hHooks, hClose, (fun _ => ⟨rfl, rfl, rfl⟩)⟩

def initTransportWireState (totalRpcs dialLanes : Nat) : TransportWireState :=
  { totalRpcs := totalRpcs
    waiterLive := totalRpcs
    claimedRpcs := 0
    duplicateCallbackFires := 0
    hostClosedFlag := false
    disconnectPoolClosed := false
    disconnectInFlight := 0
    hostCloseComplete := false
    postCloseHookExecs := 0
    hooksAdmitted := 0
    hooksCompleted := 0
    nurseryFailed := false
    nurseryRolledBack := false
    activeDialActors := dialLanes
    openDialNetworks := 0
    openDialChannels := 0 }

theorem initTransportWireState_inv (totalRpcs dialLanes : Nat) :
    transportWireInv (initTransportWireState totalRpcs dialLanes) := by
  dsimp only [transportWireInv, initTransportWireState]
  exact ⟨rfl, (by omega), rfl, rfl, (fun h => by cases h), (fun h => by cases h)⟩

theorem actorTransportWireDirectReply_unbounded_trace_sound
    {totalRpcs dialLanes : Nat} {s1 : TransportWireState} {tr : List TransportWireEffect}
    (hTr : AuthorizedTrace transportWireProtocol.toEffectSystem
      (initTransportWireState totalRpcs dialLanes) tr s1) :
    transportWireInv s1 :=
  transportWireProtocol.trace_sound (initTransportWireState_inv totalRpcs dialLanes) hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  ["rpcRegistered", "rpcClaimed", "rpcInTable", "rpcCallbackFires", "waiterLive",
   "hostClosedFlag", "disconnectPoolClosed", "disconnectInFlight", "hostCloseComplete",
   "postCloseHookExecs", "hooksAdmitted", "hooksCompleted",
   "laneState", "nurseryFailed", "nurseryRolledBack",
   "activeDialActors", "openDialNetworks", "openDialChannels"]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refuteDoubleDirectReplyCallbackTest",
            steps :=
              [ .call "rxInboundReply" [.int 0],
                .call "faultDoubleDirectReplyCallback" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "refuteWaiterLiveCountDriftTest",
            steps :=
              [ .call "rxInboundReply" [.int 0],
                .call "faultWaiterLiveCountDrift" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "refutePostCloseDisconnectHookTest",
            steps :=
              [ .call "hostBeginClose" [],
                .call "hostFinishCloseAfterDrain" [],
                .call "faultPostCloseDisconnectHook" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "refuteFinishCloseBeforeHookDrainTest",
            steps :=
              [ .call "submitDisconnectHook" [],
                .call "hostBeginClose" [],
                .call "faultFinishCloseBeforeHookDrain" [],
                .expect (.not (v "safetyInv")) ] },
          { name := "refuteNurseryRollbackNetworkLeakTest",
            steps :=
              [ .call "dialOpenNetwork" [.int 0],
                .call "dialOpenNetwork" [.int 1],
                .call "dialSiblingFail" [.int 1],
                .call "faultNurseryRollbackNetworkLeak" [],
                .expect (.not (v "safetyInv")) ] } ],
      QntSpec.addActions
        [ { name := "faultDoubleDirectReplyCallback",
            guards := [(v "rpcClaimed").get (.int 0)],
            updates :=
              [ ("rpcCallbackFires",
                  (v "rpcCallbackFires").set (.int 0)
                    (((v "rpcCallbackFires").get (.int 0)).add (.int 1))) ],
            includeInStep := false },
          { name := "faultWaiterLiveCountDrift",
            guards := [(v "waiterLive").gt (.int 0)],
            updates := [("waiterLive", (v "waiterLive").add (.int 1))],
            includeInStep := false },
          { name := "faultPostCloseDisconnectHook",
            guards := [v "hostCloseComplete"],
            updates := [("postCloseHookExecs", (v "postCloseHookExecs").add (.int 1))],
            includeInStep := false },
          { name := "faultFinishCloseBeforeHookDrain",
            guards := [v "hostClosedFlag", (v "disconnectInFlight").gt (.int 0)],
            updates := [("hostCloseComplete", .bool true)],
            includeInStep := false },
          { name := "faultNurseryRollbackNetworkLeak",
            guards := [v "nurseryFailed", (v "openDialNetworks").gt (.int 0)],
            updates :=
              [ ("nurseryRolledBack", .bool true),
                ("activeDialActors", .int 0) ],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "actor_transport_wire_direct_reply_adversarial"
      "./actor_transport_wire_direct_reply_spec" "actor_transport_wire_direct_reply_spec" baseVars)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_transport_wire_direct_reply_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED by `LeanPoo.Quint` (`ActorTransportWireDirectReplySpec.lean`).\n" ++
    "// Zero-rewrite POO red-team overlay inheriting `actor_transport_wire_direct_reply_spec.qnt`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorTransportWireDirectReply
