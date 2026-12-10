/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorProtocol
  Feature:   NativeActorZeroAllocProtocol

  Unbounded Universal Safety Proofs for Native Gerbil-SMP Zero-Allocation
  Inline-Atomic `:std/actor` & Delimited-Control Capability Protocol,
  mechanized directly on `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL protocol tiers,
      ALL arbitrary-length hot-slot mutation traces, ALL inline bitmask
      release-before-reply transition traces, and ALL arbitrary-length
      selective mailbox coalescing partitions.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      interleavings (pipelined async completion races, timeout-abandon ABA
      generation rejection, retiring-shard forwarding, and multi-tenant
      selective mailbox interleavings).
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorZeroAllocProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Native Actor Protocol Precedence & SlotSpec -/

def nativeActorProtocolHierarchy : List (String × List String) :=
  [ ("base-native-actor-protocol",        [])
  , ("pipelined-direct-reply-batch",      ["base-native-actor-protocol"])
  , ("shard-persistent-tail-capability",  ["pipelined-direct-reply-batch"])
  , ("inline-atomic-call-msg",            ["shard-persistent-tail-capability"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeActorProtocolHierarchy "inline-atomic-call-msg").toOption ==
  some [ "inline-atomic-call-msg"
       , "shard-persistent-tail-capability"
       , "pipelined-direct-reply-batch"
       , "base-native-actor-protocol" ]

def optNativeActorMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeNativeActorProtocol
    (inlineOpt capOpt batchOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optNativeActorMethod inlineOpt)
    (Method.compose (optNativeActorMethod capOpt)
      (Method.compose (optNativeActorMethod batchOpt) baseSpec.toMethod))

theorem inlineAtomicLayerWins
    (v : α)
    (capOpt batchOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeNativeActorProtocol (some (.constant v)) capOpt batchOpt baseSpec self fallback = v :=
  rfl

theorem tailCapabilityLayerWinsOverBatch
    (v : α)
    (batchOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeNativeActorProtocol none (some (.constant v)) batchOpt baseSpec self fallback = v :=
  rfl

theorem pipelinedBatchLayerWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeNativeActorProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive NativeActorSlot where
  | protocolVersion
  | maxShards
  | coalesceCap
  | rawMutexBudget
  | shardDepth
  | poolInflight
  | callStateBits
  | shardBudget
  deriving DecidableEq, Repr

def NativeActorSlot.isCold : NativeActorSlot → Bool
  | .protocolVersion => true
  | .maxShards       => true
  | .coalesceCap     => true
  | .rawMutexBudget  => true
  | _                => false

abbrev NativeActorVal : NativeActorSlot → Type
  | _ => Nat

abbrev NativeActorState := LeanPoo.Proof.State NativeActorSlot NativeActorVal
abbrev NativeActorPatch := LeanPoo.Proof.Patch NativeActorSlot NativeActorVal

def posSlotDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n ≥ 1)
    display := toString }

def zeroSlotDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n = 0)
    display := toString }

def anyNatSlotDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun _ => true
    display := toString }

def nativeActorRecordDesc : RecordDescription NativeActorSlot NativeActorVal :=
  { name := "KontinuumNativeActorZeroAllocSupervisor"
    keys :=
      [ .protocolVersion
      , .maxShards
      , .coalesceCap
      , .rawMutexBudget
      , .shardDepth
      , .poolInflight
      , .callStateBits
      , .shardBudget ]
    label := fun
      | .protocolVersion => "protocol-version"
      | .maxShards       => "max-shards"
      | .coalesceCap     => "coalesce-cap"
      | .rawMutexBudget  => "raw-mutex-budget"
      | .shardDepth      => "shard-depth"
      | .poolInflight    => "pool-inflight"
      | .callStateBits   => "call-state-bits"
      | .shardBudget     => "shard-budget"
    field := fun
      | .protocolVersion => posSlotDescriptor "protocol-version-pos"
      | .maxShards       => posSlotDescriptor "max-shards-pos"
      | .coalesceCap     => posSlotDescriptor "coalesce-cap-pos"
      | .rawMutexBudget  => zeroSlotDescriptor "raw-mutex-zero"
      | .shardDepth      => anyNatSlotDescriptor "shard-depth-nat"
      | .poolInflight    => anyNatSlotDescriptor "pool-inflight-nat"
      | .callStateBits   => anyNatSlotDescriptor "call-state-bits-nat"
      | .shardBudget     => anyNatSlotDescriptor "shard-budget-nat" }

theorem hotDepthUpdatePreservesColdSlots
    (rec : Record NativeActorSlot NativeActorVal)
    (nextDepth : Nat)
    (hAcc : nativeActorRecordDesc.accepts rec = true)
    (other : NativeActorSlot)
    (hNe : other ≠ .shardDepth) :
    (nativeActorRecordDesc.set rec .shardDepth nextDepth).map
        nativeActorRecordDesc.accepts = .ok true ∧
    (nativeActorRecordDesc.set rec .shardDepth nextDepth).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : nativeActorRecordDesc.keys.any
      (fun candidate => decide (candidate = NativeActorSlot.shardDepth)) = true := by
    decide
  have hField : (nativeActorRecordDesc.field .shardDepth).accepts nextDepth = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      nativeActorRecordDesc rec .shardDepth nextDepth hAcc hDecl hField,
    RecordDescription.set_lookup_other
      nativeActorRecordDesc rec .shardDepth other nextDepth hNe hDecl hField
  ⟩

def NativeActorPatch.noop : NativeActorPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldNativeActorPatches (ps : List NativeActorPatch) : NativeActorPatch :=
  ps.foldl Patch.then NativeActorPatch.noop

def HotNativeActorPatch (p : NativeActorPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotNativeActorPatch
    (acc : NativeActorPatch) (ps : List NativeActorPatch)
    (hAcc : HotNativeActorPatch acc)
    (hAll : ∀ p ∈ ps, HotNativeActorPatch p) :
    HotNativeActorPatch (ps.foldl Patch.then acc) := by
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

theorem unboundedHotNativePatchesPreserveColdSlots
    (ps : List NativeActorPatch)
    (hHot : ∀ p ∈ ps, HotNativeActorPatch p)
    (st : NativeActorState)
    (slot : NativeActorSlot)
    (hCold : slot.isCold = true) :
    (foldNativeActorPatches ps).apply st slot = st slot := by
  have hAllHot : HotNativeActorPatch (foldNativeActorPatches ps) :=
    foldlHotNativeActorPatch NativeActorPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldNativeActorPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblColdNativeActorContract : Obligation NativeActorSlot NativeActorVal where
  dependencies := [.protocolVersion, .maxShards, .coalesceCap, .rawMutexBudget]
  holds := fun st =>
    st .protocolVersion ≥ 1 ∧
    st .maxShards ≥ 1 ∧
    st .coalesceCap ≥ 1 ∧
    st .rawMutexBudget = 0
  stable := by
    intro before after hAgree hHolds
    have hP := hAgree .protocolVersion (by simp)
    have hM := hAgree .maxShards (by simp)
    have hC := hAgree .coalesceCap (by simp)
    have hR := hAgree .rawMutexBudget (by simp)
    rw [← hP, ← hM, ← hC, ← hR]
    exact hHolds

def hotInlineAtomicStepPatch
    (nextDepth nextInflight nextBits nextBudget : Nat) :
    NativeActorPatch where
  apply := fun st k => match k with
    | .shardDepth    => nextDepth
    | .poolInflight  => nextInflight
    | .callStateBits => nextBits
    | .shardBudget   => nextBudget
    | other          => st other
  touched := [.shardDepth, .poolInflight, .callStateBits, .shardBudget]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotInlineAtomicStepPreservesColdObligation
    (st : NativeActorState)
    (nextDepth nextInflight nextBits nextBudget : Nat)
    (hHold : oblColdNativeActorContract.holds st) :
    oblColdNativeActorContract.holds
      ((hotInlineAtomicStepPatch nextDepth nextInflight nextBits nextBudget).apply st) := by
  apply oblColdNativeActorContract.stable st
    ((hotInlineAtomicStepPatch nextDepth nextInflight nextBits nextBudget).apply st)
  · intro k hk
    simp [oblColdNativeActorContract] at hk
    rcases hk with rfl | rfl | rfl | rfl <;> rfl
  · exact hHold

/-! ## Section C: SharedCellRefinement & ComponentPublication Permanence -/

theorem shardCapabilityFrameSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem shardCapabilityFrameWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure NativeActorProtocolCert where
  protocolVersion : Nat
  maxShards       : Nat
  coalesceCap     : Nat
  rawMutexCount   : Nat
  deriving DecidableEq, Repr

def nativeActorCertAdmissible (c : NativeActorProtocolCert) : Bool :=
  decide (c.protocolVersion ≥ 1 ∧ c.maxShards ≥ 1 ∧ c.coalesceCap ≥ 1 ∧ c.rawMutexCount = 0)

def publishNativeActorProtocolOnce
    (currentHead : Option NativeActorProtocolCert)
    (cand : NativeActorProtocolCert) :
    Result (Option NativeActorProtocolCert) :=
  installChecked (none : Option NativeActorProtocolCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (nativeActorCertAdmissible cand)

theorem publishNativeActorProtocolFailsClosed
    (currentHead : Option NativeActorProtocolCert)
    (cand : NativeActorProtocolCert)
    (hRej : nativeActorCertAdmissible cand = false) :
    publishNativeActorProtocolOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishNativeActorProtocolOnce, installChecked, install, hRej]

theorem publishNativeActorProtocolPermanent
    (existing cand : NativeActorProtocolCert) :
    publishNativeActorProtocolOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishNativeActorProtocolOnce, installChecked, install]

/-! ## Section D: Unbounded Inline Bitmask State-Machine & Release-Before-Reply Linearizability -/

structure InlineCallBits where
  creditReleased : Bool
  replyPublished : Bool
  releasedCount  : Nat
  repliedCount   : Nat
  deriving DecidableEq, Repr

def initInlineCallBits : InlineCallBits :=
  { creditReleased := false
  , replyPublished := false
  , releasedCount  := 0
  , repliedCount   := 0 }

inductive InlineBitOp : Type where
  | releaseCredit
  | releaseAndReply
  deriving DecidableEq, Repr

def stepReleaseCredit (s : InlineCallBits) : InlineCallBits :=
  if s.creditReleased then s
  else { s with creditReleased := true, releasedCount := s.releasedCount + 1 }

def stepPublishReply (s : InlineCallBits) : InlineCallBits :=
  if s.replyPublished then s
  else { s with replyPublished := true, repliedCount := s.repliedCount + 1 }

def stepInlineBitOp (s : InlineCallBits) : InlineBitOp → InlineCallBits
  | .releaseCredit   => stepReleaseCredit s
  | .releaseAndReply => stepPublishReply (stepReleaseCredit s)

def runInlineBitTrace (s : InlineCallBits) : List InlineBitOp → InlineCallBits
  | []        => s
  | op :: ops => runInlineBitTrace (stepInlineBitOp s op) ops

def InlineBitsInvariant (s : InlineCallBits) : Prop :=
  (s.releasedCount = if s.creditReleased then 1 else 0) ∧
  (s.repliedCount  = if s.replyPublished then 1 else 0) ∧
  (s.replyPublished = true → s.creditReleased = true)

theorem initInlineBitsInvariant : InlineBitsInvariant initInlineCallBits := by
  simp [InlineBitsInvariant, initInlineCallBits]

theorem stepInlineBitOpPreservesInvariant
    (s : InlineCallBits) (op : InlineBitOp) (h : InlineBitsInvariant s) :
    InlineBitsInvariant (stepInlineBitOp s op) := by
  rcases h with ⟨hrel, hrep, hlin⟩
  cases op with
  | releaseCredit =>
      unfold stepInlineBitOp stepReleaseCredit
      cases hc : s.creditReleased <;> simp [InlineBitsInvariant, hc, hrel, hrep]
  | releaseAndReply =>
      unfold stepInlineBitOp stepPublishReply stepReleaseCredit
      cases hc : s.creditReleased <;> cases hr : s.replyPublished <;>
        simp [InlineBitsInvariant, hc, hr, hrel, hrep]

theorem inlineBitsReleaseBeforeReplyUnbounded
    (ops : List InlineBitOp) :
    let final := runInlineBitTrace initInlineCallBits ops
    final.releasedCount ≤ 1 ∧
    final.repliedCount ≤ 1 ∧
    (final.replyPublished = true → final.creditReleased = true) := by
  have hinv : InlineBitsInvariant (runInlineBitTrace initInlineCallBits ops) := by
    suffices ∀ (s : InlineCallBits), InlineBitsInvariant s →
        InlineBitsInvariant (runInlineBitTrace s ops) from
      this initInlineCallBits initInlineBitsInvariant
    induction ops with
    | nil =>
        intro s hs
        exact hs
    | cons op rest ih =>
        intro s hs
        exact ih (stepInlineBitOp s op) (stepInlineBitOpPreservesInvariant s op hs)
  rcases hinv with ⟨hrel, hrep, hlin⟩
  refine ⟨?_, ?_, hlin⟩
  · cases h : (runInlineBitTrace initInlineCallBits ops).creditReleased <;> simp [h] at hrel <;> omega
  · cases h : (runInlineBitTrace initInlineCallBits ops).replyPublished <;> simp [h] at hrep <;> omega

/-! ## Section E: Unbounded Selective Mailbox Coalescing Bijection & Order Preservation -/

def selectiveCoalesceSplit {α : Type} (compat : α → Bool) (cap : Nat) :
    List α → List α × List α
  | [] => ([], [])
  | x :: xs =>
    match cap with
    | 0 => ([], x :: xs)
    | k + 1 =>
      if compat x then
        let (batch, kept) := selectiveCoalesceSplit compat k xs
        (x :: batch, kept)
      else
        let (batch, kept) := selectiveCoalesceSplit compat (k + 1) xs
        (batch, x :: kept)

theorem selectiveCoalesceLengthConservation
    {α : Type} (compat : α → Bool) (cap : Nat) (xs : List α) :
    let (batch, kept) := selectiveCoalesceSplit compat cap xs
    batch.length + kept.length = xs.length := by
  induction xs generalizing cap with
  | nil => simp [selectiveCoalesceSplit]
  | cons x rest ih =>
    cases cap with
    | zero => simp [selectiveCoalesceSplit]
    | succ k =>
      unfold selectiveCoalesceSplit
      cases h : compat x
      · simp
        have ih' := ih (k + 1)
        rcases hsp : selectiveCoalesceSplit compat (k + 1) rest with ⟨b, kp⟩
        simp [hsp] at ih' ⊢
        omega
      · simp
        have ih' := ih k
        rcases hsp : selectiveCoalesceSplit compat k rest with ⟨b, kp⟩
        simp [hsp] at ih' ⊢
        omega

theorem selectiveCoalesceBatchPureAndBounded
    {α : Type} (compat : α → Bool) (cap : Nat) (xs : List α) :
    let (batch, _) := selectiveCoalesceSplit compat cap xs
    batch.length ≤ cap ∧ batch.all compat = true := by
  induction xs generalizing cap with
  | nil => simp [selectiveCoalesceSplit]
  | cons x rest ih =>
    cases cap with
    | zero => simp [selectiveCoalesceSplit]
    | succ k =>
      unfold selectiveCoalesceSplit
      cases h : compat x <;> simp [h]
      · have ih' := ih (k + 1)
        rcases hsp : selectiveCoalesceSplit compat (k + 1) rest with ⟨b, kp⟩
        simp [hsp] at ih' ⊢
        exact ih'
      · have ih' := ih k
        rcases hsp : selectiveCoalesceSplit compat k rest with ⟨b, kp⟩
        simp [hsp] at ih' ⊢
        exact ih'

theorem selectiveCoalescePreservesIncompatibleFifo
    {α : Type} (compat : α → Bool) (cap : Nat) (xs : List α) :
    let (_, kept) := selectiveCoalesceSplit compat cap xs
    kept.filter (fun x => !compat x) = xs.filter (fun x => !compat x) := by
  induction xs generalizing cap with
  | nil => simp [selectiveCoalesceSplit]
  | cons x rest ih =>
    cases cap with
    | zero => simp [selectiveCoalesceSplit]
    | succ k =>
      unfold selectiveCoalesceSplit
      cases h : compat x <;> simp [h]
      · have ih' := ih (k + 1)
        rcases hsp : selectiveCoalesceSplit compat (k + 1) rest with ⟨b, kp⟩
        simp [hsp] at ih' ⊢
        exact ih'
      · have ih' := ih k
        rcases hsp : selectiveCoalesceSplit compat k rest with ⟨b, kp⟩
        simp [hsp] at ih' ⊢
        exact ih'

end Kontinuum.NativeActorZeroAllocProtocol
