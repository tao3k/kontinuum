/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorProtocol
  Feature:   NativeActorTransportStageProtocol

  Unbounded Universal Safety Proofs for Native Gerbil-SMP Zero-Condvar
  Transport & Staging Actor Protocol (`pd-slab-stage`, `ensemble-peer-tx`,
  `engine-fast-lanes`), mechanized directly on `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL protocol tiers,
      ALL arbitrary-length hot-slot mutation traces, ALL arbitrary-length
      lock-free Treiber slab-stage push/steal/purge sequences (exact slab
      conservation & non-negative live accounting), and ALL arbitrary-length
      TX-channel pre-close inflight fence & exact-once teardown traces.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      interleavings (Dekker single-winner `tx-sleeping` 1->0 CAS wakeup,
      buffered Actor mailbox tokens, `inflight-done` completion rendezvous,
      double-close graceful queue preservation, and multi-producer slab
      ready-completion wakeup races).
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorTransportStageProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Native Transport-Stage Protocol C3 Precedence & SlotSpec -/

def nativeTransportStageHierarchy : List (String × List String) :=
  [ ("base-native-actor-transport", [])
  , ("adaptive-spin-fast-lane",     ["base-native-actor-transport"])
  , ("native-tx-actor-wakeup",      ["adaptive-spin-fast-lane"])
  , ("inline-atomic-slab-stage",    ["native-tx-actor-wakeup"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeTransportStageHierarchy "inline-atomic-slab-stage").toOption ==
  some [ "inline-atomic-slab-stage"
       , "native-tx-actor-wakeup"
       , "adaptive-spin-fast-lane"
       , "base-native-actor-transport" ]

def optTransportStageMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeTransportStageProtocol
    (slabOpt txOpt laneOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optTransportStageMethod slabOpt)
    (Method.compose (optTransportStageMethod txOpt)
      (Method.compose (optTransportStageMethod laneOpt) baseSpec.toMethod))

theorem inlineSlabStageLayerWins
    (v : α)
    (txOpt laneOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeTransportStageProtocol (some (.constant v)) txOpt laneOpt baseSpec self fallback = v :=
  rfl

theorem nativeTxActorLayerWinsOverFastLane
    (v : α)
    (laneOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeTransportStageProtocol none (some (.constant v)) laneOpt baseSpec self fallback = v :=
  rfl

theorem adaptiveSpinFastLaneWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeTransportStageProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive TransportStageSlot where
  | protocolVersion
  | condvarBudget
  | rawMutexBudget
  | coalesceFrameCap
  | txSleepingSlot
  | txInflightSlot
  | slabCountSlot
  | waiterLiveSlot
  deriving DecidableEq, Repr

def TransportStageSlot.isCold : TransportStageSlot → Bool
  | .protocolVersion  => true
  | .condvarBudget    => true
  | .rawMutexBudget   => true
  | .coalesceFrameCap => true
  | .txSleepingSlot   => false
  | .txInflightSlot   => false
  | .slabCountSlot    => false
  | .waiterLiveSlot   => false

abbrev TransportStageVal   := fun (_ : TransportStageSlot) => Nat
abbrev TransportStageState := State TransportStageSlot TransportStageVal
abbrev TransportStagePatch := Patch TransportStageSlot TransportStageVal

private def posSlotDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≥ 1), display := toString }

private def zeroSlotDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def anyNatSlotDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def transportStageRecordDesc : RecordDescription TransportStageSlot TransportStageVal :=
  { name := "KontinuumNativeActorTransportStage"
    keys :=
      [ .protocolVersion, .condvarBudget, .rawMutexBudget, .coalesceFrameCap
      , .txSleepingSlot, .txInflightSlot, .slabCountSlot, .waiterLiveSlot ]
    label := fun
      | .protocolVersion  => "protocol-version"
      | .condvarBudget    => "condvar-budget"
      | .rawMutexBudget   => "raw-mutex-budget"
      | .coalesceFrameCap => "coalesce-frame-cap"
      | .txSleepingSlot   => "tx-sleeping-slot"
      | .txInflightSlot   => "tx-inflight-slot"
      | .slabCountSlot    => "slab-count-slot"
      | .waiterLiveSlot   => "waiter-live-slot"
    field := fun
      | .protocolVersion  => posSlotDesc "protocol-version-pos"
      | .condvarBudget    => zeroSlotDesc "condvar-budget-zero"
      | .rawMutexBudget   => zeroSlotDesc "raw-mutex-budget-zero"
      | .coalesceFrameCap => posSlotDesc "coalesce-frame-cap-pos"
      | .txSleepingSlot   => anyNatSlotDesc "tx-sleeping-nat"
      | .txInflightSlot   => anyNatSlotDesc "tx-inflight-nat"
      | .slabCountSlot    => anyNatSlotDesc "slab-count-nat"
      | .waiterLiveSlot   => anyNatSlotDesc "waiter-live-nat" }

theorem hotTxInflightUpdatePreservesColdSlots
    (rec : Record TransportStageSlot TransportStageVal)
    (nextInflight : Nat)
    (hAcc : transportStageRecordDesc.accepts rec = true)
    (other : TransportStageSlot)
    (hNe : other ≠ .txInflightSlot) :
    (transportStageRecordDesc.set rec .txInflightSlot nextInflight).map
        transportStageRecordDesc.accepts = .ok true ∧
    (transportStageRecordDesc.set rec .txInflightSlot nextInflight).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : transportStageRecordDesc.keys.any
      (fun candidate => decide (candidate = TransportStageSlot.txInflightSlot)) = true := by
    decide
  have hField : (transportStageRecordDesc.field .txInflightSlot).accepts nextInflight = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      transportStageRecordDesc rec .txInflightSlot nextInflight hAcc hDecl hField,
    RecordDescription.set_lookup_other
      transportStageRecordDesc rec .txInflightSlot other nextInflight hNe hDecl hField
  ⟩

def TransportStagePatch.noop : TransportStagePatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldTransportStagePatches (ps : List TransportStagePatch) : TransportStagePatch :=
  ps.foldl Patch.then TransportStagePatch.noop

def HotTransportStagePatch (p : TransportStagePatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotTransportStagePatch
    (acc : TransportStagePatch) (ps : List TransportStagePatch)
    (hAcc : HotTransportStagePatch acc)
    (hAll : ∀ p ∈ ps, HotTransportStagePatch p) :
    HotTransportStagePatch (ps.foldl Patch.then acc) := by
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

theorem unboundedHotTransportPatchesPreserveColdSlots
    (ps : List TransportStagePatch)
    (hHot : ∀ p ∈ ps, HotTransportStagePatch p)
    (st : TransportStageState)
    (slot : TransportStageSlot)
    (hCold : slot.isCold = true) :
    (foldTransportStagePatches ps).apply st slot = st slot := by
  have hAllHot : HotTransportStagePatch (foldTransportStagePatches ps) :=
    foldlHotTransportStagePatch TransportStagePatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldTransportStagePatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblZeroCondvarTransportContract : Obligation TransportStageSlot TransportStageVal where
  dependencies := [.protocolVersion, .condvarBudget, .rawMutexBudget, .coalesceFrameCap]
  holds := fun st =>
    st .protocolVersion ≥ 1 ∧
    st .condvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .coalesceFrameCap ≥ 1
  stable := by
    intro before after hAgree hHolds
    have hP := hAgree .protocolVersion (by simp)
    have hC := hAgree .condvarBudget (by simp)
    have hR := hAgree .rawMutexBudget (by simp)
    have hF := hAgree .coalesceFrameCap (by simp)
    rw [← hP, ← hC, ← hR, ← hF]
    exact hHolds

def hotTransportAtomicStepPatch
    (nextSleep nextInflight nextSlabCount nextWaiterLive : Nat) :
    TransportStagePatch where
  apply := fun st k => match k with
    | .txSleepingSlot => nextSleep
    | .txInflightSlot => nextInflight
    | .slabCountSlot  => nextSlabCount
    | .waiterLiveSlot => nextWaiterLive
    | other           => st other
  touched := [.txSleepingSlot, .txInflightSlot, .slabCountSlot, .waiterLiveSlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotTransportAtomicStepPreservesZeroCondvarObligation
    (st : TransportStageState)
    (nextSleep nextInflight nextSlabCount nextWaiterLive : Nat)
    (hHold : oblZeroCondvarTransportContract.holds st) :
    oblZeroCondvarTransportContract.holds
      ((hotTransportAtomicStepPatch nextSleep nextInflight nextSlabCount nextWaiterLive).apply st) := by
  apply oblZeroCondvarTransportContract.stable st
    ((hotTransportAtomicStepPatch nextSleep nextInflight nextSlabCount nextWaiterLive).apply st)
  · intro k hk
    simp [oblZeroCondvarTransportContract] at hk
    rcases hk with rfl | rfl | rfl | rfl <;> rfl
  · exact hHold

/-! ## Section C: SharedCellRefinement & ComponentPublication Permanence -/

theorem sharedTxActorCellSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedTxActorCellWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure TransportStageCert where
  protocolVersion  : Nat
  condvarCount     : Nat
  rawMutexCount    : Nat
  coalesceFrameCap : Nat
  deriving DecidableEq, Repr

def transportStageCertAdmissible (c : TransportStageCert) : Bool :=
  decide (c.protocolVersion ≥ 1 ∧ c.condvarCount = 0 ∧ c.rawMutexCount = 0 ∧ c.coalesceFrameCap ≥ 1)

def publishTransportStageOnce
    (currentHead : Option TransportStageCert)
    (cand : TransportStageCert) :
    Result (Option TransportStageCert) :=
  installChecked (none : Option TransportStageCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (transportStageCertAdmissible cand)

theorem publishTransportStageFailsClosed
    (currentHead : Option TransportStageCert)
    (cand : TransportStageCert)
    (hRej : transportStageCertAdmissible cand = false) :
    publishTransportStageOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishTransportStageOnce, installChecked, install, hRej]

theorem publishTransportStagePermanent
    (existing cand : TransportStageCert) :
    publishTransportStageOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishTransportStageOnce, installChecked, install]

/-! ## Section D: Unbounded Lock-Free Treiber Slab-Stage Exact Conservation & Non-Negative Live Accounting -/

structure SlabStageModel where
  closed           : Bool
  stagedSlabs      : List Nat
  inflightPuts     : Nat
  liveCount        : Nat
  stolenTotal      : Nat
  releasedTotal    : Nat
  admittedAttempts : Nat
  stealWinners     : Nat
  deriving Repr, DecidableEq

def SlabStageModel.init : SlabStageModel where
  closed           := false
  stagedSlabs      := []
  inflightPuts     := 0
  liveCount        := 0
  stolenTotal      := 0
  releasedTotal    := 0
  admittedAttempts := 0
  stealWinners     := 0

inductive SlabStageAction where
  | putEnter
  | putCommit (slabId : Nat)
  | putRejectClosed
  | stealOrPurge
  deriving Repr, DecidableEq

def stepSlabStage (s : SlabStageModel) (a : SlabStageAction) : SlabStageModel :=
  match a with
  | .putEnter =>
      { s with
        inflightPuts     := s.inflightPuts + 1
        liveCount        := s.liveCount + 1
        admittedAttempts := s.admittedAttempts + 1 }
  | .putCommit sid =>
      if s.inflightPuts > 0 ∧ s.closed = false then
        { s with
          stagedSlabs  := sid :: s.stagedSlabs
          inflightPuts := s.inflightPuts - 1 }
      else s
  | .putRejectClosed =>
      if s.inflightPuts > 0 ∧ s.closed = true then
        { s with
          inflightPuts  := s.inflightPuts - 1
          liveCount     := s.liveCount - 1
          releasedTotal := s.releasedTotal + 1 }
      else s
  | .stealOrPurge =>
      if s.closed = false then
        { s with
          closed       := true
          stagedSlabs  := []
          liveCount    := s.liveCount - s.stagedSlabs.length
          stolenTotal  := s.stolenTotal + s.stagedSlabs.length
          stealWinners := s.stealWinners + 1 }
      else s

def runSlabStage (s : SlabStageModel) (actions : List SlabStageAction) : SlabStageModel :=
  actions.foldl stepSlabStage s

def SlabStageInvariant (s : SlabStageModel) : Prop :=
  s.liveCount = s.stagedSlabs.length + s.inflightPuts ∧
  s.stagedSlabs.length + s.inflightPuts + s.stolenTotal + s.releasedTotal = s.admittedAttempts ∧
  (s.closed = true → s.stagedSlabs = [] ∧ s.stealWinners = 1) ∧
  (s.closed = false → s.stealWinners = 0) ∧
  s.stealWinners ≤ 1

theorem slabStageInitInvariant : SlabStageInvariant SlabStageModel.init := by
  simp [SlabStageInvariant, SlabStageModel.init]

theorem stepSlabStagePreservesInvariant
    (s : SlabStageModel) (a : SlabStageAction)
    (hInv : SlabStageInvariant s) :
    SlabStageInvariant (stepSlabStage s a) := by
  rcases hInv with ⟨hLive, hCons, hClosed, hOpen, hWin⟩
  cases a with
  | putEnter =>
      simp only [stepSlabStage, SlabStageInvariant]
      refine ⟨by omega, by omega, ?_, ?_, hWin⟩
      · intro hc; exact hClosed hc
      · intro ho; exact hOpen ho
  | putCommit sid =>
      simp only [stepSlabStage]
      split
      · next h =>
          rcases h with ⟨hInf, hCl⟩
          simp only [SlabStageInvariant, List.length_cons]
          refine ⟨by omega, by omega, ?_, ?_, hWin⟩
          · intro hc; rw [hCl] at hc; cases hc
          · intro _; exact hOpen hCl
      · exact ⟨hLive, hCons, hClosed, hOpen, hWin⟩
  | putRejectClosed =>
      simp only [stepSlabStage]
      split
      · next h =>
          rcases h with ⟨hInf, hCl⟩
          simp only [SlabStageInvariant]
          refine ⟨by omega, by omega, ?_, ?_, hWin⟩
          · intro _; exact hClosed hCl
          · intro ho; rw [hCl] at ho; cases ho
      · exact ⟨hLive, hCons, hClosed, hOpen, hWin⟩
  | stealOrPurge =>
      simp only [stepSlabStage]
      split
      · next hCl =>
          have hW0 : s.stealWinners = 0 := hOpen hCl
          simp only [SlabStageInvariant, List.length_nil]
          refine ⟨by omega, by omega, ?_, ?_, by omega⟩
          · intro _; exact ⟨trivial, by omega⟩
          · intro hf; cases hf
      · exact ⟨hLive, hCons, hClosed, hOpen, hWin⟩

theorem unboundedSlabStageExactConservation
    (actions : List SlabStageAction) :
    SlabStageInvariant (runSlabStage SlabStageModel.init actions) := by
  unfold runSlabStage
  have aux : ∀ (s : SlabStageModel) (xs : List SlabStageAction),
      SlabStageInvariant s → SlabStageInvariant (xs.foldl stepSlabStage s) := by
    intro s xs
    induction xs generalizing s with
    | nil => intro h; exact h
    | cons a rest ih =>
        intro h
        exact ih (stepSlabStage s a) (stepSlabStagePreservesInvariant s a h)
  exact aux SlabStageModel.init actions slabStageInitInvariant

theorem unboundedSlabStageQuiescentClosedZeroLive
    (actions : List SlabStageAction)
    (hClosed : (runSlabStage SlabStageModel.init actions).closed = true)
    (hQuiescent : (runSlabStage SlabStageModel.init actions).inflightPuts = 0) :
    let final := runSlabStage SlabStageModel.init actions
    final.liveCount = 0 ∧
    final.stolenTotal + final.releasedTotal = final.admittedAttempts := by
  have hInv := unboundedSlabStageExactConservation actions
  rcases hInv with ⟨hLive, hCons, hCl, _, _⟩
  have hEmpty := (hCl hClosed).1
  simp only [hEmpty, List.length_nil, hQuiescent] at hLive hCons
  exact ⟨by omega, by omega⟩

/-! ## Section E: Unbounded TX-Channel Pre-Close Inflight Fence & Exact-Once Drain -/

structure TxChannelModel where
  closed             : Bool
  preCloseEntered    : Nat
  preCloseActive     : Nat
  postCloseEntered   : Nat
  inflightDonePosted : Bool
  drainCount         : Nat
  deriving Repr, DecidableEq

def TxChannelModel.init : TxChannelModel where
  closed             := false
  preCloseEntered    := 0
  preCloseActive     := 0
  postCloseEntered   := 0
  inflightDonePosted := false
  drainCount         := 0

inductive TxChannelAction where
  | producerEnter
  | preCloseObserveOpen
  | preCloseObserveClosed
  | preCloseActiveExit
  | postCloseRejectExit
  | closeChannel
  | finalDrain
  deriving Repr, DecidableEq

def totalInflight (s : TxChannelModel) : Nat :=
  s.preCloseEntered + s.preCloseActive + s.postCloseEntered

def stepTxChannel (s : TxChannelModel) (a : TxChannelAction) : TxChannelModel :=
  match a with
  | .producerEnter =>
      if s.closed = false then
        { s with preCloseEntered := s.preCloseEntered + 1 }
      else
        { s with postCloseEntered := s.postCloseEntered + 1 }
  | .preCloseObserveOpen =>
      if s.preCloseEntered > 0 ∧ s.closed = false then
        { s with
          preCloseEntered := s.preCloseEntered - 1
          preCloseActive  := s.preCloseActive + 1 }
      else s
  | .preCloseObserveClosed =>
      if s.preCloseEntered > 0 ∧ s.closed = true then
        let nextTotal := totalInflight s - 1
        { s with
          preCloseEntered    := s.preCloseEntered - 1
          inflightDonePosted := s.inflightDonePosted || decide (nextTotal = 0) }
      else s
  | .preCloseActiveExit =>
      if s.preCloseActive > 0 then
        let nextTotal := totalInflight s - 1
        { s with
          preCloseActive     := s.preCloseActive - 1
          inflightDonePosted := s.inflightDonePosted || (s.closed && decide (nextTotal = 0)) }
      else s
  | .postCloseRejectExit =>
      if s.postCloseEntered > 0 then
        let nextTotal := totalInflight s - 1
        { s with
          postCloseEntered   := s.postCloseEntered - 1
          inflightDonePosted := s.inflightDonePosted || (s.closed && decide (nextTotal = 0)) }
      else s
  | .closeChannel =>
      if s.closed = false then
        { s with
          closed             := true
          inflightDonePosted := decide (totalInflight s = 0) }
      else s
  | .finalDrain =>
      if s.closed = true ∧ s.inflightDonePosted = true ∧ s.drainCount = 0 then
        { s with drainCount := 1 }
      else s

def runTxChannel (s : TxChannelModel) (actions : List TxChannelAction) : TxChannelModel :=
  actions.foldl stepTxChannel s

def TxChannelInvariant (s : TxChannelModel) : Prop :=
  (s.closed = false → s.postCloseEntered = 0 ∧ s.inflightDonePosted = false ∧ s.drainCount = 0) ∧
  (s.inflightDonePosted = true → s.closed = true ∧ s.preCloseEntered = 0 ∧ s.preCloseActive = 0) ∧
  (s.drainCount ≤ 1) ∧
  (s.drainCount = 1 → s.closed = true ∧ s.inflightDonePosted = true)

theorem txChannelInitInvariant : TxChannelInvariant TxChannelModel.init := by
  simp [TxChannelInvariant, TxChannelModel.init]

theorem stepTxChannelPreservesInvariant
    (s : TxChannelModel) (a : TxChannelAction)
    (hInv : TxChannelInvariant s) :
    TxChannelInvariant (stepTxChannel s a) := by
  rcases hInv with ⟨hOpen, hDone, hDrainBound, hDrainCond⟩
  cases a with
  | producerEnter =>
      simp only [stepTxChannel]
      split
      · next hCl =>
          rcases hOpen hCl with ⟨hPost, hIdp, hDr⟩
          simp only [TxChannelInvariant]
          refine ⟨fun _ => ⟨hPost, hIdp, hDr⟩, ?_, hDrainBound, hDrainCond⟩
          intro hd; rw [hIdp] at hd; cases hd
      · next hNotOpen =>
          have hCl : s.closed = true := by cases hc : s.closed <;> simp_all
          simp only [TxChannelInvariant]
          refine ⟨(fun hf => by rw [hCl] at hf; cases hf), hDone, hDrainBound, hDrainCond⟩
  | preCloseObserveOpen =>
      simp only [stepTxChannel]
      split
      · next h =>
          rcases h with ⟨_, hCl⟩
          rcases hOpen hCl with ⟨hPost, hIdp, hDr⟩
          simp only [TxChannelInvariant]
          refine ⟨fun _ => ⟨hPost, hIdp, hDr⟩, ?_, hDrainBound, hDrainCond⟩
          intro hd; rw [hIdp] at hd; cases hd
      · exact ⟨hOpen, hDone, hDrainBound, hDrainCond⟩
  | preCloseObserveClosed =>
      simp only [stepTxChannel]
      split
      · next h =>
          rcases h with ⟨hPre, hCl⟩
          simp only [TxChannelInvariant]
          refine ⟨(fun hf => by rw [hCl] at hf; cases hf), ?_, hDrainBound, ?_⟩
          · intro hd
            simp only [Bool.or_eq_true, decide_eq_true_eq] at hd
            rcases hd with hPrev | hZero
            · rcases hDone hPrev with ⟨_, hP0, hA0⟩
              omega
            · unfold totalInflight at hZero
              exact ⟨hCl, by omega, by omega⟩
          · intro hD1
            rcases hDrainCond hD1 with ⟨_, hIdp⟩
            exact ⟨hCl, by simp [hIdp]⟩
      · exact ⟨hOpen, hDone, hDrainBound, hDrainCond⟩
  | preCloseActiveExit =>
      simp only [stepTxChannel]
      split
      · next hAct =>
          simp only [TxChannelInvariant]
          refine ⟨?_, ?_, hDrainBound, ?_⟩
          · intro hCl
            rcases hOpen hCl with ⟨hPost, hIdp, hDr⟩
            exact ⟨hPost, by simp [hCl, hIdp], hDr⟩
          · intro hd
            simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at hd
            rcases hd with hPrev | ⟨hCl, hZero⟩
            · rcases hDone hPrev with ⟨_, _, hA0⟩
              omega
            · unfold totalInflight at hZero
              exact ⟨hCl, by omega, by omega⟩
          · intro hD1
            rcases hDrainCond hD1 with ⟨hCl, hIdp⟩
            exact ⟨hCl, by simp [hIdp]⟩
      · exact ⟨hOpen, hDone, hDrainBound, hDrainCond⟩
  | postCloseRejectExit =>
      simp only [stepTxChannel]
      split
      · next hPostPos =>
          have hCl : s.closed = true := by
            cases hc : s.closed
            · have h0 := (hOpen hc).1; omega
            · rfl
          simp only [TxChannelInvariant]
          refine ⟨(fun hf => by rw [hCl] at hf; cases hf), ?_, hDrainBound, ?_⟩
          · intro hd
            simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at hd
            rcases hd with hPrev | ⟨_, hZero⟩
            · exact hDone hPrev
            · unfold totalInflight at hZero
              exact ⟨hCl, by omega, by omega⟩
          · intro hD1
            rcases hDrainCond hD1 with ⟨_, hIdp⟩
            exact ⟨hCl, by simp [hIdp]⟩
      · exact ⟨hOpen, hDone, hDrainBound, hDrainCond⟩
  | closeChannel =>
      simp only [stepTxChannel]
      split
      · next hCl =>
          rcases hOpen hCl with ⟨_, _, hDr⟩
          simp only [TxChannelInvariant]
          refine ⟨(fun hf => by cases hf), ?_, by omega, ?_⟩
          · intro hd
            simp only [decide_eq_true_eq] at hd
            unfold totalInflight at hd
            exact ⟨trivial, by omega, by omega⟩
          · intro hD1; omega
      · exact ⟨hOpen, hDone, hDrainBound, hDrainCond⟩
  | finalDrain =>
      simp only [stepTxChannel]
      split
      · next h =>
          rcases h with ⟨hCl, hIdp, _⟩
          simp only [TxChannelInvariant]
          refine ⟨(fun hf => by rw [hCl] at hf; cases hf), hDone, by omega, fun _ => ⟨hCl, hIdp⟩⟩
      · exact ⟨hOpen, hDone, hDrainBound, hDrainCond⟩

theorem unboundedTxChannelPreCloseFenceAndExactOnceDrain
    (actions : List TxChannelAction) :
    TxChannelInvariant (runTxChannel TxChannelModel.init actions) := by
  unfold runTxChannel
  have aux : ∀ (s : TxChannelModel) (xs : List TxChannelAction),
      TxChannelInvariant s → TxChannelInvariant (xs.foldl stepTxChannel s) := by
    intro s xs
    induction xs generalizing s with
    | nil => intro h; exact h
    | cons a rest ih =>
        intro h
        exact ih (stepTxChannel s a) (stepTxChannelPreservesInvariant s a h)
  exact aux TxChannelModel.init actions txChannelInitInvariant

end Kontinuum.NativeActorTransportStageProtocol
