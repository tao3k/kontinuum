import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the EMMU Federated
Fabric Protocol (`dev/proofs/quint/emmu_federated_fabric_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `emmuFederatedFabric_unbounded_trace_sound` proves across arbitrary `Nat`
   tenants, epochs, quorum terms, chunk bounds `maxChunkSeq`, and session park
   capacity `maxParkedSessions` that:
   - zero raw runtime mutexes, zero parallel engines, and audit lock depth `≤ 1`,
   - capability publication implies manifest validity and zero lock leaks,
   - exact-once COW reclaim and three-tier block conservation
     (`cowHbm + cowDram + cowRdma = cowLive`) with live sibling refcount `≥ 1`,
   - checkpoint no-symlink and positive tenant/epoch monotonicity,
   - stream/dedup tenant isolation (`dupPeerOverflow = 0 ∧ crossTenantHijack = 0`),
   - bloom/bridge cross-tenant isolation and zero future-skew admissions, and
   - exact-once silicon lease close (`leaseCloseCount ≤ 1`), mutually exclusive
     checkpoint park/resume, zero lost checkpoints, and `parkedSessions ≤ maxParkedSessions`.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `emmu_federated_fabric_spec.qnt` directly by path with
   automatic framing over all 39 state variables and injects 6 surgical red-team
   fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.EmmuFederatedFabric

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure FederatedFabricState where
  maxChunkSeq : Nat
  maxParkedSessions : Nat
  rawRuntimeMutexCount : Nat
  parallelEngines : Nat
  maxAuditLockDepth : Nat
  capsPublished : Bool
  capsValidManifest : Bool
  capsLockLeaked : Bool
  cowBranchReclaimed : Bool
  cowSharedRefcount : Nat
  cowSiblingAlive : Bool
  cowDoubleFreeCount : Nat
  cowHbmBlocks : Nat
  cowDramBlocks : Nat
  cowRdmaBlocks : Nat
  cowLiveBlocks : Nat
  ckptPresent : Bool
  ckptTenant : Nat
  ckptEpoch : Nat
  symlinkOrCacheRegressCount : Nat
  streamRegistered : Bool
  streamOwnerTenant : Nat
  streamQuorumTerm : Nat
  streamHeadSeq : Nat
  dupPeerOverflowCount : Nat
  crossTenantHijackCount : Nat
  bloomCrossTenantLeakCount : Nat
  futureSkewAdmitCount : Nat
  bridgePresent : Bool
  bridgeOwnerTenant : Nat
  bridgeEpoch : Nat
  leaseReleased : Bool
  leaseCloseCount : Nat
  checkpointParked : Bool
  checkpointResumed : Bool
  lostCheckpointCount : Nat
  parkedSessions : Nat

inductive FederatedFabricEffect where
  | publishCaps (probeOk : Bool)
  | cowReclaim
  | cowFork
  | cowRetierHbmToDram
  | cowRetierDramToHbm
  | ckptUpdate (tenant epoch : Nat) (isSymlink : Bool)
  | streamRegister (tenant term : Nat)
  | streamAppend
  | bridgeRegister (tenant epoch : Nat)
  | leaseRelease
  | resumeCheckpoint (acquireOk : Bool)
  | admitPark

def federatedFabricInv (s : FederatedFabricState) : Prop :=
  s.rawRuntimeMutexCount = 0 ∧
  s.parallelEngines = 0 ∧
  s.maxAuditLockDepth ≤ 1 ∧
  s.capsLockLeaked = false ∧
  (s.capsPublished = true → s.capsValidManifest = true) ∧
  s.cowDoubleFreeCount = 0 ∧
  s.cowHbmBlocks + s.cowDramBlocks + s.cowRdmaBlocks = s.cowLiveBlocks ∧
  (s.cowSiblingAlive = true → s.cowSharedRefcount ≥ 1) ∧
  s.symlinkOrCacheRegressCount = 0 ∧
  (s.ckptPresent = true → s.ckptTenant > 0 ∧ s.ckptEpoch > 0) ∧
  s.dupPeerOverflowCount = 0 ∧
  s.crossTenantHijackCount = 0 ∧
  (s.streamRegistered = true →
    s.streamOwnerTenant > 0 ∧ s.streamQuorumTerm > 0 ∧ s.streamHeadSeq ≤ s.maxChunkSeq) ∧
  s.bloomCrossTenantLeakCount = 0 ∧
  s.futureSkewAdmitCount = 0 ∧
  (s.bridgePresent = true → s.bridgeOwnerTenant > 0) ∧
  s.leaseCloseCount ≤ 1 ∧
  (s.leaseReleased = false → s.leaseCloseCount = 0) ∧
  s.lostCheckpointCount = 0 ∧
  ¬(s.checkpointParked = true ∧ s.checkpointResumed = true) ∧
  s.parkedSessions ≤ s.maxParkedSessions

def federatedFabricAuth (_s : FederatedFabricState) : FederatedFabricEffect → Prop
  | _ => True

def federatedFabricNext (s : FederatedFabricState) :
    FederatedFabricEffect → FederatedFabricState
  | .publishCaps probeOk =>
      if probeOk then { s with capsPublished := true, capsValidManifest := true }
      else s
  | .cowReclaim =>
      if s.cowBranchReclaimed then s
      else if s.cowSharedRefcount ≥ 2 then
        { s with cowBranchReclaimed := true, cowSharedRefcount := s.cowSharedRefcount - 1 }
      else s
  | .cowFork =>
      if s.cowSiblingAlive then
        { s with cowSharedRefcount := s.cowSharedRefcount + 1 }
      else s
  | .cowRetierHbmToDram =>
      if s.cowHbmBlocks > 0 then
        { s with cowHbmBlocks := s.cowHbmBlocks - 1, cowDramBlocks := s.cowDramBlocks + 1 }
      else s
  | .cowRetierDramToHbm =>
      if s.cowDramBlocks > 0 then
        { s with cowDramBlocks := s.cowDramBlocks - 1, cowHbmBlocks := s.cowHbmBlocks + 1 }
      else s
  | .ckptUpdate tenant epoch isSymlink =>
      if isSymlink || tenant = 0 || epoch = 0 then s
      else if !s.ckptPresent then
        { s with ckptPresent := true, ckptTenant := tenant, ckptEpoch := epoch }
      else if tenant = s.ckptTenant && epoch ≥ s.ckptEpoch then
        { s with ckptEpoch := epoch }
      else s
  | .streamRegister tenant term =>
      if tenant = 0 || term = 0 then s
      else if !s.streamRegistered then
        { s with
          streamRegistered := true
          streamOwnerTenant := tenant
          streamQuorumTerm := term
          streamHeadSeq := 0 }
      else if tenant = s.streamOwnerTenant && term ≥ s.streamQuorumTerm then
        { s with streamQuorumTerm := term }
      else s
  | .streamAppend =>
      if s.streamRegistered && s.streamHeadSeq < s.maxChunkSeq then
        { s with streamHeadSeq := s.streamHeadSeq + 1 }
      else s
  | .bridgeRegister tenant epoch =>
      if tenant = 0 then s
      else if !s.bridgePresent then
        { s with bridgePresent := true, bridgeOwnerTenant := tenant, bridgeEpoch := epoch }
      else if tenant = s.bridgeOwnerTenant && epoch ≥ s.bridgeEpoch then
        { s with bridgeEpoch := epoch }
      else s
  | .leaseRelease =>
      if s.leaseReleased then s
      else { s with leaseReleased := true, leaseCloseCount := s.leaseCloseCount + 1 }
  | .resumeCheckpoint acquireOk =>
      if s.checkpointParked && acquireOk then
        { s with checkpointParked := false, checkpointResumed := true }
      else s
  | .admitPark =>
      if s.parkedSessions < s.maxParkedSessions then
        { s with parkedSessions := s.parkedSessions + 1 }
      else s

@[instance_reducible]
def federatedFabricProtocol : Protocol FederatedFabricState FederatedFabricEffect where
  inv := federatedFabricInv
  authorized := federatedFabricAuth
  transition := fun s e s' => s' = federatedFabricNext s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with
      ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
       hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    cases e with
    | publishCaps probeOk =>
        dsimp only [federatedFabricNext]
        cases probeOk
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, (fun _ => rfl), hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | cowReclaim =>
        dsimp only [federatedFabricNext]
        split
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · split
          · dsimp only [federatedFabricInv]
            exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, (fun _ => by omega), hSym, hCkpt,
              hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
          · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
              hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | cowFork =>
        dsimp only [federatedFabricNext]
        split
        · dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, (fun h => by have := hCref h; omega),
            hSym, hCkpt, hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | cowRetierHbmToDram =>
        dsimp only [federatedFabricNext]
        split
        · dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, (by omega), hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | cowRetierDramToHbm =>
        dsimp only [federatedFabricNext]
        split
        · dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, (by omega), hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | ckptUpdate tenant epoch isSymlink =>
        dsimp only [federatedFabricNext]
        split
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · rename_i hValid
          have hT : tenant > 0 := by
            cases tenant with
            | zero => simp at hValid
            | succ _ => omega
          have hE : epoch > 0 := by
            cases epoch with
            | zero => simp at hValid
            | succ _ => omega
          split
          · dsimp only [federatedFabricInv]
            exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, (fun _ => ⟨hT, hE⟩),
              hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
          · split
            · dsimp only [federatedFabricInv]
              exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym,
                (fun h => ⟨(hCkpt h).1, hE⟩),
                hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
            · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
                hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | streamRegister tenant term =>
        dsimp only [federatedFabricNext]
        split
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · rename_i hValid
          have hT : tenant > 0 := by
            cases tenant with
            | zero => simp at hValid
            | succ _ => omega
          have hTm : term > 0 := by
            cases term with
            | zero => simp at hValid
            | succ _ => omega
          split
          · dsimp only [federatedFabricInv]
            exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
              hDup, hHij, (fun _ => ⟨hT, hTm, Nat.zero_le _⟩),
              hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
          · split
            · dsimp only [federatedFabricInv]
              exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
                hDup, hHij, (fun h => ⟨(hStr h).1, hTm, (hStr h).2.2⟩),
                hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
            · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
                hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | streamAppend =>
        dsimp only [federatedFabricNext]
        split
        · rename_i hCond
          simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
          dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, (fun h => ⟨(hStr h).1, (hStr h).2.1, by omega⟩),
            hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | bridgeRegister tenant epoch =>
        dsimp only [federatedFabricNext]
        split
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
        · rename_i hNz
          have hT : tenant > 0 := by omega
          split
          · dsimp only [federatedFabricInv]
            exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
              hDup, hHij, hStr, hBlm, hSkw, (fun _ => hT), hLc, hLr, hLost, hParkRes, hParkCap⟩
          · split
            · dsimp only [federatedFabricInv]
              exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
                hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
            · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
                hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | leaseRelease =>
        dsimp only [federatedFabricNext]
        cases hRel : s.leaseReleased with
        | true =>
            simp only [↓reduceIte]
            exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
              hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, (fun h => by rw [hRel] at h; cases h),
              hLost, hParkRes, hParkCap⟩
        | false =>
            have hZ := hLr hRel
            simp only [Bool.false_eq_true, ↓reduceIte]
            dsimp only [federatedFabricInv]
            exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
              hDup, hHij, hStr, hBlm, hSkw, hBr, (by omega), (fun h => by cases h),
              hLost, hParkRes, hParkCap⟩
    | resumeCheckpoint acquireOk =>
        dsimp only [federatedFabricNext]
        split
        · dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost,
            (fun h => by cases h.1), hParkCap⟩
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩
    | admitPark =>
        dsimp only [federatedFabricNext]
        split
        · dsimp only [federatedFabricInv]
          exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, (by omega)⟩
        · exact ⟨hRm, hPe, hAld, hCl, hCp, hCdf, hCcons, hCref, hSym, hCkpt,
            hDup, hHij, hStr, hBlm, hSkw, hBr, hLc, hLr, hLost, hParkRes, hParkCap⟩

def initFederatedFabricState (maxChunkSeq maxParkedSessions : Nat) : FederatedFabricState :=
  { maxChunkSeq := maxChunkSeq
    maxParkedSessions := maxParkedSessions
    rawRuntimeMutexCount := 0
    parallelEngines := 0
    maxAuditLockDepth := 1
    capsPublished := false
    capsValidManifest := false
    capsLockLeaked := false
    cowBranchReclaimed := false
    cowSharedRefcount := 2
    cowSiblingAlive := true
    cowDoubleFreeCount := 0
    cowHbmBlocks := 2
    cowDramBlocks := 1
    cowRdmaBlocks := 0
    cowLiveBlocks := 3
    ckptPresent := false
    ckptTenant := 0
    ckptEpoch := 0
    symlinkOrCacheRegressCount := 0
    streamRegistered := false
    streamOwnerTenant := 0
    streamQuorumTerm := 0
    streamHeadSeq := 0
    dupPeerOverflowCount := 0
    crossTenantHijackCount := 0
    bloomCrossTenantLeakCount := 0
    futureSkewAdmitCount := 0
    bridgePresent := false
    bridgeOwnerTenant := 0
    bridgeEpoch := 0
    leaseReleased := false
    leaseCloseCount := 0
    checkpointParked := true
    checkpointResumed := false
    lostCheckpointCount := 0
    parkedSessions := 0 }

theorem initFederatedFabricState_inv (maxChunkSeq maxParkedSessions : Nat) :
    federatedFabricInv (initFederatedFabricState maxChunkSeq maxParkedSessions) := by
  dsimp only [federatedFabricInv, initFederatedFabricState]
  exact ⟨rfl, rfl, (by omega), rfl, (fun h => by cases h), rfl, (by omega),
    (fun _ => by omega), rfl, (fun h => by cases h), rfl, rfl, (fun h => by cases h),
    rfl, rfl, (fun h => by cases h), (by omega), (fun _ => rfl), rfl,
    (fun h => by cases h.2), Nat.zero_le _⟩

theorem emmuFederatedFabric_unbounded_trace_sound
    {maxChunkSeq maxParkedSessions : Nat} {s1 : FederatedFabricState}
    {tr : List FederatedFabricEffect}
    (hTr : AuthorizedTrace federatedFabricProtocol.toEffectSystem
      (initFederatedFabricState maxChunkSeq maxParkedSessions) tr s1) :
    federatedFabricInv s1 :=
  federatedFabricProtocol.trace_sound
    (initFederatedFabricState_inv maxChunkSeq maxParkedSessions) hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  ["rawRuntimeMutexCount", "parallelEngines", "maxAuditLockDepth",
   "capsPublished", "capsValidManifest", "capsLockLeaked",
   "cowBranchReclaimed", "cowSharedRefcount", "cowSiblingAlive", "cowDoubleFreeCount",
   "cowHbmBlocks", "cowDramBlocks", "cowRdmaBlocks", "cowLiveBlocks",
   "ckptPresent", "ckptTenant", "ckptEpoch", "symlinkOrCacheRegressCount",
   "streamRegistered", "streamOwnerTenant", "streamQuorumTerm", "streamFencingEpoch",
   "streamHeadSeq", "streamQuarantined", "dupPeerOverflowCount", "crossTenantHijackCount",
   "bloomTenantABits", "bloomTenantBBits", "bloomCrossTenantLeakCount", "futureSkewAdmitCount",
   "bridgePresent", "bridgeOwnerTenant", "bridgeEpoch",
   "leaseReleased", "leaseCloseCount", "checkpointParked", "checkpointResumed",
   "lostCheckpointCount", "parkedSessions"]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refuteCowDoubleFreeTest",
            steps :=
              [ .call "stepCowReclaim" [],
                .call "faultCowDoubleFree" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteCowTierDriftTest",
            steps :=
              [ .call "faultCowTierDrift" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteCrossTenantStreamHijackTest",
            steps :=
              [ .call "stepStreamRegister" [.int 1, .int 2, .int 1, .int 0],
                .call "faultCrossTenantStreamHijack" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteBloomCrossTenantLeakTest",
            steps :=
              [ .call "faultBloomCrossTenantLeak" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteDuplicateLeaseCloseTest",
            steps :=
              [ .call "stepLeaseRelease" [],
                .call "faultDuplicateLeaseClose" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteParkCapacityOverflowTest",
            steps :=
              [ .call "faultParkCapacityOverflow" [],
                .expect (.not (v "invAll")) ] } ],
      QntSpec.addActions
        [ { name := "faultCowDoubleFree",
            guards := [v "cowBranchReclaimed"],
            updates :=
              [ ("cowSharedRefcount", (v "cowSharedRefcount").sub (.int 1)),
                ("cowDoubleFreeCount", (v "cowDoubleFreeCount").add (.int 1)) ],
            includeInStep := false },
          { name := "faultCowTierDrift",
            guards := [(v "cowHbmBlocks").gt (.int 0)],
            updates := [("cowDramBlocks", (v "cowDramBlocks").add (.int 1))],
            includeInStep := false },
          { name := "faultCrossTenantStreamHijack",
            guards := [v "streamRegistered"],
            updates :=
              [ ("streamOwnerTenant", .int 2),
                ("crossTenantHijackCount", (v "crossTenantHijackCount").add (.int 1)) ],
            includeInStep := false },
          { name := "faultBloomCrossTenantLeak",
            guards := [],
            updates :=
              [ ("bloomTenantBBits", (v "bloomTenantBBits").add (.int 1)),
                ("bloomCrossTenantLeakCount", (v "bloomCrossTenantLeakCount").add (.int 1)) ],
            includeInStep := false },
          { name := "faultDuplicateLeaseClose",
            guards := [v "leaseReleased"],
            updates := [("leaseCloseCount", (v "leaseCloseCount").add (.int 1))],
            includeInStep := false },
          { name := "faultParkCapacityOverflow",
            guards := [],
            updates := [("parkedSessions", (v "MAX_PARKED_SESSIONS").add (.int 1))],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "emmu_federated_fabric_adversarial"
      "./emmu_federated_fabric_spec" "emmu_federated_fabric_spec" baseVars)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/emmu_federated_fabric_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED by `LeanPoo.Quint` (`EmmuFederatedFabricSpec.lean`).\n" ++
    "// Zero-rewrite POO red-team overlay inheriting `emmu_federated_fabric_spec.qnt`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.EmmuFederatedFabric
