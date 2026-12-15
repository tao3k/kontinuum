/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Ceiling XXXV Formal Safety Proofs (Lean 4 + tao3k/lean-poo):
  Unified Cross-Plane Bi-Temporal Fact Fence, Live L1->L2 Prefix-Anchored
  Escalation, Durable A/B CRC32C Provenance-Gated Decision PackStore Hydration,
  and Multi-Owner Yuanxu Benchmark Exclusion.
-/
import LeanPoo.Proof.Patch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace UnifiedDecisionEscalationAndDurablePackstore

open LeanPoo.Proof

/-- Unboxed 52-bit causal cone intersection check. -/
def coneIntersects (dirtyMask entryCone : Nat) : Bool :=
  (dirtyMask &&& entryCone) != 0

/-- 4-tuple epistemic provenance seal for durable decision packstore. -/
structure ProvenanceSeal where
  modelDigest    : Nat
  headKindDigest : Nat
  abiDigest      : Nat
  policyEpoch    : Nat
deriving DecidableEq, Repr

/-- Unified cross-plane state coupling text L0 (`PostBandwidthLiveBridge`),
    structured DecisionHead L0 (`EpistemicDecisionCollapse`), and Wave-15
    epoch-bound M29c prefix anchor. -/
structure CrossPlaneState where
  textDirtyMask     : Nat
  decisionDirtyMask : Nat
  textWorldEpoch    : Nat
  decisionWorldEpoch : Nat
  prefixBoundEpoch  : Nat
  policyEpoch       : Nat
deriving DecidableEq, Repr

/-- Cross-plane coherence invariant: text L0 and decision L0 share identical
    causal dirty masks and world epochs. -/
def crossPlaneCoherent (s : CrossPlaneState) : Prop :=
  s.textDirtyMask = s.decisionDirtyMask ∧
  s.textWorldEpoch = s.decisionWorldEpoch

/-- Atomic cross-plane bi-temporal fact mutation fence: updates BOTH text L0
    and decision L0 dirty masks and world epochs together. -/
def applyCrossPlaneFactMutation (s : CrossPlaneState) (factMask : Nat) : CrossPlaneState :=
  { s with
    textDirtyMask      := s.textDirtyMask ||| factMask
    decisionDirtyMask  := s.decisionDirtyMask ||| factMask
    textWorldEpoch     := s.textWorldEpoch + 1
    decisionWorldEpoch := s.decisionWorldEpoch + 1 }

/-- A Wave-15 M29c prefix anchor is valid only if its bound world epoch equals
    the active decision world epoch. -/
def prefixAnchorValid (s : CrossPlaneState) : Bool :=
  s.prefixBoundEpoch == s.decisionWorldEpoch

/-- Outcome of L1 evaluation with optional automatic L2 prefix-anchored escalation. -/
inductive EscalationTier where
  | l0Hit
  | l1Certified
  | l2AutoEscalated
  | l2MarkerOnly
deriving DecidableEq, Repr

structure EvalOutcome where
  tier       : EscalationTier
  gpuInvoked : Bool
  l0Sealed   : Bool
deriving DecidableEq, Repr

def evaluateTier1WithEscalation (winProbBp minConfBp sealThrBp : Nat)
    (autoEscalate : Bool) (evalWorld curWorld : Nat) : EvalOutcome :=
  if minConfBp > 0 && winProbBp < minConfBp then
    if autoEscalate then
      { tier := .l2AutoEscalated, gpuInvoked := true, l0Sealed := false }
    else
      { tier := .l2MarkerOnly, gpuInvoked := true, l0Sealed := false }
  else
    let canSeal := decide (winProbBp >= sealThrBp) && decide (evalWorld == curWorld)
    { tier := .l1Certified, gpuInvoked := true, l0Sealed := canSeal }

/-- Durable A/B PackStore hydration decision for a single decision entry. -/
def canHydrateEntry (crcOk : Bool) (storedSeal liveSeal : ProvenanceSeal)
    (liveDirtyMask entryCone : Nat) : Bool :=
  crcOk && decide (storedSeal = liveSeal) && !(coneIntersects liveDirtyMask entryCone)

/-- Post-hydration Request #1 tier dispatch. -/
def requestOneAfterHydrate (hydrated : Bool) (winProbBp minConfBp : Nat) : EvalOutcome :=
  if hydrated && decide (winProbBp >= minConfBp) then
    { tier := .l0Hit, gpuInvoked := false, l0Sealed := true }
  else
    { tier := .l1Certified, gpuInvoked := true, l0Sealed := false }

/-- Theorem 1: Atomic cross-plane fact mutation preserves exact coherence across
    text L0 and structured DecisionHead L0 AND invalidates prior prefix anchor. -/
theorem thm_cross_plane_mutation_fences_both_planes
    (s : CrossPlaneState) (factMask : Nat)
    (hCoh : crossPlaneCoherent s)
    (hPfx : s.prefixBoundEpoch <= s.decisionWorldEpoch) :
    let s' := applyCrossPlaneFactMutation s factMask
    crossPlaneCoherent s' ∧ prefixAnchorValid s' = false := by
  rcases hCoh with ⟨hMask, hEp⟩
  simp only [applyCrossPlaneFactMutation, crossPlaneCoherent, prefixAnchorValid]
  refine ⟨⟨?_, ?_⟩, ?_⟩
  · rw [hMask]
  · rw [hEp]
  · apply beq_false_of_ne
    omega

/-- Theorem 2: Disjoint-cone entries remain clean under cross-plane fact mutation. -/
theorem thm_cross_plane_disjoint_cone_preserved
    (s : CrossPlaneState) (factMask entryCone : Nat)
    (hCoh : crossPlaneCoherent s)
    (hClean : coneIntersects s.decisionDirtyMask entryCone = false)
    (hDisj  : (factMask &&& entryCone) = 0) :
    let s' := applyCrossPlaneFactMutation s factMask
    coneIntersects s'.textDirtyMask entryCone = false ∧
    coneIntersects s'.decisionDirtyMask entryCone = false := by
  rcases hCoh with ⟨hMask, _⟩
  simp only [applyCrossPlaneFactMutation, coneIntersects, bne_eq_false_iff_eq] at hClean ⊢
  have hAnd : (s.decisionDirtyMask ||| factMask) &&& entryCone = 0 := by
    apply Nat.eq_of_testBit_eq
    intro i
    simp only [Nat.testBit_and, Nat.testBit_or, Nat.zero_testBit]
    have h1 : (s.decisionDirtyMask &&& entryCone).testBit i = false := by
      rw [hClean]; exact Nat.zero_testBit i
    have h2 : (factMask &&& entryCone).testBit i = false := by
      rw [hDisj]; exact Nat.zero_testBit i
    simp only [Nat.testBit_and] at h1 h2
    cases hC : entryCone.testBit i
    · simp
    · simp [hC] at h1 h2
      simp [h1, h2]
  constructor
  · rw [hMask]; exact hAnd
  · exact hAnd

/-- Theorem 3: Uncertain Tier-1 decisions escalated to Tier-2 (`autoEscalate = true`
    or `false`) NEVER seal into L0 (`l0Sealed = false`). -/
theorem thm_l2_auto_escalation_never_seals_l0
    (winProbBp minConfBp sealThrBp evalWorld curWorld : Nat)
    (autoEscalate : Bool)
    (hPos : minConfBp > 0)
    (hLow : winProbBp < minConfBp) :
    (evaluateTier1WithEscalation winProbBp minConfBp sealThrBp autoEscalate evalWorld curWorld).l0Sealed = false := by
  unfold evaluateTier1WithEscalation
  have hCond : (minConfBp > 0 && winProbBp < minConfBp) = true := by
    simp [hPos, hLow]
  rw [hCond]
  cases autoEscalate <;> rfl

/-- Theorem 4: Durable A/B PackStore hydration fails closed on any CRC corruption,
    provenance drift (model/head/abi/policy), or dirty causal cone. -/
theorem thm_durable_packstore_provenance_and_crc_gate
    (crcOk : Bool) (storedSeal liveSeal : ProvenanceSeal)
    (liveDirtyMask entryCone : Nat)
    (hFail : crcOk = false ∨ storedSeal ≠ liveSeal ∨ coneIntersects liveDirtyMask entryCone = true) :
    canHydrateEntry crcOk storedSeal liveSeal liveDirtyMask entryCone = false := by
  unfold canHydrateEntry
  rcases hFail with hCrc | hSeal | hDirty
  · simp [hCrc]
  · simp [hSeal]
  · simp [hDirty]

/-- Theorem 5: Valid durable hydration enables Request #1 after cold restart to
    serve at Tier-0 with zero GPU dispatch (`gpuInvoked = false`). -/
theorem thm_durable_hydration_enables_zero_gpu_request_one
    (storedSeal liveSeal : ProvenanceSeal)
    (liveDirtyMask entryCone winProbBp minConfBp : Nat)
    (hSeal : storedSeal = liveSeal)
    (hClean : coneIntersects liveDirtyMask entryCone = false)
    (hConf : winProbBp >= minConfBp) :
    let hydrated := canHydrateEntry true storedSeal liveSeal liveDirtyMask entryCone
    let out := requestOneAfterHydrate hydrated winProbBp minConfBp
    out.tier = .l0Hit ∧ out.gpuInvoked = false := by
  have hHyd : canHydrateEntry true storedSeal liveSeal liveDirtyMask entryCone = true := by
    simp [canHydrateEntry, hSeal, hClean]
  simp [requestOneAfterHydrate, hHyd, hConf]

/-- Multi-owner Yuanxu Benchmarks mount model (`Benchmarks.decision-collapse` +
    hardware-agnostic `Benchmarks.decision-head` composed with any
    `Profiles.platforms` `HardwareProfileConfigType` via `.mix`). -/
inductive MountOwner where
  | stdAlgorithms
  | serverHttp
  | benchDecisionCollapse
  | benchDecisionHead
  | proofsLean
deriving DecidableEq, Repr

def isBenchmarkOwner : MountOwner -> Bool
  | .benchDecisionCollapse => true
  | .benchDecisionHead     => true
  | _                      => false

def inProdBuild (m : MountOwner) : Bool :=
  match m with
  | .stdAlgorithms => true
  | _              => false

/-- Theorem 6: Multi-owner `Benchmarks` selection is strictly disjoint from
    default top-level production build (`.make-spec-without`). -/
theorem thm_multi_owner_benchmarks_disjoint_from_prod (m : MountOwner) :
    !(inProdBuild m && isBenchmarkOwner m) = true := by
  cases m <;> rfl

/-- POO Patch-Frame Safety (`tao3k/lean-poo`): binding ANY hardware backend
    profile (`apple-metal`, `cuda`, `rocm`, `cpu`) onto a hardware-agnostic
    DecisionHead scenario via `.mix` never alters `excludedFromProd`. -/
inductive BenchField where
  | excludedFromProd
  | hardwareBackendId
deriving DecidableEq, Repr

abbrev BenchSlotVal : BenchField -> Type := fun _ => Nat

def bindHardwareProfilePatch (backendId : Nat) : LeanPoo.Proof.Patch BenchField BenchSlotVal :=
  LeanPoo.Proof.Patch.set (Key := BenchField) (Value := BenchSlotVal) .hardwareBackendId backendId

def sealProdExclusionPatch : LeanPoo.Proof.Patch BenchField BenchSlotVal :=
  LeanPoo.Proof.Patch.set (Key := BenchField) (Value := BenchSlotVal) .excludedFromProd 1

theorem thm_poo_bench_patch_frame_preserves_exclusion
    (s : (k : BenchField) -> BenchSlotVal k)
    (backendId : Nat) :
    ((sealProdExclusionPatch.then (bindHardwareProfilePatch backendId)).apply s)
      BenchField.excludedFromProd = 1 := by
  have hFrame :
      ((bindHardwareProfilePatch backendId).apply (sealProdExclusionPatch.apply s))
        BenchField.excludedFromProd =
      (sealProdExclusionPatch.apply s) BenchField.excludedFromProd := by
    apply (bindHardwareProfilePatch backendId).frame
    simp [bindHardwareProfilePatch, LeanPoo.Proof.Patch.set]
  simpa [LeanPoo.Proof.Patch.then, sealProdExclusionPatch,
         LeanPoo.Proof.Patch.set, LeanPoo.Proof.Patch.apply] using hFrame

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: unifiedDecisionPackstoreEscalationEntry
  proves: [
    thm_cross_plane_mutation_fences_both_planes,
    thm_cross_plane_disjoint_cone_preserved,
    thm_l2_auto_escalation_never_seals_l0,
    thm_durable_packstore_provenance_and_crc_gate,
    thm_durable_hydration_enables_zero_gpu_request_one,
    thm_multi_owner_benchmarks_disjoint_from_prod,
    thm_poo_bench_patch_frame_preserves_exclusion
  ]

end UnifiedDecisionEscalationAndDurablePackstore

#eval IO.println "LEAN_POO_F35_UNIFIED_ESCALATION_PACKSTORE_OK"
