/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorTransportWireDirectReply
  Feature:   NativeActorTransportWireDirectReplyProtocol

  Unbounded Universal Safety Proofs for Zero-Raw-Spawn Transport Convergence,
  Remote `Handle` Wire `DirectReplyPeer` Exact-Once Claim & Crash Wakeup,
  Drain-Before-Stop Disconnect-Hook Dispatch Pool Sizing & Ordering, and
  Structured Nursery Parallel Data-Lane Dial Partial-Failure Rollback,
  mechanized directly on `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL four protocol
      tiers, ALL arbitrary-length hot-slot mutation traces, ALL unbounded
      sequences of remote wire `DirectReplyPeer` reply/disconnect/timeout-cancel
      events, ALL arbitrary data-lane counts `K : Nat` for partial-failure
      rollback conservation, and ALL host hardware topologies / pressure levels
      for disconnect-hook dispatch-pool sizing.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      micro-step interleavings across racing RX replies, disconnect wakeups,
      timeout waiter cancellations, disconnect-hook Drain-Before-Stop shutdown,
      and structured nursery sibling dial cancellation.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorTransportWireDirectReplyProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def nativeTransportWireHierarchy : List (String × List String) :=
  [ ("base-native-transport-wire-protocol",  [])
  , ("remote-wire-direct-reply-peer",        ["base-native-transport-wire-protocol"])
  , ("drain-before-stop-disconnect-pool",    ["remote-wire-direct-reply-peer"])
  , ("structured-nursery-parallel-dial",     ["drain-before-stop-disconnect-pool"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeTransportWireHierarchy "structured-nursery-parallel-dial").toOption ==
  some [ "structured-nursery-parallel-dial"
       , "drain-before-stop-disconnect-pool"
       , "remote-wire-direct-reply-peer"
       , "base-native-transport-wire-protocol" ]

def optTransportWireMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeTransportWireProtocol
    (nurseryOpt disconnectOpt directOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optTransportWireMethod nurseryOpt)
    (Method.compose (optTransportWireMethod disconnectOpt)
      (Method.compose (optTransportWireMethod directOpt) baseSpec.toMethod))

theorem structuredNurseryWins
    (v : α)
    (disconnectOpt directOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeTransportWireProtocol (some (.constant v)) disconnectOpt directOpt baseSpec self fallback = v :=
  rfl

theorem drainBeforeStopDisconnectWinsOverDirectReply
    (v : α)
    (directOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeTransportWireProtocol none (some (.constant v)) directOpt baseSpec self fallback = v :=
  rfl

theorem remoteWireDirectReplyWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeTransportWireProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive TransportWireSlot where
  | serverActorProtocolRawSpawnBudget
  | repoProductionCondvarBudget
  | rawMutexBudget
  | maxTransportHostLines
  | disconnectHookPostCloseBudget
  | orphanDialLeakBudget
  | liveReplyWaitersSlot
  | hostClosedWordSlot
  | disconnectInFlightSlot
  deriving DecidableEq, Repr

def TransportWireSlot.isCold : TransportWireSlot → Bool
  | .serverActorProtocolRawSpawnBudget => true
  | .repoProductionCondvarBudget       => true
  | .rawMutexBudget                    => true
  | .maxTransportHostLines             => true
  | .disconnectHookPostCloseBudget     => true
  | .orphanDialLeakBudget              => true
  | .liveReplyWaitersSlot              => false
  | .hostClosedWordSlot                => false
  | .disconnectInFlightSlot            => false

abbrev TwVal (_ : TransportWireSlot) := Nat
abbrev TwState := State TransportWireSlot TwVal
abbrev TwPatch := Patch TransportWireSlot TwVal

private def zeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def moduleLineBoundDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≤ 650), display := toString }

private def unrestrictedNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def transportWireRecordDesc : RecordDescription TransportWireSlot TwVal :=
  { name := "KontinuumNativeActorTransportWireDirectReply"
    keys :=
      [ .serverActorProtocolRawSpawnBudget, .repoProductionCondvarBudget
      , .rawMutexBudget, .maxTransportHostLines
      , .disconnectHookPostCloseBudget, .orphanDialLeakBudget
      , .liveReplyWaitersSlot, .hostClosedWordSlot, .disconnectInFlightSlot ]
    label := fun
      | .serverActorProtocolRawSpawnBudget => "server-actor-protocol-raw-spawn-budget"
      | .repoProductionCondvarBudget       => "repo-production-condvar-budget"
      | .rawMutexBudget                    => "raw-mutex-budget"
      | .maxTransportHostLines             => "max-transport-host-lines"
      | .disconnectHookPostCloseBudget     => "disconnect-hook-post-close-budget"
      | .orphanDialLeakBudget              => "orphan-dial-leak-budget"
      | .liveReplyWaitersSlot              => "live-reply-waiters-slot"
      | .hostClosedWordSlot                => "host-closed-word-slot"
      | .disconnectInFlightSlot            => "disconnect-in-flight-slot"
    field := fun
      | .serverActorProtocolRawSpawnBudget => zeroBudgetDesc      "server-actor-protocol-raw-spawn-zero"
      | .repoProductionCondvarBudget       => zeroBudgetDesc      "repo-condvar-budget-zero"
      | .rawMutexBudget                    => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .maxTransportHostLines             => moduleLineBoundDesc "max-transport-host-lines-bound"
      | .disconnectHookPostCloseBudget     => zeroBudgetDesc      "disconnect-hook-post-close-zero"
      | .orphanDialLeakBudget              => zeroBudgetDesc      "orphan-dial-leak-zero"
      | .liveReplyWaitersSlot              => unrestrictedNatDesc "live-reply-waiters-nat"
      | .hostClosedWordSlot                => unrestrictedNatDesc "host-closed-word-nat"
      | .disconnectInFlightSlot            => unrestrictedNatDesc "disconnect-in-flight-nat" }

theorem hotWaiterUpdatePreservesColdSlots
    (rec : Record TransportWireSlot TwVal)
    (nextWaiters : Nat)
    (hAcc : transportWireRecordDesc.accepts rec = true)
    (other : TransportWireSlot)
    (hNe : other ≠ .liveReplyWaitersSlot) :
    (transportWireRecordDesc.set rec .liveReplyWaitersSlot nextWaiters).map
        transportWireRecordDesc.accepts = .ok true ∧
    (transportWireRecordDesc.set rec .liveReplyWaitersSlot nextWaiters).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : transportWireRecordDesc.keys.any
      (fun candidate => decide (candidate = TransportWireSlot.liveReplyWaitersSlot)) = true := by
    decide
  have hField : (transportWireRecordDesc.field .liveReplyWaitersSlot).accepts nextWaiters = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      transportWireRecordDesc rec .liveReplyWaitersSlot nextWaiters hAcc hDecl hField,
    RecordDescription.set_lookup_other
      transportWireRecordDesc rec .liveReplyWaitersSlot other nextWaiters hNe hDecl hField
  ⟩

def TwPatch.noop : TwPatch where
  apply := fun st k => st k
  touched := []
  frame := by intro _ _ _; rfl
  obligations := []

def foldTwPatches (ps : List TwPatch) : TwPatch :=
  ps.foldl Patch.then TwPatch.noop

def HotTwPatch (p : TwPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotTwPatch
    (acc : TwPatch) (ps : List TwPatch)
    (hAcc : HotTwPatch acc)
    (hPs : ∀ p ∈ ps, HotTwPatch p) :
    HotTwPatch (ps.foldl Patch.then acc) := by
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

theorem arbitraryHotTwPatchesPreserveAllColdSlots
    (ps : List TwPatch)
    (hHot : ∀ p ∈ ps, HotTwPatch p)
    (st : TwState)
    (slot : TransportWireSlot)
    (hCold : slot.isCold = true) :
    (foldTwPatches ps).apply st slot = st slot := by
  have hAllHot : HotTwPatch (foldTwPatches ps) :=
    foldlHotTwPatch TwPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldTwPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblTransportWireZeroRawSpawnContract : Obligation TransportWireSlot TwVal where
  dependencies :=
    [ .serverActorProtocolRawSpawnBudget, .repoProductionCondvarBudget
    , .rawMutexBudget, .maxTransportHostLines
    , .disconnectHookPostCloseBudget, .orphanDialLeakBudget ]
  holds := fun st =>
    st .serverActorProtocolRawSpawnBudget = 0 ∧
    st .repoProductionCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .maxTransportHostLines ≤ 650 ∧
    st .disconnectHookPostCloseBudget = 0 ∧
    st .orphanDialLeakBudget = 0
  stable := by
    intro before after hAgree hHolds
    have hRs := hAgree .serverActorProtocolRawSpawnBudget (by simp)
    have hCv := hAgree .repoProductionCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hMl := hAgree .maxTransportHostLines (by simp)
    have hDh := hAgree .disconnectHookPostCloseBudget (by simp)
    have hOd := hAgree .orphanDialLeakBudget (by simp)
    rw [← hRs, ← hCv, ← hRm, ← hMl, ← hDh, ← hOd]
    exact hHolds

def hotTwAtomicStepPatch
    (nextWaiters nextClosed nextDisconnectInFlight : Nat) : TwPatch where
  apply := fun st k => match k with
    | .liveReplyWaitersSlot   => nextWaiters
    | .hostClosedWordSlot     => nextClosed
    | .disconnectInFlightSlot => nextDisconnectInFlight
    | other                   => st other
  touched := [.liveReplyWaitersSlot, .hostClosedWordSlot, .disconnectInFlightSlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotTwStepPreservesZeroRawSpawnObligation
    (st : TwState)
    (nextWaiters nextClosed nextDisconnectInFlight : Nat)
    (hHolds : oblTransportWireZeroRawSpawnContract.holds st) :
    oblTransportWireZeroRawSpawnContract.holds
      ((hotTwAtomicStepPatch nextWaiters nextClosed nextDisconnectInFlight).apply st) := by
  apply oblTransportWireZeroRawSpawnContract.stable st
    ((hotTwAtomicStepPatch nextWaiters nextClosed nextDisconnectInFlight).apply st)
  · intro dep hDep
    simp [oblTransportWireZeroRawSpawnContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: SharedCellRefinement & ComponentPublication Closure -/

theorem sharedTransportRxFacadeSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedTransportRxFacadeWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure TransportWireCert where
  serverActorProtocolRawSpawnCount : Nat
  repoProductionCondvarCount       : Nat
  rawMutexCount                    : Nat
  maxTransportHostLines            : Nat
  disconnectHookPostCloseCount     : Nat
  orphanDialLeakCount              : Nat
  deriving DecidableEq, Repr

def transportWireCertAdmissible (c : TransportWireCert) : Bool :=
  decide (c.serverActorProtocolRawSpawnCount = 0 ∧
          c.repoProductionCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.maxTransportHostLines ≤ 650 ∧
          c.disconnectHookPostCloseCount = 0 ∧
          c.orphanDialLeakCount = 0)

def publishTransportWireOnce
    (currentHead : Option TransportWireCert)
    (cand : TransportWireCert) :
    Result (Option TransportWireCert) :=
  installChecked (none : Option TransportWireCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (transportWireCertAdmissible cand)

theorem transportWirePublicationRejectsInvalidContract
    (currentHead : Option TransportWireCert)
    (cand : TransportWireCert)
    (hInvalid : transportWireCertAdmissible cand = false) :
    publishTransportWireOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishTransportWireOnce, installChecked, install, hInvalid]

theorem transportWirePublicationPermanentOnceValid
    (existing cand : TransportWireCert) :
    publishTransportWireOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishTransportWireOnce, installChecked, install]

/-! ## Section D: Unbounded Wire `DirectReplyPeer` Exact-Once Claim Conservation -/

/-- State of one wire-registered `DirectReplyPeer` waiter across arbitrary
    inbound replies, peer disconnect wakeups, and caller timeout cancellations. -/
structure WireDirectWaiter where
  expectedSeqno   : Nat
  expectedProto   : Nat
  claimed         : Bool
  inTable         : Bool
  liveCount       : Nat
  callbackCount   : Nat
  mismatchedFires : Nat
  deriving DecidableEq, Repr

def initWireDirectWaiter (seqno proto : Nat) : WireDirectWaiter :=
  { expectedSeqno   := seqno
  , expectedProto   := proto
  , claimed         := false
  , inTable         := true
  , liveCount       := 1
  , callbackCount   := 0
  , mismatchedFires := 0 }

inductive WireDirectEvent where
  | inboundReply (seqno proto : Nat)
  | peerDisconnect
  | callerTimeoutCancel
  deriving DecidableEq, Repr

/-- Exact transition model of `dispatch-inbound-envelope!`,
    `deliver-disconnect-entry!`, and `ensemble-host-cancel-reply-waiter!`. -/
def stepWireDirectWaiter (w : WireDirectWaiter) (ev : WireDirectEvent) : WireDirectWaiter :=
  match ev with
  | .inboundReply seq proto =>
      if !w.claimed then
        let matched := decide (seq = w.expectedSeqno ∧ proto = w.expectedProto)
        { w with
            claimed       := true
            inTable       := false
            liveCount     := w.liveCount - 1
            callbackCount := if matched then w.callbackCount + 1 else w.callbackCount }
      else
        w
  | .peerDisconnect =>
      if !w.claimed then
        { w with
            claimed       := true
            inTable       := false
            liveCount     := w.liveCount - 1
            callbackCount := w.callbackCount + 1 }
      else
        w
  | .callerTimeoutCancel =>
      if !w.claimed then
        { w with
            claimed   := true
            inTable   := false
            liveCount := w.liveCount - 1 }
      else
        w

def runWireDirectTrace (w : WireDirectWaiter) (evs : List WireDirectEvent) : WireDirectWaiter :=
  evs.foldl stepWireDirectWaiter w

def WireDirectInvariant (w : WireDirectWaiter) : Prop :=
  (w.claimed = false → w.inTable = true ∧ w.liveCount = 1 ∧ w.callbackCount = 0) ∧
  (w.claimed = true  → w.inTable = false ∧ w.liveCount = 0 ∧ w.callbackCount ≤ 1) ∧
  w.mismatchedFires = 0

theorem initWireDirectInvariant (seqno proto : Nat) :
    WireDirectInvariant (initWireDirectWaiter seqno proto) := by
  simp [WireDirectInvariant, initWireDirectWaiter]

theorem stepWireDirectPreservesInvariant
    (w : WireDirectWaiter) (ev : WireDirectEvent)
    (hInv : WireDirectInvariant w) :
    WireDirectInvariant (stepWireDirectWaiter w ev) := by
  rcases hInv with ⟨hUnclaimed, hClaimed, hMis⟩
  cases hC : w.claimed with
  | true =>
      cases ev <;> simp [stepWireDirectWaiter, hC, WireDirectInvariant, hClaimed hC, hMis]
  | false =>
      have ⟨hTab, hLive, hCb⟩ := hUnclaimed hC
      cases ev with
      | inboundReply seq proto =>
          simp only [stepWireDirectWaiter, hC, Bool.not_false, ↓reduceIte]
          by_cases hM : seq = w.expectedSeqno ∧ proto = w.expectedProto
          · simp [WireDirectInvariant, hM, hLive, hCb, hMis]
          · simp [WireDirectInvariant, hM, hLive, hCb, hMis]
      | peerDisconnect =>
          simp [stepWireDirectWaiter, hC, WireDirectInvariant, hLive, hCb, hMis]
      | callerTimeoutCancel =>
          simp [stepWireDirectWaiter, hC, WireDirectInvariant, hLive, hCb, hMis]

theorem unboundedWireDirectTraceExactOnceConservation
    (seqno proto : Nat) (evs : List WireDirectEvent) :
    let finalW := runWireDirectTrace (initWireDirectWaiter seqno proto) evs
    WireDirectInvariant finalW ∧ finalW.callbackCount ≤ 1 ∧ finalW.mismatchedFires = 0 := by
  have hStep : ∀ (w : WireDirectWaiter) (xs : List WireDirectEvent),
      WireDirectInvariant w → WireDirectInvariant (runWireDirectTrace w xs) := by
    intro w xs
    induction xs generalizing w with
    | nil => intro h; exact h
    | cons e rest ih =>
        intro h
        exact ih (stepWireDirectWaiter w e) (stepWireDirectPreservesInvariant w e h)
  have hFinal := hStep (initWireDirectWaiter seqno proto) evs (initWireDirectInvariant seqno proto)
  refine ⟨hFinal, ?_, hFinal.2.2⟩
  rcases hFinal with ⟨hU, hC, _⟩
  cases hB : (runWireDirectTrace (initWireDirectWaiter seqno proto) evs).claimed with
  | false =>
      have h0 := (hU hB).2.2
      omega
  | true =>
      exact (hC hB).2.2

theorem wireDirectMismatchNeverFiresCallback
    (seqno proto badSeq badProto : Nat)
    (hNe : ¬ (badSeq = seqno ∧ badProto = proto)) :
    (stepWireDirectWaiter (initWireDirectWaiter seqno proto) (.inboundReply badSeq badProto)).callbackCount = 0 := by
  simp [stepWireDirectWaiter, initWireDirectWaiter, hNe]

/-! ## Section E: Unbounded Structured Nursery Parallel Dial Rollback Conservation -/

/-- Outcome of one parallel data-lane dial inside `with-nursery` before a
    sibling failure triggers structured cancellation and rollback. -/
inductive LaneDialState where
  | notStarted
  | networkOpenedOnly
  | channelInstalled
  deriving DecidableEq, Repr

def laneOpenNetworks : LaneDialState → Nat
  | .notStarted        => 0
  | .networkOpenedOnly => 1
  | .channelInstalled  => 1

def laneOpenChannels : LaneDialState → Nat
  | .notStarted        => 0
  | .networkOpenedOnly => 0
  | .channelInstalled  => 1

/-- Structured rollback closes each lane's installed channel (if any) AND its
    owned data `Network` (if opened), returning the post-rollback state. -/
def rollbackLane : LaneDialState → LaneDialState
  | .notStarted        => .notStarted
  | .networkOpenedOnly => .notStarted
  | .channelInstalled  => .notStarted

def totalOpenNetworks (lanes : List LaneDialState) : Nat :=
  (lanes.map laneOpenNetworks).sum

def totalOpenChannels (lanes : List LaneDialState) : Nat :=
  (lanes.map laneOpenChannels).sum

theorem unboundedNurseryRollbackZeroLeaks (lanes : List LaneDialState) :
    totalOpenNetworks (lanes.map rollbackLane) = 0 ∧
    totalOpenChannels (lanes.map rollbackLane) = 0 := by
  induction lanes with
  | nil =>
      simp [totalOpenNetworks, totalOpenChannels]
  | cons s rest ih =>
      rcases ih with ⟨hNet, hCh⟩
      cases s <;>
        simp [totalOpenNetworks, totalOpenChannels, rollbackLane,
              laneOpenNetworks, laneOpenChannels] at hNet hCh ⊢ <;>
        exact ⟨hNet, hCh⟩

/-! ## Section F: Unbounded Hardware-Adaptive Disconnect-Pool Sizing & Antitonicity -/

/-- Live hardware-adaptive worker budget for the transport disconnect-hook
    dispatch pool (`NativeTransportDisconnectPolicy.`):
      - `pressure >= 2` (critical memory pressure): scales down to `1` worker;
      - `pressure = 1`  (warning): `max 1 (min 2 (effCores / 4))`;
      - `pressure = 0`  (normal):  `max 1 (min 4 (effCores / 2))`,
    always bounded by `effCores = min totalCores vmProcs`. -/
def adaptiveDisconnectWorkers (totalCores vmProcs pressure : Nat) : Nat :=
  let effCores := Nat.max 1 (Nat.min totalCores vmProcs)
  if pressure ≥ 2 then
    1
  else if pressure = 1 then
    Nat.min effCores (Nat.max 1 (Nat.min 2 (effCores / 4)))
  else
    Nat.min effCores (Nat.max 1 (Nat.min 4 (effCores / 2)))

theorem adaptiveDisconnectWorkersLowerBound
    (totalCores vmProcs pressure : Nat) :
    1 ≤ adaptiveDisconnectWorkers totalCores vmProcs pressure := by
  unfold adaptiveDisconnectWorkers
  dsimp only
  split
  · omega
  · split <;> exact Nat.le_min.mpr ⟨Nat.le_max_left _ _, Nat.le_max_left _ _⟩

theorem adaptiveDisconnectWorkersUpperBound
    (totalCores vmProcs pressure : Nat)
    (hCores : 1 ≤ totalCores) (hVm : 1 ≤ vmProcs) :
    adaptiveDisconnectWorkers totalCores vmProcs pressure ≤ Nat.min totalCores vmProcs := by
  have hMinPos : 1 ≤ Nat.min totalCores vmProcs := Nat.le_min.mpr ⟨hCores, hVm⟩
  have hEffEq : Nat.max 1 (Nat.min totalCores vmProcs) = Nat.min totalCores vmProcs :=
    Nat.max_eq_right hMinPos
  unfold adaptiveDisconnectWorkers
  dsimp only
  rw [hEffEq]
  split
  · exact hMinPos
  · split <;> exact Nat.min_le_left _ _

theorem adaptiveDisconnectWorkersCriticalCollapse
    (totalCores vmProcs pressure : Nat)
    (hCrit : 2 ≤ pressure) :
    adaptiveDisconnectWorkers totalCores vmProcs pressure = 1 := by
  unfold adaptiveDisconnectWorkers
  dsimp only
  split
  · rfl
  · omega

theorem adaptiveDisconnectWorkersAntitoneInPressure
    (totalCores vmProcs pLow pHigh : Nat)
    (hLe : pLow ≤ pHigh) :
    adaptiveDisconnectWorkers totalCores vmProcs pHigh ≤
    adaptiveDisconnectWorkers totalCores vmProcs pLow := by
  unfold adaptiveDisconnectWorkers
  dsimp only
  by_cases hHi2 : pHigh ≥ 2
  · simp only [hHi2, ↓reduceIte]
    by_cases hLo2 : pLow ≥ 2
    · simp only [hLo2, ↓reduceIte]; exact Nat.le_refl _
    · simp only [hLo2, ↓reduceIte]
      split <;> exact Nat.le_min.mpr ⟨Nat.le_max_left _ _, Nat.le_max_left _ _⟩
  · have hLoNot2 : ¬ pLow ≥ 2 := by omega
    simp only [hHi2, hLoNot2, ↓reduceIte]
    by_cases hHi1 : pHigh = 1
    · simp only [hHi1, ↓reduceIte]
      by_cases hLo1 : pLow = 1
      · simp only [hLo1, ↓reduceIte]; exact Nat.le_refl _
      · simp only [hLo1, ↓reduceIte]
        apply Nat.le_min.mpr
        constructor
        · exact Nat.min_le_left _ _
        · refine Nat.le_trans (Nat.min_le_right _ _) ?_
          apply Nat.max_le.mpr
          constructor
          · exact Nat.le_max_left _ _
          · refine Nat.le_trans ?_ (Nat.le_max_right _ _)
            apply Nat.le_min.mpr
            constructor
            · exact Nat.le_trans (Nat.min_le_left _ _) (by omega)
            · exact Nat.le_trans (Nat.min_le_right _ _) (by omega)
    · have hLoNot1 : pLow ≠ 1 := by omega
      simp only [hHi1, hLoNot1, ↓reduceIte]
      exact Nat.le_refl _

end Kontinuum.NativeActorTransportWireDirectReplyProtocol
