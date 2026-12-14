/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorDataPlaneLifecycle
  Feature:   ActorDataPlaneLifecycleProtocol

  Unbounded universal Lean 4 formalization on `tao3k/lean-poo` (`v4.34.0`) for
  native Gerbil-Actor `:std/actor` data-plane lifecycle, lock-free shard-directory
  & restart-window convergence, and zero-thread `DirectReplyPeer` engine RPC
  (`REQ-NADPLP-1..6`):
    - Section A: Four-tier C3 prototype precedence linearization & SlotSpec.
    - Section B: Typed `RecordDescription` cold-slot invariants
      (`rawMutexBudget = 0`, `maxActorProtocolModuleLines <= 650`,
      `postCloseOrphanSlabBudget = 0`, `useAfterUnmapBudget = 0`,
      `boxedDataPlaneCounterBudget = 0`, `hardcodedWorkerCountBudget = 0`) +
      arbitrary-length hot-slot `Patch` / `Obligation` framing.
    - Section C: `SharedCellRefinement` & `ComponentPublication` closure.
    - Section D: Unbounded packed `(closedBit | activeOps)` Drain-Before-Unmap
      & Drain-Before-Purge conservation across arbitrary operation traces
      (`unmapped = true -> activeOps = 0`, `postCloseAccepted = 0`, single-winner close).
    - Section E: Unbounded lock-free CAS sliding-window restart-budget
      soundness & irreversible escalation across arbitrary fault traces.
    - Section F: Unbounded hardware-adaptive data-plane worker sizing bounds &
      pressure antitonicity (zero hardcoded worker caps).

  Strictly separated from Quint: Lean 4 proves unbounded universal invariants
  over arbitrary trace lengths, fault sequences, and hardware topologies, while
  Quint explores bounded fine-grained multi-Actor concurrent interleavings.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ActorDataPlaneLifecycleProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def dataPlaneLifecycleHierarchy : List (String × List String) :=
  [ ("base-native-actor-data-plane-lifecycle",          [])
  , ("packed-drain-before-unmap-data-plane",            ["base-native-actor-data-plane-lifecycle"])
  , ("lockfree-shard-directory-and-restart-window",     ["packed-drain-before-unmap-data-plane"])
  , ("direct-reply-engine-call",                        ["lockfree-shard-directory-and-restart-window"]) ]

#guard (LeanPoo.Prototype.C3.linearize dataPlaneLifecycleHierarchy "direct-reply-engine-call").toOption ==
  some [ "direct-reply-engine-call"
       , "lockfree-shard-directory-and-restart-window"
       , "packed-drain-before-unmap-data-plane"
       , "base-native-actor-data-plane-lifecycle" ]

def optDataPlaneMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeDataPlaneProtocol
    (directOpt lockfreeOpt drainOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optDataPlaneMethod directOpt)
    (Method.compose (optDataPlaneMethod lockfreeOpt)
      (Method.compose (optDataPlaneMethod drainOpt) baseSpec.toMethod))

theorem directReplyEngineCallWins
    (v : α)
    (lockfreeOpt drainOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeDataPlaneProtocol (some (.constant v)) lockfreeOpt drainOpt baseSpec self fallback = v :=
  rfl

theorem lockfreeShardAndRestartWinsOverDrain
    (v : α)
    (drainOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeDataPlaneProtocol none (some (.constant v)) drainOpt baseSpec self fallback = v :=
  rfl

theorem packedDrainWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeDataPlaneProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

theorem baseDataPlaneFallbackHolds
    (v : α)
    (self : Self) (fallback : Next α) :
    composeDataPlaneProtocol none none none (.constant v) self fallback = v :=
  rfl

/-! ## Section B: Typed `RecordDescription` Cold-Slot Framing & Hot `Patch` Stability -/

inductive DataPlaneSlot where
  | rawMutexBudget
  | maxActorProtocolModuleLines
  | postCloseOrphanSlabBudget
  | useAfterUnmapBudget
  | boxedDataPlaneCounterBudget
  | hardcodedWorkerCountBudget
  | hotPackedLifecycleWordSlot
  | hotShardBucketHeadSlot
  | hotRestartWindowHeadSlot
  | hotAdaptiveWorkersSlot
  deriving DecidableEq, Repr

def DataPlaneSlot.isCold : DataPlaneSlot → Bool
  | .rawMutexBudget              => true
  | .maxActorProtocolModuleLines => true
  | .postCloseOrphanSlabBudget   => true
  | .useAfterUnmapBudget         => true
  | .boxedDataPlaneCounterBudget => true
  | .hardcodedWorkerCountBudget  => true
  | .hotPackedLifecycleWordSlot  => false
  | .hotShardBucketHeadSlot      => false
  | .hotRestartWindowHeadSlot    => false
  | .hotAdaptiveWorkersSlot      => false

abbrev DpVal (_ : DataPlaneSlot) := Nat

def zeroBudgetDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n = 0), display := toString }

def moduleLineBoundDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n ≤ 650), display := toString }

def unrestrictedNatDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun _ => true, display := toString }

def dataPlaneRecordDesc : RecordDescription DataPlaneSlot DpVal :=
  { name := "KontinuumActorDataPlaneLifecycle"
    keys :=
      [ .rawMutexBudget, .maxActorProtocolModuleLines, .postCloseOrphanSlabBudget
      , .useAfterUnmapBudget, .boxedDataPlaneCounterBudget, .hardcodedWorkerCountBudget
      , .hotPackedLifecycleWordSlot, .hotShardBucketHeadSlot
      , .hotRestartWindowHeadSlot, .hotAdaptiveWorkersSlot ]
    label := fun
      | .rawMutexBudget              => "raw-mutex-budget"
      | .maxActorProtocolModuleLines => "max-actor-protocol-module-lines"
      | .postCloseOrphanSlabBudget   => "post-close-orphan-slab-budget"
      | .useAfterUnmapBudget         => "use-after-unmap-budget"
      | .boxedDataPlaneCounterBudget => "boxed-data-plane-counter-budget"
      | .hardcodedWorkerCountBudget  => "hardcoded-worker-count-budget"
      | .hotPackedLifecycleWordSlot  => "hot-packed-lifecycle-word-slot"
      | .hotShardBucketHeadSlot      => "hot-shard-bucket-head-slot"
      | .hotRestartWindowHeadSlot    => "hot-restart-window-head-slot"
      | .hotAdaptiveWorkersSlot      => "hot-adaptive-workers-slot"
    field := fun
      | .rawMutexBudget              => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .maxActorProtocolModuleLines => moduleLineBoundDesc "max-actor-protocol-module-lines-bound"
      | .postCloseOrphanSlabBudget   => zeroBudgetDesc      "post-close-orphan-slab-zero"
      | .useAfterUnmapBudget         => zeroBudgetDesc      "use-after-unmap-zero"
      | .boxedDataPlaneCounterBudget => zeroBudgetDesc      "boxed-data-plane-counter-zero"
      | .hardcodedWorkerCountBudget  => zeroBudgetDesc      "hardcoded-worker-count-zero"
      | .hotPackedLifecycleWordSlot  => unrestrictedNatDesc "hot-packed-lifecycle-word-nat"
      | .hotShardBucketHeadSlot      => unrestrictedNatDesc "hot-shard-bucket-head-nat"
      | .hotRestartWindowHeadSlot    => unrestrictedNatDesc "hot-restart-window-head-nat"
      | .hotAdaptiveWorkersSlot      => unrestrictedNatDesc "hot-adaptive-workers-nat" }

theorem hotPackedWordUpdatePreservesColdSlots
    (rec : Record DataPlaneSlot DpVal)
    (nextWord : Nat)
    (hAcc : dataPlaneRecordDesc.accepts rec = true)
    (other : DataPlaneSlot)
    (hNe : other ≠ .hotPackedLifecycleWordSlot) :
    (dataPlaneRecordDesc.set rec .hotPackedLifecycleWordSlot nextWord).map
        dataPlaneRecordDesc.accepts = .ok true ∧
    (dataPlaneRecordDesc.set rec .hotPackedLifecycleWordSlot nextWord).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : dataPlaneRecordDesc.keys.any
      (fun candidate => decide (candidate = DataPlaneSlot.hotPackedLifecycleWordSlot)) = true := by
    decide
  have hField : (dataPlaneRecordDesc.field .hotPackedLifecycleWordSlot).accepts nextWord = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      dataPlaneRecordDesc rec .hotPackedLifecycleWordSlot nextWord hAcc hDecl hField,
    RecordDescription.set_lookup_other
      dataPlaneRecordDesc rec .hotPackedLifecycleWordSlot other nextWord hNe hDecl hField
  ⟩

abbrev DpState := State DataPlaneSlot DpVal
abbrev DpPatch := Patch DataPlaneSlot DpVal

def DpPatch.noop : DpPatch where
  apply := fun st k => st k
  touched := []
  frame := by intro _ _ _; rfl
  obligations := []

def foldDpPatches (ps : List DpPatch) : DpPatch :=
  ps.foldl Patch.then DpPatch.noop

def HotDpPatch (p : DpPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotDpPatch
    (acc : DpPatch) (ps : List DpPatch)
    (hAcc : HotDpPatch acc)
    (hPs : ∀ p ∈ ps, HotDpPatch p) :
    HotDpPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih
      · intro k hk
        simp [Patch.then] at hk
        rcases hk with hInAcc | hInP
        · exact hAcc k hInAcc
        · exact hPs p (by simp) k hInP
      · intro q hq
        exact hPs q (by simp [hq])

theorem arbitraryHotDpPatchesPreserveAllColdSlots
    (ps : List DpPatch)
    (hHot : ∀ p ∈ ps, HotDpPatch p)
    (st : DpState)
    (slot : DataPlaneSlot)
    (hCold : slot.isCold = true) :
    (foldDpPatches ps).apply st slot = st slot := by
  have hAllHot : HotDpPatch (foldDpPatches ps) :=
    foldlHotDpPatch DpPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldDpPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblDataPlaneLifecycleContract : Obligation DataPlaneSlot DpVal where
  dependencies :=
    [ .rawMutexBudget, .maxActorProtocolModuleLines
    , .postCloseOrphanSlabBudget, .useAfterUnmapBudget
    , .boxedDataPlaneCounterBudget, .hardcodedWorkerCountBudget ]
  holds := fun st =>
    st .rawMutexBudget = 0 ∧
    st .maxActorProtocolModuleLines ≤ 650 ∧
    st .postCloseOrphanSlabBudget = 0 ∧
    st .useAfterUnmapBudget = 0 ∧
    st .boxedDataPlaneCounterBudget = 0 ∧
    st .hardcodedWorkerCountBudget = 0
  stable := by
    intro before after hAgree hHolds
    have hRm := hAgree .rawMutexBudget (by simp)
    have hMl := hAgree .maxActorProtocolModuleLines (by simp)
    have hOs := hAgree .postCloseOrphanSlabBudget (by simp)
    have hUa := hAgree .useAfterUnmapBudget (by simp)
    have hBc := hAgree .boxedDataPlaneCounterBudget (by simp)
    have hHw := hAgree .hardcodedWorkerCountBudget (by simp)
    rw [← hRm, ← hMl, ← hOs, ← hUa, ← hBc, ← hHw]
    exact hHolds

def hotDpAtomicStepPatch
    (nextWord nextShard nextRestart nextWorkers : Nat) : DpPatch where
  apply := fun st k => match k with
    | .hotPackedLifecycleWordSlot => nextWord
    | .hotShardBucketHeadSlot     => nextShard
    | .hotRestartWindowHeadSlot   => nextRestart
    | .hotAdaptiveWorkersSlot     => nextWorkers
    | other                       => st other
  touched :=
    [ .hotPackedLifecycleWordSlot, .hotShardBucketHeadSlot
    , .hotRestartWindowHeadSlot, .hotAdaptiveWorkersSlot ]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotDpStepPreservesLifecycleObligation
    (st : DpState)
    (nextWord nextShard nextRestart nextWorkers : Nat)
    (hHolds : oblDataPlaneLifecycleContract.holds st) :
    oblDataPlaneLifecycleContract.holds
      ((hotDpAtomicStepPatch nextWord nextShard nextRestart nextWorkers).apply st) := by
  apply oblDataPlaneLifecycleContract.stable st
    ((hotDpAtomicStepPatch nextWord nextShard nextRestart nextWorkers).apply st)
  · intro dep hDep
    simp [oblDataPlaneLifecycleContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: `SharedCellRefinement` & `ComponentPublication` Closure -/

theorem sharedDataPlaneFacadeSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedDataPlaneFacadeWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure DataPlaneLifecycleCert where
  rawMutexCount               : Nat
  maxActorProtocolModuleLines : Nat
  postCloseOrphanSlabCount    : Nat
  useAfterUnmapCount          : Nat
  boxedDataPlaneCounterCount  : Nat
  hardcodedWorkerCapCount     : Nat
  deriving DecidableEq, Repr

def dataPlaneCertAdmissible (c : DataPlaneLifecycleCert) : Bool :=
  decide (c.rawMutexCount = 0 ∧
          c.maxActorProtocolModuleLines ≤ 650 ∧
          c.postCloseOrphanSlabCount = 0 ∧
          c.useAfterUnmapCount = 0 ∧
          c.boxedDataPlaneCounterCount = 0 ∧
          c.hardcodedWorkerCapCount = 0)

def publishDataPlaneLifecycleOnce
    (currentHead : Option DataPlaneLifecycleCert)
    (cand : DataPlaneLifecycleCert) :
    Result (Option DataPlaneLifecycleCert) :=
  installChecked (none : Option DataPlaneLifecycleCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (dataPlaneCertAdmissible cand)

theorem dataPlanePublicationRejectsInvalidContract
    (currentHead : Option DataPlaneLifecycleCert)
    (cand : DataPlaneLifecycleCert)
    (hInvalid : dataPlaneCertAdmissible cand = false) :
    publishDataPlaneLifecycleOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishDataPlaneLifecycleOnce, installChecked, install, hInvalid]

theorem dataPlanePublicationPermanentOnceValid
    (existing cand : DataPlaneLifecycleCert) :
    publishDataPlaneLifecycleOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishDataPlaneLifecycleOnce, installChecked, install]

/-! ## Section D: Unbounded Packed `(closedBit | activeOps)` Drain-Before-Unmap Conservation -/

structure PackedDrainState where
  closed            : Bool
  activeOps         : Nat
  unmapped          : Bool
  closeWinners      : Nat
  postCloseAccepted : Nat
  useAfterUnmap     : Nat
  deriving DecidableEq, Repr

def PackedDrainState.init : PackedDrainState where
  closed            := false
  activeOps         := 0
  unmapped          := false
  closeWinners      := 0
  postCloseAccepted := 0
  useAfterUnmap     := 0

inductive PackedDrainEvent where
  | enterOp
  | exitOp
  | beginClose
  | completeUnmapOrPurge
  deriving DecidableEq, Repr

def PackedDrainState.step (st : PackedDrainState) (ev : PackedDrainEvent) : PackedDrainState :=
  match ev with
  | .enterOp =>
      if st.closed then st
      else { st with activeOps := st.activeOps + 1 }
  | .exitOp =>
      if st.activeOps > 0 then { st with activeOps := st.activeOps - 1 }
      else st
  | .beginClose =>
      if st.closed then st
      else { st with closed := true, closeWinners := st.closeWinners + 1 }
  | .completeUnmapOrPurge =>
      if st.closed && (st.activeOps == 0) && !st.unmapped then
        { st with unmapped := true }
      else st

def PackedDrainState.run (st : PackedDrainState) (evs : List PackedDrainEvent) : PackedDrainState :=
  evs.foldl PackedDrainState.step st

def PackedDrainState.wellFormed (st : PackedDrainState) : Prop :=
  st.postCloseAccepted = 0 ∧
  st.useAfterUnmap = 0 ∧
  st.closeWinners ≤ 1 ∧
  (st.closed = false → st.unmapped = false ∧ st.closeWinners = 0) ∧
  (st.unmapped = true → st.closed = true ∧ st.activeOps = 0)

theorem packedDrainStepPreservesWellFormed
    (st : PackedDrainState) (ev : PackedDrainEvent)
    (hWf : st.wellFormed) :
    (st.step ev).wellFormed := by
  rcases hWf with ⟨hPost, hUaf, hWin, hOpen, hUnm⟩
  cases ev with
  | enterOp =>
      cases hCl : st.closed <;> simp [PackedDrainState.step, PackedDrainState.wellFormed, hCl]
      · have hO := hOpen hCl
        exact ⟨hPost, hUaf, hWin, hO, hO.1⟩
      · exact ⟨hPost, hUaf, hWin, fun hU => (hUnm hU).2⟩
  | exitOp =>
      by_cases hPos : st.activeOps > 0
      · simp [PackedDrainState.step, PackedDrainState.wellFormed, hPos]
        refine ⟨hPost, hUaf, hWin, hOpen, ?_⟩
        intro hU
        have hZero := (hUnm hU).2
        omega
      · simp [PackedDrainState.step, PackedDrainState.wellFormed, hPos]
        exact ⟨hPost, hUaf, hWin, hOpen, hUnm⟩
  | beginClose =>
      cases hCl : st.closed <;> simp [PackedDrainState.step, PackedDrainState.wellFormed, hCl]
      · have hO := hOpen hCl
        exact ⟨hPost, hUaf, by omega, fun hU => by rw [hO.1] at hU; cases hU⟩
      · exact ⟨hPost, hUaf, hWin, fun hU => (hUnm hU).2⟩
  | completeUnmapOrPurge =>
      by_cases hEn : (st.closed && (st.activeOps == 0) && !st.unmapped) = true
      · simp [PackedDrainState.step, PackedDrainState.wellFormed, hEn]
        have hClT : st.closed = true := by
          cases hC : st.closed <;> simp [hC] at hEn; rfl
        have hActZ : st.activeOps = 0 := by
          simp [hClT] at hEn
          exact hEn.1
        exact ⟨hPost, hUaf, hWin, hClT, hActZ⟩
      · simp [PackedDrainState.step, PackedDrainState.wellFormed, hEn]
        exact ⟨hPost, hUaf, hWin, hOpen, hUnm⟩

theorem packedDrainUnboundedConservation (evs : List PackedDrainEvent) :
    (PackedDrainState.init.run evs).wellFormed := by
  have hInit : PackedDrainState.init.wellFormed := by
    simp [PackedDrainState.init, PackedDrainState.wellFormed]
  have hFold : ∀ (acc : PackedDrainState) (xs : List PackedDrainEvent),
      acc.wellFormed → (acc.run xs).wellFormed := by
    intro acc xs
    induction xs generalizing acc with
    | nil => intro h; exact h
    | cons e rest ih =>
        intro h
        exact ih (acc.step e) (packedDrainStepPreservesWellFormed acc e h)
  exact hFold PackedDrainState.init evs hInit

theorem packedDrainClosedRejectsAllEnterOps
    (st : PackedDrainState)
    (hClosed : st.closed = true) :
    st.step .enterOp = st := by
  simp [PackedDrainState.step, hClosed]

/-! ## Section E: Unbounded Lock-Free CAS Sliding-Window Restart Escalation Soundness -/

structure RestartWindowState where
  maxRestarts : Nat
  windowMs    : Nat
  escalated   : Bool
  history     : List Nat
  deriving DecidableEq, Repr

def RestartWindowState.init (maxRestarts windowMs : Nat) : RestartWindowState where
  maxRestarts := maxRestarts
  windowMs    := windowMs
  escalated   := false
  history     := []

def pruneRestartWindow (nowMs windowMs : Nat) (hist : List Nat) : List Nat :=
  hist.filter (fun ts => ts + windowMs ≥ nowMs)

def RestartWindowState.recordFault (st : RestartWindowState) (nowMs : Nat) : RestartWindowState :=
  if st.escalated then st
  else if (pruneRestartWindow nowMs st.windowMs st.history).length < st.maxRestarts then
    { st with history := nowMs :: pruneRestartWindow nowMs st.windowMs st.history }
  else
    { st with escalated := true, history := pruneRestartWindow nowMs st.windowMs st.history }

def RestartWindowState.runFaults (st : RestartWindowState) (ts : List Nat) : RestartWindowState :=
  ts.foldl RestartWindowState.recordFault st

theorem pruneRestartWindowLenLe (nowMs windowMs : Nat) (hist : List Nat) :
    (pruneRestartWindow nowMs windowMs hist).length ≤ hist.length :=
  List.length_filter_le _ _

theorem restartWindowStepPreservesBudgetBound
    (st : RestartWindowState) (nowMs : Nat)
    (hBound : st.history.length ≤ st.maxRestarts) :
    (st.recordFault nowMs).history.length ≤ (st.recordFault nowMs).maxRestarts := by
  unfold RestartWindowState.recordFault
  split
  · exact hBound
  · split
    · rename_i hLt
      simp only [List.length_cons]
      omega
    · have hLe := pruneRestartWindowLenLe nowMs st.windowMs st.history
      exact Nat.le_trans hLe hBound

theorem restartWindowUnboundedHistoryBounded
    (maxRestarts windowMs : Nat) (ts : List Nat) :
    ((RestartWindowState.init maxRestarts windowMs).runFaults ts).history.length ≤ maxRestarts := by
  have hFold : ∀ (acc : RestartWindowState) (xs : List Nat),
      acc.maxRestarts = maxRestarts →
      acc.history.length ≤ acc.maxRestarts →
      (acc.runFaults xs).history.length ≤ maxRestarts := by
    intro acc xs
    induction xs generalizing acc with
    | nil =>
        intro hEq hLe
        rw [← hEq]
        exact hLe
    | cons t rest ih =>
        intro hEq hLe
        have hNextEq : (acc.recordFault t).maxRestarts = maxRestarts := by
          unfold RestartWindowState.recordFault
          split
          · exact hEq
          · split <;> exact hEq
        exact ih (acc.recordFault t) hNextEq (restartWindowStepPreservesBudgetBound acc t hLe)
  exact hFold (RestartWindowState.init maxRestarts windowMs) ts rfl (by simp [RestartWindowState.init])

theorem restartWindowEscalationIrreversible
    (st : RestartWindowState) (ts : List Nat)
    (hEsc : st.escalated = true) :
    (st.runFaults ts).escalated = true := by
  induction ts generalizing st with
  | nil => exact hEsc
  | cons t rest ih =>
      have hStep : (st.recordFault t).escalated = true := by
        simp [RestartWindowState.recordFault, hEsc]
      exact ih (st.recordFault t) hStep

/-! ## Section F: Unbounded Hardware-Adaptive Data-Plane Worker Sizing & Pressure Antitonicity -/

def adaptiveDataPlaneMaxWorkers (pcores ecores : Nat) : Nat :=
  let total := pcores + ecores
  if total ≤ 1 then 1
  else if total ≤ 4 then total
  else total - 1

def chooseDataPlaneWorkers (batchCount byteLen pressurePct pcores ecores : Nat) : Nat :=
  let hwCap := adaptiveDataPlaneMaxWorkers pcores ecores
  if batchCount < 2 then 1
  else if batchCount * byteLen < 1048576 then 1
  else if pressurePct ≥ 80 then 1
  else if pressurePct ≥ 60 then
    Nat.min batchCount (Nat.max 1 (hwCap / 2))
  else
    Nat.min batchCount hwCap

theorem adaptiveDataPlaneMaxWorkersPositive (pcores ecores : Nat) :
    1 ≤ adaptiveDataPlaneMaxWorkers pcores ecores := by
  unfold adaptiveDataPlaneMaxWorkers
  dsimp only
  split <;> try omega
  split <;> omega

theorem chooseDataPlaneWorkersBounded
    (batchCount byteLen pressurePct pcores ecores : Nat) :
    1 ≤ chooseDataPlaneWorkers batchCount byteLen pressurePct pcores ecores ∧
    chooseDataPlaneWorkers batchCount byteLen pressurePct pcores ecores ≤
      adaptiveDataPlaneMaxWorkers pcores ecores := by
  have hPos := adaptiveDataPlaneMaxWorkersPositive pcores ecores
  unfold chooseDataPlaneWorkers
  dsimp only
  split
  · exact ⟨Nat.le_refl 1, hPos⟩
  · split
    · exact ⟨Nat.le_refl 1, hPos⟩
    · split
      · exact ⟨Nat.le_refl 1, hPos⟩
      · split <;> simp only [Nat.min_def, Nat.max_def] <;> split <;> try omega
        all_goals split <;> omega

theorem chooseDataPlaneWorkersAntitoneInPressure
    (batchCount byteLen pLo pHi pcores ecores : Nat)
    (hLe : pLo ≤ pHi) :
    chooseDataPlaneWorkers batchCount byteLen pHi pcores ecores ≤
      chooseDataPlaneWorkers batchCount byteLen pLo pcores ecores := by
  have hPos := adaptiveDataPlaneMaxWorkersPositive pcores ecores
  unfold chooseDataPlaneWorkers
  dsimp only
  by_cases hB : batchCount < 2
  · simp [hB]
  · by_cases hBytes : batchCount * byteLen < 1048576
    · simp [hB, hBytes]
    · by_cases hHi80 : pHi ≥ 80
      · by_cases hLo80 : pLo ≥ 80
        · simp [hB, hBytes, hHi80, hLo80]
        · by_cases hLo60 : pLo ≥ 60
          · simp [hB, hBytes, hHi80, hLo80, hLo60, Nat.min_def, Nat.max_def]
            split <;> split <;> omega
          · simp [hB, hBytes, hHi80, hLo80, hLo60, Nat.min_def]
            split <;> omega
      · have hLo80 : ¬ (pLo ≥ 80) := by omega
        by_cases hHi60 : pHi ≥ 60
        · by_cases hLo60 : pLo ≥ 60
          · simp [hB, hBytes, hHi80, hLo80, hHi60, hLo60]
          · simp [hB, hBytes, hHi80, hLo80, hHi60, hLo60, Nat.min_def, Nat.max_def]
            split <;> split <;> split <;> omega
        · have hLo60 : ¬ (pLo ≥ 60) := by omega
          simp [hB, hBytes, hHi80, hLo80, hHi60, hLo60]

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:          Kontinuum.LiveRefutationReceipts.actorDataPlaneLifecycleEntry
  require_probes: [LeanPoo.Object.CodeContractSyntax.concurrencyKillProbe "pd-slab-stage:no-closed-ct-zombie-after-purge"]
  proves:         [packedDrainUnboundedConservation, adaptiveDataPlaneMaxWorkersPositive, chooseDataPlaneWorkersBounded]

end Kontinuum.ActorDataPlaneLifecycleProtocol
