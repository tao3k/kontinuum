import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Zero-Mutex
Actor Protocol Closure across Single-Flight Leader Election, Merkle-KV Zone
Retraction Recheck, Off-Heap Rekey Close Accounting, Peer Removal Hook
At-Most-Once, and Monotonic Cluster Epoch Synchronization
(`dev/proofs/quint/actor_protocol_zero_mutex_closure_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorZeroMutex_unbounded_trace_sound` proves across arbitrary `Nat` flights,
   rekey client opens/closes, and cluster epochs that:
   - at most 1 single-flight leader is active (`sfActiveLeaders ≤ 1`) and
     `sfActiveLeaders = 1 ↔ sfLiveOwner ≠ 0`, while dirty zones invalidate memo,
   - settled Merkle chain respects retraction (`mkvRegPhase = 3 ∧ mkvWaterMask ≠ 0 → mkvChainValidLen ≤ 2`),
   - off-heap client close accounting is exact (`¬ohDoubleClose`, `ohClientsClosed ≤ ohClientsOpened`,
     `ohClosed ∧ ohRekeyPhase ≠ 1 → ohClientsClosed = ohClientsOpened`, `ohClosed → ¬ohSnapOpen`),
   - peer removal hook fires at most once (`peerHookFires ≤ 1`, `peerPresent → peerHookFires = 0`), and
   - worker epoch never overshoots cluster epoch (`workerEpoch ≤ clusterEpoch`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_protocol_zero_mutex_closure_spec.qnt` directly by
   path with automatic framing over all 30 state variables and injects 5 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorZeroMutexClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure ActorZeroMutexState where
  sfLiveOwner : Nat
  sfActiveLeaders : Nat
  sfMemoValid : Bool
  sfDirtyMask : Nat
  mkvWaterMask : Nat
  mkvChainValidLen : Nat
  mkvRegPhase : Nat
  ohClosed : Bool
  ohSnapOpen : Bool
  ohRekeyPhase : Nat
  ohClientsOpened : Nat
  ohClientsClosed : Nat
  ohDoubleClose : Bool
  peerPresent : Bool
  peerHookFires : Nat
  clusterEpoch : Nat
  workerEpoch : Nat

inductive ActorZeroMutexEffect where
  | sfElectLeader (aid : Nat)
  | sfRetractZone
  | sfCompleteLeader (aid : Nat)
  | mkvRetractAndRecheck
  | ohRekeyDial
  | ohRekeyCommitCas
  | ohCloseSwap
  | peerTryRemove
  | clusterBumpEpoch
  | clusterSyncWorker (targetEp : Nat)

def zeroMutexInv (s : ActorZeroMutexState) : Prop :=
  s.sfActiveLeaders ≤ 1 ∧
  (s.sfActiveLeaders = 1 ↔ s.sfLiveOwner ≠ 0) ∧
  (s.sfDirtyMask ≠ 0 → s.sfMemoValid = false) ∧
  (s.mkvRegPhase = 3 ∧ s.mkvWaterMask ≠ 0 → s.mkvChainValidLen ≤ 2) ∧
  s.ohDoubleClose = false ∧
  s.ohClientsClosed ≤ s.ohClientsOpened ∧
  (s.ohSnapOpen = true → s.ohClosed = false) ∧
  s.ohClientsOpened = s.ohClientsClosed + (if s.ohSnapOpen then 1 else 0) + (if s.ohRekeyPhase = 1 then 1 else 0) ∧
  s.peerHookFires ≤ 1 ∧
  (s.peerPresent = true → s.peerHookFires = 0) ∧
  s.workerEpoch ≤ s.clusterEpoch

def zeroMutexAuth (s : ActorZeroMutexState) : ActorZeroMutexEffect → Prop
  | .sfElectLeader aid => aid ≠ 0 ∧ s.sfActiveLeaders = 0
  | .sfRetractZone => True
  | .sfCompleteLeader aid => s.sfActiveLeaders = 1 ∧ s.sfLiveOwner = aid
  | .mkvRetractAndRecheck => True
  | .ohRekeyDial => s.ohClosed = false ∧ s.ohRekeyPhase = 0
  | .ohRekeyCommitCas => s.ohRekeyPhase = 1
  | .ohCloseSwap => s.ohClosed = false
  | .peerTryRemove => True
  | .clusterBumpEpoch => True
  | .clusterSyncWorker targetEp => targetEp ≤ s.clusterEpoch

def zeroMutexNext (s : ActorZeroMutexState) :
    ActorZeroMutexEffect → ActorZeroMutexState
  | .sfElectLeader aid =>
      { s with sfLiveOwner := aid, sfActiveLeaders := 1 }
  | .sfRetractZone =>
      { s with sfDirtyMask := 1, sfMemoValid := false }
  | .sfCompleteLeader _ =>
      { s with
          sfLiveOwner := 0
          sfActiveLeaders := 0
          sfMemoValid := decide (s.sfDirtyMask = 0) }
  | .mkvRetractAndRecheck =>
      { s with mkvWaterMask := 1, mkvChainValidLen := 2, mkvRegPhase := 3 }
  | .ohRekeyDial =>
      { s with ohRekeyPhase := 1, ohClientsOpened := s.ohClientsOpened + 1 }
  | .ohRekeyCommitCas =>
      if s.ohClosed then
        -- Closed concurrently during dial: immediately close candidate client!
        { s with ohRekeyPhase := 2, ohClientsClosed := s.ohClientsClosed + 1 }
      else if s.ohSnapOpen then
        -- Swap candidate into snapshot and close previous snapshot client!
        { s with ohRekeyPhase := 2, ohClientsClosed := s.ohClientsClosed + 1 }
      else
        -- Install candidate as first open snapshot (still open, not closed yet)
        { s with ohRekeyPhase := 2, ohSnapOpen := true }
  | .ohCloseSwap =>
      if s.ohSnapOpen then
        { s with
            ohClosed := true
            ohSnapOpen := false
            ohClientsClosed := s.ohClientsClosed + 1 }
      else
        { s with ohClosed := true }
  | .peerTryRemove =>
      if s.peerPresent then
        { s with peerPresent := false, peerHookFires := s.peerHookFires + 1 }
      else s
  | .clusterBumpEpoch =>
      { s with clusterEpoch := s.clusterEpoch + 1 }
  | .clusterSyncWorker targetEp =>
      { s with workerEpoch := max s.workerEpoch targetEp }

@[instance_reducible] def actorZeroMutexProtocol :
    Protocol ActorZeroMutexState ActorZeroMutexEffect where
  inv := zeroMutexInv
  authorized := zeroMutexAuth
  transition s e s' := s' = zeroMutexNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
      hPeerLe, hPeerPres, hEp⟩
    cases e with
    | sfElectLeader aid =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        rcases hAuth with ⟨hAid, _⟩
        exact ⟨by omega, by simp [hAid], hSfDirty, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
          hPeerLe, hPeerPres, hEp⟩
    | sfRetractZone =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        exact ⟨hSfLe, hSfIff, fun _ => rfl, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
          hPeerLe, hPeerPres, hEp⟩
    | sfCompleteLeader aid =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        refine ⟨by omega, by simp, ?_, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
          hPeerLe, hPeerPres, hEp⟩
        intro hDirty
        simp [hDirty]
    | mkvRetractAndRecheck =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        exact ⟨hSfLe, hSfIff, hSfDirty, fun _ => by omega, hOhDbl, hOhLe, hOhSnap, hOhCons,
          hPeerLe, hPeerPres, hEp⟩
    | ohRekeyDial =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        rcases hAuth with ⟨_, hPh0⟩
        rw [hPh0] at hOhCons
        exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, by omega, hOhSnap,
          (by simp at hOhCons ⊢; omega), hPeerLe, hPeerPres, hEp⟩
    | ohRekeyCommitCas =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        dsimp only [zeroMutexAuth] at hAuth
        rw [hAuth] at hOhCons
        simp only [↓reduceIte] at hOhCons
        cases hC : s.ohClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          cases hSn : s.ohSnapOpen
          · simp only [hSn, Bool.false_eq_true, ↓reduceIte] at hOhCons ⊢
            exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, by omega, fun _ => trivial,
              (by simp; omega), hPeerLe, hPeerPres, hEp⟩
          · simp only [hSn, ↓reduceIte] at hOhCons ⊢
            exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, by omega, fun _ => trivial,
              (by simp; omega), hPeerLe, hPeerPres, hEp⟩
        · simp only [↓reduceIte]
          have hSnF : s.ohSnapOpen = false := by
            cases hS : s.ohSnapOpen
            · rfl
            · have := hOhSnap hS; rw [hC] at this; cases this
          simp only [hSnF, Bool.false_eq_true, ↓reduceIte] at hOhCons ⊢
          exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, by omega, by simp,
            (by simp; omega), hPeerLe, hPeerPres, hEp⟩
    | ohCloseSwap =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        cases hSn : s.ohSnapOpen
        · simp only [hSn, Bool.false_eq_true, ↓reduceIte] at hOhCons ⊢
          exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, hOhLe, by simp, hOhCons,
            hPeerLe, hPeerPres, hEp⟩
        · simp only [hSn, ↓reduceIte] at hOhCons
          simp only [↓reduceIte, Bool.false_eq_true]
          exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, by omega, by simp, by omega,
            hPeerLe, hPeerPres, hEp⟩
    | peerTryRemove =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        cases hP : s.peerPresent
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
            hPeerLe, (fun h => by rw [hP] at h; cases h), hEp⟩
        · simp only [↓reduceIte]
          have hF0 := hPeerPres hP
          exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
            by omega, by simp, hEp⟩
    | clusterBumpEpoch =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
          hPeerLe, hPeerPres, by omega⟩
    | clusterSyncWorker targetEp =>
        dsimp only [zeroMutexNext, zeroMutexInv]
        exact ⟨hSfLe, hSfIff, hSfDirty, hMkv, hOhDbl, hOhLe, hOhSnap, hOhCons,
          hPeerLe, hPeerPres, Nat.max_le.mpr ⟨hEp, hAuth⟩⟩

theorem actorZeroMutex_unbounded_trace_sound
    {s0 s1 : ActorZeroMutexState} {tr : List ActorZeroMutexEffect}
    (hInit : actorZeroMutexProtocol.inv s0)
    (hTr : AuthorizedTrace actorZeroMutexProtocol.toEffectSystem s0 tr s1) :
    zeroMutexInv s1 :=
  actorZeroMutexProtocol.trace_sound hInit hTr

/-- Corollary: once closed and no rekey dial is in flight, every opened off-heap
client has been closed with zero leaks. -/
theorem actorZeroMutex_closed_quiescent_zero_leak
    {s : ActorZeroMutexState} (hInv : zeroMutexInv s)
    (hClosed : s.ohClosed = true) (hNotDialing : s.ohRekeyPhase ≠ 1) :
    s.ohClientsClosed = s.ohClientsOpened := by
  rcases hInv with ⟨_, _, _, _, _, _, hOhSnap, hOhCons, _, _, _⟩
  have hSnF : s.ohSnapOpen = false := by
    cases hS : s.ohSnapOpen
    · rfl
    · have := hOhSnap hS; rw [hClosed] at this; cases this
  simp only [hSnF, Bool.false_eq_true, hNotDialing, ↓reduceIte] at hOhCons
  omega

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "sfActorState", "sfLiveOwner", "sfLivePoisoned", "sfActiveLeaders", "sfLeaderCount",
    "sfMemoValid", "sfMemoZoneMask", "sfDirtyMask",
    "mkvWaterMask", "mkvChainInstalled", "mkvChainValidLen", "mkvRegPhase", "mkvRegSnapMask",
    "ohClosed", "ohSnapOpen", "ohSnapEpoch", "ohRekeyPhase", "ohRekeyBaseEpoch",
    "ohRekeyTargetEpoch", "ohClientsOpened", "ohClientsClosed", "ohDoubleClose",
    "peerPresent", "peerHookFires", "clusterEpoch", "workerEpoch",
    "bumpPhaseA", "bumpEpA", "bumpPhaseB", "bumpEpB" ]

private def faultDualSingleFlightLeader : QntAction :=
  { name := "faultDualSingleFlightLeader"
    guards := [QntExpr.eq (v "sfActiveLeaders") (.int 1)]
    updates := [("sfActiveLeaders", .int 2)]
    includeInStep := false }

private def faultStaleMemoOnDirtyZone : QntAction :=
  { name := "faultStaleMemoOnDirtyZone"
    guards := [QntExpr.ne (v "sfDirtyMask") (.int 0)]
    updates := [("sfMemoValid", .bool true)]
    includeInStep := false }

private def faultMerkleUnretractedSettled : QntAction :=
  { name := "faultMerkleUnretractedSettled"
    guards := []
    updates :=
      [ ("mkvRegPhase", .int 3),
        ("mkvWaterMask", .int 1),
        ("mkvChainValidLen", .int 4) ]
    includeInStep := false }

private def faultOffheapClientLeakOnClose : QntAction :=
  { name := "faultOffheapClientLeakOnClose"
    guards := []
    updates :=
      [ ("ohClosed", .bool true),
        ("ohSnapOpen", .bool false),
        ("ohRekeyPhase", .int 2),
        ("ohClientsOpened", .int 2),
        ("ohClientsClosed", .int 1) ]
    includeInStep := false }

private def faultClusterEpochRegression : QntAction :=
  { name := "faultClusterEpochRegression"
    guards := []
    updates := [("workerEpoch", .add (v "clusterEpoch") (.int 1))]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultDualSingleFlightLeader,
          faultStaleMemoOnDirtyZone,
          faultMerkleUnretractedSettled,
          faultOffheapClientLeakOnClose,
          faultClusterEpochRegression ],
      QntSpec.addRuns
        [ { name := "actorZeroMutexFourPlaneClosureTest"
            steps :=
              [ .call "sfTryElectOrFollow" [.int 1],
                .call "sfTryElectOrFollow" [.int 2],
                .call "sfRetractZone" [],
                .call "sfLeaderComplete" [.int 1],
                .call "mkvRegReadWatermark" [],
                .call "mkvRetractZone" [],
                .call "mkvRegInstall" [],
                .call "mkvRegRecheck" [],
                .call "ohRekeyDial" [],
                .call "ohCloseSwap" [],
                .call "ohRekeyCommitCas" [],
                .call "peerTryRemove" [],
                .call "peerTryRemove" [],
                .call "clusterBumpFetchA" [],
                .call "clusterBumpFetchB" [],
                .call "clusterSyncWorkerB" [],
                .call "clusterSyncWorkerA" [],
                .expect (.conj
                  [ v "invAllZeroMutexInterleavings",
                    .eq (v "sfLeaderCount") (.int 1),
                    .eq (v "mkvChainValidLen") (.int 2),
                    v "ohClosed",
                    .eq (v "peerHookFires") (.int 1),
                    .eq (v "workerEpoch") (.int 3) ]) ] },
          { name := "faultDualSingleFlightLeaderRefutedTest"
            steps :=
              [ .call "sfTryElectOrFollow" [.int 1],
                .call "faultDualSingleFlightLeader" [],
                .expect (.not (v "invAllZeroMutexInterleavings")) ] },
          { name := "faultStaleMemoOnDirtyZoneRefutedTest"
            steps :=
              [ .call "sfRetractZone" [],
                .call "faultStaleMemoOnDirtyZone" [],
                .expect (.not (v "invAllZeroMutexInterleavings")) ] },
          { name := "faultMerkleUnretractedSettledRefutedTest"
            steps :=
              [ .call "faultMerkleUnretractedSettled" [],
                .expect (.not (v "invAllZeroMutexInterleavings")) ] },
          { name := "faultOffheapClientLeakOnCloseRefutedTest"
            steps :=
              [ .call "faultOffheapClientLeakOnClose" [],
                .expect (.not (v "invAllZeroMutexInterleavings")) ] },
          { name := "faultClusterEpochRegressionRefutedTest"
            steps :=
              [ .call "faultClusterEpochRegression" [],
                .expect (.not (v "invAllZeroMutexInterleavings")) ] } ] ]
    (QntSpec.inheritFromFile
      "actor_protocol_zero_mutex_closure_adversarial"
      "./actor_protocol_zero_mutex_closure_spec"
      "actor_protocol_zero_mutex_closure_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_protocol_zero_mutex_closure_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorZeroMutexClosureSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Zero-Mutex Actor Closure."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorZeroMutexClosure
