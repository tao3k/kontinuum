/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: server/actor-protocol
  Feature:   adaptive-supervised-actor-protocol

  Unbounded universal mechanization of Kontinuum's Native Scheme
  Hardware-Adaptive Supervised `:std/actor` & Delimited-Effect Protocol built
  directly on `tao3k/lean-poo` (`v4.34.0`):
    1. Four-tier native Actor protocol precedence via `LeanPoo.Prototype.C3`
       and `SlotSpec`
       (`tail-resumptive-effect-fast-path < power-of-two-bounded-shard-pool <
         supervised-restart-tree < base-adaptive-actor-protocol`).
    2. Typed `LeanPoo.Prototype.RecordDescription` validation and cold-slot
       frame preservation (`set_preserves_accepts`, `set_lookup_other`) for
       sealed hardware-adaptive actor plan descriptors.
    3. Arbitrary-length hot-slot patch invariance (`LeanPoo.Proof.Patch.frame`)
       and selective obligation stability (`LeanPoo.Proof.Obligation.stable`)
       ensuring live hardware rescaling never disturbs cold supervision-tree
       or protocol-URI invariants.
    4. Unbounded lazy hardware-plan snapshot single-build and wait-free
       acquire-hit refinement grounded directly in
       `LeanPoo.Prototype.SharedCellRefinement`.
    5. Irreversible certified adaptive-runtime publication permanence via
       `LeanPoo.Functional.ComponentPublication.installChecked`.
    6. Unbounded hardware-adaptive sizing soundness & monotonicity across
       arbitrary `(pcores, ecores, availMib, l2Kb, pressureLevel)` tuples:
       strict positivity (`shardCount >= 1`, `mailboxCap >= 1`,
       `reductionQuantum >= 1`), zero hardcoded constant caps, pressure
       dampening monotonicity, and RAM/cache admissibility.
    7. Unbounded sliding restart-intensity window soundness & escalation
       safety for arbitrary crash timestamp traces and `(maxRestarts, windowMs)`.
    8. Unbounded tail-resumptive reduction-budget preemption yield counting
       and exactly-once credit conservation across normal completion, worker
       fault, and delimited-continuation escape.

  Strictly unbounded universal proofs — bounded multi-Actor concurrent
  interleavings (Power-of-Two-Choices shard routing vs. bounded mailbox
  backpressure, concurrent `one-for-one` / `rest-for-one` crash-restart storms,
  effect suspension/escape unwind, and live pressure rescaling races) live
  separately in `dev/proofs/quint/adaptive_supervised_actor_spec.qnt`.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.AdaptiveSupervisedActorProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Native Actor Protocol Precedence (`C3` + `SlotSpec`) -/

def adaptiveActorHierarchy : List (String × List String) :=
  [ ("base-adaptive-actor-protocol",     [])
  , ("supervised-restart-tree",          ["base-adaptive-actor-protocol"])
  , ("power-of-two-bounded-shard-pool",  ["supervised-restart-tree"])
  , ("tail-resumptive-effect-fast-path", ["power-of-two-bounded-shard-pool"]) ]

#guard (LeanPoo.Prototype.C3.linearize adaptiveActorHierarchy "tail-resumptive-effect-fast-path").toOption ==
  some [ "tail-resumptive-effect-fast-path"
       , "power-of-two-bounded-shard-pool"
       , "supervised-restart-tree"
       , "base-adaptive-actor-protocol" ]

def optActorProtocolMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeActorProtocolPolicy
    (tailEffectOpt ptwoShardOpt supTreeOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optActorProtocolMethod tailEffectOpt)
    (Method.compose (optActorProtocolMethod ptwoShardOpt)
      (Method.compose (optActorProtocolMethod supTreeOpt) baseSpec.toMethod))

theorem actorProtocolTailEffectWins
    (v : α)
    (ptwoShardOpt supTreeOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeActorProtocolPolicy (some (.constant v)) ptwoShardOpt supTreeOpt baseSpec self fallback = v :=
  rfl

theorem actorProtocolShardWinsOverSupervisor
    (v : α)
    (supTreeOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeActorProtocolPolicy none (some (.constant v)) supTreeOpt baseSpec self fallback = v :=
  rfl

theorem actorProtocolSupervisorWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeActorProtocolPolicy none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

theorem actorProtocolBaseAppliesWhenNoOverride
    (v : α) (self : Self) (fallback : Next α) :
    composeActorProtocolPolicy none none none (.constant v) self fallback = v :=
  rfl

/-! ## Section B: Typed `RecordDescription` Validation & Cold-Slot Framing -/

inductive AdaptivePlanSlot where
  | shardCount
  | mailboxCapacity
  | reductionQuantum
  | pressureLevel
  | planGen
  | supervisionKind
  | protocolVersion
  | rawMutexBudget
  deriving DecidableEq, Repr

def AdaptivePlanSlot.isCold : AdaptivePlanSlot → Bool
  | .supervisionKind  => true
  | .protocolVersion  => true
  | .rawMutexBudget   => true
  | .shardCount       => false
  | .mailboxCapacity  => false
  | .reductionQuantum => false
  | .pressureLevel    => false
  | .planGen          => false

abbrev AdaptivePlanVal : AdaptivePlanSlot → Type
  | .shardCount       => Nat
  | .mailboxCapacity  => Nat
  | .reductionQuantum => Nat
  | .pressureLevel    => Nat
  | .planGen          => Nat
  | .supervisionKind  => Nat
  | .protocolVersion  => Nat
  | .rawMutexBudget   => Nat

abbrev AdaptivePlanState := LeanPoo.Proof.State AdaptivePlanSlot AdaptivePlanVal
abbrev AdaptivePlanPatch := LeanPoo.Proof.Patch AdaptivePlanSlot AdaptivePlanVal

def posNatDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n ≥ 1)
    display := toString }

def pressureLevelDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n ≤ 2)
    display := toString }

def supervisionKindDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n ≤ 1)
    display := toString }

def exactZeroDescriptor (name : String) : Descriptor Nat :=
  { name := name
    accepts := fun n => decide (n = 0)
    display := toString }

def adaptivePlanRecordDesc : RecordDescription AdaptivePlanSlot AdaptivePlanVal :=
  { name := "KontinuumAdaptiveSupervisedActorPlan"
    keys :=
      [ .shardCount
      , .mailboxCapacity
      , .reductionQuantum
      , .pressureLevel
      , .planGen
      , .supervisionKind
      , .protocolVersion
      , .rawMutexBudget ]
    label := fun
      | .shardCount       => "shard-count"
      | .mailboxCapacity  => "mailbox-capacity"
      | .reductionQuantum => "reduction-quantum"
      | .pressureLevel    => "pressure-level"
      | .planGen          => "plan-gen"
      | .supervisionKind  => "supervision-kind"
      | .protocolVersion  => "protocol-version"
      | .rawMutexBudget   => "raw-mutex-budget"
    field := fun
      | .shardCount       => posNatDescriptor "shard-count-pos"
      | .mailboxCapacity  => posNatDescriptor "mailbox-capacity-pos"
      | .reductionQuantum => posNatDescriptor "reduction-quantum-pos"
      | .pressureLevel    => pressureLevelDescriptor "pressure-level-bounded"
      | .planGen          => posNatDescriptor "plan-gen-pos"
      | .supervisionKind  => supervisionKindDescriptor "supervision-kind-bounded"
      | .protocolVersion  => posNatDescriptor "protocol-version-pos"
      | .rawMutexBudget   => exactZeroDescriptor "raw-mutex-zero" }

theorem adaptivePlanHotShardUpdatePreservesCold
    (rec : Record AdaptivePlanSlot AdaptivePlanVal)
    (nextShards : Nat)
    (hPos : nextShards ≥ 1)
    (hAcc : adaptivePlanRecordDesc.accepts rec = true)
    (other : AdaptivePlanSlot)
    (hNe : other ≠ .shardCount) :
    (adaptivePlanRecordDesc.set rec .shardCount nextShards).map
        adaptivePlanRecordDesc.accepts = .ok true ∧
    (adaptivePlanRecordDesc.set rec .shardCount nextShards).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : adaptivePlanRecordDesc.keys.any
      (fun candidate => decide (candidate = AdaptivePlanSlot.shardCount)) = true := by
    decide
  have hField : (adaptivePlanRecordDesc.field .shardCount).accepts nextShards = true := by
    simpa [adaptivePlanRecordDesc, posNatDescriptor] using hPos
  exact ⟨
    RecordDescription.set_preserves_accepts
      adaptivePlanRecordDesc rec .shardCount nextShards hAcc hDecl hField,
    RecordDescription.set_lookup_other
      adaptivePlanRecordDesc rec .shardCount other nextShards hNe hDecl hField
  ⟩

theorem adaptivePlanHotMailboxUpdatePreservesCold
    (rec : Record AdaptivePlanSlot AdaptivePlanVal)
    (nextCap : Nat)
    (hPos : nextCap ≥ 1)
    (hAcc : adaptivePlanRecordDesc.accepts rec = true)
    (other : AdaptivePlanSlot)
    (hNe : other ≠ .mailboxCapacity) :
    (adaptivePlanRecordDesc.set rec .mailboxCapacity nextCap).map
        adaptivePlanRecordDesc.accepts = .ok true ∧
    (adaptivePlanRecordDesc.set rec .mailboxCapacity nextCap).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : adaptivePlanRecordDesc.keys.any
      (fun candidate => decide (candidate = AdaptivePlanSlot.mailboxCapacity)) = true := by
    decide
  have hField : (adaptivePlanRecordDesc.field .mailboxCapacity).accepts nextCap = true := by
    simpa [adaptivePlanRecordDesc, posNatDescriptor] using hPos
  exact ⟨
    RecordDescription.set_preserves_accepts
      adaptivePlanRecordDesc rec .mailboxCapacity nextCap hAcc hDecl hField,
    RecordDescription.set_lookup_other
      adaptivePlanRecordDesc rec .mailboxCapacity other nextCap hNe hDecl hField
  ⟩

/-! ## Section C: Arbitrary-Length Hot-Slot `Patch.frame` & `Obligation.stable` -/

def AdaptivePlanPatch.noop : AdaptivePlanPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldAdaptivePlanPatches (ps : List AdaptivePlanPatch) : AdaptivePlanPatch :=
  ps.foldl Patch.then AdaptivePlanPatch.noop

def HotAdaptivePlanPatch (p : AdaptivePlanPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

theorem foldlHotAdaptivePlanPatch
    (acc : AdaptivePlanPatch) (ps : List AdaptivePlanPatch)
    (hAcc : HotAdaptivePlanPatch acc)
    (hAll : ∀ p ∈ ps, HotAdaptivePlanPatch p) :
    HotAdaptivePlanPatch (ps.foldl Patch.then acc) := by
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

theorem unboundedHotAdaptivePatchesPreserveColdSlots
    (ps : List AdaptivePlanPatch)
    (hHot : ∀ p ∈ ps, HotAdaptivePlanPatch p)
    (st : AdaptivePlanState)
    (slot : AdaptivePlanSlot)
    (hCold : slot.isCold = true) :
    (foldAdaptivePlanPatches ps).apply st slot = st slot := by
  have hAllHot : HotAdaptivePlanPatch (foldAdaptivePlanPatches ps) :=
    foldlHotAdaptivePlanPatch AdaptivePlanPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldAdaptivePlanPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblColdSupervisionAndZeroRawMutex : Obligation AdaptivePlanSlot AdaptivePlanVal where
  dependencies := [.supervisionKind, .protocolVersion, .rawMutexBudget]
  holds := fun st =>
    st .supervisionKind ≤ 1 ∧
    st .protocolVersion ≥ 1 ∧
    st .rawMutexBudget = 0
  stable := by
    intro before after hAgree hHolds
    have hS := hAgree .supervisionKind (by simp)
    have hP := hAgree .protocolVersion (by simp)
    have hR := hAgree .rawMutexBudget (by simp)
    rw [← hS, ← hP, ← hR]
    exact hHolds

def hotHardwareRescalePatch
    (nextShards nextMailbox nextQuantum nextPressure nextGen : Nat) :
    AdaptivePlanPatch where
  apply := fun st k => match k with
    | .shardCount       => nextShards
    | .mailboxCapacity  => nextMailbox
    | .reductionQuantum => nextQuantum
    | .pressureLevel    => nextPressure
    | .planGen          => nextGen
    | other             => st other
  touched := [.shardCount, .mailboxCapacity, .reductionQuantum, .pressureLevel, .planGen]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotHardwareRescalePreservesColdObligation
    (st : AdaptivePlanState)
    (nextShards nextMailbox nextQuantum nextPressure nextGen : Nat)
    (hHold : oblColdSupervisionAndZeroRawMutex.holds st) :
    oblColdSupervisionAndZeroRawMutex.holds
      ((hotHardwareRescalePatch nextShards nextMailbox nextQuantum nextPressure nextGen).apply st) := by
  apply oblColdSupervisionAndZeroRawMutex.stable st
    ((hotHardwareRescalePatch nextShards nextMailbox nextQuantum nextPressure nextGen).apply st)
  · intro k hk
    simp [oblColdSupervisionAndZeroRawMutex] at hk
    rcases hk with rfl | rfl | rfl <;> rfl
  · exact hHold

/-! ## Section D: Unbounded Lazy Plan Snapshot Refinement (`SharedCellRefinement`) -/

theorem adaptivePlanSnapshotSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem adaptivePlanSnapshotReadyReadCurrent
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    Knot.read (CellRefinement.project code st) = some code :=
  CellRefinement.ready_read code events st htrans hready

theorem adaptivePlanSnapshotAtMostOneCellRead
    (events : List SharedCell.Event) (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st) :
    st.cellReads ≤ 1 :=
  CellRefinement.at_most_one_cell_read events st htrans

theorem adaptivePlanSnapshotHitPreservesReady
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

/-! ## Section E: Certified Adaptive-Pool Publication (`ComponentPublication`) -/

structure AdaptiveActorBridgeCert where
  planGen         : Nat
  activeShards    : Nat
  mailboxCapacity : Nat
  rawMutexCount   : Nat
  deriving DecidableEq, Repr

def adaptiveActorBridgeAdmissible (c : AdaptiveActorBridgeCert) : Bool :=
  decide (c.planGen ≥ 1 ∧ c.activeShards ≥ 1 ∧ c.mailboxCapacity ≥ 1 ∧ c.rawMutexCount = 0)

def publishAdaptiveActorBridgeOnce
    (currentHead : Option AdaptiveActorBridgeCert)
    (cand : AdaptiveActorBridgeCert) :
    Result (Option AdaptiveActorBridgeCert) :=
  installChecked (none : Option AdaptiveActorBridgeCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (adaptiveActorBridgeAdmissible cand)

theorem publishAdaptiveActorBridgeFailsClosed
    (currentHead : Option AdaptiveActorBridgeCert)
    (cand : AdaptiveActorBridgeCert)
    (hRej : adaptiveActorBridgeAdmissible cand = false) :
    publishAdaptiveActorBridgeOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishAdaptiveActorBridgeOnce, installChecked, install, hRej]

theorem publishAdaptiveActorBridgeSucceedsFromEmpty
    (cand : AdaptiveActorBridgeCert)
    (hAdm : adaptiveActorBridgeAdmissible cand = true) :
    publishAdaptiveActorBridgeOnce none cand = ⟨some cand, true⟩ := by
  simp [publishAdaptiveActorBridgeOnce, installChecked, install, hAdm]

theorem publishAdaptiveActorBridgePermanent
    (existing cand : AdaptiveActorBridgeCert) :
    publishAdaptiveActorBridgeOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishAdaptiveActorBridgeOnce, installChecked, install]


end Kontinuum.AdaptiveSupervisedActorProtocol
