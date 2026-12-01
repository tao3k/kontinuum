-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal invariants for the stateless SynthesisOracle proposal gate, complete
-- competing-branch hypothesis matrix evaluation, and inert ContextTrunk
-- journal handoff & crash recovery (Theorems 123-127).

namespace Kontinuum.SynthesisOracleAndTrunkRecovery

inductive ProposalKind where
  | rawSingleStepToolCall
  | typedFunflowDagPatch
  | boundedCompetingBranches
  deriving DecidableEq, Repr

structure OracleProposal where
  kind            : ProposalKind
  mcpOk           : Bool
  camelOk         : Bool
  mindguardClean  : Bool
  taskCount       : Nat
  branchCount     : Nat
  maxBranches     : Nat
  deriving DecidableEq, Repr

def admitSynthesisProposal (p : OracleProposal) : Bool :=
  match p.kind with
  | .rawSingleStepToolCall => false
  | .typedFunflowDagPatch =>
      p.mcpOk && p.camelOk && p.mindguardClean && (0 < p.taskCount)
  | .boundedCompetingBranches =>
      p.mcpOk && p.camelOk && p.mindguardClean &&
      (0 < p.branchCount) && (p.branchCount ≤ p.maxBranches)

/-- Theorem 123: Raw single-step ReAct tool calls are unconditionally rejected. -/
theorem raw_react_tool_call_always_denied
    (p : OracleProposal)
    (hRaw : p.kind = .rawSingleStepToolCall) :
    admitSynthesisProposal p = false := by
  simp [admitSynthesisProposal, hRaw]

/-- Theorem 124: Competing-branch proposals require non-empty bounded branches and clean security gates. -/
theorem competing_branches_bounded_and_non_empty
    (p : OracleProposal)
    (hKind : p.kind = .boundedCompetingBranches)
    (hAdm : admitSynthesisProposal p = true) :
    p.mcpOk = true ∧ p.camelOk = true ∧ p.mindguardClean = true ∧
    0 < p.branchCount ∧ p.branchCount ≤ p.maxBranches := by
  simp [admitSynthesisProposal, hKind, Bool.and_eq_true] at hAdm
  rcases hAdm with ⟨⟨⟨⟨hMcp, hCam⟩, hMg⟩, hPos⟩, hMax⟩
  exact ⟨hMcp, hCam, hMg, hPos, hMax⟩

structure MatrixRow where
  branchId        : Nat
  assessedCount   : Nat
  deriving DecidableEq, Repr

def evaluateCompetingBranches (branches : List Nat) (hypotheses : List Nat) : List MatrixRow :=
  branches.map (fun b => { branchId := b, assessedCount := hypotheses.length })

/-- Theorem 125: Competing-branch evaluation covers every branch against every active hypothesis. -/
theorem competing_branch_matrix_covers_all_hypotheses
    (branches hypotheses : List Nat) :
    let rows := evaluateCompetingBranches branches hypotheses
    rows.length = branches.length ∧ ∀ r ∈ rows, r.assessedCount = hypotheses.length := by
  simp [evaluateCompetingBranches]

structure TrunkState where
  trunkId          : Nat
  apexObligationId : Nat
  sharedContextCut : Nat
  openReqBranches  : List Nat
  deriving DecidableEq, Repr

structure JournalHandoffIntent where
  trunkId          : Nat
  apexObligationId : Nat
  sharedContextCut : Nat
  runtimeExecuted  : Bool
  snapshotOpenReq  : List Nat
  deriving DecidableEq, Repr

def planTrunkJournalHandoff (t : TrunkState) : JournalHandoffIntent :=
  { trunkId := t.trunkId
  , apexObligationId := t.apexObligationId
  , sharedContextCut := t.sharedContextCut
  , runtimeExecuted := false
  , snapshotOpenReq := t.openReqBranches }

/-- Theorem 126: Inert trunk journal handoff executes zero runtime code and preserves trunk identity. -/
theorem inert_trunk_handoff_is_zero_code_and_preserves_identity (t : TrunkState) :
    let intent := planTrunkJournalHandoff t
    intent.runtimeExecuted = false ∧
    intent.trunkId = t.trunkId ∧
    intent.apexObligationId = t.apexObligationId ∧
    intent.sharedContextCut = t.sharedContextCut := by
  simp [planTrunkJournalHandoff]

structure RecoveryReceipt where
  recovered                 : Bool
  needsBranchReconciliation : Bool
  openRequiredCount         : Nat
  deriving DecidableEq, Repr

def projectRecoveredTrunkReceipt (intent : JournalHandoffIntent) : RecoveryReceipt :=
  { recovered := true
  , needsBranchReconciliation := !intent.snapshotOpenReq.isEmpty
  , openRequiredCount := intent.snapshotOpenReq.length }

/-- Theorem 127: Recovered trunk flags branch reconciliation iff at least one required branch is open. -/
theorem recovered_trunk_flags_open_required_branches (intent : JournalHandoffIntent) :
    (projectRecoveredTrunkReceipt intent).needsBranchReconciliation = true ↔
      intent.snapshotOpenReq.length > 0 := by
  cases h : intent.snapshotOpenReq with
  | nil => simp [projectRecoveredTrunkReceipt, h]
  | cons x xs => simp [projectRecoveredTrunkReceipt, h]

end Kontinuum.SynthesisOracleAndTrunkRecovery
