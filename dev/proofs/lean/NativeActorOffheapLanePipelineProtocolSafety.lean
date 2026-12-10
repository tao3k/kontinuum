/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.OffheapActorPipeline
  Feature:   NativeActorOffheapLanePipelineProtocol

  Unbounded Universal Safety Proofs for Repo-Wide Zero-Condvar Off-Heap TCP
  Striped Actor Transport (`runtime/emmu-kv/offheap-tcp-wire.ss`,
  `runtime/emmu-kv/offheap-tcp-lane.ss`) and Native Serving-Plane Actor
  Pipelines (`server/scheduler-plane/dual-slot-pipeline.ss`,
  `server/scheduler-plane/pareto-kdt-governor.ss`,
  `server/kv-tiering-plane/moe-strata-cache.ss`,
  `server/speculative-plane/self-spec.ss`), mechanized on `tao3k/lean-poo`
  (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL four protocol
      tiers, ALL arbitrary-length hot-slot mutation traces, ALL arbitrary
      batch counts and lane counts for packed `(closed | inFlight)` lock-free
      admission and Drain-Before-Stop close conservation, ALL arbitrary slab
      counts for the multi-waiter zero-condvar RX Completion gate (Dekker
      re-check & read-only busy fast-skip), and ALL arbitrary step indices for
      zero-thread DirectReplyPeer dual-slot pair gather exact-once countdown
      and disjoint double-buffer slot alternation.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      micro-step interleavings across batch callers, persistent TX lane Actors,
      concurrent closer, flush waiters, RX lane sealers, RX waiters, and
      adversarial duplicate/stale DirectReplyPeer reply injections.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorOffheapLanePipelineProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def nativeOffheapPipelineHierarchy : List (String × List String) :=
  [ ("base-native-actor-offheap-pipeline",     [])
  , ("zero-condvar-offheap-rx-gate",           ["base-native-actor-offheap-pipeline"])
  , ("persistent-tx-lane-drain-before-stop",   ["zero-condvar-offheap-rx-gate"])
  , ("direct-reply-dual-slot-gather",          ["persistent-tx-lane-drain-before-stop"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeOffheapPipelineHierarchy "direct-reply-dual-slot-gather").toOption ==
  some [ "direct-reply-dual-slot-gather"
       , "persistent-tx-lane-drain-before-stop"
       , "zero-condvar-offheap-rx-gate"
       , "base-native-actor-offheap-pipeline" ]

def optOffheapPipelineMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeOffheapPipelineProtocol
    (dualSlotOpt txDrainOpt rxGateOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optOffheapPipelineMethod dualSlotOpt)
    (Method.compose (optOffheapPipelineMethod txDrainOpt)
      (Method.compose (optOffheapPipelineMethod rxGateOpt) baseSpec.toMethod))

theorem directReplyDualSlotWins
    (v : α)
    (txDrainOpt rxGateOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeOffheapPipelineProtocol (some (.constant v)) txDrainOpt rxGateOpt baseSpec self fallback = v :=
  rfl

theorem persistentTxDrainWinsOverRxGate
    (v : α)
    (rxGateOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeOffheapPipelineProtocol none (some (.constant v)) rxGateOpt baseSpec self fallback = v :=
  rfl

theorem zeroCondvarRxGateWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeOffheapPipelineProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive OffheapPipelineSlot where
  | repoProductionCondvarBudget
  | rawMutexBudget
  | perBatchSpawnBudget
  | perLaneTxMutexBudget
  | cacheLinePadSlots
  | rxWakeEpochSlot
  | txAdmissionWordSlot
  | dualSlotGatherRemainingSlot
  deriving DecidableEq, Repr

def OffheapPipelineSlot.isCold : OffheapPipelineSlot → Bool
  | .repoProductionCondvarBudget => true
  | .rawMutexBudget              => true
  | .perBatchSpawnBudget         => true
  | .perLaneTxMutexBudget        => true
  | .cacheLinePadSlots           => true
  | .rxWakeEpochSlot             => false
  | .txAdmissionWordSlot         => false
  | .dualSlotGatherRemainingSlot => false

abbrev OlpVal   := fun (_ : OffheapPipelineSlot) => Nat
abbrev OlpState := State OffheapPipelineSlot OlpVal
abbrev OlpPatch := Patch OffheapPipelineSlot OlpVal

private def zeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def cachePadDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≥ 16), display := toString }

private def unrestrictedNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def offheapPipelineRecordDesc : RecordDescription OffheapPipelineSlot OlpVal :=
  { name := "KontinuumNativeActorOffheapLanePipeline"
    keys :=
      [ .repoProductionCondvarBudget, .rawMutexBudget
      , .perBatchSpawnBudget, .perLaneTxMutexBudget, .cacheLinePadSlots
      , .rxWakeEpochSlot, .txAdmissionWordSlot, .dualSlotGatherRemainingSlot ]
    label := fun
      | .repoProductionCondvarBudget => "repo-production-condvar-budget"
      | .rawMutexBudget              => "raw-mutex-budget"
      | .perBatchSpawnBudget         => "per-batch-spawn-budget"
      | .perLaneTxMutexBudget        => "per-lane-tx-mutex-budget"
      | .cacheLinePadSlots           => "cache-line-pad-slots"
      | .rxWakeEpochSlot             => "rx-wake-epoch-slot"
      | .txAdmissionWordSlot         => "tx-admission-word-slot"
      | .dualSlotGatherRemainingSlot => "dual-slot-gather-remaining-slot"
    field := fun
      | .repoProductionCondvarBudget => zeroBudgetDesc      "repo-condvar-budget-zero"
      | .rawMutexBudget              => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .perBatchSpawnBudget         => zeroBudgetDesc      "per-batch-spawn-budget-zero"
      | .perLaneTxMutexBudget        => zeroBudgetDesc      "per-lane-tx-mutex-budget-zero"
      | .cacheLinePadSlots           => cachePadDesc        "cache-line-pad-slots-min"
      | .rxWakeEpochSlot             => unrestrictedNatDesc "rx-wake-epoch-nat"
      | .txAdmissionWordSlot         => unrestrictedNatDesc "tx-admission-word-nat"
      | .dualSlotGatherRemainingSlot => unrestrictedNatDesc "dual-slot-gather-rem-nat" }

theorem hotTxAdmissionUpdatePreservesColdSlots
    (rec : Record OffheapPipelineSlot OlpVal)
    (nextWord : Nat)
    (hAcc : offheapPipelineRecordDesc.accepts rec = true)
    (other : OffheapPipelineSlot)
    (hNe : other ≠ .txAdmissionWordSlot) :
    (offheapPipelineRecordDesc.set rec .txAdmissionWordSlot nextWord).map
        offheapPipelineRecordDesc.accepts = .ok true ∧
    (offheapPipelineRecordDesc.set rec .txAdmissionWordSlot nextWord).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : offheapPipelineRecordDesc.keys.any
      (fun candidate => decide (candidate = OffheapPipelineSlot.txAdmissionWordSlot)) = true := by
    decide
  have hField : (offheapPipelineRecordDesc.field .txAdmissionWordSlot).accepts nextWord = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      offheapPipelineRecordDesc rec .txAdmissionWordSlot nextWord hAcc hDecl hField,
    RecordDescription.set_lookup_other
      offheapPipelineRecordDesc rec .txAdmissionWordSlot other nextWord hNe hDecl hField
  ⟩

def OlpPatch.noop : OlpPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldOlpPatches (ps : List OlpPatch) : OlpPatch :=
  ps.foldl Patch.then OlpPatch.noop

def HotOlpPatch (p : OlpPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotOlpPatch
    (acc : OlpPatch) (ps : List OlpPatch)
    (hAcc : HotOlpPatch acc)
    (hAll : ∀ p ∈ ps, HotOlpPatch p) :
    HotOlpPatch (ps.foldl Patch.then acc) := by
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

theorem unboundedHotOlpPatchesPreserveColdSlots
    (ps : List OlpPatch)
    (hHot : ∀ p ∈ ps, HotOlpPatch p)
    (st : OlpState)
    (slot : OffheapPipelineSlot)
    (hCold : slot.isCold = true) :
    (foldOlpPatches ps).apply st slot = st slot := by
  have hAllHot : HotOlpPatch (foldOlpPatches ps) :=
    foldlHotOlpPatch OlpPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldOlpPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblRepoZeroCondvarPipelineContract : Obligation OffheapPipelineSlot OlpVal where
  dependencies :=
    [ .repoProductionCondvarBudget, .rawMutexBudget
    , .perBatchSpawnBudget, .perLaneTxMutexBudget, .cacheLinePadSlots ]
  holds := fun st =>
    st .repoProductionCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .perBatchSpawnBudget = 0 ∧
    st .perLaneTxMutexBudget = 0 ∧
    st .cacheLinePadSlots ≥ 16
  stable := by
    intro before after hAgree hHolds
    have hCv := hAgree .repoProductionCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hSp := hAgree .perBatchSpawnBudget (by simp)
    have hTm := hAgree .perLaneTxMutexBudget (by simp)
    have hCp := hAgree .cacheLinePadSlots (by simp)
    rw [← hCv, ← hRm, ← hSp, ← hTm, ← hCp]
    exact hHolds

def hotOlpAtomicStepPatch
    (nextRxEpoch nextAdmission nextGatherRem : Nat) :
    OlpPatch where
  apply := fun st k => match k with
    | .rxWakeEpochSlot             => nextRxEpoch
    | .txAdmissionWordSlot         => nextAdmission
    | .dualSlotGatherRemainingSlot => nextGatherRem
    | other                        => st other
  touched := [.rxWakeEpochSlot, .txAdmissionWordSlot, .dualSlotGatherRemainingSlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotOlpStepPreservesRepoZeroCondvarObligation
    (st : OlpState)
    (nextRxEpoch nextAdmission nextGatherRem : Nat)
    (hHolds : oblRepoZeroCondvarPipelineContract.holds st) :
    oblRepoZeroCondvarPipelineContract.holds
      ((hotOlpAtomicStepPatch nextRxEpoch nextAdmission nextGatherRem).apply st) := by
  apply oblRepoZeroCondvarPipelineContract.stable st
    ((hotOlpAtomicStepPatch nextRxEpoch nextAdmission nextGatherRem).apply st)
  · intro dep hDep
    simp [oblRepoZeroCondvarPipelineContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: SharedCellRefinement & ComponentPublication Closure -/

theorem sharedActorLaneTableSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedActorLaneTableWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure OffheapPipelineCert where
  repoProductionCondvarCount : Nat
  rawMutexCount              : Nat
  perBatchSpawnCount         : Nat
  perLaneTxMutexCount        : Nat
  cacheLinePadSlotCount      : Nat
  deriving DecidableEq, Repr

def offheapPipelineCertAdmissible (c : OffheapPipelineCert) : Bool :=
  decide (c.repoProductionCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.perBatchSpawnCount = 0 ∧
          c.perLaneTxMutexCount = 0 ∧
          c.cacheLinePadSlotCount ≥ 16)

def publishOffheapPipelineOnce
    (currentHead : Option OffheapPipelineCert)
    (cand : OffheapPipelineCert) :
    Result (Option OffheapPipelineCert) :=
  installChecked (none : Option OffheapPipelineCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (offheapPipelineCertAdmissible cand)

theorem componentPublicationRejectsAnyInvalidOffheapContract
    (currentHead : Option OffheapPipelineCert)
    (cand : OffheapPipelineCert)
    (hInvalid : offheapPipelineCertAdmissible cand = false) :
    publishOffheapPipelineOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishOffheapPipelineOnce, installChecked, install, hInvalid]

theorem componentPublicationPermanentOnceValid
    (existing cand : OffheapPipelineCert) :
    publishOffheapPipelineOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishOffheapPipelineOnce, installChecked, install]

/-! ## Section D: Unbounded Packed `(closed | inFlight)` Admission & Drain-Before-Stop Conservation -/

def admissionClosedShift : Nat := 1073741824

def packAdmissionWord (closed : Bool) (inFlight : Nat) : Nat :=
  (if closed then admissionClosedShift else 0) + inFlight

def unpackAdmissionClosed (w : Nat) : Bool :=
  decide (w ≥ admissionClosedShift)

def unpackAdmissionInFlight (w : Nat) : Nat :=
  if w ≥ admissionClosedShift then w - admissionClosedShift else w

theorem packUnpackAdmissionBijection
    (closed : Bool) (inFlight : Nat)
    (hBound : inFlight < admissionClosedShift) :
    unpackAdmissionClosed (packAdmissionWord closed inFlight) = closed ∧
    unpackAdmissionInFlight (packAdmissionWord closed inFlight) = inFlight := by
  cases closed with
  | false =>
    simp only [packAdmissionWord, unpackAdmissionClosed, unpackAdmissionInFlight, Bool.false_eq_true, ite_false, Nat.zero_add]
    have hNotGe : ¬ (inFlight ≥ admissionClosedShift) := Nat.not_le.mpr hBound
    simp [hNotGe]
  | true =>
    simp only [packAdmissionWord, unpackAdmissionClosed, unpackAdmissionInFlight, ite_true]
    have hGe : admissionClosedShift + inFlight ≥ admissionClosedShift := Nat.le_add_right _ _
    simp [hGe]

structure TxClientState where
  laneCount       : Nat
  closed          : Bool
  inFlight        : Nat
  totalAdmitted   : Nat
  totalCompleted  : Nat
  postCloseAdmits : Nat
  flWakeArmed     : Bool
  flWakePosts     : Nat
  lanesStopped    : Bool
  orphanedBatches : Nat
  pinnedSlabs     : Nat
  unpinnedSlabs   : Nat
  deriving Repr

def TxClientInvariant (st : TxClientState) : Prop :=
  st.laneCount ≥ 1 ∧
  st.inFlight + st.totalCompleted = st.totalAdmitted ∧
  st.postCloseAdmits = 0 ∧
  st.orphanedBatches = 0 ∧
  st.unpinnedSlabs ≤ st.pinnedSlabs ∧
  (st.lanesStopped = true → st.closed = true ∧ st.inFlight = 0)

def initTxClient (lanes : Nat) : TxClientState :=
  { laneCount := lanes
    closed := false
    inFlight := 0
    totalAdmitted := 0
    totalCompleted := 0
    postCloseAdmits := 0
    flWakeArmed := false
    flWakePosts := 0
    lanesStopped := false
    orphanedBatches := 0
    pinnedSlabs := 0
    unpinnedSlabs := 0 }

def stepTxAdmitBatch (st : TxClientState) : TxClientState :=
  if st.closed then
    st
  else
    { st with
      inFlight := st.inFlight + 1
      totalAdmitted := st.totalAdmitted + 1 }

def stepTxPinAndUnpinSlab (st : TxClientState) : TxClientState :=
  if st.inFlight > 0 then
    { st with
      pinnedSlabs := st.pinnedSlabs + 1
      unpinnedSlabs := st.unpinnedSlabs + 1 }
  else
    st

def stepTxFinishBatch (st : TxClientState) : TxClientState :=
  if st.inFlight = 0 then
    st
  else
    let nextInFlight := st.inFlight - 1
    let wakeNow := decide (nextInFlight = 0) && st.flWakeArmed
    { st with
      inFlight := nextInFlight
      totalCompleted := st.totalCompleted + 1
      flWakeArmed := if wakeNow then false else st.flWakeArmed
      flWakePosts := if wakeNow then st.flWakePosts + 1 else st.flWakePosts }

def stepTxArmFlushWake (st : TxClientState) : TxClientState :=
  if st.closed || st.inFlight = 0 then
    st
  else
    { st with flWakeArmed := true }

def stepTxMarkClosed (st : TxClientState) : TxClientState :=
  if st.closed then
    st
  else
    let wakeNow := st.flWakeArmed
    { st with
      closed := true
      flWakeArmed := false
      flWakePosts := if wakeNow then st.flWakePosts + 1 else st.flWakePosts }

def stepTxStopLanesAfterDrain (st : TxClientState) : TxClientState :=
  if st.closed && st.inFlight = 0 && !st.lanesStopped then
    { st with lanesStopped := true }
  else
    st

inductive TxClientAction where
  | admitBatch
  | pinAndUnpinSlab
  | finishBatch
  | armFlushWake
  | markClosed
  | stopLanesAfterDrain
  deriving Repr

def applyTxClientAction (st : TxClientState) : TxClientAction → TxClientState
  | .admitBatch          => stepTxAdmitBatch st
  | .pinAndUnpinSlab     => stepTxPinAndUnpinSlab st
  | .finishBatch         => stepTxFinishBatch st
  | .armFlushWake        => stepTxArmFlushWake st
  | .markClosed          => stepTxMarkClosed st
  | .stopLanesAfterDrain => stepTxStopLanesAfterDrain st

def runTxClientTrace (st : TxClientState) (acts : List TxClientAction) : TxClientState :=
  acts.foldl applyTxClientAction st

theorem initTxClientSatisfiesInvariant (lanes : Nat) (hL : lanes ≥ 1) :
    TxClientInvariant (initTxClient lanes) := by
  refine ⟨hL, rfl, rfl, rfl, Nat.le_refl 0, ?_⟩
  intro hStop
  cases hStop

theorem stepTxClientPreservesInvariant (st : TxClientState) (act : TxClientAction)
    (hInv : TxClientInvariant st) :
    TxClientInvariant (applyTxClientAction st act) := by
  rcases hInv with ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩
  unfold TxClientInvariant
  cases act with
  | admitBatch =>
    dsimp [applyTxClientAction, stepTxAdmitBatch]
    cases hC : st.closed with
    | true =>
      simp only [ite_true]
      exact ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩
    | false =>
      simp only [Bool.false_eq_true, ite_false]
      refine ⟨hL, by omega, hPost, hOrph, hPin, ?_⟩
      intro hSt
      have hBoth := hStop hSt
      rw [hC] at hBoth
      cases hBoth.1
  | pinAndUnpinSlab =>
    dsimp [applyTxClientAction, stepTxPinAndUnpinSlab]
    by_cases hIf : st.inFlight > 0
    · simp only [hIf, ite_true]
      exact ⟨hL, hCons, hPost, hOrph, by omega, hStop⟩
    · simp only [hIf, ite_false]
      exact ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩
  | finishBatch =>
    dsimp [applyTxClientAction, stepTxFinishBatch]
    by_cases hZ : st.inFlight = 0
    · simp only [hZ, ite_true]
      exact ⟨hL, by omega, hPost, hOrph, hPin, fun hSt => ⟨(hStop hSt).1, trivial⟩⟩
    · simp only [hZ, ite_false]
      refine ⟨hL, by omega, hPost, hOrph, hPin, ?_⟩
      intro hSt
      have hBoth := hStop hSt
      exact absurd hBoth.2 hZ
  | armFlushWake =>
    dsimp [applyTxClientAction, stepTxArmFlushWake]
    by_cases hDone : (st.closed || decide (st.inFlight = 0)) = true
    · simp only [hDone, ite_true]
      exact ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩
    · simp only [hDone]
      exact ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩
  | markClosed =>
    dsimp [applyTxClientAction, stepTxMarkClosed]
    cases hC : st.closed with
    | true =>
      simp only [ite_true]
      exact ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩
    | false =>
      simp only [Bool.false_eq_true, ite_false]
      refine ⟨hL, hCons, hPost, hOrph, hPin, ?_⟩
      intro hSt
      have hBoth := hStop hSt
      rw [hC] at hBoth
      cases hBoth.1
  | stopLanesAfterDrain =>
    dsimp [applyTxClientAction, stepTxStopLanesAfterDrain]
    by_cases hCond : (st.closed && decide (st.inFlight = 0) && !st.lanesStopped) = true
    · simp only [hCond, ite_true]
      have hClosed : st.closed = true := by
        cases hc : st.closed <;> simp [hc] at hCond
        rfl
      have hZero : st.inFlight = 0 := by
        cases hc : st.closed <;> simp [hc] at hCond
        exact hCond.1
      exact ⟨hL, hCons, hPost, hOrph, hPin, fun _ => ⟨hClosed, hZero⟩⟩
    · simp only [hCond]
      exact ⟨hL, hCons, hPost, hOrph, hPin, hStop⟩

theorem unboundedTxClientDrainBeforeStopConservation
    (lanes : Nat) (hL : lanes ≥ 1) (acts : List TxClientAction) :
    TxClientInvariant (runTxClientTrace (initTxClient lanes) acts) := by
  suffices ∀ st, TxClientInvariant st → TxClientInvariant (runTxClientTrace st acts) from
    this (initTxClient lanes) (initTxClientSatisfiesInvariant lanes hL)
  induction acts with
  | nil => intro st h; exact h
  | cons a rest ih =>
    intro st h
    exact ih (applyTxClientAction st a) (stepTxClientPreservesInvariant st a h)

/-! ## Section E: Unbounded Multi-Waiter Zero-Condvar RX Progress Gate & Dekker Soundness -/

structure RxGateState where
  recvSlabs        : Nat
  closed           : Bool
  rxWakeArmed      : Bool
  busySkipCount    : Nat
  completionPosts  : Nat
  mutexAcquires    : Nat
  deriving Repr

def RxGateInvariant (st : RxGateState) : Prop :=
  st.mutexAcquires = 0 ∧
  (st.closed = true → st.rxWakeArmed = false)

def initRxGate : RxGateState :=
  { recvSlabs := 0
    closed := false
    rxWakeArmed := false
    busySkipCount := 0
    completionPosts := 0
    mutexAcquires := 0 }

def stepRxSealSlab (st : RxGateState) : RxGateState :=
  if st.closed then
    st
  else if st.rxWakeArmed then
    { st with
      recvSlabs := st.recvSlabs + 1
      rxWakeArmed := false
      completionPosts := st.completionPosts + 1 }
  else
    { st with
      recvSlabs := st.recvSlabs + 1
      busySkipCount := st.busySkipCount + 1 }

def stepRxArmWaiter (target : Nat) (st : RxGateState) : RxGateState :=
  if st.closed || st.recvSlabs ≥ target then
    st
  else
    { st with rxWakeArmed := true }

def stepRxClose (st : RxGateState) : RxGateState :=
  if st.closed then
    st
  else
    { st with
      closed := true
      rxWakeArmed := false
      completionPosts := if st.rxWakeArmed then st.completionPosts + 1 else st.completionPosts }

inductive RxGateAction where
  | sealSlab
  | armWaiter (target : Nat)
  | closeServer
  deriving Repr

def applyRxGateAction (st : RxGateState) : RxGateAction → RxGateState
  | .sealSlab         => stepRxSealSlab st
  | .armWaiter target => stepRxArmWaiter target st
  | .closeServer      => stepRxClose st

def runRxGateTrace (st : RxGateState) (acts : List RxGateAction) : RxGateState :=
  acts.foldl applyRxGateAction st

theorem rxSealWhenUnarmedZeroWakeZeroMutex (st : RxGateState)
    (hOpen : st.closed = false)
    (hUnarmed : st.rxWakeArmed = false)
    (hZeroMu : st.mutexAcquires = 0) :
    let stNext := stepRxSealSlab st
    stNext.recvSlabs = st.recvSlabs + 1 ∧
    stNext.completionPosts = st.completionPosts ∧
    stNext.busySkipCount = st.busySkipCount + 1 ∧
    stNext.mutexAcquires = 0 := by
  simp [stepRxSealSlab, hOpen, hUnarmed, hZeroMu]

theorem stepRxGatePreservesInvariant (st : RxGateState) (act : RxGateAction)
    (hInv : RxGateInvariant st) :
    RxGateInvariant (applyRxGateAction st act) := by
  rcases hInv with ⟨hMu, hClosed⟩
  unfold RxGateInvariant
  cases act with
  | sealSlab =>
    dsimp [applyRxGateAction, stepRxSealSlab]
    cases hC : st.closed with
    | true =>
      simp only [ite_true]
      exact ⟨hMu, hClosed⟩
    | false =>
      simp only [Bool.false_eq_true, ite_false]
      cases hA : st.rxWakeArmed with
      | true =>
        simp only [ite_true]
        exact ⟨hMu, fun _ => trivial⟩
      | false =>
        simp only [Bool.false_eq_true, ite_false]
        exact ⟨hMu, fun _ => trivial⟩
  | armWaiter target =>
    dsimp [applyRxGateAction, stepRxArmWaiter]
    by_cases hDone : (st.closed || decide (st.recvSlabs ≥ target)) = true
    · simp only [hDone, ite_true]
      exact ⟨hMu, hClosed⟩
    · simp only [hDone]
      have hOpen : st.closed = false := by
        cases hc : st.closed <;> simp [hc] at hDone ⊢
      exact ⟨hMu, fun h => by rw [hOpen] at h; cases h⟩
  | closeServer =>
    dsimp [applyRxGateAction, stepRxClose]
    cases hC : st.closed with
    | true =>
      simp only [ite_true]
      exact ⟨hMu, hClosed⟩
    | false =>
      simp only [Bool.false_eq_true, ite_false]
      exact ⟨hMu, fun _ => trivial⟩

theorem unboundedRxGateZeroMutexAndCloseClean (acts : List RxGateAction) :
    RxGateInvariant (runRxGateTrace initRxGate acts) := by
  suffices ∀ st, RxGateInvariant st → RxGateInvariant (runRxGateTrace st acts) from
    this initRxGate ⟨rfl, fun h => by cases h⟩
  induction acts with
  | nil => intro st h; exact h
  | cons a rest ih =>
    intro st h
    exact ih (applyRxGateAction st a) (stepRxGatePreservesInvariant st a h)

/-! ## Section F: Unbounded Zero-Thread DirectReplyPeer Dual-Slot Pair Gather -/

def dualSlotIndex (stepIdx : Nat) : Nat := stepIdx % 2
def dualSlotNext  (stepIdx : Nat) : Nat := 1 - dualSlotIndex stepIdx

theorem dualSlotDisjointForAllSteps (stepIdx : Nat) :
    dualSlotIndex stepIdx ≠ dualSlotNext stepIdx ∧
    dualSlotIndex stepIdx < 2 ∧
    dualSlotNext stepIdx < 2 := by
  simp only [dualSlotIndex, dualSlotNext]
  omega

structure DualSlotGatherState where
  expectedSeqno   : Nat
  gpuDone         : Bool
  prepDone        : Bool
  remaining       : Nat
  completionPosts : Nat
  staleDrops      : Nat
  dupDrops        : Nat
  deriving Repr

def DualSlotGatherInvariant (st : DualSlotGatherState) : Prop :=
  st.remaining = (if st.gpuDone then 0 else 1) + (if st.prepDone then 0 else 1) ∧
  st.completionPosts = (if st.gpuDone && st.prepDone then 1 else 0)

def initDualSlotGather (seqno : Nat) : DualSlotGatherState :=
  { expectedSeqno := seqno
    gpuDone := false
    prepDone := false
    remaining := 2
    completionPosts := 0
    staleDrops := 0
    dupDrops := 0 }

inductive DualSlotReplySource where
  | gpuLane
  | prepLane
  deriving DecidableEq, Repr

def applyDualSlotDirectReply (st : DualSlotGatherState)
    (src : DualSlotReplySource) (replySeqno : Nat) : DualSlotGatherState :=
  if replySeqno ≠ st.expectedSeqno then
    { st with staleDrops := st.staleDrops + 1 }
  else
    match src with
    | .gpuLane =>
      if st.gpuDone then
        { st with dupDrops := st.dupDrops + 1 }
      else
        let nextRem := st.remaining - 1
        { st with
          gpuDone := true
          remaining := nextRem
          completionPosts := if nextRem = 0 then st.completionPosts + 1 else st.completionPosts }
    | .prepLane =>
      if st.prepDone then
        { st with dupDrops := st.dupDrops + 1 }
      else
        let nextRem := st.remaining - 1
        { st with
          prepDone := true
          remaining := nextRem
          completionPosts := if nextRem = 0 then st.completionPosts + 1 else st.completionPosts }

def runDualSlotReplyTrace (st : DualSlotGatherState)
    (replies : List (DualSlotReplySource × Nat)) : DualSlotGatherState :=
  replies.foldl (fun acc r => applyDualSlotDirectReply acc r.1 r.2) st

theorem stepDualSlotDirectReplyPreservesInvariant
    (st : DualSlotGatherState)
    (src : DualSlotReplySource) (replySeqno : Nat)
    (hInv : DualSlotGatherInvariant st) :
    DualSlotGatherInvariant (applyDualSlotDirectReply st src replySeqno) := by
  rcases hInv with ⟨hRem, hPosts⟩
  unfold DualSlotGatherInvariant
  dsimp [applyDualSlotDirectReply]
  by_cases hSeq : replySeqno ≠ st.expectedSeqno
  · simp only [hSeq]
    exact ⟨hRem, hPosts⟩
  · simp only [hSeq, ite_false]
    cases src with
    | gpuLane =>
      cases hG : st.gpuDone with
      | true =>
        simp only [ite_true]
        simp [hG] at hRem hPosts ⊢
        exact ⟨hRem, hPosts⟩
      | false =>
        cases hP : st.prepDone with
        | true =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]
        | false =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]
    | prepLane =>
      cases hP : st.prepDone with
      | true =>
        simp only [ite_true]
        simp [hP] at hRem hPosts ⊢
        exact ⟨hRem, hPosts⟩
      | false =>
        cases hG : st.gpuDone with
        | true =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]
        | false =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]

theorem unboundedDualSlotDirectReplyExactOnce
    (seqno : Nat) (replies : List (DualSlotReplySource × Nat)) :
    DualSlotGatherInvariant (runDualSlotReplyTrace (initDualSlotGather seqno) replies) := by
  suffices ∀ st, DualSlotGatherInvariant st → DualSlotGatherInvariant (runDualSlotReplyTrace st replies) from
    this (initDualSlotGather seqno) ⟨rfl, rfl⟩
  induction replies with
  | nil => intro st h; exact h
  | cons r rest ih =>
    intro st h
    exact ih (applyDualSlotDirectReply st r.1 r.2)
      (stepDualSlotDirectReplyPreservesInvariant st r.1 r.2 h)

#print axioms directReplyDualSlotWins
#print axioms hotTxAdmissionUpdatePreservesColdSlots
#print axioms unboundedHotOlpPatchesPreserveColdSlots
#print axioms hotOlpStepPreservesRepoZeroCondvarObligation
#print axioms sharedActorLaneTableSingleBuild
#print axioms sharedActorLaneTableWaitFreeHit
#print axioms componentPublicationRejectsAnyInvalidOffheapContract
#print axioms componentPublicationPermanentOnceValid
#print axioms packUnpackAdmissionBijection
#print axioms unboundedTxClientDrainBeforeStopConservation
#print axioms unboundedRxGateZeroMutexAndCloseClean
#print axioms dualSlotDisjointForAllSteps
#print axioms unboundedDualSlotDirectReplyExactOnce

end Kontinuum.NativeActorOffheapLanePipelineProtocol
