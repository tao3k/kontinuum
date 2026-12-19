/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ServerCorePlanesZeroMutexClosure
  Feature:   ServerCorePlanesZeroMutexClosure

  Unbounded universal Lean 4 formalization on `tao3k/lean-poo` (`v4.34.0`) for
  zero-mutex convergence across four core server planes (`continuation-plane`,
  `emmu-kv-tiering-plane`, `speculative-plane`, `delimited-control`) plus per-request
  egress and watched-fact invalidation:
    - Section A: Four-tier `LeanPoo.Prototype.C3` precedence & `SlotSpec`.
    - Section B: Typed `RecordDescription` cold-slot framing & arbitrary hot `Patch`/`Obligation` invariance.
    - Section C: `SharedCellRefinement` & `ComponentPublication` once-publication closure.
    - Section D: Unbounded single-CAS barrier quorum conservation & abort absorption
      (`bitplane-fastweight-effects`, `hole-dag-effects`).
    - Section E: Unbounded monotonic policy epoch & rolling-cold floor dominance
      (`memory-governor-policy`).
    - Section F: Unbounded FIFO serialized admission mutual exclusion & conservation
      (`delimited-control/http-sse` admission Actor).
    - Section G: Unbounded optimistic timeline DAG head-signature CAS monotonicity &
      closed-store absorption (`session-timeline-store`).
    - Section H: Unbounded watched-fact ban-list boundedness & severity dominance
      (`serve-req-lifecycle`) and five-plane zero-mutex closure.

  Bounded fine-grained multi-Actor concurrent CAS interleavings are strictly
  separated into `dev/proofs/quint/server_core_planes_zero_mutex_spec.qnt`
  with zero duplicated verification obligations.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.ServerCorePlanesZeroMutexClosure

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol `C3` Precedence & `SlotSpec` -/

def corePlanesHierarchy : List (String × List String) :=
  [ ("base-core-planes-closure",            [])
  , ("continuation-cas-barrier-plane",      ["base-core-planes-closure"])
  , ("kv-tiering-and-speculative-plane",    ["continuation-cas-barrier-plane"])
  , ("delimited-control-zero-mutex-plane",  ["kv-tiering-and-speculative-plane"]) ]

#guard (LeanPoo.Prototype.C3.linearize corePlanesHierarchy "delimited-control-zero-mutex-plane").toOption ==
  some [ "delimited-control-zero-mutex-plane"
       , "kv-tiering-and-speculative-plane"
       , "continuation-cas-barrier-plane"
       , "base-core-planes-closure" ]

def optPlaneMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeCorePlanesProtocol
    (delimOpt kvSpecOpt contOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optPlaneMethod delimOpt)
    (Method.compose (optPlaneMethod kvSpecOpt)
      (Method.compose (optPlaneMethod contOpt) baseSpec.toMethod))

theorem delimitedControlWins
    (v : α)
    (kvSpecOpt contOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeCorePlanesProtocol (some (.constant v)) kvSpecOpt contOpt baseSpec self fallback = v :=
  rfl

theorem kvAndSpeculativeWinsOverContinuation
    (v : α)
    (contOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeCorePlanesProtocol none (some (.constant v)) contOpt baseSpec self fallback = v :=
  rfl

theorem continuationBarrierWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeCorePlanesProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

theorem baseCorePlanesFallbackHolds
    (v : α)
    (self : Self) (fallback : Next α) :
    composeCorePlanesProtocol none none none (.constant v) self fallback = v :=
  rfl

/-! ## Section B: Typed `RecordDescription` Cold-Slot Framing & Hot `Patch` Stability -/

inductive CorePlaneSlot where
  | continuationPlaneMutexBudget
  | kvTieringPlaneMutexBudget
  | speculativePlaneMutexBudget
  | delimitedControlMutexBudget
  | admissionMaxConcurrency
  | hotBarrierFlushes
  | hotTimelineCommits
  | hotPolicyEpoch
  | hotFactInvalidations
  deriving DecidableEq, Repr

def CorePlaneSlot.isCold : CorePlaneSlot → Bool
  | .continuationPlaneMutexBudget => true
  | .kvTieringPlaneMutexBudget    => true
  | .speculativePlaneMutexBudget  => true
  | .delimitedControlMutexBudget  => true
  | .admissionMaxConcurrency      => true
  | .hotBarrierFlushes            => false
  | .hotTimelineCommits           => false
  | .hotPolicyEpoch               => false
  | .hotFactInvalidations         => false

abbrev CorePlaneVal (_ : CorePlaneSlot) := Nat

def zeroPlaneBudgetDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n = 0), display := toString }

def serialAdmissionDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n = 1), display := toString }

def unrestrictedPlaneNatDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun _ => true, display := toString }

def corePlaneRecordDesc : RecordDescription CorePlaneSlot CorePlaneVal :=
  { name := "KontinuumServerCorePlanesZeroMutexClosure"
    keys :=
      [ .continuationPlaneMutexBudget, .kvTieringPlaneMutexBudget
      , .speculativePlaneMutexBudget, .delimitedControlMutexBudget
      , .admissionMaxConcurrency, .hotBarrierFlushes
      , .hotTimelineCommits, .hotPolicyEpoch, .hotFactInvalidations ]
    label := fun
      | .continuationPlaneMutexBudget => "continuation-plane-mutex-budget"
      | .kvTieringPlaneMutexBudget    => "emmu-kv-tiering-plane-mutex-budget"
      | .speculativePlaneMutexBudget  => "speculative-plane-mutex-budget"
      | .delimitedControlMutexBudget  => "delimited-control-mutex-budget"
      | .admissionMaxConcurrency      => "admission-max-concurrency"
      | .hotBarrierFlushes            => "hot-barrier-flushes"
      | .hotTimelineCommits           => "hot-timeline-commits"
      | .hotPolicyEpoch               => "hot-policy-epoch"
      | .hotFactInvalidations         => "hot-fact-invalidations"
    field := fun
      | .continuationPlaneMutexBudget => zeroPlaneBudgetDesc      "continuation-mutex-zero"
      | .kvTieringPlaneMutexBudget    => zeroPlaneBudgetDesc      "kv-tiering-mutex-zero"
      | .speculativePlaneMutexBudget  => zeroPlaneBudgetDesc      "speculative-mutex-zero"
      | .delimitedControlMutexBudget  => zeroPlaneBudgetDesc      "delimited-control-mutex-zero"
      | .admissionMaxConcurrency      => serialAdmissionDesc      "admission-max-concurrency-one"
      | .hotBarrierFlushes            => unrestrictedPlaneNatDesc "hot-barrier-flushes-nat"
      | .hotTimelineCommits           => unrestrictedPlaneNatDesc "hot-timeline-commits-nat"
      | .hotPolicyEpoch               => unrestrictedPlaneNatDesc "hot-policy-epoch-nat"
      | .hotFactInvalidations         => unrestrictedPlaneNatDesc "hot-fact-invalidations-nat" }

theorem hotTimelineUpdatePreservesColdSlots
    (rec : Record CorePlaneSlot CorePlaneVal)
    (nextCommits : Nat)
    (hAcc : corePlaneRecordDesc.accepts rec = true)
    (other : CorePlaneSlot)
    (hNe : other ≠ .hotTimelineCommits) :
    (corePlaneRecordDesc.set rec .hotTimelineCommits nextCommits).map
        corePlaneRecordDesc.accepts = .ok true ∧
    (corePlaneRecordDesc.set rec .hotTimelineCommits nextCommits).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : corePlaneRecordDesc.keys.any
      (fun candidate => decide (candidate = CorePlaneSlot.hotTimelineCommits)) = true := by
    decide
  have hField : (corePlaneRecordDesc.field .hotTimelineCommits).accepts nextCommits = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      corePlaneRecordDesc rec .hotTimelineCommits nextCommits hAcc hDecl hField,
    RecordDescription.set_lookup_other
      corePlaneRecordDesc rec .hotTimelineCommits other nextCommits hNe hDecl hField
  ⟩

abbrev CorePlaneState := State CorePlaneSlot CorePlaneVal
abbrev CorePlanePatch := Patch CorePlaneSlot CorePlaneVal

def CorePlanePatch.noop : CorePlanePatch where
  apply := fun st k => st k
  touched := []
  frame := by intro _ _ _; rfl
  obligations := []

def foldCorePlanePatches (ps : List CorePlanePatch) : CorePlanePatch :=
  ps.foldl Patch.then CorePlanePatch.noop

def HotCorePlanePatch (p : CorePlanePatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotCorePlanePatch
    (acc : CorePlanePatch) (ps : List CorePlanePatch)
    (hAcc : HotCorePlanePatch acc)
    (hPs : ∀ p ∈ ps, HotCorePlanePatch p) :
    HotCorePlanePatch (ps.foldl Patch.then acc) := by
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

theorem arbitraryHotCorePlanePatchesPreserveColdSlots
    (ps : List CorePlanePatch)
    (hHot : ∀ p ∈ ps, HotCorePlanePatch p)
    (st : CorePlaneState)
    (slot : CorePlaneSlot)
    (hCold : slot.isCold = true) :
    (foldCorePlanePatches ps).apply st slot = st slot := by
  have hAllHot : HotCorePlanePatch (foldCorePlanePatches ps) :=
    foldlHotCorePlanePatch CorePlanePatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldCorePlanePatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblCorePlanesZeroMutexContract : Obligation CorePlaneSlot CorePlaneVal where
  dependencies :=
    [ .continuationPlaneMutexBudget, .kvTieringPlaneMutexBudget
    , .speculativePlaneMutexBudget, .delimitedControlMutexBudget
    , .admissionMaxConcurrency ]
  holds := fun st =>
    st .continuationPlaneMutexBudget = 0 ∧
    st .kvTieringPlaneMutexBudget = 0 ∧
    st .speculativePlaneMutexBudget = 0 ∧
    st .delimitedControlMutexBudget = 0 ∧
    st .admissionMaxConcurrency = 1
  stable := by
    intro before after hAgree hHolds
    have hC := hAgree .continuationPlaneMutexBudget (by simp)
    have hK := hAgree .kvTieringPlaneMutexBudget (by simp)
    have hS := hAgree .speculativePlaneMutexBudget (by simp)
    have hD := hAgree .delimitedControlMutexBudget (by simp)
    have hA := hAgree .admissionMaxConcurrency (by simp)
    rw [← hC, ← hK, ← hS, ← hD, ← hA]
    exact hHolds

def hotCorePlaneStepPatch
    (nextFlushes nextCommits nextEpoch nextInvs : Nat) : CorePlanePatch where
  apply := fun st k => match k with
    | .hotBarrierFlushes    => nextFlushes
    | .hotTimelineCommits   => nextCommits
    | .hotPolicyEpoch       => nextEpoch
    | .hotFactInvalidations => nextInvs
    | other                 => st other
  touched :=
    [ .hotBarrierFlushes, .hotTimelineCommits
    , .hotPolicyEpoch, .hotFactInvalidations ]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotCorePlaneStepPreservesObligation
    (st : CorePlaneState)
    (nextFlushes nextCommits nextEpoch nextInvs : Nat)
    (hHolds : oblCorePlanesZeroMutexContract.holds st) :
    oblCorePlanesZeroMutexContract.holds
      ((hotCorePlaneStepPatch nextFlushes nextCommits nextEpoch nextInvs).apply st) := by
  apply oblCorePlanesZeroMutexContract.stable st
    ((hotCorePlaneStepPatch nextFlushes nextCommits nextEpoch nextInvs).apply st)
  · intro dep hDep
    simp [oblCorePlanesZeroMutexContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: `SharedCellRefinement` & `ComponentPublication` Permanence -/

theorem sharedSlabPoolSingleInstall
    {Pool : Type} (pool : Pool) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project pool st).code = some pool ∧ st.builds = 1 :=
  CellRefinement.ready_current pool events st htrans hready

theorem sharedSlabPoolWaitFreeRead
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure CorePlanesClosureCert where
  continuationMutexes     : Nat
  kvTieringMutexes        : Nat
  speculativeMutexes      : Nat
  delimitedControlMutexes : Nat
  actorProtocolMutexes    : Nat
  deriving DecidableEq, Repr

def corePlanesCertAdmissible (c : CorePlanesClosureCert) : Bool :=
  decide (c.continuationMutexes = 0 ∧
          c.kvTieringMutexes = 0 ∧
          c.speculativeMutexes = 0 ∧
          c.delimitedControlMutexes = 0 ∧
          c.actorProtocolMutexes = 0)

def publishCorePlanesCertOnce
    (currentHead : Option CorePlanesClosureCert)
    (cand : CorePlanesClosureCert) :
    Result (Option CorePlanesClosureCert) :=
  installChecked (none : Option CorePlanesClosureCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (corePlanesCertAdmissible cand)

theorem corePlanesCertInstallsOnce
    (cand : CorePlanesClosureCert)
    (hAdm : corePlanesCertAdmissible cand = true) :
    publishCorePlanesCertOnce none cand = ⟨some cand, true⟩ := by
  simp [publishCorePlanesCertOnce, installChecked, install, hAdm]

theorem corePlanesCertRejectsOverwrite
    (existing cand : CorePlanesClosureCert) :
    publishCorePlanesCertOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishCorePlanesCertOnce, installChecked, install]

/-! ## Section D: Unbounded Single-CAS Coalescing Barrier Quorum & Abort Absorption -/

structure BarrierState where
  expected : Nat
  parked   : Nat
  closed   : Bool
  deriving DecidableEq, Repr

def barrierSubmit (b : BarrierState) : BarrierState × Nat :=
  if b.closed then
    (b, 1)
  else
    let p := b.parked + 1
    if b.expected ≤ p then
      ({ expected := b.expected, parked := 0, closed := true }, p)
    else
      ({ expected := b.expected, parked := p, closed := false }, 0)

def barrierRetire (b : BarrierState) : BarrierState × Nat :=
  if b.closed then
    (b, 0)
  else
    let rem := b.expected - 1
    if 0 < b.parked ∧ rem ≤ b.parked then
      ({ expected := rem, parked := 0, closed := true }, b.parked)
    else
      ({ expected := rem, parked := b.parked, closed := false }, 0)

def barrierAbort (b : BarrierState) : BarrierState × Nat :=
  ({ expected := b.expected, parked := 0, closed := true }, b.parked)

theorem barrierSubmitConservation (b : BarrierState) :
    (barrierSubmit b).1.parked + (barrierSubmit b).2 = b.parked + 1 := by
  unfold barrierSubmit
  split
  · simp
  · dsimp
    split <;> simp

theorem barrierRetireConservation (b : BarrierState) :
    (barrierRetire b).1.parked + (barrierRetire b).2 = b.parked := by
  unfold barrierRetire
  split
  · simp
  · dsimp
    split <;> simp

theorem barrierAbortDrainsAll (b : BarrierState) :
    (barrierAbort b).1.closed = true ∧
    (barrierAbort b).1.parked = 0 ∧
    (barrierAbort b).2 = b.parked := by
  simp [barrierAbort]

theorem barrierClosedAbsorbingSubmit (b : BarrierState) (hC : b.closed = true) :
    (barrierSubmit b).1.closed = true ∧ (barrierSubmit b).2 = 1 := by
  simp [barrierSubmit, hC]

/-! ## Section E: Unbounded Monotonic Policy Epoch & Rolling-Cold Floor Dominance -/

structure PolicySnap where
  rollingCold : Nat
  epoch       : Nat
  deriving DecidableEq, Repr

def raiseRollingFloor (cur : PolicySnap) (cand : Nat) : PolicySnap :=
  if cur.rollingCold < cand then
    { rollingCold := cand, epoch := cur.epoch + 1 }
  else
    cur

theorem raiseRollingFloorMonotone (cur : PolicySnap) (cand : Nat) :
    cur.rollingCold ≤ (raiseRollingFloor cur cand).rollingCold ∧
    cur.epoch ≤ (raiseRollingFloor cur cand).epoch := by
  unfold raiseRollingFloor
  split
  · next hLt => exact ⟨Nat.le_of_lt hLt, Nat.le_succ cur.epoch⟩
  · exact ⟨Nat.le_refl _, Nat.le_refl _⟩

theorem raiseRollingFloorStreamDominance (init : PolicySnap) (cands : List Nat) :
    init.rollingCold ≤ (cands.foldl raiseRollingFloor init).rollingCold ∧
    init.epoch ≤ (cands.foldl raiseRollingFloor init).epoch := by
  induction cands generalizing init with
  | nil => exact ⟨Nat.le_refl _, Nat.le_refl _⟩
  | cons c cs ih =>
    simp only [List.foldl]
    have hStep := raiseRollingFloorMonotone init c
    have hRest := ih (raiseRollingFloor init c)
    exact ⟨Nat.le_trans hStep.1 hRest.1, Nat.le_trans hStep.2 hRest.2⟩

/-! ## Section F: Unbounded FIFO Admission Gate Mutual Exclusion & Conservation -/

structure AdmissionGate where
  active  : Nat
  waiting : List Nat
  deriving DecidableEq, Repr

def gateAcquire (g : AdmissionGate) (cid : Nat) : AdmissionGate × Bool :=
  if g.active = 0 then
    ({ active := 1, waiting := g.waiting }, true)
  else
    ({ active := g.active, waiting := g.waiting ++ [cid] }, false)

def gateRelease (g : AdmissionGate) : AdmissionGate × Option Nat :=
  match g.waiting with
  | [] => ({ active := 0, waiting := [] }, none)
  | next :: rest => ({ active := 1, waiting := rest }, some next)

theorem gateAcquirePreservesActiveLeOne (g : AdmissionGate) (cid : Nat)
    (hLe : g.active ≤ 1) :
    (gateAcquire g cid).1.active ≤ 1 := by
  unfold gateAcquire
  split
  · simp
  · exact hLe

theorem gateReleasePreservesActiveLeOne (g : AdmissionGate) :
    (gateRelease g).1.active ≤ 1 := by
  unfold gateRelease
  cases g.waiting <;> simp

theorem gateFifoOrderOnRelease (g : AdmissionGate) (first : Nat) (rest : List Nat)
    (hW : g.waiting = first :: rest) :
    (gateRelease g).2 = some first ∧ (gateRelease g).1.waiting = rest := by
  simp [gateRelease, hW]

/-! ## Section G: Unbounded Timeline Optimistic Head-Signature CAS & Closed Absorption -/

structure TimelineCell where
  rev    : Nat
  closed : Bool
  deriving DecidableEq, Repr

def timelineTryCommit (c : TimelineCell) (expectedRev : Nat) : TimelineCell × Bool :=
  if c.closed then
    (c, false)
  else if c.rev = expectedRev then
    ({ rev := c.rev + 1, closed := false }, true)
  else
    (c, false)

def timelineClose (c : TimelineCell) : TimelineCell :=
  { rev := c.rev, closed := true }

theorem timelineClosedRejectsCommits (c : TimelineCell) (exp : Nat) :
    (timelineTryCommit (timelineClose c) exp).2 = false ∧
    (timelineTryCommit (timelineClose c) exp).1.rev = c.rev := by
  simp [timelineTryCommit, timelineClose]

theorem timelineCommitMonotone (c : TimelineCell) (exp : Nat) :
    c.rev ≤ (timelineTryCommit c exp).1.rev := by
  unfold timelineTryCommit
  split
  · exact Nat.le_refl _
  · split
    · exact Nat.le_succ _
    · exact Nat.le_refl _

/-! ## Section H: Unbounded Watched-Fact Ban Cap & Five-Plane Zero-Mutex Closure -/

def mergeBanBounded (bans : List String) (fid : String) (cap : Nat) : List String :=
  if fid ∈ bans then bans
  else if bans.length < cap then bans ++ [fid]
  else bans

theorem mergeBanBoundedLength (bans : List String) (fid : String) (cap : Nat)
    (hLe : bans.length ≤ cap) :
    (mergeBanBounded bans fid cap).length ≤ cap := by
  unfold mergeBanBounded
  split
  · exact hLe
  · split
    · next hLt =>
      simp only [List.length_append, List.length_singleton]
      omega
    · exact hLe

def sumPlaneMutexes (xs : List Nat) : Nat :=
  xs.foldl (· + ·) 0

theorem fivePlanesZeroMutexClosure (xs : List Nat) (hZero : ∀ m ∈ xs, m = 0) :
    sumPlaneMutexes xs = 0 := by
  suffices h : ∀ (acc : Nat) (ys : List Nat), (∀ m ∈ ys, m = 0) → ys.foldl (· + ·) acc = acc by
    exact h 0 xs hZero
  intro acc ys hy
  induction ys generalizing acc with
  | nil => rfl
  | cons y rest ih =>
    have hY : y = 0 := hy y List.mem_cons_self
    have hR : ∀ m ∈ rest, m = 0 := fun m hm => hy m (List.mem_cons_of_mem y hm)
    simpa [List.foldl, hY] using ih acc hR

end Kontinuum.ServerCorePlanesZeroMutexClosure
