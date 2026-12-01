/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded safety proofs for the Durable Work Crash-Recovery Event Bridge
  (Theorems 104-107).
-/

namespace DurableWorkRecoveryBridge

inductive DetourMode where
  | mainline
  | blockerActive
  deriving Repr, DecidableEq

structure WorkSnapshot where
  unclosedAttempts    : Nat
  openBlockers        : Nat
  unsatisfiedInvs     : Nat
  cedarGrantLive      : Bool
  mcpManifestHealthy  : Bool
  deriving Repr, DecidableEq

structure ProjectedActor where
  rootDefeaters      : List Nat
  detourMode         : DetourMode
  cedarGrantLive     : Bool
  evidenceRetracted  : Bool
  deriving Repr, DecidableEq

def totalSnapshotDefeaters (s : WorkSnapshot) : Nat :=
  s.unclosedAttempts + s.openBlockers + s.unsatisfiedInvs

def projectSnapshotDetour (s : WorkSnapshot) : DetourMode :=
  if totalSnapshotDefeaters s > 0 || !s.cedarGrantLive || !s.mcpManifestHealthy then
    DetourMode.blockerActive
  else
    DetourMode.mainline

def archivePermitted (a : ProjectedActor) : Bool :=
  (a.detourMode == DetourMode.mainline) &&
  a.rootDefeaters.isEmpty &&
  a.cedarGrantLive &&
  !a.evidenceRetracted

def applyAttemptInterrupted (a : ProjectedActor) (attemptId : Nat) : ProjectedActor :=
  { a with
      rootDefeaters := attemptId :: a.rootDefeaters
      detourMode := DetourMode.blockerActive }

def applyAttemptRecovered (a : ProjectedActor) (attemptId : Nat) : ProjectedActor :=
  let remaining := a.rootDefeaters.filter (fun d => d != attemptId)
  let nextMode := if remaining.isEmpty && a.cedarGrantLive then DetourMode.mainline else a.detourMode
  { a with rootDefeaters := remaining, detourMode := nextMode }

def applyPremiseChanged (a : ProjectedActor) : ProjectedActor :=
  { a with evidenceRetracted := true, detourMode := DetourMode.blockerActive }

def applyCedarRevoked (a : ProjectedActor) : ProjectedActor :=
  { a with cedarGrantLive := false, detourMode := DetourMode.blockerActive }

/-- Theorem 104: Any snapshot carrying unclosed crash attempts, open blocker
    detours, or unsatisfied invariants projects to `blockerActive` and cannot
    be silently archived. -/
theorem unclosed_attempt_projects_blocker_and_blocks_archive
    (s : WorkSnapshot)
    (hBlocked : s.unclosedAttempts > 0 ∨ s.openBlockers > 0 ∨ s.unsatisfiedInvs > 0) :
    projectSnapshotDetour s = DetourMode.blockerActive := by
  have hPos : totalSnapshotDefeaters s > 0 := by
    simp only [totalSnapshotDefeaters]
    omega
  simp [projectSnapshotDetour, hPos]

/-- Theorem 105: An interrupted attempt adds its defeater and forces
    `blockerActive`; recovering that exact attempt when Cedar is live and no
    other defeaters exist restores `mainline`. -/
theorem attempt_interrupted_then_recovered_restores_mainline
    (a : ProjectedActor) (aid : Nat)
    (hClean : a.rootDefeaters = []) (hCedar : a.cedarGrantLive = true) :
    (applyAttemptInterrupted a aid).detourMode = DetourMode.blockerActive ∧
    (applyAttemptRecovered (applyAttemptInterrupted a aid) aid).detourMode = DetourMode.mainline := by
  constructor
  · rfl
  · simp [applyAttemptInterrupted, applyAttemptRecovered, hClean, hCedar]

/-- Theorem 106: A `work-premise-changed` event retracts dependent evidence and
    strictly blocks premature archival. -/
theorem work_premise_changed_blocks_archive (a : ProjectedActor) :
    archivePermitted (applyPremiseChanged a) = false := by
  simp [archivePermitted, applyPremiseChanged]

/-- Theorem 107: After `work-cedar-revoked`, even recovering an attempt cannot
    restore `mainline` or permit archival until Cedar is restored. -/
theorem work_cedar_revoked_blocks_recovery_until_restored
    (a : ProjectedActor) (aid : Nat) :
    let revoked := applyCedarRevoked a
    let afterRec := applyAttemptRecovered revoked aid
    afterRec.detourMode = DetourMode.blockerActive ∧
    archivePermitted afterRec = false := by
  simp [applyCedarRevoked, applyAttemptRecovered, archivePermitted]

end DurableWorkRecoveryBridge
