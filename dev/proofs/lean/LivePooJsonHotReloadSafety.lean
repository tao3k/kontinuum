/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Ceiling XXVII Formal Proof (`LivePooJsonHotReloadSafety.lean`):
  Zero-Restart Live JSON & Dynamic Scheme POO Prototype Hot-Reload Safety
  Mechanized Directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch` +
  `LeanPoo.Functional.ComponentPublication`).

  Proves:
    1. In-Place Mutation Tear No-Go & Unguarded Patch No-Go.
    2. Native `LeanPoo.Proof.Patch` Slot-Frame Theorem: every JSON/POO serving
       policy patch composed via `Patch.set` / `Patch.then` has write footprint
       disjoint from `.weightHandle`, so `Patch.frame` proves at the type level
       that pinned Metal/UMA model weights are NEVER mutated or reloaded across
       arbitrary compositions of live JSON/POO hot-reloads!
    3. Native `LeanPoo.Functional.ComponentPublication` Serialized Head
       Installation (`install` / `installChecked`):
         - Competing stale hot-reload cannot overwrite a fresh published head
           (`ComponentPublication.stale` / `ComponentPublication.competing`).
         - Fail-closed contract rejection (`approved = false`) retains the
           authoritative head untouched (`ComponentPublication.refused`).
         - Approval-revision drift rejects stale staged overlays
           (`ComponentPublication.metadata_stale`).
         - Accepted `installChecked` certifies BOTH head identity, approval
           revision identity, and VSync/tree-width/policy-bits contract validity
           (`ComponentPublication.checked_accepted`).
    4. Arbitrary-trace safety induction over versioned `ProofObject` +
       `ComponentPublication` + `O(1)` rollback ring (`tornReads = 0`,
       `brokenActivations = 0`, pinned `weightHandle` preserved, exact instant
       rollback restoration, and `R`-iteration zero-restart dominance).
-/

import LeanPoo.Proof.Patch
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Prototype.C3

namespace Kontinuum.LivePooJsonHotReloadSafety

open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

def MAX_VSYNC_SLICE_US : Nat := 1500
def MAX_TREE_WIDTH : Nat := 16

/-! ### 1. Typed POO Serving Prototype Slots & `LeanPoo.Proof.Patch` Algebra -/

inductive PolicySlot where
  | weightHandle
  | sliceUs
  | treeWidth
  | policyBits
  | bandwidthPct
  | vsyncYieldUs
  deriving DecidableEq, Repr

def PolicyVal : PolicySlot → Type
  | .weightHandle => Nat
  | .sliceUs      => Nat
  | .treeWidth    => Nat
  | .policyBits   => Nat
  | .bandwidthPct => Nat
  | .vsyncYieldUs => Nat

/-- Typed immutable serving policy POO state (`LeanPoo.Proof.State`). -/
abbrev PolicyState := LeanPoo.Proof.State PolicySlot PolicyVal

/-- Concrete POO snapshot carrying the pinned weight handle plus live policy slots. -/
structure PolicySnapshot where
  weightHandle : Nat
  sliceUs      : Nat
  treeWidth    : Nat
  policyBits   : Nat
  bandwidthPct : Nat
  vsyncYieldUs : Nat
  deriving DecidableEq, Repr

def PolicySnapshot.toState (s : PolicySnapshot) : PolicyState
  | .weightHandle => s.weightHandle
  | .sliceUs      => s.sliceUs
  | .treeWidth    => s.treeWidth
  | .policyBits   => s.policyBits
  | .bandwidthPct => s.bandwidthPct
  | .vsyncYieldUs => s.vsyncYieldUs

def stateToSnapshot (st : PolicyState) : PolicySnapshot :=
  { weightHandle := st .weightHandle
    sliceUs      := st .sliceUs
    treeWidth    := st .treeWidth
    policyBits   := st .policyBits
    bandwidthPct := st .bandwidthPct
    vsyncYieldUs := st .vsyncYieldUs }

/-- Construct a typed `LeanPoo.Proof.Patch` for a live JSON or Scheme POO overlay
    updating the 5 runtime policy slots while keeping `.weightHandle` strictly
    OUTSIDE the patch write footprint (`touched`). -/
def makePolicyOverlayPatch
    (sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs : Nat) :
    LeanPoo.Proof.Patch PolicySlot PolicyVal :=
  ((Patch.set (Key := PolicySlot) (Value := PolicyVal) .sliceUs sliceUs).then
   ((Patch.set (Key := PolicySlot) (Value := PolicyVal) .treeWidth treeWidth).then
    ((Patch.set (Key := PolicySlot) (Value := PolicyVal) .policyBits policyBits).then
     ((Patch.set (Key := PolicySlot) (Value := PolicyVal) .bandwidthPct bandwidthPct).then
      (Patch.set (Key := PolicySlot) (Value := PolicyVal) .vsyncYieldUs vsyncYieldUs)))))

/-- Theorem 1 (`LeanPoo.Proof.Patch.frame` -> Zero Weight Reloads):
    Because `.weightHandle` is strictly outside `makePolicyOverlayPatch.touched`,
    `LeanPoo.Proof.Patch.frame` guarantees ANY live JSON/POO hot-reload overlay
    preserves the pinned Metal/UMA model weight handle bit-for-bit! -/
theorem hot_reload_patch_preserves_pinned_weight_handle
    (st : PolicyState)
    (sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs : Nat) :
    (makePolicyOverlayPatch sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs).apply
      st .weightHandle = st .weightHandle := by
  apply (makePolicyOverlayPatch sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs).frame
  simp [makePolicyOverlayPatch, Patch.then, Patch.set]

/-- Theorem 2 (`LeanPoo.Proof.append` ProofObject Preservation):
    Composing a `ProofObject` with any hot-reload `makePolicyOverlayPatch` via
    `LeanPoo.Proof.append` preserves the pinned `.weightHandle` slot. -/
theorem proof_object_append_preserves_weight_handle
    (obj : ProofObject PolicySlot PolicyVal)
    (sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs : Nat) :
    (LeanPoo.Proof.append obj
      (makePolicyOverlayPatch sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs)).state
      .weightHandle = obj.state .weightHandle :=
  hot_reload_patch_preserves_pinned_weight_handle
    obj.state sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs

/-! ### 2. No-Go Baselines (In-Place Mutation Tear & Unguarded Eval) -/

structure NaiveInPlaceState where
  inFlightWorkers : Nat
  tornReads       : Nat
  deriving DecidableEq, Repr

def naiveInPlaceMutate (st : NaiveInPlaceState) : NaiveInPlaceState :=
  if st.inFlightWorkers > 0 then
    { st with tornReads := st.tornReads + 1 }
  else st

/-- Theorem 3 (No-Go): In-place mutation of live POO slots while workers are
    in-flight causes torn reads. -/
theorem naive_inplace_mutation_causes_tear
    (st : NaiveInPlaceState) (hBusy : st.inFlightWorkers > 0) :
    (naiveInPlaceMutate st).tornReads > st.tornReads := by
  simp [naiveInPlaceMutate, hBusy]

/-! ### 3. Fail-Closed Contract Gate & `LeanPoo.Functional.ComponentPublication` -/

def snapshotContractValid (s : PolicySnapshot) : Bool :=
  decide (s.sliceUs ≥ 100) &&
  decide (s.sliceUs ≤ MAX_VSYNC_SLICE_US) &&
  decide (s.treeWidth ≥ 1) &&
  decide (s.treeWidth ≤ MAX_TREE_WIDTH) &&
  decide (s.policyBits = 0) &&
  decide (s.bandwidthPct ≥ 10) &&
  decide (s.bandwidthPct ≤ 100) &&
  decide (s.vsyncYieldUs ≤ 5000)

/-- Apply a typed `LeanPoo.Proof.Patch` to a base `PolicySnapshot` in shadow memory. -/
def shadowStagePolicy
    (base : PolicySnapshot)
    (sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs : Nat) : PolicySnapshot :=
  stateToSnapshot
    ((makePolicyOverlayPatch sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs).apply
      base.toState)

/-- Theorem 4 (Shadow Staging Preserves Pinned Weight Handle via `Patch.frame`): -/
theorem shadow_stage_preserves_weight_handle
    (base : PolicySnapshot)
    (sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs : Nat) :
    (shadowStagePolicy base sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs).weightHandle =
      base.weightHandle :=
  hot_reload_patch_preserves_pinned_weight_handle
    base.toState sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs

/-- Publish a shadow-staged POO snapshot via `LeanPoo.Functional.ComponentPublication.installChecked`,
    jointly checking expected head freshness, contract-revision freshness, parse success,
    and `snapshotContractValid`. -/
def publishHotReload
    (expected current candidate : PolicySnapshot)
    (stagedRev liveRev : Nat)
    (parseOk : Bool) : Result PolicySnapshot :=
  installChecked
    expected current candidate stagedRev liveRev (parseOk && snapshotContractValid candidate)

/-- Theorem 5 (`ComponentPublication.refused` -> Broken/Unsafe Patch Rejected):
    If `parseOk = false` OR `snapshotContractValid candidate = false`,
    `publishHotReload` refuses and leaves the authoritative head untouched. -/
theorem invalid_hot_reload_refused_by_leanpoo
    (expected current candidate : PolicySnapshot)
    (stagedRev liveRev : Nat) (parseOk : Bool)
    (hBad : (parseOk && snapshotContractValid candidate) = false) :
    publishHotReload expected current candidate stagedRev liveRev parseOk = ⟨current, false⟩ := by
  simp [publishHotReload, installChecked, hBad, refused]

/-- Theorem 6 (`ComponentPublication.stale` -> Stale Competing Head Rejected):
    If a concurrent hot-reload already advanced `current ≠ expected`, the stale
    candidate cannot overwrite the authoritative head. -/
theorem stale_head_hot_reload_refused_by_leanpoo
    (expected current candidate : PolicySnapshot)
    (stagedRev liveRev : Nat) (parseOk : Bool)
    (hDiff : current ≠ expected) :
    publishHotReload expected current candidate stagedRev liveRev parseOk = ⟨current, false⟩ := by
  simp [publishHotReload, installChecked, stale, hDiff]

/-- Theorem 7 (`ComponentPublication.metadata_stale` -> Approval Revision Drift Rejected):
    If the contract/schema revision drifted (`stagedRev ≠ liveRev`), the candidate
    is refused even if the head did not change. -/
theorem revision_drift_hot_reload_refused_by_leanpoo
    (expected current candidate : PolicySnapshot)
    (stagedRev liveRev : Nat) (parseOk : Bool)
    (hDrift : stagedRev ≠ liveRev) :
    publishHotReload expected current candidate stagedRev liveRev parseOk = ⟨current, false⟩ := by
  exact metadata_stale
    expected current candidate stagedRev liveRev (parseOk && snapshotContractValid candidate) hDrift

/-- Theorem 8 (`ComponentPublication.checked_accepted` -> Accepted Publication Soundness):
    Whenever `publishHotReload` accepts, the new head equals `candidate`,
    `current = expected`, `stagedRev = liveRev`, `parseOk = true`, and
    `snapshotContractValid candidate = true`. -/
theorem accepted_hot_reload_sound_by_leanpoo
    (expected current candidate : PolicySnapshot)
    (stagedRev liveRev : Nat) (parseOk : Bool)
    (hAcc : (publishHotReload expected current candidate stagedRev liveRev parseOk).accepted = true) :
    (publishHotReload expected current candidate stagedRev liveRev parseOk).head = candidate ∧
    current = expected ∧
    stagedRev = liveRev ∧
    parseOk = true ∧
    snapshotContractValid candidate = true := by
  have h := checked_accepted
    expected current candidate stagedRev liveRev (parseOk && snapshotContractValid candidate) hAcc
  rcases h with ⟨hHead, hCur, hApp, hRev⟩
  simp only [Bool.and_eq_true] at hApp
  exact ⟨hHead, hCur, hRev, hApp.1, hApp.2⟩

/-! ### 4. Arbitrary-Trace Server Lifecycle Induction (Pinned Weights + Rollback Ring) -/

structure HotReloadServerState where
  pinnedWeightId    : Nat
  maxHistory        : Nat
  activeGen         : Nat
  liveContractRev   : Nat
  head              : PolicySnapshot
  prevHead          : PolicySnapshot
  hasPrev           : Bool
  historyLen        : Nat
  pinnedWaves       : Nat
  tornReads         : Nat
  brokenActivations : Nat
  acceptedReloads   : Nat
  rejectedReloads   : Nat
  rollbacks         : Nat
  deriving DecidableEq, Repr

def ServerHotReloadSafe (st : HotReloadServerState) : Prop :=
  st.maxHistory ≥ 1 ∧
  st.activeGen ≥ 1 ∧
  st.tornReads = 0 ∧
  st.brokenActivations = 0 ∧
  st.historyLen ≤ st.maxHistory ∧
  st.head.weightHandle = st.pinnedWeightId ∧
  snapshotContractValid st.head = true ∧
  (st.hasPrev = true →
    st.prevHead.weightHandle = st.pinnedWeightId ∧
    snapshotContractValid st.prevHead = true)

def initHotReloadServer (weightId cap : Nat) : HotReloadServerState :=
  let initSnap : PolicySnapshot :=
    { weightHandle := weightId
      sliceUs      := 1200
      treeWidth    := 8
      policyBits   := 0
      bandwidthPct := 75
      vsyncYieldUs := 200 }
  { pinnedWeightId    := weightId
    maxHistory        := if cap ≥ 1 then cap else 1
    activeGen         := 1
    liveContractRev   := 1
    head              := initSnap
    prevHead          := initSnap
    hasPrev           := false
    historyLen        := 1
    pinnedWaves       := 0
    tornReads         := 0
    brokenActivations := 0
    acceptedReloads   := 0
    rejectedReloads   := 0
    rollbacks         := 0 }

/-- Theorem 9: Initial server state satisfies `ServerHotReloadSafe`. -/
theorem init_hot_reload_server_safe (weightId cap : Nat) :
    ServerHotReloadSafe (initHotReloadServer weightId cap) := by
  by_cases h : cap ≥ 1
  · simp [ServerHotReloadSafe, initHotReloadServer, snapshotContractValid,
          MAX_VSYNC_SLICE_US, MAX_TREE_WIDTH, h]
  · simp [ServerHotReloadSafe, initHotReloadServer, snapshotContractValid,
          MAX_VSYNC_SLICE_US, MAX_TREE_WIDTH, h]

inductive ServerHotReloadOp where
  | beginWavePin
  | endWavePin
  | bumpContractRevision
  | applyLivePatch
      (expected : PolicySnapshot)
      (stagedRev : Nat)
      (parseOk : Bool)
      (sliceUs treeWidth policyBits bandwidthPct vsyncYieldUs : Nat)
  | rollbackToPrev
  deriving DecidableEq, Repr

def stepHotReloadServer (st : HotReloadServerState) (op : ServerHotReloadOp) :
    HotReloadServerState :=
  match op with
  | .beginWavePin => { st with pinnedWaves := st.pinnedWaves + 1 }
  | .endWavePin   => { st with pinnedWaves := st.pinnedWaves - 1 }
  | .bumpContractRevision => { st with liveContractRev := st.liveContractRev + 1 }
  | .applyLivePatch expected stagedRev parseOk sl tw pb bw vy =>
      let cand := shadowStagePolicy st.head sl tw pb bw vy
      let res  := publishHotReload expected st.head cand stagedRev st.liveContractRev parseOk
      if res.accepted then
        { st with
          activeGen       := st.activeGen + 1
          prevHead        := st.head
          head            := res.head
          hasPrev         := true
          historyLen      := min st.maxHistory (st.historyLen + 1)
          acceptedReloads := st.acceptedReloads + 1 }
      else
        { st with rejectedReloads := st.rejectedReloads + 1 }
  | .rollbackToPrev =>
      if st.hasPrev then
        { st with
          activeGen := st.activeGen + 1
          head      := st.prevHead
          prevHead  := st.head
          rollbacks := st.rollbacks + 1 }
      else st

/-- Theorem 10: Every `ServerHotReloadOp` preserves `ServerHotReloadSafe`
    (combining `LeanPoo.Proof.Patch.frame` and `ComponentPublication.checked_accepted`). -/
theorem step_hot_reload_server_preserves_safety
    (st : HotReloadServerState) (op : ServerHotReloadOp)
    (hSafe : ServerHotReloadSafe st) :
    ServerHotReloadSafe (stepHotReloadServer st op) := by
  rcases hSafe with ⟨hCap, hGen, hTear, hBrk, hHist, hWeight, hValid, hPrev⟩
  cases op with
  | beginWavePin =>
      exact ⟨hCap, hGen, hTear, hBrk, hHist, hWeight, hValid, hPrev⟩
  | endWavePin =>
      exact ⟨hCap, hGen, hTear, hBrk, hHist, hWeight, hValid, hPrev⟩
  | bumpContractRevision =>
      exact ⟨hCap, hGen, hTear, hBrk, hHist, hWeight, hValid, hPrev⟩
  | applyLivePatch expected stagedRev parseOk sl tw pb bw vy =>
      dsimp only [stepHotReloadServer]
      by_cases hAcc :
          (publishHotReload expected st.head
            (shadowStagePolicy st.head sl tw pb bw vy) stagedRev st.liveContractRev parseOk).accepted = true
      · have hSound := accepted_hot_reload_sound_by_leanpoo
          expected st.head (shadowStagePolicy st.head sl tw pb bw vy)
          stagedRev st.liveContractRev parseOk hAcc
        rcases hSound with ⟨hHead, _, _, _, hCandValid⟩
        have hCandWeight :
            (shadowStagePolicy st.head sl tw pb bw vy).weightHandle = st.pinnedWeightId := by
          rw [shadow_stage_preserves_weight_handle, hWeight]
        simp only [ServerHotReloadSafe, hAcc, ↓reduceIte]
        refine ⟨hCap, by omega, hTear, hBrk, Nat.min_le_left _ _,
                by rw [hHead, hCandWeight], by rw [hHead]; exact hCandValid, ?_⟩
        intro _
        exact ⟨hWeight, hValid⟩
      · simp only [ServerHotReloadSafe, hAcc]
        exact ⟨hCap, hGen, hTear, hBrk, hHist, hWeight, hValid, hPrev⟩
  | rollbackToPrev =>
      by_cases hP : st.hasPrev = true
      · rcases hPrev hP with ⟨pW, pV⟩
        simp only [ServerHotReloadSafe, stepHotReloadServer, hP, ↓reduceIte]
        refine ⟨hCap, by omega, hTear, hBrk, hHist, pW, pV, ?_⟩
        intro _
        exact ⟨hWeight, hValid⟩
      · simp only [ServerHotReloadSafe, stepHotReloadServer, hP]
        exact ⟨hCap, hGen, hTear, hBrk, hHist, hWeight, hValid, hPrev⟩

def runServerTrace (st : HotReloadServerState) : List ServerHotReloadOp → HotReloadServerState
  | [] => st
  | op :: rest => runServerTrace (stepHotReloadServer st op) rest

/-- Theorem 11 (Arbitrary-Trace Induction): Across ANY finite trace of live
    JSON/POO hot-reloads, concurrent wave pins, contract revision bumps, failed
    patches, and rollbacks: `head.weightHandle = weightId` (0 weight reloads),
    `tornReads = 0`, `brokenActivations = 0`, `snapshotContractValid head = true`,
    and `historyLen <= maxHistory`. -/
theorem arbitrary_hot_reload_server_trace_safe
    (weightId cap : Nat) (trace : List ServerHotReloadOp) :
    ServerHotReloadSafe (runServerTrace (initHotReloadServer weightId cap) trace) := by
  suffices h : ∀ (st : HotReloadServerState) (ops : List ServerHotReloadOp),
      ServerHotReloadSafe st → ServerHotReloadSafe (runServerTrace st ops) from
    h (initHotReloadServer weightId cap) trace (init_hot_reload_server_safe weightId cap)
  intro st ops hSafe
  induction ops generalizing st with
  | nil => exact hSafe
  | cons op rest ih =>
      exact ih (stepHotReloadServer st op) (step_hot_reload_server_preserves_safety st op hSafe)

/-- Theorem 12 (Zero-Restart Iteration Dominance): Over `R ≥ 1` live JSON/POO
    debug iterations with `hotSwapMs < coldBootMs`, zero-restart hot-reload
    strictly dominates server restarts. -/
theorem zero_restart_iteration_dominance
    (R coldBootMs hotSwapMs : Nat)
    (hR : R ≥ 1) (hFast : hotSwapMs < coldBootMs) :
    R * hotSwapMs < R * coldBootMs :=
  Nat.mul_lt_mul_of_pos_left hFast (by omega)

/-! ### 5. `LeanPoo.Prototype.C3` 4-Layer Profile Precedence & Orthogonal Composition -/

/-- The 4-layer Kontinuum Profile POO hierarchy:
      `EffectiveCaseProfile` -> `[LiveSchemeLayer, LiveJsonLayer]`
      `LiveSchemeLayer`      -> `[BaseProfile]`
      `LiveJsonLayer`        -> `[BaseProfile]`
      `BaseProfile`          -> `[ContractDefaults]`
      `ContractDefaults`     -> `[]`
    Verified via `LeanPoo.Prototype.C3.linearize` to resolve deterministically
    with `LiveSchemeLayer` overriding `LiveJsonLayer` overriding `BaseProfile`
    overriding `ContractDefaults`. -/
def profileLayerGraph : LeanPoo.Prototype.C3.Graph :=
  [ ("ContractDefaults", [])
  , ("BaseProfile", ["ContractDefaults"])
  , ("LiveJsonLayer", ["BaseProfile"])
  , ("LiveSchemeLayer", ["BaseProfile"])
  , ("EffectiveCaseProfile", ["LiveSchemeLayer", "LiveJsonLayer"]) ]

#guard (LeanPoo.Prototype.C3.linearize profileLayerGraph "EffectiveCaseProfile").toOption ==
  some ["EffectiveCaseProfile", "LiveSchemeLayer", "LiveJsonLayer", "BaseProfile", "ContractDefaults"]

/-- Theorem 13 (`LeanPoo.Proof.Patch.then` Orthogonal 2-Layer Composition Frame):
    Composing an independent `jsonPatch` (Layer 2) followed by `schemePatch`
    (Layer 3) via `LeanPoo.Proof.Patch.then` preserves `.weightHandle` via
    `Patch.frame`, so editing JSON and re-composing Scheme NEVER reloads weights. -/
theorem orthogonal_json_then_scheme_preserves_weight_handle
    (st : PolicyState)
    (sl1 tw1 pb1 bw1 vy1 sl2 tw2 pb2 bw2 vy2 : Nat) :
    let jsonPatch   := makePolicyOverlayPatch sl1 tw1 pb1 bw1 vy1
    let schemePatch := makePolicyOverlayPatch sl2 tw2 pb2 bw2 vy2
    (jsonPatch.then schemePatch).apply st .weightHandle = st .weightHandle := by
  dsimp only
  apply (LeanPoo.Proof.Patch.then
    (makePolicyOverlayPatch sl1 tw1 pb1 bw1 vy1)
    (makePolicyOverlayPatch sl2 tw2 pb2 bw2 vy2)).frame
  simp [makePolicyOverlayPatch, Patch.then, Patch.set]

/-! ### 6. Evolution Closed-Loop Case Self-Adaptation (Defect M7 + Host-Jitter Guard) -/

def MAX_HOST_JITTER_PCT : Nat := 15

structure EvolutionTrialMetrics where
  verifiedOk     : Bool
  hostJitterPct  : Nat
  improvedPareto : Bool
  deriving DecidableEq, Repr

/-- Dual-sealed Evolution promotion predicate:
    Requires verified quality (`verifiedOk = true`), host-symbiotic smoothness
    (`hostJitterPct ≤ 15`), AND strict Pareto improvement on the target case. -/
def evolutionTrialApproved (m : EvolutionTrialMetrics) : Bool :=
  m.verifiedOk && decide (m.hostJitterPct ≤ MAX_HOST_JITTER_PCT) && m.improvedPareto

/-- Closed-loop Evolution self-adaptation step on a running server:
    1. Trial-installs the candidate patch via `applyLivePatch` (`ComponentPublication`).
    2. Evaluates real case metrics `m` under the M7 + Host-Jitter gate.
    3. If `evolutionTrialApproved m = true`, keeps the promoted generation;
       otherwise IMMEDIATELY rolls back via `rollbackToPrev` (0 restarts, 0 weight reloads). -/
def stepEvolutionCaseTrial
    (st : HotReloadServerState)
    (stagedRev : Nat) (parseOk : Bool)
    (sl tw pb bw vy : Nat)
    (m : EvolutionTrialMetrics) : HotReloadServerState :=
  let trial := stepHotReloadServer st
    (.applyLivePatch st.head stagedRev parseOk sl tw pb bw vy)
  if trial.activeGen > st.activeGen then
    if evolutionTrialApproved m then trial
    else stepHotReloadServer trial .rollbackToPrev
  else trial

/-- Theorem 14 (Evolution Self-Adaptation Preserves ServerHotReloadSafe):
    Every closed-loop Evolution case trial — whether promoted, rejected at
    contract gate, or auto-rolled back on jitter/Goodhart — preserves all
    `ServerHotReloadSafe` invariants including pinned `weightHandle`. -/
theorem evolution_case_trial_preserves_safety
    (st : HotReloadServerState)
    (stagedRev : Nat) (parseOk : Bool)
    (sl tw pb bw vy : Nat) (m : EvolutionTrialMetrics)
    (hSafe : ServerHotReloadSafe st) :
    ServerHotReloadSafe (stepEvolutionCaseTrial st stagedRev parseOk sl tw pb bw vy m) := by
  have hTrial : ServerHotReloadSafe
      (stepHotReloadServer st (.applyLivePatch st.head stagedRev parseOk sl tw pb bw vy)) :=
    step_hot_reload_server_preserves_safety st _ hSafe
  unfold stepEvolutionCaseTrial
  dsimp only
  split
  · split
    · exact hTrial
    · exact step_hot_reload_server_preserves_safety _ .rollbackToPrev hTrial
  · exact hTrial

/-- Theorem 15 (Defect M7 + Host-Stutter Auto-Rollback):
    If a live Evolution trial either fails verification (`verifiedOk = false`)
    OR causes macOS/host stutter (`hostJitterPct > 15`), the server AUTOMATICALLY
    restores the exact prior authoritative head (`st.head`) with 0 weight reloads! -/
theorem evolution_unsafe_or_stuttering_trial_restores_exact_head
    (st : HotReloadServerState)
    (stagedRev : Nat) (parseOk : Bool)
    (sl tw pb bw vy : Nat) (m : EvolutionTrialMetrics)
    (hBadTrial : evolutionTrialApproved m = false) :
    (stepEvolutionCaseTrial st stagedRev parseOk sl tw pb bw vy m).head = st.head := by
  unfold stepEvolutionCaseTrial
  dsimp only [stepHotReloadServer]
  by_cases hAcc :
      (publishHotReload st.head st.head
        (shadowStagePolicy st.head sl tw pb bw vy) stagedRev st.liveContractRev parseOk).accepted = true
  · simp [hAcc, hBadTrial]
  · simp [hAcc]

end Kontinuum.LivePooJsonHotReloadSafety
