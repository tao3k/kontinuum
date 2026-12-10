/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Runtime.Concurrency
  Feature:   NativeActorRaceQuorumStreamProtocol

  Unbounded Universal Safety Proofs for Native Gerbil-SMP Zero-Condvar Race,
  CALM Quorum, Micro-Stream Broker & DirectReplyPeer Callback Dispatch
  (`runtime/concurrency/race-coordinator.ss`, `runtime/concurrency/micro-stream.ss`,
  `server/actor-protocol/cluster-router.ss`), mechanized on `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL protocol tiers,
      ALL arbitrary-length hot-slot mutation traces, ALL arbitrary-length
      three-state lock-free micro-stream broker wake-slot traces (exact item
      conservation, sticky wake-pending soundness, monotonic sleeper generations),
      ALL arbitrary shard counts for exact-once DirectReplyPeer settlement and
      lock-free race winner linearizability, and ALL arbitrary issuer sets for
      CALM monotone vs. non-monotone quorum barrier closure.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      interleavings (Dekker SeqCst micro-steps between producers, explicit waker,
      and consumer; concurrent claim/payload/winner/done races; and adversarial
      duplicate DirectReplyPeer reply storms).
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorRaceQuorumStreamProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Native Concurrency Protocol C3 Precedence & SlotSpec -/

def nativeRaceQuorumStreamHierarchy : List (String × List String) :=
  [ ("base-native-actor-concurrency",   [])
  , ("inline-atomic-race-quorum",       ["base-native-actor-concurrency"])
  , ("completion-slot-broker-wake",     ["inline-atomic-race-quorum"])
  , ("direct-reply-callback-dispatch",  ["completion-slot-broker-wake"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeRaceQuorumStreamHierarchy "direct-reply-callback-dispatch").toOption ==
  some [ "direct-reply-callback-dispatch"
       , "completion-slot-broker-wake"
       , "inline-atomic-race-quorum"
       , "base-native-actor-concurrency" ]

def optRaceQuorumMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeRaceQuorumStreamProtocol
    (directOpt brokerOpt arbiterOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optRaceQuorumMethod directOpt)
    (Method.compose (optRaceQuorumMethod brokerOpt)
      (Method.compose (optRaceQuorumMethod arbiterOpt) baseSpec.toMethod))

theorem directReplyDispatchWins
    (v : α)
    (brokerOpt arbiterOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeRaceQuorumStreamProtocol (some (.constant v)) brokerOpt arbiterOpt baseSpec self fallback = v :=
  rfl

theorem completionBrokerWinsOverArbiter
    (v : α)
    (arbiterOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeRaceQuorumStreamProtocol none (some (.constant v)) arbiterOpt baseSpec self fallback = v :=
  rfl

theorem inlineArbiterWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeRaceQuorumStreamProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive RaceQuorumStreamSlot where
  | runtimeCondvarBudget
  | actorProtocolCondvarBudget
  | rawMutexBudget
  | raceFenceShards
  | brokerWakeSlotState
  | raceClaimSlot
  | raceDoneSlot
  | quorumReadySlot
  deriving DecidableEq, Repr

def RaceQuorumStreamSlot.isCold : RaceQuorumStreamSlot → Bool
  | .runtimeCondvarBudget       => true
  | .actorProtocolCondvarBudget => true
  | .rawMutexBudget             => true
  | .raceFenceShards            => true
  | .brokerWakeSlotState        => false
  | .raceClaimSlot              => false
  | .raceDoneSlot               => false
  | .quorumReadySlot            => false

abbrev RqsVal   := fun (_ : RaceQuorumStreamSlot) => Nat
abbrev RqsState := State RaceQuorumStreamSlot RqsVal
abbrev RqsPatch := Patch RaceQuorumStreamSlot RqsVal

private def posNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≥ 1), display := toString }

private def zeroNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def anyNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def raceQuorumStreamRecordDesc : RecordDescription RaceQuorumStreamSlot RqsVal :=
  { name := "KontinuumNativeActorRaceQuorumStream"
    keys :=
      [ .runtimeCondvarBudget, .actorProtocolCondvarBudget, .rawMutexBudget, .raceFenceShards
      , .brokerWakeSlotState, .raceClaimSlot, .raceDoneSlot, .quorumReadySlot ]
    label := fun
      | .runtimeCondvarBudget       => "runtime-condvar-budget"
      | .actorProtocolCondvarBudget => "actor-protocol-condvar-budget"
      | .rawMutexBudget             => "raw-mutex-budget"
      | .raceFenceShards            => "race-fence-shards"
      | .brokerWakeSlotState        => "broker-wake-slot-state"
      | .raceClaimSlot              => "race-claim-slot"
      | .raceDoneSlot               => "race-done-slot"
      | .quorumReadySlot            => "quorum-ready-slot"
    field := fun
      | .runtimeCondvarBudget       => zeroNatDesc "runtime-condvar-budget-zero"
      | .actorProtocolCondvarBudget => zeroNatDesc "actor-protocol-condvar-budget-zero"
      | .rawMutexBudget             => zeroNatDesc "raw-mutex-budget-zero"
      | .raceFenceShards            => posNatDesc  "race-fence-shards-pos"
      | .brokerWakeSlotState        => anyNatDesc  "broker-wake-slot-nat"
      | .raceClaimSlot              => anyNatDesc  "race-claim-slot-nat"
      | .raceDoneSlot               => anyNatDesc  "race-done-slot-nat"
      | .quorumReadySlot            => anyNatDesc  "quorum-ready-slot-nat" }

theorem hotBrokerWakeUpdatePreservesColdSlots
    (rec : Record RaceQuorumStreamSlot RqsVal)
    (nextWakeState : Nat)
    (hAcc : raceQuorumStreamRecordDesc.accepts rec = true)
    (other : RaceQuorumStreamSlot)
    (hNe : other ≠ .brokerWakeSlotState) :
    (raceQuorumStreamRecordDesc.set rec .brokerWakeSlotState nextWakeState).map
        raceQuorumStreamRecordDesc.accepts = .ok true ∧
    (raceQuorumStreamRecordDesc.set rec .brokerWakeSlotState nextWakeState).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : raceQuorumStreamRecordDesc.keys.any
      (fun candidate => decide (candidate = RaceQuorumStreamSlot.brokerWakeSlotState)) = true := by
    decide
  have hField : (raceQuorumStreamRecordDesc.field .brokerWakeSlotState).accepts nextWakeState = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      raceQuorumStreamRecordDesc rec .brokerWakeSlotState nextWakeState hAcc hDecl hField,
    RecordDescription.set_lookup_other
      raceQuorumStreamRecordDesc rec .brokerWakeSlotState other nextWakeState hNe hDecl hField
  ⟩

def RqsPatch.noop : RqsPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldRqsPatches (ps : List RqsPatch) : RqsPatch :=
  ps.foldl Patch.then RqsPatch.noop

def HotRqsPatch (p : RqsPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotRqsPatch
    (acc : RqsPatch) (ps : List RqsPatch)
    (hAcc : HotRqsPatch acc)
    (hAll : ∀ p ∈ ps, HotRqsPatch p) :
    HotRqsPatch (ps.foldl Patch.then acc) := by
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

theorem unboundedHotRqsPatchesPreserveColdSlots
    (ps : List RqsPatch)
    (hHot : ∀ p ∈ ps, HotRqsPatch p)
    (st : RqsState)
    (slot : RaceQuorumStreamSlot)
    (hCold : slot.isCold = true) :
    (foldRqsPatches ps).apply st slot = st slot := by
  have hAllHot : HotRqsPatch (foldRqsPatches ps) :=
    foldlHotRqsPatch RqsPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldRqsPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblZeroCondvarRaceQuorumStreamContract : Obligation RaceQuorumStreamSlot RqsVal where
  dependencies := [.runtimeCondvarBudget, .actorProtocolCondvarBudget, .rawMutexBudget, .raceFenceShards]
  holds := fun st =>
    st .runtimeCondvarBudget = 0 ∧
    st .actorProtocolCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .raceFenceShards ≥ 1
  stable := by
    intro before after hAgree hHolds
    have hRt := hAgree .runtimeCondvarBudget (by simp)
    have hAp := hAgree .actorProtocolCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hSh := hAgree .raceFenceShards (by simp)
    rw [← hRt, ← hAp, ← hRm, ← hSh]
    exact hHolds

def hotRqsAtomicStepPatch
    (nextWake nextClaim nextDone nextQuorum : Nat) :
    RqsPatch where
  apply := fun st k => match k with
    | .brokerWakeSlotState => nextWake
    | .raceClaimSlot       => nextClaim
    | .raceDoneSlot        => nextDone
    | .quorumReadySlot     => nextQuorum
    | other                => st other
  touched := [.brokerWakeSlotState, .raceClaimSlot, .raceDoneSlot, .quorumReadySlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotRqsAtomicStepPreservesZeroCondvarObligation
    (st : RqsState)
    (nextWake nextClaim nextDone nextQuorum : Nat)
    (hHold : oblZeroCondvarRaceQuorumStreamContract.holds st) :
    oblZeroCondvarRaceQuorumStreamContract.holds
      ((hotRqsAtomicStepPatch nextWake nextClaim nextDone nextQuorum).apply st) := by
  apply oblZeroCondvarRaceQuorumStreamContract.stable st
    ((hotRqsAtomicStepPatch nextWake nextClaim nextDone nextQuorum).apply st)
  · intro k hk
    simp [oblZeroCondvarRaceQuorumStreamContract] at hk
    rcases hk with rfl | rfl | rfl | rfl <;> rfl
  · exact hHold

/-! ## Section C: SharedCellRefinement & ComponentPublication Permanence -/

theorem sharedDirectDispatchCellSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedDirectDispatchCellWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure RaceQuorumStreamCert where
  runtimeCondvarCount       : Nat
  actorProtocolCondvarCount : Nat
  rawMutexCount             : Nat
  raceFenceShardCount       : Nat
  deriving DecidableEq, Repr

def raceQuorumStreamCertAdmissible (c : RaceQuorumStreamCert) : Bool :=
  decide (c.runtimeCondvarCount = 0 ∧
          c.actorProtocolCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.raceFenceShardCount ≥ 1)

def publishRaceQuorumStreamOnce
    (currentHead : Option RaceQuorumStreamCert)
    (cand : RaceQuorumStreamCert) :
    Result (Option RaceQuorumStreamCert) :=
  installChecked (none : Option RaceQuorumStreamCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (raceQuorumStreamCertAdmissible cand)

theorem publishRaceQuorumStreamFailsClosed
    (currentHead : Option RaceQuorumStreamCert)
    (cand : RaceQuorumStreamCert)
    (hRej : raceQuorumStreamCertAdmissible cand = false) :
    publishRaceQuorumStreamOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishRaceQuorumStreamOnce, installChecked, install, hRej]

theorem publishRaceQuorumStreamPermanent
    (existing cand : RaceQuorumStreamCert) :
    publishRaceQuorumStreamOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishRaceQuorumStreamOnce, installChecked, install]

/-! ## Section D: Unbounded Lock-Free Three-State Micro-Stream Broker Soundness -/

inductive BrokerWakeSlot where
  | idle
  | wakePending
  | sleeping (gen : Nat)
  deriving DecidableEq, Repr

structure BrokerState where
  wakeSlot      : BrokerWakeSlot
  queued        : Nat
  submitted     : Nat
  drained       : Nat
  nextGen       : Nat
  wokenGen      : Nat
  explicitWakes : Nat
  submitWakes   : Nat
  wakesPosted   : Nat
  coalescedWake : Nat
  deriving Repr

def BrokerState.init : BrokerState :=
  { wakeSlot      := .idle
  , queued        := 0
  , submitted     := 0
  , drained       := 0
  , nextGen       := 1
  , wokenGen      := 0
  , explicitWakes := 0
  , submitWakes   := 0
  , wakesPosted   := 0
  , coalescedWake := 0 }

def BrokerInvariant (s : BrokerState) : Prop :=
  s.queued + s.drained = s.submitted ∧
  s.wokenGen < s.nextGen ∧
  (match s.wakeSlot with
   | .sleeping g => g < s.nextGen
   | _           => True) ∧
  (s.wakesPosted + s.coalescedWake + (if s.wakeSlot = .wakePending then 1 else 0)
    ≤ s.explicitWakes + s.submitWakes)

inductive BrokerAction where
  | submitRow
  | explicitWake
  | consumerInstallSleep
  | consumerConsumePending
  | consumerWakeAndClear
  | consumerDrain (k : Nat)
  deriving Repr

def stepBroker (s : BrokerState) (act : BrokerAction) : BrokerState :=
  match act with
  | .submitRow =>
    match s.wakeSlot with
    | .sleeping g =>
      { s with
        wakeSlot    := .idle
        queued      := s.queued + 1
        submitted   := s.submitted + 1
        wokenGen    := g
        submitWakes := s.submitWakes + 1
        wakesPosted := s.wakesPosted + 1 }
    | .idle =>
      { s with
        queued    := s.queued + 1
        submitted := s.submitted + 1 }
    | .wakePending =>
      { s with
        queued    := s.queued + 1
        submitted := s.submitted + 1 }
  | .explicitWake =>
    match s.wakeSlot with
    | .sleeping g =>
      { s with
        wakeSlot      := .idle
        wokenGen      := g
        explicitWakes := s.explicitWakes + 1
        wakesPosted   := s.wakesPosted + 1 }
    | .idle =>
      { s with
        wakeSlot      := .wakePending
        explicitWakes := s.explicitWakes + 1 }
    | .wakePending =>
      { s with
        explicitWakes := s.explicitWakes + 1
        coalescedWake := s.coalescedWake + 1 }
  | .consumerInstallSleep =>
    match s.wakeSlot with
    | .idle =>
      if s.queued = 0 then
        { s with
          wakeSlot := .sleeping s.nextGen
          nextGen  := s.nextGen + 1 }
      else s
    | _ => s
  | .consumerConsumePending =>
    match s.wakeSlot with
    | .wakePending =>
      { s with
        wakeSlot      := .idle
        coalescedWake := s.coalescedWake + 1 }
    | _ => s
  | .consumerWakeAndClear =>
    match s.wakeSlot with
    | .sleeping _ => { s with wakeSlot := .idle }
    | _           => s
  | .consumerDrain k =>
    let take := Nat.min k s.queued
    { s with
      queued  := s.queued - take
      drained := s.drained + take }

theorem brokerInitValid : BrokerInvariant BrokerState.init := by
  simp [BrokerInvariant, BrokerState.init]

theorem stepBrokerPreservesInvariant
    (s : BrokerState) (act : BrokerAction)
    (hInv : BrokerInvariant s) :
    BrokerInvariant (stepBroker s act) := by
  rcases hInv with ⟨hCons, hWoken, hSleep, hWakeBound⟩
  cases act with
  | submitRow =>
    cases hSlot : s.wakeSlot with
    | idle =>
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨by omega, hWoken, trivial, by rw [hSlot] at hWakeBound; simp at hWakeBound ⊢; omega⟩
    | wakePending =>
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨by omega, hWoken, trivial, by rw [hSlot] at hWakeBound; simp at hWakeBound ⊢; omega⟩
    | sleeping g =>
      rw [hSlot] at hSleep hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨by omega, hSleep, trivial, by simp at hWakeBound ⊢; omega⟩
  | explicitWake =>
    cases hSlot : s.wakeSlot with
    | idle =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simp at hWakeBound ⊢; omega⟩
    | wakePending =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simp at hWakeBound ⊢; omega⟩
    | sleeping g =>
      rw [hSlot] at hSleep hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hSleep, trivial, by simp at hWakeBound ⊢; omega⟩
  | consumerInstallSleep =>
    cases hSlot : s.wakeSlot with
    | idle =>
      by_cases hQ : s.queued = 0
      · rw [hSlot] at hWakeBound
        simp only [stepBroker, hSlot, hQ, ↓reduceIte, BrokerInvariant]
        refine ⟨by omega, by omega, by omega, by simp at hWakeBound ⊢; omega⟩
      · simp only [stepBroker, hSlot, hQ, ↓reduceIte, BrokerInvariant]
        rw [hSlot] at hWakeBound
        refine ⟨hCons, hWoken, trivial, by simpa [hSlot] using hWakeBound⟩
    | wakePending =>
      simp only [stepBroker, hSlot, BrokerInvariant]
      rw [hSlot] at hWakeBound
      refine ⟨hCons, hWoken, trivial, by simpa [hSlot] using hWakeBound⟩
    | sleeping g =>
      rw [hSlot] at hSleep hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, hSleep, by simpa [hSlot] using hWakeBound⟩
  | consumerConsumePending =>
    cases hSlot : s.wakeSlot with
    | wakePending =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simp at hWakeBound ⊢; omega⟩
    | idle =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simpa [hSlot] using hWakeBound⟩
    | sleeping g =>
      rw [hSlot] at hSleep hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, hSleep, by simpa [hSlot] using hWakeBound⟩
  | consumerWakeAndClear =>
    cases hSlot : s.wakeSlot with
    | sleeping g =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simp at hWakeBound ⊢; omega⟩
    | idle =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simpa [hSlot] using hWakeBound⟩
    | wakePending =>
      rw [hSlot] at hWakeBound
      simp only [stepBroker, hSlot, BrokerInvariant]
      refine ⟨hCons, hWoken, trivial, by simpa [hSlot] using hWakeBound⟩
  | consumerDrain k =>
    have hMin : Nat.min k s.queued ≤ s.queued := Nat.min_le_right k s.queued
    simp only [stepBroker, BrokerInvariant]
    refine ⟨by omega, hWoken, hSleep, hWakeBound⟩

theorem brokerTracePreservesInvariant
    (s : BrokerState) (trace : List BrokerAction)
    (hInv : BrokerInvariant s) :
    BrokerInvariant (trace.foldl stepBroker s) := by
  induction trace generalizing s with
  | nil => exact hInv
  | cons act rest ih =>
    exact ih (stepBroker s act) (stepBrokerPreservesInvariant s act hInv)

theorem explicitWakeNeverDropsIntoIdle
    (s : BrokerState) :
    let sNext := stepBroker s .explicitWake
    (s.wakeSlot = .idle → sNext.wakeSlot = .wakePending) ∧
    (∀ g, s.wakeSlot = .sleeping g → sNext.wakeSlot = .idle ∧ sNext.wokenGen = g) := by
  refine ⟨?_, ?_⟩
  · intro hIdle
    simp [stepBroker, hIdle]
  · intro g hSlp
    simp [stepBroker, hSlp]

/-! ## Section E: Unbounded DirectReplyPeer Exact-Once Settlement & Race Linearizability -/

structure RaceArbiterState where
  totalShards      : Nat
  raceEpoch        : Nat
  claimIdx         : Option Nat
  winnerIdx        : Option Nat
  winnerEpoch      : Option Nat
  payloadPublished : Bool
  winPosted        : Bool
  drainPosted      : Bool
  settledShards    : List Nat
  doneCount        : Nat
  winCount         : Nat
  staleRejects     : Nat
  deriving Repr

def RaceArbiterState.init (totalShards raceEpoch : Nat) : RaceArbiterState :=
  { totalShards      := totalShards
  , raceEpoch        := raceEpoch
  , claimIdx         := none
  , winnerIdx        := none
  , winnerEpoch      := none
  , payloadPublished := false
  , winPosted        := decide (totalShards = 0)
  , drainPosted      := decide (totalShards = 0)
  , settledShards    := []
  , doneCount        := 0
  , winCount         := 0
  , staleRejects     := 0 }

def RaceArbiterInvariant (s : RaceArbiterState) : Prop :=
  s.settledShards.Nodup ∧
  (∀ idx ∈ s.settledShards, idx < s.totalShards) ∧
  s.doneCount = s.settledShards.length ∧
  s.doneCount ≤ s.totalShards ∧
  s.winCount ≤ 1 ∧
  (s.winnerIdx.isSome →
    s.claimIdx = s.winnerIdx ∧
    s.payloadPublished = true ∧
    s.winPosted = true ∧
    s.winCount = 1 ∧
    ∃ ep, s.winnerEpoch = some ep ∧ ep ≥ s.raceEpoch) ∧
  (s.claimIdx = none → s.winCount = 0 ∧ s.winnerIdx = none)

inductive RaceArbiterAction where
  | propose (shardIdx epoch : Nat)
  | directReplySettle (shardIdx : Nat)
  deriving Repr

def stepRaceArbiter (s : RaceArbiterState) (act : RaceArbiterAction) : RaceArbiterState :=
  match act with
  | .propose shardIdx epoch =>
    if epoch < s.raceEpoch then
      { s with staleRejects := s.staleRejects + 1 }
    else
      match s.claimIdx with
      | none =>
        { s with
          claimIdx         := some shardIdx
          winnerIdx        := some shardIdx
          winnerEpoch      := some epoch
          payloadPublished := true
          winPosted        := true
          winCount         := s.winCount + 1 }
      | some _ => s
  | .directReplySettle shardIdx =>
    if _hBound : shardIdx < s.totalShards then
      if shardIdx ∈ s.settledShards then
        -- Duplicate DirectReplyPeer reply: exact-once bitmask rejects double count
        s
      else
        let nextSettled := shardIdx :: s.settledShards
        let nextDone := s.doneCount + 1
        let drainedNow := decide (nextDone ≥ s.totalShards)
        { s with
          settledShards := nextSettled
          doneCount     := nextDone
          winPosted     := s.winPosted || drainedNow
          drainPosted   := s.drainPosted || drainedNow }
    else s

theorem raceArbiterInitValid (totalShards raceEpoch : Nat) :
    RaceArbiterInvariant (RaceArbiterState.init totalShards raceEpoch) := by
  simp [RaceArbiterInvariant, RaceArbiterState.init]

private theorem nodup_length_le_range :
    ∀ (xs ys : List Nat),
      xs.Nodup → (∀ x ∈ xs, x ∈ ys) → xs.length ≤ ys.length := by
  intro xs
  induction xs with
  | nil => intro ys _ _; simp
  | cons a rest ih =>
    intro ys hNd hSub
    rcases List.nodup_cons.mp hNd with ⟨hNotIn, hNdRest⟩
    have hAIn : a ∈ ys := hSub a (List.mem_cons_self ..)
    have hRestSub : ∀ x ∈ rest, x ∈ ys.erase a := by
      intro x hX
      have hNe : x ≠ a := fun hEq => hNotIn (hEq ▸ hX)
      exact List.mem_erase_of_ne hNe |>.mpr (hSub x (List.mem_cons_of_mem a hX))
    have hIh := ih (ys.erase a) hNdRest hRestSub
    have hEraseLen : (ys.erase a).length + 1 = ys.length := by
      have hPos : 0 < ys.length := List.length_pos_of_mem hAIn
      have hLen := List.length_erase_of_mem hAIn
      omega
    simp only [List.length_cons]
    omega

private theorem nodup_length_le_bound
    (xs : List Nat) (n : Nat)
    (hNd : xs.Nodup) (hLt : ∀ x ∈ xs, x < n) : xs.length ≤ n := by
  have hSub : ∀ x ∈ xs, x ∈ List.range n := fun x hMem => List.mem_range.mpr (hLt x hMem)
  have hLe := nodup_length_le_range xs (List.range n) hNd hSub
  simpa [List.length_range] using hLe

theorem stepRaceArbiterPreservesInvariant
    (s : RaceArbiterState) (act : RaceArbiterAction)
    (hInv : RaceArbiterInvariant s) :
    RaceArbiterInvariant (stepRaceArbiter s act) := by
  rcases hInv with ⟨hNd, hLt, hLen, hLe, hWinLe, hWinSound, hNone⟩
  cases act with
  | propose shardIdx epoch =>
    by_cases hStale : epoch < s.raceEpoch
    · simp only [stepRaceArbiter, hStale, ↓reduceIte, RaceArbiterInvariant]
      exact ⟨hNd, hLt, hLen, hLe, hWinLe, hWinSound, hNone⟩
    · cases hClaim : s.claimIdx with
      | none =>
        have hWZero : s.winCount = 0 := (hNone hClaim).1
        simp only [stepRaceArbiter, hStale, ↓reduceIte, hClaim, RaceArbiterInvariant]
        refine ⟨hNd, hLt, hLen, hLe, by omega, ?_, ?_⟩
        · intro _
          exact ⟨trivial, trivial, trivial, by omega, ⟨epoch, rfl, by omega⟩⟩
        · intro hContr
          cases hContr
      | some c =>
        simp only [stepRaceArbiter, hStale, ↓reduceIte, hClaim, RaceArbiterInvariant]
        exact ⟨hNd, hLt, hLen, hLe, hWinLe,
               by simp [hClaim] at hWinSound ⊢; exact hWinSound,
               by simp [hClaim] at hNone ⊢⟩
  | directReplySettle shardIdx =>
    by_cases hBound : shardIdx < s.totalShards
    · by_cases hDup : shardIdx ∈ s.settledShards
      · simp only [stepRaceArbiter, hBound, ↓reduceDIte, hDup, ↓reduceIte, RaceArbiterInvariant]
        exact ⟨hNd, hLt, hLen, hLe, hWinLe, hWinSound, hNone⟩
      · have hNdNext : (shardIdx :: s.settledShards).Nodup := List.nodup_cons.mpr ⟨hDup, hNd⟩
        have hLtNext : ∀ x ∈ shardIdx :: s.settledShards, x < s.totalShards := by
          intro x hMem
          rcases List.mem_cons.mp hMem with rfl | hOld
          · exact hBound
          · exact hLt x hOld
        have hLenBound : (shardIdx :: s.settledShards).length ≤ s.totalShards :=
          nodup_length_le_bound (shardIdx :: s.settledShards) s.totalShards hNdNext hLtNext
        simp only [stepRaceArbiter, hBound, ↓reduceDIte, hDup, ↓reduceIte, RaceArbiterInvariant]
        refine ⟨hNdNext, hLtNext, by simp [hLen], by simp only [List.length_cons] at hLenBound; omega,
                hWinLe, ?_, hNone⟩
        intro hSome
        rcases hWinSound hSome with ⟨hC, hP, hWp, hWc, hEp⟩
        exact ⟨hC, hP, by simp [hWp], hWc, hEp⟩
    · simp only [stepRaceArbiter, hBound, ↓reduceDIte, RaceArbiterInvariant]
      exact ⟨hNd, hLt, hLen, hLe, hWinLe, hWinSound, hNone⟩

theorem raceArbiterTracePreservesInvariant
    (s : RaceArbiterState) (trace : List RaceArbiterAction)
    (hInv : RaceArbiterInvariant s) :
    RaceArbiterInvariant (trace.foldl stepRaceArbiter s) := by
  induction trace generalizing s with
  | nil => exact hInv
  | cons act rest ih =>
    exact ih (stepRaceArbiter s act) (stepRaceArbiterPreservesInvariant s act hInv)

/-! ## Section F: Unbounded CALM Monotone vs. Non-Monotone Quorum Barrier Soundness -/

structure CalmQuorumState where
  requiredK   : Nat
  totalN      : Nat
  monotone    : Bool
  okIssuers   : List Nat
  errIssuers  : List Nat
  dupReplays  : Nat
  readyPosted : Bool
  deriving Repr

def CalmQuorumState.init (requiredK totalN : Nat) (monotone : Bool) : CalmQuorumState :=
  let initReady :=
    if monotone then decide (requiredK = 0 ∨ totalN = 0 ∨ totalN < requiredK)
    else decide (totalN = 0)
  { requiredK   := requiredK
  , totalN      := totalN
  , monotone    := monotone
  , okIssuers   := []
  , errIssuers  := []
  , dupReplays  := 0
  , readyPosted := initReady }

def calmReadyPredicate (monotone : Bool) (requiredK okCount errCount totalN : Nat) : Bool :=
  let settled := okCount + errCount
  if monotone then
    decide (okCount ≥ requiredK ∨ settled ≥ totalN ∨ okCount + (totalN - settled) < requiredK)
  else
    decide (settled ≥ totalN)

def CalmQuorumInvariant (s : CalmQuorumState) : Prop :=
  s.okIssuers.Nodup ∧
  s.errIssuers.Nodup ∧
  (∀ id, id ∈ s.okIssuers → id ∉ s.errIssuers) ∧
  (s.monotone = false → s.readyPosted = true →
    s.okIssuers.length + s.errIssuers.length ≥ s.totalN) ∧
  (s.monotone = true → s.readyPosted = true →
    s.okIssuers.length ≥ s.requiredK ∨
    s.okIssuers.length + s.errIssuers.length ≥ s.totalN ∨
    s.okIssuers.length + (s.totalN - (s.okIssuers.length + s.errIssuers.length)) < s.requiredK)

inductive CalmAction where
  | submitOk (issuer : Nat)
  | recordErr (issuer : Nat)
  deriving Repr

def stepCalmQuorum (s : CalmQuorumState) (act : CalmAction) : CalmQuorumState :=
  match act with
  | .submitOk issuer =>
    if issuer ∈ s.okIssuers ∨ issuer ∈ s.errIssuers then
      { s with dupReplays := s.dupReplays + 1 }
    else
      let nextOk := issuer :: s.okIssuers
      let rNow := calmReadyPredicate s.monotone s.requiredK nextOk.length s.errIssuers.length s.totalN
      { s with
        okIssuers   := nextOk
        readyPosted := s.readyPosted || rNow }
  | .recordErr issuer =>
    if issuer ∈ s.okIssuers ∨ issuer ∈ s.errIssuers then
      s
    else
      let nextErr := issuer :: s.errIssuers
      let rNow := calmReadyPredicate s.monotone s.requiredK s.okIssuers.length nextErr.length s.totalN
      { s with
        errIssuers  := nextErr
        readyPosted := s.readyPosted || rNow }

theorem calmInitValid (requiredK totalN : Nat) (monotone : Bool) :
    CalmQuorumInvariant (CalmQuorumState.init requiredK totalN monotone) := by
  cases monotone with
  | false =>
    simp [CalmQuorumInvariant, CalmQuorumState.init]
  | true =>
    simp only [CalmQuorumInvariant, CalmQuorumState.init, List.nodup_nil, List.not_mem_nil,
               false_implies, implies_true, List.length_nil, Nat.add_zero, Nat.sub_zero,
               true_and, Bool.true_eq_false, ↓reduceIte, decide_eq_true_eq]
    intro _ hR
    rcases hR with hK | hN | hLt
    · left; omega
    · right; left; omega
    · right; right; omega

theorem stepCalmPreservesInvariant
    (s : CalmQuorumState) (act : CalmAction)
    (hInv : CalmQuorumInvariant s) :
    CalmQuorumInvariant (stepCalmQuorum s act) := by
  rcases hInv with ⟨hNdOk, hNdErr, hDisj, hNonMono, hMono⟩
  cases act with
  | submitOk issuer =>
    by_cases hSeen : issuer ∈ s.okIssuers ∨ issuer ∈ s.errIssuers
    · simp only [stepCalmQuorum, hSeen, ↓reduceIte, CalmQuorumInvariant]
      exact ⟨hNdOk, hNdErr, hDisj, hNonMono, hMono⟩
    · have hNotOk : issuer ∉ s.okIssuers := fun h => hSeen (Or.inl h)
      have hNotErr : issuer ∉ s.errIssuers := fun h => hSeen (Or.inr h)
      simp only [stepCalmQuorum, hSeen, ↓reduceIte, CalmQuorumInvariant]
      refine ⟨List.nodup_cons.mpr ⟨hNotOk, hNdOk⟩, hNdErr, ?_, ?_, ?_⟩
      · intro id hMem
        rcases List.mem_cons.mp hMem with rfl | hOld
        · exact hNotErr
        · exact hDisj id hOld
      · intro hNm hRd
        simp only [Bool.or_eq_true] at hRd
        rcases hRd with hPrev | hNow
        · have hP := hNonMono hNm hPrev
          simp only [List.length_cons]; omega
        · simp only [calmReadyPredicate, hNm, Bool.false_eq_true, ↓reduceIte, decide_eq_true_eq] at hNow
          exact hNow
      · intro hM hRd
        simp only [Bool.or_eq_true] at hRd
        rcases hRd with hPrev | hNow
        · rcases hMono hM hPrev with hK | hS | hImp
          · left; simp only [List.length_cons]; omega
          · right; left; simp only [List.length_cons]; omega
          · by_cases hClosed : s.okIssuers.length + s.errIssuers.length ≥ s.totalN
            · right; left; simp only [List.length_cons]; omega
            · right; right; simp only [List.length_cons]; omega
        · simp only [calmReadyPredicate, hM, ↓reduceIte, decide_eq_true_eq] at hNow
          exact hNow
  | recordErr issuer =>
    by_cases hSeen : issuer ∈ s.okIssuers ∨ issuer ∈ s.errIssuers
    · simp only [stepCalmQuorum, hSeen, ↓reduceIte, CalmQuorumInvariant]
      exact ⟨hNdOk, hNdErr, hDisj, hNonMono, hMono⟩
    · have hNotOk : issuer ∉ s.okIssuers := fun h => hSeen (Or.inl h)
      have hNotErr : issuer ∉ s.errIssuers := fun h => hSeen (Or.inr h)
      simp only [stepCalmQuorum, hSeen, ↓reduceIte, CalmQuorumInvariant]
      refine ⟨hNdOk, List.nodup_cons.mpr ⟨hNotErr, hNdErr⟩, ?_, ?_, ?_⟩
      · intro id hMem hInErr
        rcases List.mem_cons.mp hInErr with rfl | hOld
        · exact hNotOk hMem
        · exact hDisj id hMem hOld
      · intro hNm hRd
        simp only [Bool.or_eq_true] at hRd
        rcases hRd with hPrev | hNow
        · have hP := hNonMono hNm hPrev
          simp only [List.length_cons]; omega
        · simp only [calmReadyPredicate, hNm, Bool.false_eq_true, ↓reduceIte, decide_eq_true_eq] at hNow
          exact hNow
      · intro hM hRd
        simp only [Bool.or_eq_true] at hRd
        rcases hRd with hPrev | hNow
        · rcases hMono hM hPrev with hK | hS | hImp
          · left; exact hK
          · right; left; simp only [List.length_cons]; omega
          · right; right; simp only [List.length_cons]; omega
        · simp only [calmReadyPredicate, hM, ↓reduceIte, decide_eq_true_eq] at hNow
          exact hNow

theorem calmTracePreservesInvariant
    (s : CalmQuorumState) (trace : List CalmAction)
    (hInv : CalmQuorumInvariant s) :
    CalmQuorumInvariant (trace.foldl stepCalmQuorum s) := by
  induction trace generalizing s with
  | nil => exact hInv
  | cons act rest ih =>
    exact ih (stepCalmQuorum s act) (stepCalmPreservesInvariant s act hInv)

end Kontinuum.NativeActorRaceQuorumStreamProtocol
