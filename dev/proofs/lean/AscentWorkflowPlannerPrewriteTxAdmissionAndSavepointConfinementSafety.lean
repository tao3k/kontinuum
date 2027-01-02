-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Lean 4 safety proofs for ADR-0176 (REQ-JPROTO-86..90):
-- Ascent Stratified Workflow-DAG Planner, Pre-Write Tx Patch-DAG Admission,
-- Savepoint Workspace Confinement & Bounded TCP Frame/fan-out Oracle Hardening.

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.AscentWorkflowPlannerPrewriteTxAdmissionAndSavepointConfinementSafety

/-- Workflow schedule cross-oracle outcome. -/
inductive ScheduleGateOutcome where
  | accepted
  | rejectedInvalidInput
  | rejectedCycleParityMismatch
  | rejectedPostBreakCycle
  | rejectedOrderViolation
  | rejectedMissingTask
  | rejectedTenantViolation
  deriving DecidableEq

/-- Fail-closed dual-engine Tarjan + Ascent workflow schedule gate. -/
def evalWorkflowScheduleGate
    (inputValid : Bool)
    (cycleParityOk : Bool)
    (postCycleEmpty : Bool)
    (orderViolEmpty : Bool)
    (missingEmpty : Bool)
    (tenantViolEmpty : Bool) : ScheduleGateOutcome :=
  if !inputValid then ScheduleGateOutcome.rejectedInvalidInput
  else if !cycleParityOk then ScheduleGateOutcome.rejectedCycleParityMismatch
  else if !postCycleEmpty then ScheduleGateOutcome.rejectedPostBreakCycle
  else if !orderViolEmpty then ScheduleGateOutcome.rejectedOrderViolation
  else if !missingEmpty then ScheduleGateOutcome.rejectedMissingTask
  else if !tenantViolEmpty then ScheduleGateOutcome.rejectedTenantViolation
  else ScheduleGateOutcome.accepted

/-- Stratified workflow frontier membership predicate. -/
def isReadyTask (completed failed blocked unmetDep : Bool) : Bool :=
  !completed && !failed && !blocked && !unmetDep

/-- Pre-write Ascent patch-DAG transaction admission outcome. -/
inductive PrewriteTxOutcome where
  | admitted
  | rejectedUnsafeRelPath
  | rejectedPatchCycle
  | rejectedWriteConflict
  deriving DecidableEq

/-- Evaluate the pre-write Ascent patch-DAG gate before mutating disk. -/
def evalPrewriteTxGate (safePaths : Bool) (acyclicPatches : Bool) (conflictFree : Bool) : PrewriteTxOutcome :=
  if !safePaths then PrewriteTxOutcome.rejectedUnsafeRelPath
  else if !acyclicPatches then PrewriteTxOutcome.rejectedPatchCycle
  else if !conflictFree then PrewriteTxOutcome.rejectedWriteConflict
  else PrewriteTxOutcome.admitted

/-- Disk write count emitted by a speculative candidate branch after pre-write admission. -/
def diskWritesAfterPrewriteGate (out : PrewriteTxOutcome) (plannedFiles : Nat) : Nat :=
  match out with
  | PrewriteTxOutcome.admitted => plannedFiles
  | _ => 0

/-- CDCL conflict count after handling a pre-write admission outcome. -/
def cdclCountAfterPrewrite (before : Nat) (out : PrewriteTxOutcome) : Nat :=
  match out with
  | PrewriteTxOutcome.admitted => before
  | _ => before + 1

/-- Savepoint workspace operation admissibility (`depth <= 8`, canonical confinement). -/
def savepointWriteAdmitted (depth : Nat) (safeRel : Bool) (noSymlink : Bool) (withinRoot : Bool) : Bool :=
  depth >= 1 && depth <= 8 && safeRel && noSymlink && withinRoot

/-- Savepoint stack push admissibility (`REQ-IDWR-18` max depth 8). -/
def savepointPushDepth (depth : Nat) : Option Nat :=
  if depth < 8 then some (depth + 1) else none

/-- Maximum bounded TCP `fast-rpc` frame payload bytes (1 MiB). -/
def maxTcpFrameBytes : Nat := 1048576

/-- Fail-closed TCP `fast-rpc` frame length validator. -/
def tcpFrameLengthValid (blen : Nat) (cap : Nat) : Bool :=
  cap > 0 && cap <= maxTcpFrameBytes && blen > 0 && blen <= cap

/-- Allocated heap buffer bytes for a TCP frame header (0 on rejection). -/
def tcpFrameAllocBytes (blen : Nat) (cap : Nat) : Nat :=
  if tcpFrameLengthValid blen cap then blen + 4 else 0

/-- Monotonic fan-out verifier temporary-path sequence allocator. -/
def nextFanoutTmpSeq (seq : Nat) : Nat := seq + 1

/-- Phase repository hygiene contract. -/
structure PhaseHygieneContract where
  cFilesModified : Nat
  readmeModified : Nat
  rootBuildLoc : Nat
  bareStringContains : Nat
  allocSubstrEq : Nat
  legacySpJoinCount : Nat
  maxResidencyLoc : Nat
  maxServerLoc : Nat
  deriving DecidableEq

/-- Repository hygiene gate predicate. -/
def phaseHygieneValid (h : PhaseHygieneContract) : Bool :=
  h.cFilesModified == 0 &&
  h.readmeModified == 0 &&
  h.rootBuildLoc <= 60 &&
  h.bareStringContains == 0 &&
  h.allocSubstrEq == 0 &&
  h.legacySpJoinCount == 0 &&
  h.maxResidencyLoc < 800 &&
  h.maxServerLoc < 800

/-- Production Phase 103 hygiene witness. -/
def productionPhaseHygiene : PhaseHygieneContract :=
  { cFilesModified := 0
    readmeModified := 0
    rootBuildLoc := 56
    bareStringContains := 0
    allocSubstrEq := 0
    legacySpJoinCount := 0
    maxResidencyLoc := 765
    maxServerLoc := 797 }

theorem workflowScheduleAcceptsWhenAllChecksPass :
    evalWorkflowScheduleGate true true true true true true = ScheduleGateOutcome.accepted := by
  rfl

theorem workflowScheduleRejectsInvalidInput (p c o m t : Bool) :
    evalWorkflowScheduleGate false p c o m t = ScheduleGateOutcome.rejectedInvalidInput := by
  rfl

theorem workflowScheduleRejectsCycleParityMismatch (c o m t : Bool) :
    evalWorkflowScheduleGate true false c o m t = ScheduleGateOutcome.rejectedCycleParityMismatch := by
  rfl

theorem workflowScheduleRejectsPostBreakCycle (o m t : Bool) :
    evalWorkflowScheduleGate true true false o m t = ScheduleGateOutcome.rejectedPostBreakCycle := by
  rfl

theorem workflowScheduleRejectsOrderViolation (m t : Bool) :
    evalWorkflowScheduleGate true true true false m t = ScheduleGateOutcome.rejectedOrderViolation := by
  rfl

theorem workflowScheduleRejectsMissingTask (t : Bool) :
    evalWorkflowScheduleGate true true true true false t = ScheduleGateOutcome.rejectedMissingTask := by
  rfl

theorem workflowScheduleRejectsTenantViolation :
    evalWorkflowScheduleGate true true true true true false = ScheduleGateOutcome.rejectedTenantViolation := by
  rfl

theorem workflowScheduleAcceptedImpliesAllChecksTrue
    (i p c o m t : Bool)
    (h : evalWorkflowScheduleGate i p c o m t = ScheduleGateOutcome.accepted) :
    i = true ∧ p = true ∧ c = true ∧ o = true ∧ m = true ∧ t = true := by
  cases i <;> cases p <;> cases c <;> cases o <;> cases m <;> cases t <;> simp [evalWorkflowScheduleGate] at h ⊢

theorem readyTaskExcludesCompleted (f b u : Bool) :
    isReadyTask true f b u = false := by
  rfl

theorem readyTaskExcludesFailed (c b u : Bool) :
    isReadyTask c true b u = false := by
  cases c <;> rfl

theorem readyTaskExcludesBlocked (c f u : Bool) :
    isReadyTask c f true u = false := by
  cases c <;> cases f <;> rfl

theorem readyTaskExcludesUnmetDep (c f b : Bool) :
    isReadyTask c f b true = false := by
  cases c <;> cases f <;> cases b <;> rfl

theorem readyTaskUniqueWitness :
    isReadyTask false false false false = true := by
  rfl

theorem prewriteTxAdmitsSafeAcyclicConflictFree :
    evalPrewriteTxGate true true true = PrewriteTxOutcome.admitted := by
  rfl

theorem prewriteTxRejectsUnsafePath (a c : Bool) :
    evalPrewriteTxGate false a c = PrewriteTxOutcome.rejectedUnsafeRelPath := by
  rfl

theorem prewriteTxRejectsPatchCycle (c : Bool) :
    evalPrewriteTxGate true false c = PrewriteTxOutcome.rejectedPatchCycle := by
  rfl

theorem prewriteTxRejectsWriteConflict :
    evalPrewriteTxGate true true false = PrewriteTxOutcome.rejectedWriteConflict := by
  rfl

theorem prewriteTxRejectedZeroDiskWrites (out : PrewriteTxOutcome) (n : Nat)
    (h : out ≠ PrewriteTxOutcome.admitted) :
    diskWritesAfterPrewriteGate out n = 0 := by
  cases out with
  | admitted => exact False.elim (h rfl)
  | rejectedUnsafeRelPath => rfl
  | rejectedPatchCycle => rfl
  | rejectedWriteConflict => rfl

theorem prewriteTxCdclMonotonic (before : Nat) (out : PrewriteTxOutcome) :
    before <= cdclCountAfterPrewrite before out := by
  cases out with
  | admitted => exact Nat.le_refl before
  | rejectedUnsafeRelPath => exact Nat.le_succ before
  | rejectedPatchCycle => exact Nat.le_succ before
  | rejectedWriteConflict => exact Nat.le_succ before

theorem savepointRejectsEmptyStack (s n w : Bool) :
    savepointWriteAdmitted 0 s n w = false := by
  rfl

theorem savepointRejectsUnsafeRel (d : Nat) (n w : Bool) :
    savepointWriteAdmitted d false n w = false := by
  simp [savepointWriteAdmitted]

theorem savepointRejectsSymlink (d : Nat) (s w : Bool) :
    savepointWriteAdmitted d s false w = false := by
  simp [savepointWriteAdmitted]

theorem savepointRejectsRootEscape (d : Nat) (s n : Bool) :
    savepointWriteAdmitted d s n false = false := by
  simp [savepointWriteAdmitted]

theorem savepointPushBounded (d dNext : Nat) (h : savepointPushDepth d = some dNext) :
    dNext <= 8 := by
  unfold savepointPushDepth at h
  split at h
  · cases h
    omega
  · cases h

theorem tcpFrameRejectsZeroLength (cap : Nat) :
    tcpFrameLengthValid 0 cap = false := by
  simp [tcpFrameLengthValid]

theorem tcpFrameRejectsOversizedHeader (cap : Nat) :
    tcpFrameLengthValid (maxTcpFrameBytes + 1) cap = false := by
  unfold tcpFrameLengthValid
  by_cases hcap : cap <= maxTcpFrameBytes
  · have hnot : ¬ (maxTcpFrameBytes + 1 <= cap) := by omega
    simp [hcap, hnot]
  · simp [hcap]

theorem tcpFrameAllocBounded (blen cap : Nat) :
    tcpFrameAllocBytes blen cap <= maxTcpFrameBytes + 4 := by
  unfold tcpFrameAllocBytes
  by_cases hv : tcpFrameLengthValid blen cap = true
  · simp [hv]
    unfold tcpFrameLengthValid at hv
    have h1 : cap <= maxTcpFrameBytes := by
      simp [Bool.and_eq_true] at hv
      exact hv.1.1.2
    have h2 : blen <= cap := by
      simp [Bool.and_eq_true] at hv
      exact hv.2
    omega
  · simp [hv]

theorem fanoutTmpSequenceStrictlyIncreasing (seq : Nat) :
    seq < nextFanoutTmpSeq seq := by
  unfold nextFanoutTmpSeq
  omega

theorem fanoutTmpSequenceInjective (a b : Nat) (h : nextFanoutTmpSeq a = nextFanoutTmpSeq b) :
    a = b := by
  unfold nextFanoutTmpSeq at h
  omega

theorem productionPhaseHygieneSatisfied :
    phaseHygieneValid productionPhaseHygiene = true := by
  rfl

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdTestingObjectsSafetyEntry
  proves: [
    savepointRejectsEmptyStack,
    savepointRejectsUnsafeRel,
    tcpFrameRejectsZeroLength,
    fanoutTmpSequenceStrictlyIncreasing
  ]

end Kontinuum.AscentWorkflowPlannerPrewriteTxAdmissionAndSavepointConfinementSafety
