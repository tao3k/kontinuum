/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  EmmuKvFabricSession Submodule 1: Component Safety Guards (Sections A-E).
  Covers tear-free session telemetry, ownership-verified exact-once arena close &
  unlink guards, monotonic profile-bundle generations & non-resurrecting rollback,
  monotonic epoch-ledger persistence with no-follow symlink rejection, and
  forced-token compaction bounds.
-/

namespace EmmuKvFabricSessionSafety

-- ============================================================================
-- Section A: Tear-Free Session Telemetry Snapshot Model
-- ============================================================================

structure SessionTelemetry where
  steps : Nat
  nodes : Nat
  invalidations : Nat
  deriving DecidableEq, Repr

def telemetryConsistent (obs committed : SessionTelemetry) : Prop :=
  obs.steps = committed.steps ∧
  obs.nodes = committed.nodes ∧
  obs.invalidations = committed.invalidations

def readTelemetryLocked (committed : SessionTelemetry) : SessionTelemetry :=
  committed

def readTelemetryUnlockedTorn (before after : SessionTelemetry) : SessionTelemetry :=
  { steps := before.steps
  , nodes := after.nodes
  , invalidations := before.invalidations }

theorem redTeamUnlockedTelemetryTornCounterexample :
    let before : SessionTelemetry := { steps := 4, nodes := 10, invalidations := 1 }
    let after : SessionTelemetry := { steps := 5, nodes := 12, invalidations := 2 }
    ¬ telemetryConsistent (readTelemetryUnlockedTorn before after) before ∧
    ¬ telemetryConsistent (readTelemetryUnlockedTorn before after) after := by
  intro before after
  constructor
  · intro h
    have hNodes := h.2.1
    simp [readTelemetryUnlockedTorn, before, after] at hNodes
  · intro h
    have hSteps := h.1
    simp [readTelemetryUnlockedTorn, before, after] at hSteps

theorem lockedTelemetryAlwaysConsistent (committed : SessionTelemetry) :
    telemetryConsistent (readTelemetryLocked committed) committed := by
  exact ⟨rfl, rfl, rfl⟩

-- ============================================================================
-- Section B: Ownership-Verified Exact-Once Arena Close & Unlink Guard
-- ============================================================================

inductive ArenaKind where
  | memArena
  | fileArena
  deriving DecidableEq, Repr

structure ArenaCloseDecision where
  closedAfter : Bool
  bufStillPinned : Bool
  didUnlink : Bool
  deriving DecidableEq, Repr

def arenaUnlinkPermitted
    (slotFound : Bool)
    (exactOnceWon : Bool)
    (kind : ArenaKind)
    (doUnlink : Bool)
    (ownedPathId reqPathId : Nat)
    (reqPathEmpty : Bool) : Bool :=
  slotFound &&
  exactOnceWon &&
  (kind == ArenaKind.fileArena) &&
  doUnlink &&
  (ownedPathId > 0) &&
  (reqPathEmpty || (ownedPathId == reqPathId))

def applyGovernedArenaClose
    (slotFound : Bool)
    (wasOpen : Bool)
    (kind : ArenaKind)
    (doUnlink : Bool)
    (ownedPathId reqPathId : Nat)
    (reqPathEmpty : Bool) : ArenaCloseDecision :=
  let won := slotFound && wasOpen
  let unlink := arenaUnlinkPermitted slotFound won kind doUnlink ownedPathId reqPathId reqPathEmpty
  { closedAfter := true
  , bufStillPinned := false
  , didUnlink := unlink }

theorem redTeamUnownedOrInvalidArenaUnlinkBlocked
    (kind : ArenaKind) (ownedPathId reqPathId : Nat) (reqPathEmpty : Bool) :
    arenaUnlinkPermitted false true kind true ownedPathId reqPathId reqPathEmpty = false := by
  rfl

theorem redTeamDoubleCloseArenaUnlinkBlocked
    (kind : ArenaKind) (ownedPathId reqPathId : Nat) (reqPathEmpty : Bool) :
    arenaUnlinkPermitted true false kind true ownedPathId reqPathId reqPathEmpty = false := by
  rfl

theorem redTeamMemArenaNeverUnlinks
    (slotFound exactOnceWon doUnlink : Bool)
    (ownedPathId reqPathId : Nat) (reqPathEmpty : Bool) :
    arenaUnlinkPermitted slotFound exactOnceWon ArenaKind.memArena doUnlink ownedPathId reqPathId reqPathEmpty = false := by
  cases slotFound <;> cases exactOnceWon <;> cases doUnlink <;> rfl

theorem redTeamMismatchedPathArenaUnlinkBlocked
    (ownedPathId reqPathId : Nat) (hNe : ownedPathId ≠ reqPathId) :
    arenaUnlinkPermitted true true ArenaKind.fileArena true ownedPathId reqPathId false = false := by
  simp [arenaUnlinkPermitted, hNe]

theorem governedArenaCloseNeverLeaksMemBuffer
    (slotFound wasOpen doUnlink : Bool)
    (ownedPathId reqPathId : Nat) (reqPathEmpty : Bool) :
    (applyGovernedArenaClose slotFound wasOpen ArenaKind.memArena doUnlink ownedPathId reqPathId reqPathEmpty).bufStillPinned = false ∧
    (applyGovernedArenaClose slotFound wasOpen ArenaKind.memArena doUnlink ownedPathId reqPathId reqPathEmpty).didUnlink = false := by
  cases slotFound <;> cases wasOpen <;> cases doUnlink <;> simp [applyGovernedArenaClose, arenaUnlinkPermitted]

theorem governedFileArenaOwnedCloseUnlinksExactlyOnce
    (ownedPathId : Nat) (hPos : ownedPathId > 0) :
    let first := applyGovernedArenaClose true true ArenaKind.fileArena true ownedPathId ownedPathId false
    let second := applyGovernedArenaClose true false ArenaKind.fileArena true ownedPathId ownedPathId false
    first.didUnlink = true ∧ second.didUnlink = false := by
  simp [applyGovernedArenaClose, arenaUnlinkPermitted, hPos]

-- ============================================================================
-- Section C: Profile-Bundle Monotonic Generation & Non-Resurrecting Rollback
-- ============================================================================

structure ProfileBundleState where
  hasActive : Bool
  activeGen : Nat
  prevGen : Nat
  maxGen : Nat
  canRollback : Bool
  activeTickets : Nat
  inactiveTickets : Nat
  deriving DecidableEq, Repr

def bundleInstallAdmissible (b : ProfileBundleState) (candGen : Nat) : Bool :=
  (candGen > 0) &&
  (candGen > b.maxGen) &&
  (b.inactiveTickets == 0)

def applyBundleInstall (b : ProfileBundleState) (candGen : Nat) : ProfileBundleState :=
  if bundleInstallAdmissible b candGen then
    { hasActive := true
    , activeGen := candGen
    , prevGen := if b.hasActive then b.activeGen else 0
    , maxGen := candGen
    , canRollback := b.hasActive
    , activeTickets := 0
    , inactiveTickets := b.activeTickets }
  else
    b

def bundleRollbackAdmissible (b : ProfileBundleState) : Bool :=
  b.hasActive && b.canRollback && (b.prevGen > 0)

def applyBundleRollback (b : ProfileBundleState) : ProfileBundleState :=
  if bundleRollbackAdmissible b then
    { hasActive := true
    , activeGen := b.prevGen
    , prevGen := 0
    , maxGen := b.maxGen
    , canRollback := false
    , activeTickets := b.inactiveTickets
    , inactiveTickets := b.activeTickets }
  else
    b

theorem redTeamDoubleBundleRollbackBlocked (b : ProfileBundleState) :
    let afterFirst := applyBundleRollback b
    bundleRollbackAdmissible afterFirst = false := by
  unfold applyBundleRollback
  split
  · simp [bundleRollbackAdmissible]
  · rename_i h
    cases hEq : bundleRollbackAdmissible b
    · exact hEq
    · exact absurd hEq h

theorem redTeamStaleOrReplayBundleGenRejected
    (b : ProfileBundleState) (candGen : Nat) (hLe : candGen ≤ b.maxGen) :
    bundleInstallAdmissible b candGen = false := by
  unfold bundleInstallAdmissible
  have hNotGt : ¬ (candGen > b.maxGen) := Nat.not_lt.mpr hLe
  simp [hNotGt]

theorem redTeamBundleReplayAfterRollbackRejected
    (b : ProfileBundleState) (badGen : Nat) (hAdmit : bundleInstallAdmissible b badGen = true) :
    let installed := applyBundleInstall b badGen
    let rolled := applyBundleRollback installed
    bundleInstallAdmissible rolled badGen = false := by
  have hEq : (applyBundleInstall b badGen).maxGen = badGen := by
    simp [applyBundleInstall, hAdmit]
  have hRollMax : (applyBundleRollback (applyBundleInstall b badGen)).maxGen = badGen := by
    unfold applyBundleRollback
    split <;> simp [hEq]
  apply redTeamStaleOrReplayBundleGenRejected
  rw [hRollMax]
  exact Nat.le_refl badGen

theorem redTeamInactiveTicketBlocksBundleOverwrite
    (b : ProfileBundleState) (candGen : Nat) (hPinned : b.inactiveTickets > 0) :
    bundleInstallAdmissible b candGen = false := by
  unfold bundleInstallAdmissible
  have hNe : b.inactiveTickets ≠ 0 := Nat.ne_of_gt hPinned
  simp [hNe]

theorem bundleInstallStrictlyAdvancesMaxGen
    (b : ProfileBundleState) (candGen : Nat) (hAdmit : bundleInstallAdmissible b candGen = true) :
    (applyBundleInstall b candGen).maxGen > b.maxGen := by
  have hGt : candGen > b.maxGen := by
    unfold bundleInstallAdmissible at hAdmit
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdmit
    exact hAdmit.1.2
  simp [applyBundleInstall, hAdmit, hGt]

theorem bundleRollbackPreservesMaxGen (b : ProfileBundleState) :
    (applyBundleRollback b).maxGen = b.maxGen := by
  unfold applyBundleRollback
  split <;> rfl

theorem bundleRollbackConservesTotalTickets (b : ProfileBundleState) :
    (applyBundleRollback b).activeTickets + (applyBundleRollback b).inactiveTickets =
    b.activeTickets + b.inactiveTickets := by
  unfold applyBundleRollback
  split
  · dsimp only
    omega
  · rfl

-- ============================================================================
-- Section D: Serialized Monotonic Epoch Ledger & No-Follow Symlink Guard
-- ============================================================================

def epochLedgerPersistAdmissible (regularNoFollow : Bool) (diskEpoch candEpoch : Nat) : Bool :=
  regularNoFollow && (candEpoch > 0) && (candEpoch > diskEpoch)

def applyEpochLedgerPersist (regularNoFollow : Bool) (diskEpoch candEpoch : Nat) : Nat :=
  if epochLedgerPersistAdmissible regularNoFollow diskEpoch candEpoch then
    candEpoch
  else
    diskEpoch

theorem redTeamEpochLedgerSymlinkRejected (diskEpoch candEpoch : Nat) :
    epochLedgerPersistAdmissible false diskEpoch candEpoch = false := by
  rfl

theorem redTeamEpochLedgerStaleRegressionRejected
    (regularNoFollow : Bool) (diskEpoch candEpoch : Nat) (hLe : candEpoch ≤ diskEpoch) :
    epochLedgerPersistAdmissible regularNoFollow diskEpoch candEpoch = false := by
  unfold epochLedgerPersistAdmissible
  have hNotGt : ¬ (candEpoch > diskEpoch) := Nat.not_lt.mpr hLe
  simp [hNotGt]

theorem epochLedgerPersistMonotonic
    (regularNoFollow : Bool) (diskEpoch candEpoch : Nat) :
    applyEpochLedgerPersist regularNoFollow diskEpoch candEpoch ≥ diskEpoch := by
  unfold applyEpochLedgerPersist
  split
  · rename_i h
    unfold epochLedgerPersistAdmissible at h
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    omega
  · exact Nat.le_refl diskEpoch

-- ============================================================================
-- Section E: Forced-Token Compaction Bounds & Zero-Retention Destroy
-- ============================================================================

def forcedTokensSliceInBounds (srcOffset takeCount vecLen : Nat) : Bool :=
  decide (srcOffset + takeCount ≤ vecLen)

def clampedForcedTake (srcOffset requested vecLen : Nat) : Nat :=
  if srcOffset ≥ vecLen then 0 else Nat.min requested (vecLen - srcOffset)

theorem redTeamShortForcedTokensOobBlocked
    (srcOffset takeCount vecLen : Nat) (hOob : srcOffset + takeCount > vecLen) :
    forcedTokensSliceInBounds srcOffset takeCount vecLen = false := by
  unfold forcedTokensSliceInBounds
  simp [Nat.not_le.mpr hOob]

theorem clampedForcedTakeAlwaysInBounds (srcOffset requested vecLen : Nat) :
    let take := clampedForcedTake srcOffset requested vecLen
    take = 0 ∨ srcOffset + take ≤ vecLen := by
  unfold clampedForcedTake
  split
  · exact Or.inl rfl
  · rename_i hNotGe
    apply Or.inr
    have hLt : srcOffset < vecLen := Nat.lt_of_not_ge hNotGe
    have hMin : Nat.min requested (vecLen - srcOffset) ≤ vecLen - srcOffset := Nat.min_le_right _ _
    omega

end EmmuKvFabricSessionSafety
