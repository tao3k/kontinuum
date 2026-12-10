/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ServingPlane
  Feature:   NativeActorServingPlaneProtocol

  Unbounded Universal Safety Proofs for Native Gerbil-SMP Zero-Condvar Serving
  Planes (`server/scheduler-plane/serve-egress-mailbox.ss`,
  `server/scheduler-plane/serve-ingress-lifecycle.ss`,
  `server/scheduler-plane/scheduler-ingress-admit.ss`,
  `server/speculative-plane/spec-egress-broker.ss`,
  `server/speculative-plane/spec-tree-actors.ss`), mechanized on
  `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL four serving-plane
      protocol tiers, ALL arbitrary-length hot-slot mutation traces, ALL
      arbitrary producer/waiter counts for the lock-free multi-waiter broadcast
      egress Completion gate and Dekker close-drain conservation, ALL arbitrary
      signaler counts and epoch lengths for the lock-free three-state scheduler
      ingress wake gate (zero mutex held while sleeping), and ALL arbitrary
      branch counts and node capacities for zero-thread DirectReplyPeer
      speculative tree gather exact-once countdown and topological causality.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      micro-step interleavings across concurrent waiters, producers, closer,
      scheduler ingress signalers, and duplicate-reply DirectReplyPeer storms.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorServingPlaneProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Native Serving-Plane Protocol C3 Precedence & SlotSpec -/

def nativeServingPlaneHierarchy : List (String × List String) :=
  [ ("base-native-actor-serving-plane",         [])
  , ("multi-waiter-egress-completion-gate",     ["base-native-actor-serving-plane"])
  , ("three-state-ingress-completion-gate",     ["multi-waiter-egress-completion-gate"])
  , ("direct-reply-spec-tree-gather",           ["three-state-ingress-completion-gate"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeServingPlaneHierarchy "direct-reply-spec-tree-gather").toOption ==
  some [ "direct-reply-spec-tree-gather"
       , "three-state-ingress-completion-gate"
       , "multi-waiter-egress-completion-gate"
       , "base-native-actor-serving-plane" ]

def optServingPlaneMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeServingPlaneProtocol
    (specTreeOpt ingressOpt egressOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optServingPlaneMethod specTreeOpt)
    (Method.compose (optServingPlaneMethod ingressOpt)
      (Method.compose (optServingPlaneMethod egressOpt) baseSpec.toMethod))

theorem directReplySpecTreeWins
    (v : α)
    (ingressOpt egressOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeServingPlaneProtocol (some (.constant v)) ingressOpt egressOpt baseSpec self fallback = v :=
  rfl

theorem threeStateIngressWinsOverEgress
    (v : α)
    (egressOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeServingPlaneProtocol none (some (.constant v)) egressOpt baseSpec self fallback = v :=
  rfl

theorem multiWaiterEgressWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeServingPlaneProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive ServingPlaneSlot where
  | serverCondvarBudget
  | runtimeConcurrencyCondvarBudget
  | actorProtocolCondvarBudget
  | rawMutexBudget
  | cacheLinePadSlots
  | egressWakeEpochSlot
  | ingressWakeStateSlot
  | specTreeGatherRemainingSlot
  deriving DecidableEq, Repr

def ServingPlaneSlot.isCold : ServingPlaneSlot → Bool
  | .serverCondvarBudget             => true
  | .runtimeConcurrencyCondvarBudget => true
  | .actorProtocolCondvarBudget      => true
  | .rawMutexBudget                  => true
  | .cacheLinePadSlots               => true
  | .egressWakeEpochSlot             => false
  | .ingressWakeStateSlot            => false
  | .specTreeGatherRemainingSlot     => false

abbrev SppVal   := fun (_ : ServingPlaneSlot) => Nat
abbrev SppState := State ServingPlaneSlot SppVal
abbrev SppPatch := Patch ServingPlaneSlot SppVal

private def zeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def cachePadDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≥ 16), display := toString }

private def unrestrictedNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def servingPlaneRecordDesc : RecordDescription ServingPlaneSlot SppVal :=
  { name := "KontinuumNativeActorServingPlane"
    keys :=
      [ .serverCondvarBudget, .runtimeConcurrencyCondvarBudget
      , .actorProtocolCondvarBudget, .rawMutexBudget, .cacheLinePadSlots
      , .egressWakeEpochSlot, .ingressWakeStateSlot, .specTreeGatherRemainingSlot ]
    label := fun
      | .serverCondvarBudget             => "server-condvar-budget"
      | .runtimeConcurrencyCondvarBudget => "runtime-concurrency-condvar-budget"
      | .actorProtocolCondvarBudget      => "actor-protocol-condvar-budget"
      | .rawMutexBudget                  => "raw-mutex-budget"
      | .cacheLinePadSlots               => "cache-line-pad-slots"
      | .egressWakeEpochSlot             => "egress-wake-epoch-slot"
      | .ingressWakeStateSlot            => "ingress-wake-state-slot"
      | .specTreeGatherRemainingSlot     => "spec-tree-gather-remaining-slot"
    field := fun
      | .serverCondvarBudget             => zeroBudgetDesc      "server-condvar-budget-zero"
      | .runtimeConcurrencyCondvarBudget => zeroBudgetDesc      "runtime-condvar-budget-zero"
      | .actorProtocolCondvarBudget      => zeroBudgetDesc      "actor-condvar-budget-zero"
      | .rawMutexBudget                  => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .cacheLinePadSlots               => cachePadDesc        "cache-line-pad-slots-min"
      | .egressWakeEpochSlot             => unrestrictedNatDesc "egress-wake-epoch-nat"
      | .ingressWakeStateSlot            => unrestrictedNatDesc "ingress-wake-state-nat"
      | .specTreeGatherRemainingSlot     => unrestrictedNatDesc "spec-tree-gather-rem-nat" }

theorem hotIngressWakeUpdatePreservesColdSlots
    (rec : Record ServingPlaneSlot SppVal)
    (nextWakeState : Nat)
    (hAcc : servingPlaneRecordDesc.accepts rec = true)
    (other : ServingPlaneSlot)
    (hNe : other ≠ .ingressWakeStateSlot) :
    (servingPlaneRecordDesc.set rec .ingressWakeStateSlot nextWakeState).map
        servingPlaneRecordDesc.accepts = .ok true ∧
    (servingPlaneRecordDesc.set rec .ingressWakeStateSlot nextWakeState).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : servingPlaneRecordDesc.keys.any
      (fun candidate => decide (candidate = ServingPlaneSlot.ingressWakeStateSlot)) = true := by
    decide
  have hField : (servingPlaneRecordDesc.field .ingressWakeStateSlot).accepts nextWakeState = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      servingPlaneRecordDesc rec .ingressWakeStateSlot nextWakeState hAcc hDecl hField,
    RecordDescription.set_lookup_other
      servingPlaneRecordDesc rec .ingressWakeStateSlot other nextWakeState hNe hDecl hField
  ⟩

def SppPatch.noop : SppPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldSppPatches (ps : List SppPatch) : SppPatch :=
  ps.foldl Patch.then SppPatch.noop

def HotSppPatch (p : SppPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotSppPatch
    (acc : SppPatch) (ps : List SppPatch)
    (hAcc : HotSppPatch acc)
    (hAll : ∀ p ∈ ps, HotSppPatch p) :
    HotSppPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
    apply ih (acc.then p)
    · intro k hk
      rcases List.mem_append.mp hk with hInA | hInP
      · exact hAcc k hInA
      · exact hAll p (List.mem_cons_self ..) k hInP
    · intro q hq
      exact hAll q (List.mem_cons_of_mem p hq)

theorem unboundedHotSppPatchesPreserveColdSlots
    (ps : List SppPatch)
    (hHot : ∀ p ∈ ps, HotSppPatch p)
    (st : SppState)
    (slot : ServingPlaneSlot)
    (hCold : slot.isCold = true) :
    (foldSppPatches ps).apply st slot = st slot := by
  have hAllHot : HotSppPatch (foldSppPatches ps) :=
    foldlHotSppPatch SppPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldSppPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblZeroCondvarServingPlaneContract : Obligation ServingPlaneSlot SppVal where
  dependencies :=
    [ .serverCondvarBudget, .runtimeConcurrencyCondvarBudget
    , .actorProtocolCondvarBudget, .rawMutexBudget, .cacheLinePadSlots ]
  holds := fun st =>
    st .serverCondvarBudget = 0 ∧
    st .runtimeConcurrencyCondvarBudget = 0 ∧
    st .actorProtocolCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .cacheLinePadSlots ≥ 16
  stable := by
    intro before after hAgree hHolds
    have hSv := hAgree .serverCondvarBudget (by simp)
    have hRt := hAgree .runtimeConcurrencyCondvarBudget (by simp)
    have hAp := hAgree .actorProtocolCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hCp := hAgree .cacheLinePadSlots (by simp)
    rw [← hSv, ← hRt, ← hAp, ← hRm, ← hCp]
    exact hHolds

def hotSppAtomicStepPatch
    (nextEgressEpoch nextIngressWake nextGatherRem : Nat) :
    SppPatch where
  apply := fun st k => match k with
    | .egressWakeEpochSlot         => nextEgressEpoch
    | .ingressWakeStateSlot        => nextIngressWake
    | .specTreeGatherRemainingSlot => nextGatherRem
    | other                        => st other
  touched := [.egressWakeEpochSlot, .ingressWakeStateSlot, .specTreeGatherRemainingSlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotSppAtomicStepPreservesZeroCondvarObligation
    (st : SppState)
    (nextEgressEpoch nextIngressWake nextGatherRem : Nat)
    (hHold : oblZeroCondvarServingPlaneContract.holds st) :
    oblZeroCondvarServingPlaneContract.holds
      ((hotSppAtomicStepPatch nextEgressEpoch nextIngressWake nextGatherRem).apply st) := by
  apply oblZeroCondvarServingPlaneContract.stable st
    ((hotSppAtomicStepPatch nextEgressEpoch nextIngressWake nextGatherRem).apply st)
  · intro k hk
    simp [oblZeroCondvarServingPlaneContract] at hk
    rcases hk with rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHold

/-! ## Section C: SharedCellRefinement & ComponentPublication Permanence -/

theorem sharedEgressHandleCellSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedEgressHandleCellWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure ServingPlaneCert where
  serverCondvarCount             : Nat
  runtimeConcurrencyCondvarCount : Nat
  actorProtocolCondvarCount      : Nat
  rawMutexCount                  : Nat
  cacheLinePadSlotCount          : Nat
  deriving DecidableEq, Repr

def servingPlaneCertAdmissible (c : ServingPlaneCert) : Bool :=
  decide (c.serverCondvarCount = 0 ∧
          c.runtimeConcurrencyCondvarCount = 0 ∧
          c.actorProtocolCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.cacheLinePadSlotCount ≥ 16)

def publishServingPlaneOnce
    (currentHead : Option ServingPlaneCert)
    (cand : ServingPlaneCert) :
    Result (Option ServingPlaneCert) :=
  installChecked (none : Option ServingPlaneCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (servingPlaneCertAdmissible cand)

theorem publishServingPlaneFailsClosed
    (currentHead : Option ServingPlaneCert)
    (cand : ServingPlaneCert)
    (hRej : servingPlaneCertAdmissible cand = false) :
    publishServingPlaneOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishServingPlaneOnce, installChecked, install, hRej]

theorem publishServingPlanePermanent
    (existing cand : ServingPlaneCert) :
    publishServingPlaneOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishServingPlaneOnce, installChecked, install]

/-! ## Section D: Unbounded Multi-Waiter Lock-Free Egress Completion Gate & Close Conservation -/

inductive EgressClosePhase where
  | openStream
  | closingStream
  | closedStream
  deriving DecidableEq, Repr

inductive EgressWakeGate where
  | idle
  | armed (epoch : Nat)
  deriving DecidableEq, Repr

structure EgressMailboxState where
  closePhase        : EgressClosePhase
  activePushes      : Nat
  enqueuedNormal    : Nat
  enqueuedDone      : Nat
  dequeuedTotal     : Nat
  droppedAfterClose : Nat
  activeWaiters     : Nat
  wakeGate          : EgressWakeGate
  nextEpoch         : Nat
  postedEpoch       : Nat
  reclaimClaimed    : Bool
  reclaimWinners    : Nat
  deriving Repr

def EgressMailboxState.init : EgressMailboxState :=
  { closePhase        := .openStream
    activePushes      := 0
    enqueuedNormal    := 0
    enqueuedDone      := 0
    dequeuedTotal     := 0
    droppedAfterClose := 0
    activeWaiters     := 0
    wakeGate          := .idle
    nextEpoch         := 0
    postedEpoch       := 0
    reclaimClaimed    := false
    reclaimWinners    := 0 }

inductive EgressOp where
  | pushNormalEnter
  | pushNormalCommit
  | pushNormalRejectLate
  | pushCloseClaim
  | pushClosePublishDone
  | pushCloseDuplicate
  | popDequeue
  | waiterEnterAndArm
  | waiterLeave
  | claimReclaim
  deriving DecidableEq, Repr

def stepEgress (s : EgressMailboxState) (op : EgressOp) : EgressMailboxState :=
  match op with
  | .pushNormalEnter =>
    match s.closePhase with
    | .openStream => { s with activePushes := s.activePushes + 1 }
    | _           => { s with droppedAfterClose := s.droppedAfterClose + 1 }
  | .pushNormalCommit =>
    if s.activePushes > 0 then
      match s.closePhase with
      | .openStream =>
        match s.wakeGate with
        | .armed e =>
          { s with
            activePushes   := s.activePushes - 1
            enqueuedNormal := s.enqueuedNormal + 1
            wakeGate       := .idle
            postedEpoch    := e }
        | .idle =>
          { s with
            activePushes   := s.activePushes - 1
            enqueuedNormal := s.enqueuedNormal + 1 }
      | .closingStream =>
        -- In-flight push that entered before close CAS completes BEFORE terminal done is enqueued.
        match s.wakeGate with
        | .armed e =>
          { s with
            activePushes   := s.activePushes - 1
            enqueuedNormal := s.enqueuedNormal + 1
            wakeGate       := .idle
            postedEpoch    := e }
        | .idle =>
          { s with
            activePushes   := s.activePushes - 1
            enqueuedNormal := s.enqueuedNormal + 1 }
      | .closedStream =>
        { s with
          activePushes      := s.activePushes - 1
          droppedAfterClose := s.droppedAfterClose + 1 }
    else s
  | .pushNormalRejectLate =>
    match s.closePhase with
    | .openStream => s
    | _           => { s with droppedAfterClose := s.droppedAfterClose + 1 }
  | .pushCloseClaim =>
    match s.closePhase with
    | .openStream => { s with closePhase := .closingStream }
    | _           => { s with droppedAfterClose := s.droppedAfterClose + 1 }
  | .pushClosePublishDone =>
    match s.closePhase with
    | .closingStream =>
      if s.activePushes = 0 then
        match s.wakeGate with
        | .armed e =>
          { s with
            closePhase   := .closedStream
            enqueuedDone := s.enqueuedDone + 1
            wakeGate     := .idle
            postedEpoch  := e }
        | .idle =>
          { s with
            closePhase   := .closedStream
            enqueuedDone := s.enqueuedDone + 1 }
      else s
    | _ => s
  | .pushCloseDuplicate =>
    match s.closePhase with
    | .openStream => s
    | _           => { s with droppedAfterClose := s.droppedAfterClose + 1 }
  | .popDequeue =>
    if s.dequeuedTotal < s.enqueuedNormal + s.enqueuedDone then
      { s with dequeuedTotal := s.dequeuedTotal + 1 }
    else s
  | .waiterEnterAndArm =>
    match s.wakeGate with
    | .idle =>
      let e := s.nextEpoch + 1
      { s with
        activeWaiters := s.activeWaiters + 1
        wakeGate      := .armed e
        nextEpoch     := e }
    | .armed e =>
      -- Multi-waiter piggyback onto the active epoch Completion without overwriting it.
      { s with
        activeWaiters := s.activeWaiters + 1
        wakeGate      := .armed e }
  | .waiterLeave =>
    if s.activeWaiters > 0 then
      { s with activeWaiters := s.activeWaiters - 1 }
    else s
  | .claimReclaim =>
    if s.reclaimClaimed then s
    else { s with reclaimClaimed := true, reclaimWinners := s.reclaimWinners + 1 }

def replayEgress (s : EgressMailboxState) (ops : List EgressOp) : EgressMailboxState :=
  ops.foldl stepEgress s

def EgressInvariant (s : EgressMailboxState) : Prop :=
  (s.closePhase = .openStream → s.enqueuedDone = 0) ∧
  (s.closePhase = .closingStream → s.enqueuedDone = 0) ∧
  (s.closePhase = .closedStream → s.enqueuedDone = 1 ∧ s.activePushes = 0) ∧
  s.dequeuedTotal ≤ s.enqueuedNormal + s.enqueuedDone ∧
  s.postedEpoch ≤ s.nextEpoch ∧
  (∀ e, s.wakeGate = .armed e → e = s.nextEpoch ∧ s.postedEpoch < e) ∧
  (s.reclaimClaimed = false → s.reclaimWinners = 0) ∧
  (s.reclaimClaimed = true → s.reclaimWinners = 1)

theorem egressInitValid : EgressInvariant EgressMailboxState.init := by
  simp [EgressInvariant, EgressMailboxState.init]

theorem stepEgressPreservesInvariant
    (s : EgressMailboxState) (op : EgressOp)
    (hInv : EgressInvariant s) :
    EgressInvariant (stepEgress s op) := by
  rcases hInv with ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  unfold EgressInvariant
  cases op with
  | pushNormalEnter =>
    cases hPh : s.closePhase <;> simp [stepEgress, hPh]
    · exact ⟨hOpen hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosing hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosed hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | pushNormalCommit =>
    by_cases hAct : s.activePushes > 0
    · cases hPh : s.closePhase
      · cases hWg : s.wakeGate with
        | idle =>
          simp [stepEgress, hAct, hPh, hWg]
          exact ⟨hOpen hPh, Nat.le_trans hDeq (by omega), hEpoch, hRecF, hRecT⟩
        | armed e =>
          have ⟨hEq, _⟩ := hArmed e hWg
          simp [stepEgress, hAct, hPh, hWg]
          exact ⟨hOpen hPh, Nat.le_trans hDeq (by omega), by omega, hRecF, hRecT⟩
      · cases hWg : s.wakeGate with
        | idle =>
          simp [stepEgress, hAct, hPh, hWg]
          exact ⟨hClosing hPh, Nat.le_trans hDeq (by omega), hEpoch, hRecF, hRecT⟩
        | armed e =>
          have ⟨hEq, _⟩ := hArmed e hWg
          simp [stepEgress, hAct, hPh, hWg]
          exact ⟨hClosing hPh, Nat.le_trans hDeq (by omega), by omega, hRecF, hRecT⟩
      · have ⟨_, hZero⟩ := hClosed hPh
        omega
    · simp [stepEgress, hAct]
      exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | pushNormalRejectLate =>
    cases hPh : s.closePhase <;> simp [stepEgress, hPh]
    · exact ⟨hOpen hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosing hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosed hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | pushCloseClaim =>
    cases hPh : s.closePhase <;> simp [stepEgress, hPh]
    · exact ⟨hOpen hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosing hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosed hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | pushClosePublishDone =>
    cases hPh : s.closePhase
    · simp [stepEgress, hPh]
      exact ⟨hOpen hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · by_cases hZero : s.activePushes = 0
      · cases hWg : s.wakeGate with
        | idle =>
          have hDone0 := hClosing hPh
          simp [stepEgress, hPh, hZero, hWg]
          exact ⟨by omega, Nat.le_trans hDeq (by omega), hEpoch, hRecF, hRecT⟩
        | armed e =>
          have hDone0 := hClosing hPh
          have ⟨hEq, _⟩ := hArmed e hWg
          simp [stepEgress, hPh, hZero, hWg]
          exact ⟨by omega, Nat.le_trans hDeq (by omega), by omega, hRecF, hRecT⟩
      · simp [stepEgress, hPh, hZero]
        exact ⟨hClosing hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · simp [stepEgress, hPh]
      exact ⟨hClosed hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | pushCloseDuplicate =>
    cases hPh : s.closePhase <;> simp [stepEgress, hPh]
    · exact ⟨hOpen hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosing hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · exact ⟨hClosed hPh, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | popDequeue =>
    by_cases hAvail : s.dequeuedTotal < s.enqueuedNormal + s.enqueuedDone
    · simp [stepEgress, hAvail]
      exact ⟨hOpen, hClosing, hClosed, by omega, hEpoch, hArmed, hRecF, hRecT⟩
    · simp [stepEgress, hAvail]
      exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | waiterEnterAndArm =>
    cases hWg : s.wakeGate with
    | idle =>
      simp [stepEgress, hWg]
      exact ⟨hOpen, hClosing, hClosed, hDeq, by omega, by omega, hRecF, hRecT⟩
    | armed e =>
      have ⟨hEq, hLt⟩ := hArmed e hWg
      simp [stepEgress, hWg]
      exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, ⟨hEq, hLt⟩, hRecF, hRecT⟩
  | waiterLeave =>
    by_cases hPos : s.activeWaiters > 0
    · simp [stepEgress, hPos]
      exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
    · simp [stepEgress, hPos]
      exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, hRecF, hRecT⟩
  | claimReclaim =>
    cases hRec : s.reclaimClaimed <;> simp [stepEgress, hRec]
    · exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, by have := hRecF hRec; omega⟩
    · exact ⟨hOpen, hClosing, hClosed, hDeq, hEpoch, hArmed, hRecT hRec⟩

theorem unboundedEgressMailboxSound
    (ops : List EgressOp) :
    EgressInvariant (replayEgress EgressMailboxState.init ops) := by
  have go : ∀ (s : EgressMailboxState) (xs : List EgressOp),
      EgressInvariant s → EgressInvariant (xs.foldl stepEgress s) := by
    intro s xs
    induction xs generalizing s with
    | nil => intro h; exact h
    | cons op rest ih =>
      intro h
      exact ih (stepEgress s op) (stepEgressPreservesInvariant s op h)
  exact go EgressMailboxState.init ops egressInitValid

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

end Kontinuum.NativeActorServingPlaneProtocol
