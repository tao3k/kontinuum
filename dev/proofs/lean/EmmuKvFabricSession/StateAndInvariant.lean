/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  EmmuKvFabricSession Submodule 2: Unified Fabric Session State & Inductive Invariant (Section F1).
-/

import EmmuKvFabricSession.ComponentGuards

namespace EmmuKvFabricSessionSafety

-- ============================================================================
-- Section F1: Unified Inductive Fabric Session State & Preservation
-- ============================================================================

inductive ServingRegimeKind where
  | coldNovelty
  | recurrentBarrier
  deriving DecidableEq, Repr

def regimeRequiresOwnedGuards (r : ServingRegimeKind) : Bool :=
  match r with
  | ServingRegimeKind.coldNovelty => true
  | ServingRegimeKind.recurrentBarrier => true

theorem allRegimesRequireOwnedGuards (r : ServingRegimeKind) :
    regimeRequiresOwnedGuards r = true := by
  cases r <;> rfl

structure EmmuKvFabricState where
  rawMutexCount : Nat
  sessionSteps : Nat
  sessionNodes : Nat
  arenaOpen : Bool
  arenaBufPinned : Bool
  arenaUnlinks : Nat
  bundle : ProfileBundleState
  diskEpoch : Nat
  memoClosed : Bool
  memoLiveTraces : Nat
  memoRetainedSlots : Nat
  ringClosed : Bool
  ringEpoch : Nat
  tornTelemetryCount : Nat
  unownedUnlinkCount : Nat
  forcedOobCount : Nat
  deriving DecidableEq, Repr

def fabricInitState : EmmuKvFabricState :=
  { rawMutexCount := 0
  , sessionSteps := 0
  , sessionNodes := 0
  , arenaOpen := true
  , arenaBufPinned := true
  , arenaUnlinks := 0
  , bundle :=
      { hasActive := false
      , activeGen := 0
      , prevGen := 0
      , maxGen := 0
      , canRollback := false
      , activeTickets := 0
      , inactiveTickets := 0 }
  , diskEpoch := 0
  , memoClosed := false
  , memoLiveTraces := 0
  , memoRetainedSlots := 0
  , ringClosed := false
  , ringEpoch := 1
  , tornTelemetryCount := 0
  , unownedUnlinkCount := 0
  , forcedOobCount := 0 }

def fabricInvariant (s : EmmuKvFabricState) : Prop :=
  s.rawMutexCount = 0 ∧
  (s.arenaOpen = false → s.arenaBufPinned = false) ∧
  s.arenaUnlinks ≤ 1 ∧
  s.bundle.activeGen ≤ s.bundle.maxGen ∧
  s.bundle.prevGen ≤ s.bundle.maxGen ∧
  (s.bundle.canRollback = true → s.bundle.hasActive = true ∧ s.bundle.prevGen > 0) ∧
  (s.memoClosed = true → s.memoLiveTraces = 0 ∧ s.memoRetainedSlots = 0) ∧
  s.ringEpoch ≥ 1 ∧
  s.tornTelemetryCount = 0 ∧
  s.unownedUnlinkCount = 0 ∧
  s.forcedOobCount = 0

inductive FabricAction where
  | sessionTurn (addedNodes : Nat)
  | arenaCloseOwned (isFile : Bool) (doUnlink : Bool)
  | arenaUnlinkAttack
  | bundleInstall (candGen : Nat)
  | bundleAcquireTicket
  | bundleReleaseActiveTicket
  | bundleReleaseInactiveTicket
  | bundleRollback
  | epochPersist (regularNoFollow : Bool) (candEpoch : Nat)
  | memoRecord
  | memoCompact (srcOffset requested vecLen : Nat)
  | memoDestroy
  | ringFenceEpoch
  | ringDestroy
  deriving DecidableEq, Repr

def applyFabricAction (s : EmmuKvFabricState) (a : FabricAction) : EmmuKvFabricState :=
  match a with
  | FabricAction.sessionTurn addedNodes =>
      { s with
        sessionSteps := s.sessionSteps + 1
      , sessionNodes := s.sessionNodes + addedNodes }
  | FabricAction.arenaCloseOwned isFile doUnlink =>
      if s.arenaOpen then
        { s with
          arenaOpen := false
        , arenaBufPinned := false
        , arenaUnlinks := if isFile && doUnlink then s.arenaUnlinks + 1 else s.arenaUnlinks }
      else
        s
  | FabricAction.arenaUnlinkAttack =>
      s
  | FabricAction.bundleInstall candGen =>
      if bundleInstallAdmissible s.bundle candGen then
        { s with bundle := applyBundleInstall s.bundle candGen }
      else
        s
  | FabricAction.bundleAcquireTicket =>
      if s.bundle.hasActive then
        { s with bundle := { s.bundle with activeTickets := s.bundle.activeTickets + 1 } }
      else
        s
  | FabricAction.bundleReleaseActiveTicket =>
      { s with bundle := { s.bundle with activeTickets := s.bundle.activeTickets - 1 } }
  | FabricAction.bundleReleaseInactiveTicket =>
      { s with bundle := { s.bundle with inactiveTickets := s.bundle.inactiveTickets - 1 } }
  | FabricAction.bundleRollback =>
      { s with bundle := applyBundleRollback s.bundle }
  | FabricAction.epochPersist regularNoFollow candEpoch =>
      { s with diskEpoch := applyEpochLedgerPersist regularNoFollow s.diskEpoch candEpoch }
  | FabricAction.memoRecord =>
      if s.memoClosed then
        s
      else
        { s with
          memoLiveTraces := s.memoLiveTraces + 1
        , memoRetainedSlots := s.memoRetainedSlots + 1 }
  | FabricAction.memoCompact _srcOffset _requested _vecLen =>
      s
  | FabricAction.memoDestroy =>
      { s with
        memoClosed := true
      , memoLiveTraces := 0
      , memoRetainedSlots := 0 }
  | FabricAction.ringFenceEpoch =>
      if s.ringClosed then s else { s with ringEpoch := s.ringEpoch + 1 }
  | FabricAction.ringDestroy =>
      { s with ringClosed := true }

def applyFabricTrace (s : EmmuKvFabricState) : List FabricAction → EmmuKvFabricState
  | [] => s
  | a :: rest => applyFabricTrace (applyFabricAction s a) rest

theorem fabricInitSatisfiesInvariant : fabricInvariant fabricInitState := by
  refine ⟨rfl, ?_, ?_, ?_, ?_, ?_, ?_, ?_, rfl, rfl, rfl⟩
  · intro h; simp [fabricInitState] at h
  · simp [fabricInitState]
  · simp [fabricInitState]
  · simp [fabricInitState]
  · intro h; simp [fabricInitState] at h
  · intro h; simp [fabricInitState] at h
  · simp [fabricInitState]

theorem bundleInstallPreservesBundleInv (b : ProfileBundleState) (candGen : Nat)
    (hAct : b.activeGen ≤ b.maxGen)
    (_hPrev : b.prevGen ≤ b.maxGen)
    (_hRb : b.canRollback = true → b.hasActive = true ∧ b.prevGen > 0)
    (hAdmit : bundleInstallAdmissible b candGen = true)
    (hActPos : b.hasActive = true → b.activeGen > 0) :
    let b' := applyBundleInstall b candGen
    b'.activeGen ≤ b'.maxGen ∧
    b'.prevGen ≤ b'.maxGen ∧
    (b'.canRollback = true → b'.hasActive = true ∧ b'.prevGen > 0) ∧
    (b'.hasActive = true → b'.activeGen > 0) := by
  have hParts : candGen > 0 ∧ candGen > b.maxGen ∧ b.inactiveTickets = 0 := by
    unfold bundleInstallAdmissible at hAdmit
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdmit
    exact ⟨hAdmit.1.1, hAdmit.1.2, hAdmit.2⟩
  simp only [applyBundleInstall, hAdmit, ↓reduceIte]
  refine ⟨Nat.le_refl candGen, ?_, ?_, ?_⟩
  · cases hHas : b.hasActive <;> simp <;> omega
  · intro hHas
    refine ⟨trivial, ?_⟩
    simp only [hHas, ↓reduceIte]
    exact hActPos hHas
  · intro _
    exact hParts.1

def fabricExtendedInvariant (s : EmmuKvFabricState) : Prop :=
  fabricInvariant s ∧
  (s.arenaOpen = true → s.arenaUnlinks = 0) ∧
  (s.bundle.hasActive = true → s.bundle.activeGen > 0)

theorem fabricInitSatisfiesExtendedInvariant : fabricExtendedInvariant fabricInitState := by
  refine ⟨fabricInitSatisfiesInvariant, ?_, ?_⟩
  · intro _; rfl
  · intro h; simp [fabricInitState] at h

theorem applyFabricActionPreservesExtended
    (s : EmmuKvFabricState) (a : FabricAction)
    (hInv : fabricExtendedInvariant s) :
    fabricExtendedInvariant (applyFabricAction s a) := by
  rcases hInv with ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  cases a with
  | sessionTurn addedNodes =>
      refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | arenaCloseOwned isFile doUnlink =>
      dsimp only [applyFabricAction]
      split
      · rename_i hOpen
        have hZero := hOpenUnl hOpen
        refine ⟨⟨hRaw, ?_, ?_, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, ?_, hActPos⟩
        · intro _; rfl
        · cases isFile <;> cases doUnlink <;> simp [hZero]
        · intro hF; cases hF
      · exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | arenaUnlinkAttack =>
      exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]
      split
      · rename_i hAdmit
        have hb := bundleInstallPreservesBundleInv s.bundle candGen hActLe hPrevLe hRb hAdmit hActPos
        refine ⟨⟨hRaw, hBuf, hUnl, hb.1, hb.2.1, hb.2.2.1, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hb.2.2.2⟩
      · exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]
      split
      · refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
      · exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | bundleReleaseActiveTicket =>
      refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | bundleReleaseInactiveTicket =>
      refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | bundleRollback =>
      dsimp only [applyFabricAction, applyBundleRollback]
      split
      · rename_i hCan
        have hPrevPos : s.bundle.prevGen > 0 := by
          unfold bundleRollbackAdmissible at hCan
          simp only [Bool.and_eq_true, decide_eq_true_eq] at hCan
          exact hCan.2
        refine ⟨⟨hRaw, hBuf, hUnl, ?_, ?_, ?_, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, ?_⟩
        · dsimp only; exact hPrevLe
        · dsimp only; exact Nat.zero_le _
        · intro hF; simp at hF
        · intro _; dsimp only; exact hPrevPos
      · exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | epochPersist regularNoFollow candEpoch =>
      refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | memoRecord =>
      dsimp only [applyFabricAction]
      split
      · exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
      · rename_i hNotClosed
        refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, ?_, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
        intro hC
        exact absurd hC hNotClosed
  | memoCompact _srcOffset _requested _vecLen =>
      exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
  | memoDestroy =>
      refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, ?_, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
      intro _; exact ⟨rfl, rfl⟩
  | ringFenceEpoch =>
      dsimp only [applyFabricAction]
      split
      · exact ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
      · refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, ?_, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩
        dsimp only; omega
  | ringDestroy =>
      refine ⟨⟨hRaw, hBuf, hUnl, hActLe, hPrevLe, hRb, hMemo, hRing, hTorn, hUnown, hOob⟩, hOpenUnl, hActPos⟩

theorem applyFabricTracePreservesExtended
    (s : EmmuKvFabricState) (tr : List FabricAction)
    (hInv : fabricExtendedInvariant s) :
    fabricExtendedInvariant (applyFabricTrace s tr) := by
  induction tr generalizing s with
  | nil => exact hInv
  | cons a rest ih =>
      exact ih (applyFabricAction s a) (applyFabricActionPreservesExtended s a hInv)

theorem applyFabricTracePreservesAll (tr : List FabricAction) :
    fabricInvariant (applyFabricTrace fabricInitState tr) :=
  (applyFabricTracePreservesExtended fabricInitState tr fabricInitSatisfiesExtendedInvariant).1

end EmmuKvFabricSessionSafety
