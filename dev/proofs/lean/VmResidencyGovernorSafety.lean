/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs for Zero-Legacy Continuation-VM, External-Draft,
  Spec-Tree, Prefix-Admission, Checkpoint-Pin & Epistemic-Backbone Residency
  Governance (`REQ-DELC-54`, `RT-167..RT-173`).

  Strictly owns UNBOUNDED algebraic, order-theoretic, C4-linearization, and
  arbitrary-list patch-composition properties directly on `tao3k/lean-poo`.
  Bounded concurrent runtime interleavings are verified orthogonally in
  `dev/proofs/quint/vm_residency_governor_spec.qnt`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

namespace Kontinuum.VmResidencyZeroLegacySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Linearization of DefaultVmResidencyPolicy < VmResidencyPolicy < VmResidencyBase (RT-173)
-- ============================================================================

def vmResidencyC4Graph : Graph :=
  ⟨[
    ⟨"DefaultVmResidencyPolicy", [["VmResidencyPolicy"]], false⟩,
    ⟨"VmResidencyPolicy",        [["VmResidencyBase"]],   false⟩,
    ⟨"VmResidencyBase",          [],                      true⟩
  ]⟩

theorem c4_vm_residency_policy_verified :
    (linearizeVerified vmResidencyC4Graph "DefaultVmResidencyPolicy").toOption.map (·.output)
      = some ["DefaultVmResidencyPolicy", "VmResidencyPolicy", "VmResidencyBase"] := by
  native_decide

theorem c4_vm_residency_policy_head_strict :
    ((linearizeVerified vmResidencyC4Graph "DefaultVmResidencyPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "DefaultVmResidencyPolicy" := by
  native_decide

-- ============================================================================
-- 2. 5-Mode Precedence Lattice (RT-173)
--    zero-gpu-epistemic-closure (0) < fail-closed-breaker-deny (1)
--    < replay-only-demotion (2) < pressure-contracted-vm (3) < adaptive-full-vm (4)
--    (lower rank = higher strict priority)
-- ============================================================================

def classifyVmModeRank (zeroGpu admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if zeroGpu = true then 0
  else if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 1
  else if lvl = 2 then 2
  else if lvl = 1 then 3
  else 4

theorem zero_gpu_closure_strictly_dominates
    (admitGpu memAdmit : Bool) (lvl : Nat) :
    classifyVmModeRank true admitGpu memAdmit lvl = 0 ∧
    classifyVmModeRank true admitGpu memAdmit lvl <
      classifyVmModeRank false admitGpu memAdmit lvl := by
  unfold classifyVmModeRank
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | omega | simp_all))

theorem fail_closed_dominates_non_zero_gpu_on_breaker_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    classifyVmModeRank false admitGpu memAdmit lvl = 1 := by
  unfold classifyVmModeRank
  cases admitGpu <;> cases memAdmit <;> simp_all

-- ============================================================================
-- 3. RT-167: Continuation-VM Prefill Chunk Cap, Coalesced Batch Cap & Spine TTL/Pin
-- ============================================================================

def vmGpuWaveAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl < 3)

def vmPrefillChunkCap (reqChunk : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqChunk = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 0
  else if lvl = 2 then min reqChunk 16
  else if lvl = 1 then min reqChunk 32
  else min reqChunk 64

def vmCoalescedBatchCap (reqBatch : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqBatch = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 0
  else if lvl = 2 then max 1 (reqBatch / 4)
  else if lvl = 1 then max 1 (reqBatch / 2)
  else reqBatch

def vmSpineTtlMs (reqTtl : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqTtl = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 0
  else if lvl = 2 then min reqTtl 30000
  else if lvl = 1 then min reqTtl 180000
  else min reqTtl 600000

def vmSpinePinAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl < 2)

theorem vm_prefill_chunk_fail_closed_and_bounded
    (reqChunk : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) :
    vmPrefillChunkCap reqChunk admitGpu memAdmit lvl ≤ min reqChunk 64 ∧
    ((admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) →
      vmPrefillChunkCap reqChunk admitGpu memAdmit lvl = 0) := by
  unfold vmPrefillChunkCap
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

theorem vm_prefill_chunk_antitone_in_pressure
    (reqChunk : Nat) (admitGpu memAdmit : Bool) (l1 l2 : Nat) (hle : l1 ≤ l2) :
    vmPrefillChunkCap reqChunk admitGpu memAdmit l2 ≤
      vmPrefillChunkCap reqChunk admitGpu memAdmit l1 := by
  unfold vmPrefillChunkCap
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | omega | simp_all))

theorem vm_coalesced_batch_fail_closed_and_bounded
    (reqBatch : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) :
    vmCoalescedBatchCap reqBatch admitGpu memAdmit lvl ≤ reqBatch ∧
    ((admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) →
      vmCoalescedBatchCap reqBatch admitGpu memAdmit lvl = 0) := by
  unfold vmCoalescedBatchCap
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

theorem vm_spine_ttl_antitone_and_pin_suppressed
    (reqTtl : Nat) (admitGpu memAdmit : Bool) (l1 l2 : Nat) (hle : l1 ≤ l2) :
    vmSpineTtlMs reqTtl admitGpu memAdmit l2 ≤ vmSpineTtlMs reqTtl admitGpu memAdmit l1 ∧
    ((admitGpu = false ∨ memAdmit = false ∨ l2 ≥ 2) →
      vmSpinePinAdmissible admitGpu memAdmit l2 = false) := by
  unfold vmSpineTtlMs vmSpinePinAdmissible
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

-- ============================================================================
-- 4. RT-168: Speculative Subwave Cap, Draft Width & Counterfactual Fork Cap
-- ============================================================================

def vmSpecSubwaveCap (reqCap : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqCap = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 0
  else if lvl = 2 then max 1 (reqCap / 4)
  else if lvl = 1 then max 1 (reqCap / 2)
  else reqCap

def vmSpecDraftWidth (reqW : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqW = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 0
  else if lvl = 1 then min reqW 2
  else reqW

def vmCounterfactualForkCap (reqK : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 1
  else if lvl = 1 then min (max 1 reqK) 2
  else max 1 reqK

theorem vm_spec_subwave_fail_closed_and_bounded
    (reqCap : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) :
    vmSpecSubwaveCap reqCap admitGpu memAdmit lvl ≤ reqCap ∧
    ((admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) →
      vmSpecSubwaveCap reqCap admitGpu memAdmit lvl = 0) := by
  unfold vmSpecSubwaveCap
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

theorem vm_spec_draft_width_antitone_and_zero_on_hard
    (reqW : Nat) (admitGpu memAdmit : Bool) (l1 l2 : Nat) (hle : l1 ≤ l2) :
    vmSpecDraftWidth reqW admitGpu memAdmit l2 ≤ vmSpecDraftWidth reqW admitGpu memAdmit l1 ∧
    ((admitGpu = false ∨ memAdmit = false ∨ l2 ≥ 2) →
      vmSpecDraftWidth reqW admitGpu memAdmit l2 = 0) := by
  unfold vmSpecDraftWidth
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

theorem vm_counterfactual_fork_positive_and_collapses_to_one
    (reqK : Nat) (admitGpu memAdmit : Bool) (l1 l2 : Nat) (hle : l1 ≤ l2) :
    1 ≤ vmCounterfactualForkCap reqK admitGpu memAdmit l2 ∧
    vmCounterfactualForkCap reqK admitGpu memAdmit l2 ≤
      vmCounterfactualForkCap reqK admitGpu memAdmit l1 ∧
    ((admitGpu = false ∨ memAdmit = false ∨ l2 ≥ 2) →
      vmCounterfactualForkCap reqK admitGpu memAdmit l2 = 1) := by
  unfold vmCounterfactualForkCap
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

-- ============================================================================
-- 5. RT-169: External Secondary-GPU Draft Plan & Attach Firewall
-- ============================================================================

def vmExternalDraftPlan (reqW reqK : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) :
    Nat × Nat × Bool :=
  if reqW = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then (0, 0, false)
  else if lvl = 1 then (min reqW 2, 1, true)
  else (reqW, max 1 (min 4 reqK), true)

def vmExternalDraftAttachAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl < 2)

theorem vm_external_draft_fail_closed_under_hard_or_open
    (reqW reqK : Nat) (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    vmExternalDraftPlan reqW reqK admitGpu memAdmit lvl = (0, 0, false) ∧
    vmExternalDraftAttachAdmissible admitGpu memAdmit lvl = false := by
  unfold vmExternalDraftPlan vmExternalDraftAttachAdmissible
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | omega | simp_all))

theorem vm_external_draft_warn_forces_linear_only
    (reqW reqK : Nat) (hw : reqW ≥ 1) :
    let p := vmExternalDraftPlan reqW reqK true true 1
    p.1 ≤ 2 ∧ p.2.1 = 1 ∧ p.2.2 = true := by
  unfold vmExternalDraftPlan
  have h0 : reqW ≠ 0 := by omega
  simp [h0]
  omega

-- ============================================================================
-- 6. RT-170: Spec-Tree Node Cap & Prefix-Admission Tier-3 Hydration Firewall
-- ============================================================================

def vmSpecTreeNodeCap (reqNodes : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 1
  else if lvl = 1 then min (max 1 (min 32 reqNodes)) 8
  else max 1 (min 32 reqNodes)

def vmPrefixHydrationAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl < 2)

theorem vm_spec_tree_cap_antitone_and_root_only_on_hard
    (reqNodes : Nat) (admitGpu memAdmit : Bool) (l1 l2 : Nat) (hle : l1 ≤ l2) :
    1 ≤ vmSpecTreeNodeCap reqNodes admitGpu memAdmit l2 ∧
    vmSpecTreeNodeCap reqNodes admitGpu memAdmit l2 ≤ 32 ∧
    vmSpecTreeNodeCap reqNodes admitGpu memAdmit l2 ≤
      vmSpecTreeNodeCap reqNodes admitGpu memAdmit l1 ∧
    ((admitGpu = false ∨ memAdmit = false ∨ l2 ≥ 2) →
      vmSpecTreeNodeCap reqNodes admitGpu memAdmit l2 = 1) := by
  unfold vmSpecTreeNodeCap
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | apply And.intro | intro _ | omega | simp_all))

theorem vm_prefix_hydration_fail_closed_under_hard_or_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    vmPrefixHydrationAdmissible admitGpu memAdmit lvl = false := by
  unfold vmPrefixHydrationAdmissible
  cases admitGpu <;> cases memAdmit <;>
    repeat (any_goals (first | split | omega | simp_all))

-- ============================================================================
-- 7. RT-171: Checkpoint Policy Automatic `'keep -> 'replay` Demotion & Restore Gate
-- ============================================================================

inductive CkptPolicy where
  | keep
  | replay
  deriving Repr, DecidableEq

def vmCheckpointPolicy (req : CkptPolicy) (admitGpu memAdmit : Bool) (lvl : Nat) : CkptPolicy :=
  match req with
  | .replay => .replay
  | .keep =>
    if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then .replay
    else .keep

def vmCheckpointRestoreAdmissible (pol : CkptPolicy) (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  match pol with
  | .replay => true
  | .keep => vmGpuWaveAdmissible admitGpu memAdmit lvl

theorem vm_checkpoint_replay_always_preserved_and_restore_admissible
    (admitGpu memAdmit : Bool) (lvl : Nat) :
    vmCheckpointPolicy .replay admitGpu memAdmit lvl = .replay ∧
    vmCheckpointRestoreAdmissible .replay admitGpu memAdmit lvl = true := by
  simp [vmCheckpointPolicy, vmCheckpointRestoreAdmissible]

theorem vm_checkpoint_keep_demotes_to_replay_under_hard_or_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    vmCheckpointPolicy .keep admitGpu memAdmit lvl = .replay := by
  unfold vmCheckpointPolicy
  cases admitGpu <;> cases memAdmit <;> simp_all

theorem vm_checkpoint_keep_restore_blocked_on_breaker_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    vmCheckpointRestoreAdmissible .keep admitGpu memAdmit lvl = false := by
  unfold vmCheckpointRestoreAdmissible vmGpuWaveAdmissible
  cases admitGpu <;> cases memAdmit <;> simp_all <;> omega

-- ============================================================================
-- 8. RT-172: Footprint-Proportional Backbone Avoided-DRAM & Zero-GPU Immunity
-- ============================================================================

def vmBackboneAvoidedDramBytes (rawChars frontierChars footprintBytes : Nat) : Nat :=
  min footprintBytes (max 4194304 (footprintBytes / 64) + (rawChars - frontierChars) * 4096)

theorem vm_backbone_avoided_dram_bounded_and_positive
    (rawChars frontierChars footprintBytes : Nat) (hfp : footprintBytes ≥ 4194304) :
    4194304 ≤ vmBackboneAvoidedDramBytes rawChars frontierChars footprintBytes ∧
    vmBackboneAvoidedDramBytes rawChars frontierChars footprintBytes ≤ footprintBytes := by
  unfold vmBackboneAvoidedDramBytes
  omega

theorem vm_backbone_avoided_dram_monotone_in_raw_chars
    (r1 r2 frontierChars footprintBytes : Nat) (hle : r1 ≤ r2) :
    vmBackboneAvoidedDramBytes r1 frontierChars footprintBytes ≤
      vmBackboneAvoidedDramBytes r2 frontierChars footprintBytes := by
  unfold vmBackboneAvoidedDramBytes
  omega

theorem vm_backbone_zero_gpu_immune_while_cold_gpu_blocked
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    classifyVmModeRank true admitGpu memAdmit lvl = 0 ∧
    vmGpuWaveAdmissible admitGpu memAdmit lvl = false := by
  refine ⟨?_, ?_⟩
  · exact (zero_gpu_closure_strictly_dominates admitGpu memAdmit lvl).1
  · unfold vmGpuWaveAdmissible
    cases admitGpu <;> cases memAdmit <;> simp_all <;> omega

-- ============================================================================
-- 9. RT-173: Unbounded POO Patch-Batch Composition (`LeanPoo.Proof.Batch`)
-- ============================================================================

inductive VmResidencySlot where
  | prefillChunkCap
  | spineTtlMs
  | specDraftWidth
  | counterfactualForkCap
  | specTreeNodeCap
  deriving Repr, DecidableEq

abbrev VmResidencySlotType : VmResidencySlot → Type
  | .prefillChunkCap       => Nat
  | .spineTtlMs            => Nat
  | .specDraftWidth        => Nat
  | .counterfactualForkCap => Nat
  | .specTreeNodeCap       => Nat

abbrev VmResidencyState := (s : VmResidencySlot) → VmResidencySlotType s

def recordVmResidencyPatch (pc ttl sw fk st : Nat) :
    Patch VmResidencySlot VmResidencySlotType :=
  Patch.setMany
    [ ⟨.prefillChunkCap, pc⟩
    , ⟨.spineTtlMs, ttl⟩
    , ⟨.specDraftWidth, sw⟩
    , ⟨.counterfactualForkCap, fk⟩
    , ⟨.specTreeNodeCap, st⟩ ]

theorem vm_residency_patch_exact_unbounded
    (st : VmResidencyState) (pc ttl sw fk tn : Nat) :
    let st' := (recordVmResidencyPatch pc ttl sw fk tn).apply st
    st' .prefillChunkCap = pc ∧
    st' .spineTtlMs = ttl ∧
    st' .specDraftWidth = sw ∧
    st' .counterfactualForkCap = fk ∧
    st' .specTreeNodeCap = tn := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordVmResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem vm_residency_patch_batch_fold_sound
    (obj : ProofObject VmResidencySlot VmResidencySlotType)
    (patches : List (Patch VmResidencySlot VmResidencySlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

/-! ## Constructive Refutation of Naive Outward Eviction & Pinned/QSBR-Skip Breaches -/

/-- Exact QSBR + pinned-backbone + SLC UI-headroom residency gate matching
    `std/algorithms/residency-vm.ss` (`residency-evict-admitted?`,
    `slc-partition-within-quota?`). -/
def residencyVmSafeEvictAndQuota (p : Nat × Nat × Nat × Nat × Nat × Nat) : Bool :=
  let (pinned, cpuEp, gpuEp, retireEp, slcSum, chipSlc) := p
  (pinned == 0) && (cpuEp > retireEp) && (gpuEp > retireEp) &&
    (slcSum <= 24) && (chipSlc >= slcSum + 8)

/-- Naive eviction ignores pinned immunity, stale QSBR epochs, and the 8 MiB SLC UI headroom floor. -/
def naiveResidencyVmGate (p : Nat × Nat × Nat × Nat × Nat × Nat) : Bool :=
  let (_pinned, _cpuEp, gpuEp, retireEp, slcSum, chipSlc) := p
  (gpuEp > retireEp) && (slcSum <= chipSlc)

/-- Constructive `AlgorithmicRefutation`: at `(pinned=1, cpuEp=4, gpuEp=6, retireEp=5, slcSum=27, chipSlc=32)`,
    naive eviction admits pinned/stale-QSBR eviction and SLC headroom breach while real `residency-vm` rejects both. -/
theorem residency_vm_naive_outward_evict_and_pinned_qsbr_breach_refuted :
    ¬ (∀ x, (residencyVmSafeEvictAndQuota x == naiveResidencyVmGate x) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [(1, 4, 6, 5, 27, 32)]
    residencyVmSafeEvictAndQuota
    naiveResidencyVmGate
    (fun _ s o => s == o)
    (1, 4, 6, 5, 27, 32)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract residencyVmContract
  entry:          residencyVmEntry
  require_probes: [conformanceProbe "residency-vm:quint-loader-check",
                   goalAttackProbe "residency-vm:goal:vm-residency-pressure-and-ckpt-corner",
                   goalAttackProbe "residency-vm:goal:vm-residency-master-safety",
                   optimizationRefuteProbe "residency-vm:attack:residency-vm-naive-outward-evict-and-pinned-qsbr-breach"]
  proves:         [vm_backbone_zero_gpu_immune_while_cold_gpu_blocked,
                   vm_residency_patch_batch_fold_sound,
                   residency_vm_naive_outward_evict_and_pinned_qsbr_breach_refuted]

end RealCodeBinding

end Kontinuum.VmResidencyZeroLegacySafety
