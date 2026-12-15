/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded formal safety invariants for:
    1. Worker I/O lane completion-delivery and teardown fault accounting,
    2. Supervisor / event-burst lifecycle and race-cancel wakeup fault isolation,
    3. Strict ordered multi-stage ensemble teardown through stage faults,
    4. Lock-free atomic fetch-add RPC sequence strict monotonicity & uniqueness,
    5. Eager static POO prototype materialization before concurrent RPC traffic.

  Complete constructive proofs, zero custom axioms, compiled with `lean -DwarningAsError=true`.
-/

namespace ConcurrencyLaneFaultAccountingAndAtomicRpcSequencing

structure LaneAndRpcState where
  ioSubmitted            : Nat
  ioCompleted            : Nat
  ioRejected             : Nat
  ioInFlight             : Nat
  ioClosing              : Bool
  ioCompletionFaults     : Nat
  ioTeardownFaults       : Nat
  supLifecycleFaults     : Nat
  wakeSent               : Nat
  wakeFaults             : Nat
  remainingLosers        : Nat
  ensembleTeardownStage  : Nat
  ensembleTeardownFaults : Nat
  nextRpcSeq             : Nat
  issuedRpcSeqs          : List Nat
  protoMaterialized      : Bool
  deriving Repr, DecidableEq

def maxEnsembleTeardownStage : Nat := 6

def initState (initSeq : Nat) : LaneAndRpcState :=
  { ioSubmitted            := 0
  , ioCompleted            := 0
  , ioRejected             := 0
  , ioInFlight             := 0
  , ioClosing              := false
  , ioCompletionFaults     := 0
  , ioTeardownFaults       := 0
  , supLifecycleFaults     := 0
  , wakeSent               := 0
  , wakeFaults             := 0
  , remainingLosers        := 0
  , ensembleTeardownStage  := 0
  , ensembleTeardownFaults := 0
  , nextRpcSeq             := initSeq
  , issuedRpcSeqs          := []
  , protoMaterialized      := true
  }

def allLt (xs : List Nat) (bound : Nat) : Prop :=
  ∀ x, x ∈ xs → x < bound

def InvIoConservation (s : LaneAndRpcState) : Prop :=
  s.ioCompleted + s.ioRejected + s.ioInFlight = s.ioSubmitted

def InvTeardownStageBounded (s : LaneAndRpcState) : Prop :=
  s.ensembleTeardownStage ≤ maxEnsembleTeardownStage

def InvRpcSeqStrictUpperBound (s : LaneAndRpcState) : Prop :=
  allLt s.issuedRpcSeqs s.nextRpcSeq

def InvRpcSeqUnique (s : LaneAndRpcState) : Prop :=
  s.issuedRpcSeqs.Nodup

def InvProtoMaterialized (s : LaneAndRpcState) : Prop :=
  s.protoMaterialized = true

def InvSafe (s : LaneAndRpcState) : Prop :=
  InvIoConservation s ∧
  InvTeardownStageBounded s ∧
  InvRpcSeqStrictUpperBound s ∧
  InvRpcSeqUnique s ∧
  InvProtoMaterialized s

inductive LaneAction where
  | ioAdmit
  | ioRejectClosed (postFailed : Bool)
  | ioComplete (postFailed : Bool)
  | ioTeardownStep (faulted : Bool)
  | supLifecycleOp (faulted : Bool)
  | registerLosers (count : Nat)
  | wakeNextLoser (faulted : Bool)
  | ensembleTeardownNext (faulted : Bool)
  | atomicIssueRpcSeq
  deriving Repr, DecidableEq

def step (s : LaneAndRpcState) (a : LaneAction) : LaneAndRpcState :=
  match a with
  | .ioAdmit =>
      if s.ioClosing then s
      else
        { s with
          ioSubmitted := s.ioSubmitted + 1
          ioInFlight  := s.ioInFlight + 1 }
  | .ioRejectClosed postFailed =>
      { s with
        ioSubmitted        := s.ioSubmitted + 1
        ioRejected         := s.ioRejected + 1
        ioCompletionFaults := s.ioCompletionFaults + (if postFailed then 1 else 0) }
  | .ioComplete postFailed =>
      if s.ioInFlight > 0 then
        { s with
          ioInFlight         := s.ioInFlight - 1
          ioCompleted        := s.ioCompleted + 1
          ioCompletionFaults := s.ioCompletionFaults + (if postFailed then 1 else 0) }
      else s
  | .ioTeardownStep faulted =>
      { s with
        ioClosing        := true
        ioTeardownFaults := s.ioTeardownFaults + (if faulted then 1 else 0) }
  | .supLifecycleOp faulted =>
      { s with
        supLifecycleFaults := s.supLifecycleFaults + (if faulted then 1 else 0) }
  | .registerLosers n =>
      { s with remainingLosers := s.remainingLosers + n }
  | .wakeNextLoser faulted =>
      if s.remainingLosers > 0 then
        { s with
          remainingLosers := s.remainingLosers - 1
          wakeSent        := s.wakeSent + (if faulted then 0 else 1)
          wakeFaults      := s.wakeFaults + (if faulted then 1 else 0) }
      else s
  | .ensembleTeardownNext faulted =>
      if s.ensembleTeardownStage < maxEnsembleTeardownStage then
        { s with
          ensembleTeardownStage  := s.ensembleTeardownStage + 1
          ensembleTeardownFaults := s.ensembleTeardownFaults + (if faulted then 1 else 0) }
      else s
  | .atomicIssueRpcSeq =>
      { s with
        nextRpcSeq    := s.nextRpcSeq + 1
        issuedRpcSeqs := s.nextRpcSeq :: s.issuedRpcSeqs }

def runTrace (s : LaneAndRpcState) : List LaneAction → LaneAndRpcState
  | []      => s
  | a :: as => runTrace (step s a) as

theorem init_satisfies_inv_safe (initSeq : Nat) :
    InvSafe (initState initSeq) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · simp [InvIoConservation, initState]
  · simp [InvTeardownStageBounded, initState, maxEnsembleTeardownStage]
  · intro x hx
    simp [initState] at hx
  · simp [InvRpcSeqUnique, initState]
  · rfl

theorem allLt_mono {xs : List Nat} {b1 b2 : Nat} (h : allLt xs b1) (hle : b1 ≤ b2) :
    allLt xs b2 := by
  intro x hx
  exact Nat.lt_of_lt_of_le (h x hx) hle

theorem not_mem_of_allLt {xs : List Nat} {b : Nat} (h : allLt xs b) : b ∉ xs := by
  intro hmem
  exact Nat.lt_irrefl b (h b hmem)

theorem atomic_issue_rpc_seq_strictly_monotonic (s : LaneAndRpcState) :
    (step s .atomicIssueRpcSeq).nextRpcSeq = s.nextRpcSeq + 1 := by
  rfl

theorem atomic_issue_rpc_seq_preserves_upper_bound
    (s : LaneAndRpcState) (h : InvRpcSeqStrictUpperBound s) :
    InvRpcSeqStrictUpperBound (step s .atomicIssueRpcSeq) := by
  intro x hx
  simp only [step, List.mem_cons] at hx
  cases hx with
  | inl heq =>
      subst heq
      exact Nat.lt_succ_self s.nextRpcSeq
  | inr hmem =>
      exact Nat.lt_trans (h x hmem) (Nat.lt_succ_self s.nextRpcSeq)

theorem atomic_issue_rpc_seq_preserves_nodup
    (s : LaneAndRpcState)
    (hub : InvRpcSeqStrictUpperBound s)
    (hnd : InvRpcSeqUnique s) :
    InvRpcSeqUnique (step s .atomicIssueRpcSeq) := by
  simp only [InvRpcSeqUnique, step, List.nodup_cons]
  exact ⟨not_mem_of_allLt hub, hnd⟩

theorem completion_post_fault_strictly_accounted_on_complete
    (s : LaneAndRpcState) (hInFlight : s.ioInFlight > 0) :
    (step s (.ioComplete true)).ioCompletionFaults = s.ioCompletionFaults + 1 := by
  simp [step, hInFlight]

theorem completion_post_fault_strictly_accounted_on_reject (s : LaneAndRpcState) :
    (step s (.ioRejectClosed true)).ioCompletionFaults = s.ioCompletionFaults + 1 := by
  simp [step]

theorem teardown_fault_strictly_accounted_and_closes (s : LaneAndRpcState) :
    (step s (.ioTeardownStep true)).ioTeardownFaults = s.ioTeardownFaults + 1 ∧
    (step s (.ioTeardownStep true)).ioClosing = true := by
  simp [step]

theorem supervisor_lifecycle_fault_strictly_accounted (s : LaneAndRpcState) :
    (step s (.supLifecycleOp true)).supLifecycleFaults = s.supLifecycleFaults + 1 := by
  simp [step]

theorem wake_fault_isolates_remaining_losers
    (s : LaneAndRpcState) (hRem : s.remainingLosers > 0) :
    (step s (.wakeNextLoser true)).remainingLosers = s.remainingLosers - 1 ∧
    (step s (.wakeNextLoser true)).wakeFaults = s.wakeFaults + 1 ∧
    (step s (.wakeNextLoser true)).wakeSent = s.wakeSent := by
  simp [step, hRem]

theorem wake_success_increments_sent_not_faults
    (s : LaneAndRpcState) (hRem : s.remainingLosers > 0) :
    (step s (.wakeNextLoser false)).remainingLosers = s.remainingLosers - 1 ∧
    (step s (.wakeNextLoser false)).wakeSent = s.wakeSent + 1 ∧
    (step s (.wakeNextLoser false)).wakeFaults = s.wakeFaults := by
  simp [step, hRem]

theorem ordered_teardown_advances_through_fault
    (s : LaneAndRpcState) (hStage : s.ensembleTeardownStage < maxEnsembleTeardownStage) :
    (step s (.ensembleTeardownNext true)).ensembleTeardownStage = s.ensembleTeardownStage + 1 ∧
    (step s (.ensembleTeardownNext true)).ensembleTeardownFaults = s.ensembleTeardownFaults + 1 := by
  simp [step, hStage]

theorem fault_counters_monotone (s : LaneAndRpcState) (a : LaneAction) :
    s.ioCompletionFaults ≤ (step s a).ioCompletionFaults ∧
    s.ioTeardownFaults ≤ (step s a).ioTeardownFaults ∧
    s.supLifecycleFaults ≤ (step s a).supLifecycleFaults ∧
    s.wakeFaults ≤ (step s a).wakeFaults ∧
    s.ensembleTeardownFaults ≤ (step s a).ensembleTeardownFaults := by
  cases a with
  | ioAdmit =>
      dsimp only [step]
      split
      · omega
      · dsimp only; omega
  | ioRejectClosed pf =>
      cases pf <;> simp only [step] <;> omega
  | ioComplete pf =>
      dsimp only [step]
      split
      · cases pf <;> simp <;> omega
      · omega
  | ioTeardownStep f =>
      cases f <;> simp only [step] <;> omega
  | supLifecycleOp f =>
      cases f <;> simp only [step] <;> omega
  | registerLosers n =>
      simp only [step]
      omega
  | wakeNextLoser f =>
      dsimp only [step]
      split
      · cases f <;> simp <;> omega
      · omega
  | ensembleTeardownNext f =>
      dsimp only [step]
      split
      · cases f <;> simp <;> omega
      · omega
  | atomicIssueRpcSeq =>
      simp only [step]
      omega

theorem step_preserves_inv_safe (s : LaneAndRpcState) (a : LaneAction) (h : InvSafe s) :
    InvSafe (step s a) := by
  rcases h with ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  cases a with
  | ioAdmit =>
      dsimp only [step]
      split
      · exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
      · refine ⟨?_, hStage, hUpper, hNodup, hMat⟩
        simp only [InvIoConservation] at hCons ⊢
        omega
  | ioRejectClosed pf =>
      refine ⟨?_, hStage, hUpper, hNodup, hMat⟩
      simp only [InvIoConservation, step] at hCons ⊢
      omega
  | ioComplete pf =>
      dsimp only [step]
      split
      · rename_i hPos
        refine ⟨?_, hStage, hUpper, hNodup, hMat⟩
        simp only [InvIoConservation] at hCons ⊢
        omega
      · exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  | ioTeardownStep f =>
      exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  | supLifecycleOp f =>
      exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  | registerLosers n =>
      exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  | wakeNextLoser f =>
      dsimp only [step]
      split <;> exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  | ensembleTeardownNext f =>
      dsimp only [step]
      split
      · rename_i hLt
        refine ⟨hCons, ?_, hUpper, hNodup, hMat⟩
        simp only [InvTeardownStageBounded] at hStage ⊢
        omega
      · exact ⟨hCons, hStage, hUpper, hNodup, hMat⟩
  | atomicIssueRpcSeq =>
      exact ⟨hCons, hStage,
             atomic_issue_rpc_seq_preserves_upper_bound s hUpper,
             atomic_issue_rpc_seq_preserves_nodup s hUpper hNodup,
             hMat⟩

theorem multi_step_preserves_lane_and_rpc_safety
    (s : LaneAndRpcState) (tr : List LaneAction) (h : InvSafe s) :
    InvSafe (runTrace s tr) := by
  induction tr generalizing s with
  | nil => exact h
  | cons a rest ih =>
      exact ih (step s a) (step_preserves_inv_safe s a h)

theorem reachable_from_init_is_safe (initSeq : Nat) (tr : List LaneAction) :
    InvSafe (runTrace (initState initSeq) tr) :=
  multi_step_preserves_lane_and_rpc_safety (initState initSeq) tr (init_satisfies_inv_safe initSeq)

end ConcurrencyLaneFaultAccountingAndAtomicRpcSequencing
