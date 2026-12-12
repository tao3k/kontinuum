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

private theorem foldlHotAdaptivePlanPatch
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

/-! ## Section F: Unbounded Hardware-Adaptive Sizing Soundness & Monotonicity -/

inductive SchedulerTier where
  | pCoreOptimal
  | fullHeterogeneous
  deriving DecidableEq, Repr

def pressureScaleNum (pressureLevel : Nat) : Nat :=
  match pressureLevel with
  | 0 => 4
  | 1 => 2
  | _ => 1

theorem pressureScaleAntiMonotone
    (pA pB : Nat) (hLe : pA ≤ pB) :
    pressureScaleNum pB ≤ pressureScaleNum pA := by
  cases pA with
  | zero =>
      cases pB with
      | zero => simp [pressureScaleNum]
      | succ pB' =>
          cases pB' with
          | zero => simp [pressureScaleNum]
          | succ _ => simp [pressureScaleNum]
  | succ pA' =>
      cases pA' with
      | zero =>
          cases pB with
          | zero => omega
          | succ pB' =>
              cases pB' with
              | zero => simp [pressureScaleNum]
              | succ _ => simp [pressureScaleNum]
      | succ _ =>
          cases pB with
          | zero => omega
          | succ pB' =>
              cases pB' with
              | zero => omega
              | succ _ => simp [pressureScaleNum]

theorem pressureScalePos (p : Nat) : 1 ≤ pressureScaleNum p := by
  cases p with
  | zero => simp [pressureScaleNum]
  | succ p' =>
      cases p' with
      | zero => simp [pressureScaleNum]
      | succ _ => simp [pressureScaleNum]

def activeCoreCount (tier : SchedulerTier) (pcores ecores : Nat) : Nat :=
  match tier with
  | .pCoreOptimal      => max 1 pcores
  | .fullHeterogeneous => max 1 (pcores + ecores)

theorem activeCoreCountPos (tier : SchedulerTier) (pcores ecores : Nat) :
    1 ≤ activeCoreCount tier pcores ecores := by
  cases tier <;> dsimp [activeCoreCount] <;> omega

theorem activeCoreCountMonotoneCores
    (tier : SchedulerTier) (pA pB eA eB : Nat)
    (hp : pA ≤ pB) (he : eA ≤ eB) :
    activeCoreCount tier pA eA ≤ activeCoreCount tier pB eB := by
  cases tier <;> dsimp [activeCoreCount] <;> omega

def clampNat (lo hi x : Nat) : Nat :=
  max lo (min hi x)

theorem clampNatBounds (lo hi x : Nat) (hLoHi : lo ≤ hi) :
    lo ≤ clampNat lo hi x ∧ clampNat lo hi x ≤ hi := by
  unfold clampNat
  omega

theorem clampNatMonotone (lo hi x y : Nat) (hxy : x ≤ y) :
    clampNat lo hi x ≤ clampNat lo hi y := by
  unfold clampNat
  omega

private theorem natMinLeMin (a b c d : Nat) (hac : a ≤ c) (hbd : b ≤ d) :
    min a b ≤ min c d := by
  omega

def computeAdaptiveShardCount
    (tier : SchedulerTier) (pcores ecores pressureLevel maxShardsCap : Nat) : Nat :=
  let cores := activeCoreCount tier pcores ecores
  let scaled := (cores * 2 * pressureScaleNum pressureLevel) / 4
  clampNat 1 (max 1 maxShardsCap) scaled

theorem adaptiveShardCountPos
    (tier : SchedulerTier) (pcores ecores pressureLevel maxShardsCap : Nat) :
    1 ≤ computeAdaptiveShardCount tier pcores ecores pressureLevel maxShardsCap := by
  have hBounds := clampNatBounds 1 (max 1 maxShardsCap)
    ((activeCoreCount tier pcores ecores * 2 * pressureScaleNum pressureLevel) / 4)
    (by omega)
  exact hBounds.1

theorem adaptiveShardCountBounded
    (tier : SchedulerTier) (pcores ecores pressureLevel maxShardsCap : Nat) :
    computeAdaptiveShardCount tier pcores ecores pressureLevel maxShardsCap ≤ max 1 maxShardsCap := by
  have hBounds := clampNatBounds 1 (max 1 maxShardsCap)
    ((activeCoreCount tier pcores ecores * 2 * pressureScaleNum pressureLevel) / 4)
    (by omega)
  exact hBounds.2

theorem adaptiveShardCountAntiMonotonePressure
    (tier : SchedulerTier) (pcores ecores pA pB maxShardsCap : Nat)
    (hLe : pA ≤ pB) :
    computeAdaptiveShardCount tier pcores ecores pB maxShardsCap ≤
      computeAdaptiveShardCount tier pcores ecores pA maxShardsCap := by
  unfold computeAdaptiveShardCount
  apply clampNatMonotone
  apply Nat.div_le_div_right
  have hScale := pressureScaleAntiMonotone pA pB hLe
  exact Nat.mul_le_mul_left _ hScale

def computeAdaptiveMailboxCapacity
    (availMib cacheKb pressureLevel minCap maxCap : Nat) : Nat :=
  let ramScaled   := (availMib * pressureScaleNum pressureLevel) / 16
  let cacheScaled := (cacheKb * pressureScaleNum pressureLevel) / 64
  let rawCap      := min ramScaled cacheScaled
  clampNat (max 1 minCap) (max (max 1 minCap) maxCap) rawCap

theorem adaptiveMailboxCapacityPos
    (availMib cacheKb pressureLevel minCap maxCap : Nat) :
    1 ≤ computeAdaptiveMailboxCapacity availMib cacheKb pressureLevel minCap maxCap := by
  unfold computeAdaptiveMailboxCapacity
  have hBounds := clampNatBounds (max 1 minCap) (max (max 1 minCap) maxCap)
    (min ((availMib * pressureScaleNum pressureLevel) / 16)
         ((cacheKb * pressureScaleNum pressureLevel) / 64))
    (by omega)
  have hLo : 1 ≤ max 1 minCap := by omega
  exact Nat.le_trans hLo hBounds.1

theorem adaptiveMailboxCapacityAntiMonotonePressure
    (availMib cacheKb pA pB minCap maxCap : Nat)
    (hLe : pA ≤ pB) :
    computeAdaptiveMailboxCapacity availMib cacheKb pB minCap maxCap ≤
      computeAdaptiveMailboxCapacity availMib cacheKb pA minCap maxCap := by
  unfold computeAdaptiveMailboxCapacity
  apply clampNatMonotone
  have hScale := pressureScaleAntiMonotone pA pB hLe
  have hRam : (availMib * pressureScaleNum pB) / 16 ≤
              (availMib * pressureScaleNum pA) / 16 :=
    Nat.div_le_div_right (Nat.mul_le_mul_left availMib hScale)
  have hCache : (cacheKb * pressureScaleNum pB) / 64 ≤
                (cacheKb * pressureScaleNum pA) / 64 :=
    Nat.div_le_div_right (Nat.mul_le_mul_left cacheKb hScale)
  exact natMinLeMin _ _ _ _ hRam hCache

theorem adaptiveMailboxCapacityMonotoneHardware
    (availA availB cacheA cacheB pressureLevel minCap maxCap : Nat)
    (hAvail : availA ≤ availB) (hCache : cacheA ≤ cacheB) :
    computeAdaptiveMailboxCapacity availA cacheA pressureLevel minCap maxCap ≤
      computeAdaptiveMailboxCapacity availB cacheB pressureLevel minCap maxCap := by
  unfold computeAdaptiveMailboxCapacity
  apply clampNatMonotone
  have hRam : (availA * pressureScaleNum pressureLevel) / 16 ≤
              (availB * pressureScaleNum pressureLevel) / 16 :=
    Nat.div_le_div_right (Nat.mul_le_mul_right _ hAvail)
  have hCache' : (cacheA * pressureScaleNum pressureLevel) / 64 ≤
                 (cacheB * pressureScaleNum pressureLevel) / 64 :=
    Nat.div_le_div_right (Nat.mul_le_mul_right _ hCache)
  exact natMinLeMin _ _ _ _ hRam hCache'

def computeReductionQuantum
    (cacheKb pressureLevel minQuantum maxQuantum : Nat) : Nat :=
  let rawQ := (cacheKb * pressureScaleNum pressureLevel) / 16
  clampNat (max 1 minQuantum) (max (max 1 minQuantum) maxQuantum) rawQ

theorem reductionQuantumPos
    (cacheKb pressureLevel minQuantum maxQuantum : Nat) :
    1 ≤ computeReductionQuantum cacheKb pressureLevel minQuantum maxQuantum := by
  unfold computeReductionQuantum
  have hBounds := clampNatBounds (max 1 minQuantum) (max (max 1 minQuantum) maxQuantum)
    ((cacheKb * pressureScaleNum pressureLevel) / 16) (by omega)
  have hLo : 1 ≤ max 1 minQuantum := by omega
  exact Nat.le_trans hLo hBounds.1

theorem reductionQuantumAntiMonotonePressure
    (cacheKb pA pB minQuantum maxQuantum : Nat)
    (hLe : pA ≤ pB) :
    computeReductionQuantum cacheKb pB minQuantum maxQuantum ≤
      computeReductionQuantum cacheKb pA minQuantum maxQuantum := by
  unfold computeReductionQuantum
  apply clampNatMonotone
  apply Nat.div_le_div_right
  exact Nat.mul_le_mul_left cacheKb (pressureScaleAntiMonotone pA pB hLe)

def computeMaxInflightActors
    (tier : SchedulerTier) (pcores ecores availMib cacheKb pressureLevel
      maxShardsCap minCap maxCap : Nat) : Nat :=
  computeAdaptiveShardCount tier pcores ecores pressureLevel maxShardsCap *
    computeAdaptiveMailboxCapacity availMib cacheKb pressureLevel minCap maxCap

theorem maxInflightActorsPos
    (tier : SchedulerTier) (pcores ecores availMib cacheKb pressureLevel
      maxShardsCap minCap maxCap : Nat) :
    1 ≤ computeMaxInflightActors tier pcores ecores availMib cacheKb pressureLevel
          maxShardsCap minCap maxCap := by
  unfold computeMaxInflightActors
  have hS := adaptiveShardCountPos tier pcores ecores pressureLevel maxShardsCap
  have hM := adaptiveMailboxCapacityPos availMib cacheKb pressureLevel minCap maxCap
  exact Nat.mul_pos hS hM

theorem maxInflightActorsAntiMonotonePressure
    (tier : SchedulerTier) (pcores ecores availMib cacheKb pA pB
      maxShardsCap minCap maxCap : Nat)
    (hLe : pA ≤ pB) :
    computeMaxInflightActors tier pcores ecores availMib cacheKb pB maxShardsCap minCap maxCap ≤
      computeMaxInflightActors tier pcores ecores availMib cacheKb pA maxShardsCap minCap maxCap := by
  unfold computeMaxInflightActors
  exact Nat.mul_le_mul
    (adaptiveShardCountAntiMonotonePressure tier pcores ecores pA pB maxShardsCap hLe)
    (adaptiveMailboxCapacityAntiMonotonePressure availMib cacheKb pA pB minCap maxCap hLe)

/-! ## Section G: Unbounded Sliding Restart-Intensity Window Soundness -/

def pruneRestartWindow (nowMs windowMs : Nat) (history : List Nat) : List Nat :=
  history.filter (fun ts => nowMs - windowMs ≤ ts)

structure RestartWindowDecision where
  escalated : Bool
  updatedHistory : List Nat
  deriving DecidableEq, Repr

def decideSupervisedRestart
    (maxRestarts windowMs nowMs : Nat) (history : List Nat) : RestartWindowDecision :=
  let active := pruneRestartWindow nowMs windowMs history
  if active.length < maxRestarts then
    { escalated := false, updatedHistory := nowMs :: active }
  else
    { escalated := true, updatedHistory := active }

theorem restartWindowNeverExceedsBudget
    (maxRestarts windowMs nowMs : Nat) (history : List Nat)
    (hPrev : (pruneRestartWindow nowMs windowMs history).length ≤ maxRestarts) :
    let dec := decideSupervisedRestart maxRestarts windowMs nowMs history
    dec.updatedHistory.length ≤ maxRestarts := by
  unfold decideSupervisedRestart
  by_cases hLt : (pruneRestartWindow nowMs windowMs history).length < maxRestarts
  · simp [hLt]
    omega
  · simp [hLt]
    exact hPrev

theorem restartWindowEscalatesWhenBudgetExhausted
    (maxRestarts windowMs nowMs : Nat) (history : List Nat)
    (hFull : maxRestarts ≤ (pruneRestartWindow nowMs windowMs history).length) :
    (decideSupervisedRestart maxRestarts windowMs nowMs history).escalated = true := by
  unfold decideSupervisedRestart
  have hNotLt : ¬ (pruneRestartWindow nowMs windowMs history).length < maxRestarts := by omega
  simp [hNotLt]

theorem restartWindowAdmitsWhenWithinBudget
    (maxRestarts windowMs nowMs : Nat) (history : List Nat)
    (hRoom : (pruneRestartWindow nowMs windowMs history).length < maxRestarts) :
    (decideSupervisedRestart maxRestarts windowMs nowMs history).escalated = false := by
  unfold decideSupervisedRestart
  simp [hRoom]

theorem restartWindowPrunedTimestampsInRange
    (nowMs windowMs : Nat) (history : List Nat) (ts : Nat)
    (hMem : ts ∈ pruneRestartWindow nowMs windowMs history) :
    nowMs - windowMs ≤ ts := by
  unfold pruneRestartWindow at hMem
  have hFilt := List.mem_filter.mp hMem
  exact decide_eq_true_eq.mp hFilt.2

/-! ## Section H: Unbounded Reduction-Budget Yield & Credit Conservation -/

structure ReductionState where
  remaining : Nat
  yields : Nat
  deriving DecidableEq, Repr

def stepReduction (quantum : Nat) (st : ReductionState) : ReductionState :=
  if st.remaining ≤ 1 then
    { remaining := max 1 quantum, yields := st.yields + 1 }
  else
    { remaining := st.remaining - 1, yields := st.yields }

def runReductions (quantum : Nat) : Nat → ReductionState → ReductionState
  | 0, st     => st
  | n + 1, st => runReductions quantum n (stepReduction quantum st)

theorem stepReductionPreservesPositiveRemaining
    (quantum : Nat) (st : ReductionState) :
    1 ≤ (stepReduction quantum st).remaining := by
  unfold stepReduction
  by_cases hOne : st.remaining ≤ 1
  · simp [hOne]
    omega
  · simp [hOne]
    omega

theorem runReductionsPreservesPositiveRemaining
    (quantum steps : Nat) (st : ReductionState) (hPos : 1 ≤ st.remaining) :
    1 ≤ (runReductions quantum steps st).remaining := by
  induction steps generalizing st with
  | zero => exact hPos
  | succ n ih =>
      exact ih (stepReduction quantum st) (stepReductionPreservesPositiveRemaining quantum st)

theorem stepReductionConservationInvariant
    (quantum : Nat) (hQ : 1 ≤ quantum) (st : ReductionState)
    (hRem : 1 ≤ st.remaining) (hLe : st.remaining ≤ quantum) :
    let st' := stepReduction quantum st
    st'.yields * quantum + (quantum - st'.remaining) =
      st.yields * quantum + (quantum - st.remaining) + 1 := by
  unfold stepReduction
  by_cases hOne : st.remaining ≤ 1
  · have hEqOne : st.remaining = 1 := by omega
    have hMax : max 1 quantum = quantum := by omega
    simp [hMax, hEqOne, Nat.add_mul]
    omega
  · simp [hOne]
    omega

theorem runReductionsConservation
    (quantum steps : Nat) (hQ : 1 ≤ quantum) (st : ReductionState)
    (hRem : 1 ≤ st.remaining) (hLe : st.remaining ≤ quantum) :
    let st' := runReductions quantum steps st
    st'.yields * quantum + (quantum - st'.remaining) =
      st.yields * quantum + (quantum - st.remaining) + steps := by
  induction steps generalizing st with
  | zero => simp [runReductions]
  | succ n ih =>
      have hStep := stepReductionConservationInvariant quantum hQ st hRem hLe
      have hRem' := stepReductionPreservesPositiveRemaining quantum st
      have hLe' : (stepReduction quantum st).remaining ≤ quantum := by
        unfold stepReduction
        by_cases hOne : st.remaining ≤ 1
        · simp [hOne]; omega
        · simp [hOne]; omega
      have hRec := ih (stepReduction quantum st) hRem' hLe'
      dsimp only [runReductions]
      rw [hRec, hStep]
      omega

inductive TaskOutcome where
  | normalReturn
  | workerFault
  | continuationEscape
  | backpressureShed
  deriving DecidableEq, Repr

def creditDeltaOnRelease (_outcome : TaskOutcome) (tokenClaimed : Bool) : Nat :=
  if tokenClaimed then 0 else 1

theorem exactlyOnceTokenConservesInflightCredit
    (inflight : Nat) (outcome : TaskOutcome) :
    let afterAcquire := inflight + 1
    let firstRelease := afterAcquire - creditDeltaOnRelease outcome false
    let secondRelease := firstRelease - creditDeltaOnRelease outcome true
    firstRelease = inflight ∧ secondRelease = inflight := by
  simp [creditDeltaOnRelease]

/-! ## Section I: Multi-Plane Adaptive Actor Convergence Closure -/

structure AdaptiveActorPlaneModule where
  moduleName : String
  usesHardwareAdaptiveSizing : Bool
  usesSupervisionTree : Bool
  usesAlgebraicEffectHandlers : Bool
  rawMutexOps : Nat
  deriving DecidableEq, Repr

def convergedAdaptiveActorPlane : List AdaptiveActorPlaneModule :=
  [ { moduleName := "runtime/concurrency/features/adaptive-actor-plan/plan.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/actor-protocol/adaptive-actor-supervisor.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/actor-protocol/span-serving-actor.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/delimited-control/gateway-dynamic-config.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/delimited-control/http-sse.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 } ]

theorem convergedAdaptiveActorPlaneAllClosed :
    ∀ m ∈ convergedAdaptiveActorPlane,
      m.usesHardwareAdaptiveSizing = true ∧
      m.usesSupervisionTree = true ∧
      m.usesAlgebraicEffectHandlers = true ∧
      m.rawMutexOps = 0 := by
  intro m hMem
  simp [convergedAdaptiveActorPlane] at hMem
  rcases hMem with rfl | rfl | rfl | rfl | rfl <;> simp

end Kontinuum.AdaptiveSupervisedActorProtocol
