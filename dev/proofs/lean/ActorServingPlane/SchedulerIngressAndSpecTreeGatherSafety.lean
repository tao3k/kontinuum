-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ActorServingPlane.ProtocolC3AndEgressCompletionSafety

namespace Kontinuum.ActorServingPlaneProtocol
open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section E: Unbounded Lock-Free Three-State Scheduler Ingress Wake Gate -/

inductive IngressWakeSlot where
  | idle
  | wakePending
  | sleeping (gen : Nat)
  deriving DecidableEq, Repr

structure IngressGateState where
  wakeSlot              : IngressWakeSlot
  mutexHeldWhileSleep   : Bool
  submittedWork         : Nat
  drainedWork           : Nat
  nextGen               : Nat
  postedGen             : Nat
  wakeSignalsPosted     : Nat
  wakeFastSkips         : Nat
  shutdownActive        : Bool
  rejectedAfterShutdown : Nat
  deriving Repr

def IngressGateState.init : IngressGateState :=
  { wakeSlot              := .idle
    mutexHeldWhileSleep   := false
    submittedWork         := 0
    drainedWork           := 0
    nextGen               := 0
    postedGen             := 0
    wakeSignalsPosted     := 0
    wakeFastSkips         := 0
    shutdownActive        := false
    rejectedAfterShutdown := 0 }

inductive IngressOp where
  | producerEnqueueAndNotify
  | auxSignalerNotify
  | requestShutdownNotify
  | schedulerClearWakePending
  | schedulerArmSleep
  | schedulerCleanupCancel
  | schedulerDrain (batch : Nat)
  deriving DecidableEq, Repr

def notifyIngressGate (s : IngressGateState) : IngressGateState :=
  match s.wakeSlot with
  | .wakePending =>
    -- Busy fast path: read-only SeqCst observation skips RMW completely.
    { s with wakeFastSkips := s.wakeFastSkips + 1 }
  | .idle =>
    { s with
      wakeSlot      := .wakePending
      wakeFastSkips := s.wakeFastSkips + 1 }
  | .sleeping g =>
    { s with
      wakeSlot          := .wakePending
      postedGen         := g
      wakeSignalsPosted := s.wakeSignalsPosted + 1 }

def stepIngress (s : IngressGateState) (op : IngressOp) : IngressGateState :=
  match op with
  | .producerEnqueueAndNotify =>
    if s.shutdownActive then
      { s with rejectedAfterShutdown := s.rejectedAfterShutdown + 1 }
    else
      notifyIngressGate { s with submittedWork := s.submittedWork + 1 }
  | .auxSignalerNotify =>
    notifyIngressGate s
  | .requestShutdownNotify =>
    if s.shutdownActive then s
    else notifyIngressGate { s with shutdownActive := true }
  | .schedulerClearWakePending =>
    match s.wakeSlot with
    | .wakePending => { s with wakeSlot := .idle }
    | _            => s
  | .schedulerArmSleep =>
    match s.wakeSlot with
    | .idle =>
      if s.drainedWork = s.submittedWork ∧ s.shutdownActive = false then
        let g := s.nextGen + 1
        { s with
          wakeSlot            := .sleeping g
          nextGen             := g
          mutexHeldWhileSleep := false }
      else s
    | _ => s
  | .schedulerCleanupCancel =>
    match s.wakeSlot with
    | .sleeping _ => { s with wakeSlot := .idle, mutexHeldWhileSleep := false }
    | _           => s
  | .schedulerDrain batch =>
    let take := Nat.min batch (s.submittedWork - s.drainedWork)
    { s with drainedWork := s.drainedWork + take }

def replayIngress (s : IngressGateState) (ops : List IngressOp) : IngressGateState :=
  ops.foldl stepIngress s

def IngressInvariant (s : IngressGateState) : Prop :=
  s.mutexHeldWhileSleep = false ∧
  s.drainedWork ≤ s.submittedWork ∧
  s.postedGen ≤ s.nextGen ∧
  (∀ g, s.wakeSlot = .sleeping g →
    g = s.nextGen ∧
    s.postedGen < g ∧
    s.drainedWork = s.submittedWork ∧
    s.shutdownActive = false)

theorem ingressInitValid : IngressInvariant IngressGateState.init := by
  unfold IngressInvariant IngressGateState.init
  refine ⟨rfl, Nat.le_refl 0, Nat.le_refl 0, fun _ h => nomatch h⟩

private theorem notifyIngressPreserves
    (s : IngressGateState)
    (hMx : s.mutexHeldWhileSleep = false)
    (hDr : s.drainedWork ≤ s.submittedWork)
    (hPo : s.postedGen ≤ s.nextGen)
    (hSl : ∀ g, s.wakeSlot = .sleeping g → g = s.nextGen ∧ s.postedGen < g) :
    IngressInvariant (notifyIngressGate s) := by
  unfold IngressInvariant
  cases hW : s.wakeSlot with
  | idle =>
    simp [notifyIngressGate, hW]
    exact ⟨hMx, hDr, hPo⟩
  | wakePending =>
    simp [notifyIngressGate, hW]
    exact ⟨hMx, hDr, hPo⟩
  | sleeping g =>
    have ⟨hEq, _⟩ := hSl g hW
    simp [notifyIngressGate, hW]
    exact ⟨hMx, hDr, by omega⟩

theorem stepIngressPreservesInvariant
    (s : IngressGateState) (op : IngressOp)
    (hInv : IngressInvariant s) :
    IngressInvariant (stepIngress s op) := by
  rcases hInv with ⟨hMx, hDr, hPo, hSl⟩
  cases op with
  | producerEnqueueAndNotify =>
    by_cases hSd : s.shutdownActive
    · unfold IngressInvariant
      simp [stepIngress, hSd]
      refine ⟨hMx, hDr, hPo, ?_⟩
      intro g hW
      have ⟨_, _, _, hSdF⟩ := hSl g hW
      rw [hSd] at hSdF
      cases hSdF
    · simp [stepIngress, hSd]
      exact notifyIngressPreserves { s with submittedWork := s.submittedWork + 1, shutdownActive := false }
        hMx (by dsimp; omega) hPo (fun g hW => let ⟨hEq, hLt, _, _⟩ := hSl g hW; ⟨hEq, hLt⟩)
  | auxSignalerNotify =>
    exact notifyIngressPreserves s hMx hDr hPo
      (fun g hW => let ⟨hEq, hLt, _, _⟩ := hSl g hW; ⟨hEq, hLt⟩)
  | requestShutdownNotify =>
    by_cases hSd : s.shutdownActive
    · unfold IngressInvariant
      simp [stepIngress, hSd]
      refine ⟨hMx, hDr, hPo, ?_⟩
      intro g hW
      have ⟨_, _, _, hSdF⟩ := hSl g hW
      rw [hSd] at hSdF
      cases hSdF
    · simp [stepIngress, hSd]
      exact notifyIngressPreserves { s with shutdownActive := true }
        hMx hDr hPo (fun g hW => let ⟨hEq, hLt, _, _⟩ := hSl g hW; ⟨hEq, hLt⟩)
  | schedulerClearWakePending =>
    unfold IngressInvariant
    cases hW : s.wakeSlot <;> simp [stepIngress, hW]
    · exact ⟨hMx, hDr, hPo⟩
    · exact ⟨hMx, hDr, hPo⟩
    · exact ⟨hMx, hDr, hPo, hSl _ hW⟩
  | schedulerArmSleep =>
    unfold IngressInvariant
    cases hW : s.wakeSlot
    · by_cases hCond : s.drainedWork = s.submittedWork ∧ s.shutdownActive = false
      · simp [stepIngress, hW, hCond]
        exact ⟨by omega, by omega⟩
      · simp [stepIngress, hW, hCond]
        exact ⟨hMx, hDr, hPo⟩
    · simp [stepIngress, hW]
      exact ⟨hMx, hDr, hPo⟩
    · simp [stepIngress, hW]
      exact ⟨hMx, hDr, hPo, hSl _ hW⟩
  | schedulerCleanupCancel =>
    unfold IngressInvariant
    cases hW : s.wakeSlot <;> simp [stepIngress, hW]
    · exact ⟨hMx, hDr, hPo⟩
    · exact ⟨hMx, hDr, hPo⟩
    · exact ⟨hDr, hPo⟩
  | schedulerDrain batch =>
    unfold IngressInvariant
    simp [stepIngress]
    have hMin : Nat.min batch (s.submittedWork - s.drainedWork) ≤ s.submittedWork - s.drainedWork :=
      Nat.min_le_right _ _
    refine ⟨hMx, by omega, hPo, ?_⟩
    intro g hW
    have ⟨hEq, hLt, hEqW, hSdF⟩ := hSl g hW
    exact ⟨hEq, hLt, by omega, hSdF⟩

theorem unboundedIngressWakeGateSound
    (ops : List IngressOp) :
    IngressInvariant (replayIngress IngressGateState.init ops) := by
  have go : ∀ (s : IngressGateState) (xs : List IngressOp),
      IngressInvariant s → IngressInvariant (xs.foldl stepIngress s) := by
    intro s xs
    induction xs generalizing s with
    | nil => intro h; exact h
    | cons op rest ih =>
      intro h
      exact ih (stepIngress s op) (stepIngressPreservesInvariant s op h)
  exact go IngressGateState.init ops ingressInitValid

/-! ## Section F: Unbounded Zero-Thread DirectReplyPeer Spec-Tree Gather & Causality -/

structure SpecTreeGatherState where
  branchCount    : Nat
  maxNodes       : Nat
  nextNode       : Nat
  settledMask    : Nat → Bool
  settledCount   : Nat
  donePosted     : Nat
  duplicateDrops : Nat
  parentOf       : Nat → Nat
  depthOf        : Nat → Nat
  deriving Inhabited

def SpecTreeGatherState.init (branchCount maxNodes : Nat) : SpecTreeGatherState :=
  { branchCount    := branchCount
    maxNodes       := maxNodes
    nextNode       := 1
    settledMask    := fun _ => false
    settledCount   := 0
    donePosted     := if branchCount = 0 then 1 else 0
    duplicateDrops := 0
    parentOf       := fun _ => 0
    depthOf        := fun _ => 0 }

inductive SpecTreeOp where
  | appendNode (parentIdx : Nat)
  | directReplySettle (branchIdx : Nat)
  deriving DecidableEq, Repr

def stepSpecTree (s : SpecTreeGatherState) (op : SpecTreeOp) : SpecTreeGatherState :=
  match op with
  | .appendNode parentIdx =>
    if s.nextNode < s.maxNodes ∧ parentIdx < s.nextNode then
      let idx := s.nextNode
      let pd  := s.depthOf parentIdx
      { s with
        nextNode := idx + 1
        parentOf := fun k => if k = idx then parentIdx else s.parentOf k
        depthOf  := fun k => if k = idx then pd + 1 else s.depthOf k }
    else s
  | .directReplySettle branchIdx =>
    if branchIdx < s.branchCount then
      if s.settledMask branchIdx then
        { s with duplicateDrops := s.duplicateDrops + 1 }
      else
        let nextSettled := s.settledCount + 1
        { s with
          settledMask  := fun b => if b = branchIdx then true else s.settledMask b
          settledCount := nextSettled
          donePosted   := if nextSettled = s.branchCount then s.donePosted + 1 else s.donePosted }
    else
      { s with duplicateDrops := s.duplicateDrops + 1 }

def replaySpecTree (s : SpecTreeGatherState) (ops : List SpecTreeOp) : SpecTreeGatherState :=
  ops.foldl stepSpecTree s

def countSettledBelow (mask : Nat → Bool) : Nat → Nat
  | 0     => 0
  | k + 1 => countSettledBelow mask k + (if mask k then 1 else 0)

private theorem countSettledBelowUpdateNew
    (mask : Nat → Bool) (n idx : Nat)
    (hLt : idx < n) (hFalse : mask idx = false) :
    countSettledBelow (fun b => if b = idx then true else mask b) n =
    countSettledBelow mask n + 1 := by
  induction n with
  | zero => omega
  | succ k ih =>
    unfold countSettledBelow
    by_cases hEq : k = idx
    · subst hEq
      have hSame : countSettledBelow (fun b => if b = k then true else mask b) k =
                   countSettledBelow mask k := by
        have go : ∀ m, m ≤ k →
            countSettledBelow (fun b => if b = k then true else mask b) m =
            countSettledBelow mask m := by
          intro m hm
          induction m with
          | zero => rfl
          | succ j ihj =>
            unfold countSettledBelow
            have hNe : j ≠ k := by omega
            simp only [hNe, ite_false]
            rw [ihj (by omega)]
        exact go k (Nat.le_refl k)
      simp only [ite_true, hSame, hFalse]
      rfl
    · have hLtK : idx < k := by omega
      simp only [hEq, ite_false]
      rw [ih hLtK]
      cases mask k <;> omega

private theorem countSettledBelowLe
    (mask : Nat → Bool) (n : Nat) :
    countSettledBelow mask n ≤ n := by
  induction n with
  | zero => exact Nat.le_refl 0
  | succ k ih =>
    unfold countSettledBelow
    cases mask k <;> simp <;> omega

def SpecTreeInvariant (s : SpecTreeGatherState) : Prop :=
  1 ≤ s.nextNode ∧
  s.nextNode ≤ s.maxNodes ∧
  s.settledCount = countSettledBelow s.settledMask s.branchCount ∧
  s.settledCount ≤ s.branchCount ∧
  (s.settledCount < s.branchCount → s.donePosted = 0) ∧
  (s.settledCount = s.branchCount → s.donePosted = 1) ∧
  (∀ i, 1 ≤ i → i < s.nextNode →
    s.parentOf i < i ∧ s.depthOf i = s.depthOf (s.parentOf i) + 1)

theorem specTreeInitValid
    (branchCount maxNodes : Nat)
    (hCap : 1 ≤ maxNodes) :
    SpecTreeInvariant (SpecTreeGatherState.init branchCount maxNodes) := by
  have hZero : countSettledBelow (fun _ => false) branchCount = 0 := by
    induction branchCount with
    | zero => rfl
    | succ k ih => simp [countSettledBelow, ih]
  unfold SpecTreeInvariant SpecTreeGatherState.init
  dsimp only
  refine ⟨Nat.le_refl 1, hCap, hZero.symm, Nat.zero_le _, ?_, ?_, ?_⟩
  · intro hLt
    have hNe : branchCount ≠ 0 := by omega
    simp only [hNe, ite_false]
  · intro hEq
    have hZ : branchCount = 0 := by omega
    simp only [hZ, ite_true]
  · intro i hGe hLt
    omega

theorem stepSpecTreePreservesInvariant
    (s : SpecTreeGatherState) (op : SpecTreeOp)
    (hInv : SpecTreeInvariant s) :
    SpecTreeInvariant (stepSpecTree s op) := by
  rcases hInv with ⟨hGe1, hLeMax, hCntEq, hCntLe, hBefore, hAt, hCausal⟩
  unfold SpecTreeInvariant
  cases op with
  | appendNode parentIdx =>
    by_cases hCond : s.nextNode < s.maxNodes ∧ parentIdx < s.nextNode
    · simp only [stepSpecTree, hCond, and_self, ite_true]
      refine ⟨by omega, by omega, hCntEq, hCntLe, hBefore, hAt, ?_⟩
      intro i hI1 hILt
      by_cases hIsNew : i = s.nextNode
      · subst hIsNew
        have hPNe : parentIdx ≠ s.nextNode := by omega
        simp only [ite_true, hPNe, ite_false]
        exact ⟨hCond.2, trivial⟩
      · have hOldLt : i < s.nextNode := by omega
        have ⟨hPLt, hDep⟩ := hCausal i hI1 hOldLt
        have hPNe : s.parentOf i ≠ s.nextNode := by omega
        simp only [hIsNew, hPNe, ite_false]
        exact ⟨hPLt, hDep⟩
    · simp only [stepSpecTree, hCond, ite_false]
      exact ⟨hGe1, hLeMax, hCntEq, hCntLe, hBefore, hAt, hCausal⟩
  | directReplySettle branchIdx =>
    by_cases hIn : branchIdx < s.branchCount
    · by_cases hSeen : s.settledMask branchIdx = true
      · simp only [stepSpecTree, hIn, hSeen, ite_true]
        exact ⟨hGe1, hLeMax, hCntEq, hCntLe, hBefore, hAt, hCausal⟩
      · have hFalse : s.settledMask branchIdx = false := by
          cases hB : s.settledMask branchIdx
          · rfl
          · exact absurd hB hSeen
        have hNewCnt := countSettledBelowUpdateNew s.settledMask s.branchCount branchIdx hIn hFalse
        have hNewLe := countSettledBelowLe (fun b => if b = branchIdx then true else s.settledMask b) s.branchCount
        have hOldLt : s.settledCount < s.branchCount := by omega
        have hDone0 := hBefore hOldLt
        simp only [stepSpecTree, hIn, hFalse, Bool.false_eq_true, ite_true, ite_false]
        refine ⟨hGe1, hLeMax, by omega, by omega, ?_, ?_, hCausal⟩
        · intro hStillLt
          have hNe : s.settledCount + 1 ≠ s.branchCount := by omega
          simp only [hNe, ite_false, hDone0]
        · intro hReach
          simp only [hReach, ite_true, hDone0]
    · simp only [stepSpecTree, hIn, ite_false]
      exact ⟨hGe1, hLeMax, hCntEq, hCntLe, hBefore, hAt, hCausal⟩

theorem unboundedSpecTreeGatherAndCausalitySound
    (branchCount maxNodes : Nat) (hCap : 1 ≤ maxNodes)
    (ops : List SpecTreeOp) :
    SpecTreeInvariant (replaySpecTree (SpecTreeGatherState.init branchCount maxNodes) ops) := by
  have go : ∀ (s : SpecTreeGatherState) (xs : List SpecTreeOp),
      SpecTreeInvariant s → SpecTreeInvariant (xs.foldl stepSpecTree s) := by
    intro s xs
    induction xs generalizing s with
    | nil => intro h; exact h
    | cons op rest ih =>
      intro h
      exact ih (stepSpecTree s op) (stepSpecTreePreservesInvariant s op h)
  exact go (SpecTreeGatherState.init branchCount maxNodes) ops (specTreeInitValid branchCount maxNodes hCap)


end Kontinuum.ActorServingPlaneProtocol
