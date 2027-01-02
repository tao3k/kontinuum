/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs for Zero-Legacy Rollback, Subblock Prefix-Cache,
  MoE-Strata, Compute-Plane Fanout/IO, Structural-Cone & Engine-Actor Fabric
  Residency Governance (`REQ-DELC-55`, `RT-174..RT-180`).

  Strictly owns UNBOUNDED algebraic, order-theoretic, C4-linearization, and
  arbitrary-list patch-composition properties directly on `tao3k/lean-poo`.
  Bounded concurrent runtime interleavings are verified orthogonally in
  `dev/proofs/quint/fabric_residency_governor_spec.qnt`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.FabricResidencyZeroLegacySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Linearization of DefaultFabricResidencyPolicy (RT-180)
-- ============================================================================

def fabricResidencyC4Graph : Graph :=
  ⟨[
    ⟨"DefaultFabricResidencyPolicy", [["FabricResidencyPolicy"]], false⟩,
    ⟨"FabricResidencyPolicy",        [["FabricResidencyBase"]],   false⟩,
    ⟨"FabricResidencyBase",          [],                          true⟩
  ]⟩

theorem c4_fabric_residency_policy_verified :
    (linearizeVerified fabricResidencyC4Graph "DefaultFabricResidencyPolicy").toOption.map (·.output)
      = some ["DefaultFabricResidencyPolicy", "FabricResidencyPolicy", "FabricResidencyBase"] := by
  native_decide

theorem c4_fabric_residency_policy_head_strict :
    ((linearizeVerified fabricResidencyC4Graph "DefaultFabricResidencyPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "DefaultFabricResidencyPolicy" := by
  native_decide

-- ============================================================================
-- 2. 5-Mode Precedence Lattice (RT-180)
--    zero-gpu-metadata-bypass (0) < reclaim-and-shed-only (1)
--    < fail-closed-breaker-deny (2) < pressure-contracted-fabric (3)
--    < adaptive-full-fabric (4)
--    (lower rank = higher strict priority)
-- ============================================================================

def classifyFabricModeRank (zeroGpu reclaim admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if zeroGpu = true then 0
  else if reclaim = true then 1
  else if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 2
  else if lvl ≥ 1 then 3
  else 4

theorem zero_gpu_bypass_strictly_dominates
    (reclaim admitGpu memAdmit : Bool) (lvl : Nat) :
    classifyFabricModeRank true reclaim admitGpu memAdmit lvl = 0 ∧
    classifyFabricModeRank true reclaim admitGpu memAdmit lvl <
      classifyFabricModeRank false reclaim admitGpu memAdmit lvl := by
  unfold classifyFabricModeRank
  cases reclaim <;> cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | omega))

theorem reclaim_dominates_breaker_deny
    (admitGpu memAdmit : Bool) (lvl : Nat) :
    classifyFabricModeRank false true admitGpu memAdmit lvl = 1 ∧
    classifyFabricModeRank false true admitGpu memAdmit lvl <
      classifyFabricModeRank false false admitGpu memAdmit lvl := by
  unfold classifyFabricModeRank
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | omega))

theorem breaker_deny_dominates_normal_fabric
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (hDeny : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    classifyFabricModeRank false false admitGpu memAdmit lvl = 2 ∧
    classifyFabricModeRank false false admitGpu memAdmit lvl <
      classifyFabricModeRank false false true true 0 := by
  unfold classifyFabricModeRank
  cases admitGpu <;> cases memAdmit <;> simp_all

-- ============================================================================
-- 3. RT-174: Rollback Engine Radix-TTL Contraction & Fail-Closed Replay
-- ============================================================================

def effectiveTtlMs (reqTtl : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqTtl = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 0
  else if lvl = 1 then max 1000 (reqTtl / 3)
  else reqTtl

def pinAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl ≤ 1)

def gpuDispatchAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl < 3)

theorem rt174_ttl_zero_on_high_pressure_or_open
    (reqTtl lvl : Nat) (admitGpu memAdmit : Bool)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    effectiveTtlMs reqTtl admitGpu memAdmit lvl = 0 ∧
    pinAdmissible admitGpu memAdmit lvl = false := by
  unfold effectiveTtlMs pinAdmissible
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;>
    repeat (any_goals (first | split | apply And.intro | omega))

theorem rt174_ttl_antitone_normal_to_warn
    (reqTtl : Nat) (hGe : reqTtl ≥ 3000) :
    effectiveTtlMs reqTtl true true 1 ≤ effectiveTtlMs reqTtl true true 0 := by
  unfold effectiveTtlMs
  simp
  repeat (any_goals (first | split | omega))

theorem rt174_replay_fail_closed_under_breaker_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    gpuDispatchAdmissible admitGpu memAdmit lvl = false := by
  unfold gpuDispatchAdmissible
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;> omega

-- ============================================================================
-- 4. RT-175: Subblock Prompt Prefix Cache Cap & TTL Contraction
-- ============================================================================

def subblockCap (baseCap : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if baseCap = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 0
  else if lvl = 1 then min baseCap 1
  else baseCap

def subblockTtlMs (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 0
  else if lvl = 2 then 5000
  else if lvl = 1 then 30000
  else 120000

theorem rt175_subblock_cap_antitone
    (baseCap l1 l2 : Nat) (admitGpu memAdmit : Bool) (h : l1 ≤ l2) :
    subblockCap baseCap admitGpu memAdmit l2 ≤ subblockCap baseCap admitGpu memAdmit l1 := by
  unfold subblockCap
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | omega))

theorem rt175_subblock_ttl_antitone
    (l1 l2 : Nat) (admitGpu memAdmit : Bool) (h : l1 ≤ l2) :
    subblockTtlMs admitGpu memAdmit l2 ≤ subblockTtlMs admitGpu memAdmit l1 := by
  unfold subblockTtlMs
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | omega))

theorem rt175_subblock_zero_under_breaker_open
    (baseCap lvl : Nat) (admitGpu memAdmit : Bool)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    subblockCap baseCap admitGpu memAdmit lvl = 0 ∧
    subblockTtlMs admitGpu memAdmit lvl = 0 := by
  unfold subblockCap subblockTtlMs
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;>
    repeat (any_goals (first | split | apply And.intro | omega))

-- ============================================================================
-- 5. RT-176: MoE Live Pressure Lower-Bound & Lookahead Prefetch Contraction
-- ============================================================================

def moeEffectivePressure (isDecode admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  max (if isDecode = true then 0 else 1)
      (if admitGpu = true ∧ memAdmit = true then min lvl 3 else 3)

def moeLookaheadWidth (reqK : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if reqK = 0 ∨ admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 0
  else if lvl = 1 then max 1 (reqK / 2)
  else reqK

theorem rt176_moe_pressure_never_masks_breaker_open
    (isDecode admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    moeEffectivePressure isDecode admitGpu memAdmit lvl = 3 := by
  unfold moeEffectivePressure
  cases isDecode <;> cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;> omega

theorem rt176_moe_lookahead_zero_on_high_pressure_or_open
    (reqK lvl : Nat) (admitGpu memAdmit : Bool)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    moeLookaheadWidth reqK admitGpu memAdmit lvl = 0 := by
  unfold moeLookaheadWidth
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem rt176_moe_lookahead_antitone
    (reqK l1 l2 : Nat) (admitGpu memAdmit : Bool) (h : l1 ≤ l2) :
    moeLookaheadWidth reqK admitGpu memAdmit l2 ≤ moeLookaheadWidth reqK admitGpu memAdmit l1 := by
  unfold moeLookaheadWidth
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | omega))

-- ============================================================================
-- 6. RT-177: Compute-Plane fan-out Worker Contraction & Reclaim-Safe IO Gate
-- ============================================================================

def effectiveWorkers (reqW : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 1
  else if lvl = 1 then max 1 (max 1 reqW / 2)
  else max 1 reqW

def ioSubmitAdmissible (isPrefetchTag admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  if isPrefetchTag = true then
    admitGpu && memAdmit && decide (lvl ≤ 1)
  else
    true

theorem rt177_workers_serial_on_high_pressure_or_open
    (reqW lvl : Nat) (admitGpu memAdmit : Bool)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    effectiveWorkers reqW admitGpu memAdmit lvl = 1 := by
  unfold effectiveWorkers
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem rt177_workers_bounded_and_antitone
    (reqW l1 l2 : Nat) (admitGpu memAdmit : Bool) (h : l1 ≤ l2) :
    1 ≤ effectiveWorkers reqW admitGpu memAdmit l2 ∧
    effectiveWorkers reqW admitGpu memAdmit l2 ≤ effectiveWorkers reqW admitGpu memAdmit l1 ∧
    effectiveWorkers reqW admitGpu memAdmit l1 ≤ max 1 reqW := by
  unfold effectiveWorkers
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | apply And.intro | omega))

theorem rt177_reclaim_io_always_open_prefetch_gated
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    ioSubmitAdmissible false admitGpu memAdmit lvl = true ∧
    ioSubmitAdmissible true admitGpu memAdmit lvl = false := by
  unfold ioSubmitAdmissible
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;> omega

-- ============================================================================
-- 7. RT-178: Structural Cone Bank Antitone Cap & Zero-GPU Hit Immunity
-- ============================================================================

def effectiveConeCap (baseCap : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3 then 4
  else if lvl = 2 then max 4 (max 4 baseCap / 4)
  else if lvl = 1 then max 4 (max 4 baseCap / 2)
  else max 4 baseCap

def coneInsertAdmissible (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && decide (lvl ≤ 2)

theorem rt178_cone_cap_bounded_and_antitone
    (baseCap l1 l2 : Nat) (admitGpu memAdmit : Bool) (h : l1 ≤ l2) :
    4 ≤ effectiveConeCap baseCap admitGpu memAdmit l2 ∧
    effectiveConeCap baseCap admitGpu memAdmit l2 ≤ effectiveConeCap baseCap admitGpu memAdmit l1 ∧
    effectiveConeCap baseCap admitGpu memAdmit l1 ≤ max 4 baseCap := by
  unfold effectiveConeCap
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | apply And.intro | omega))

theorem rt178_cone_insert_suppressed_under_breaker_open
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    coneInsertAdmissible admitGpu memAdmit lvl = false ∧
    effectiveConeCap 64 admitGpu memAdmit lvl = 4 := by
  unfold coneInsertAdmissible effectiveConeCap
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;>
    repeat (any_goals (first | split | apply And.intro | omega))

-- ============================================================================
-- 8. RT-179: Engine-Actor Fanout Contraction & Descriptor-Hash Immunity
-- ============================================================================

def effectiveActorFanout (nItems : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if nItems = 0 then 0
  else if admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2 then 1
  else if lvl = 1 then min nItems 4
  else min nItems 16

def pdDispatchAdmissible (isDescriptorHash admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  if isDescriptorHash = true then true
  else gpuDispatchAdmissible admitGpu memAdmit lvl

theorem rt179_actor_fanout_serial_on_high_pressure_or_open
    (nItems lvl : Nat) (admitGpu memAdmit : Bool)
    (hPos : nItems ≥ 1)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 2) :
    effectiveActorFanout nItems admitGpu memAdmit lvl = 1 := by
  unfold effectiveActorFanout
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;>
    repeat (any_goals (first | split | omega))

theorem rt179_actor_fanout_bounded_and_antitone
    (nItems l1 l2 : Nat) (admitGpu memAdmit : Bool) (h : l1 ≤ l2) :
    effectiveActorFanout nItems admitGpu memAdmit l2 ≤
      effectiveActorFanout nItems admitGpu memAdmit l1 ∧
    effectiveActorFanout nItems admitGpu memAdmit l1 ≤ min nItems 16 := by
  unfold effectiveActorFanout
  cases admitGpu <;> cases memAdmit <;> simp <;>
    repeat (any_goals (first | split | apply And.intro | omega))

theorem rt179_descriptor_hash_immune_gpu_fail_closed
    (admitGpu memAdmit : Bool) (lvl : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ lvl ≥ 3) :
    pdDispatchAdmissible true admitGpu memAdmit lvl = true ∧
    pdDispatchAdmissible false admitGpu memAdmit lvl = false := by
  unfold pdDispatchAdmissible gpuDispatchAdmissible
  cases admitGpu <;> cases memAdmit <;> simp at h ⊢ <;> omega

-- ============================================================================
-- 9. RT-180: Unbounded POO Patch-Batch Composition (`LeanPoo.Proof.Batch`)
-- ============================================================================

inductive FabricResidencySlot where
  | radixTtlMs
  | subblockCap
  | moeLookaheadWidth
  | hostWorkers
  | coneBankCap
  | actorFanout
  deriving Repr, DecidableEq

abbrev FabricResidencySlotType : FabricResidencySlot → Type
  | .radixTtlMs        => Nat
  | .subblockCap       => Nat
  | .moeLookaheadWidth => Nat
  | .hostWorkers        => Nat
  | .coneBankCap       => Nat
  | .actorFanout       => Nat

abbrev FabricResidencyState := (s : FabricResidencySlot) → FabricResidencySlotType s

def recordFabricResidencyPatch (ttl sc mw sw cc af : Nat) :
    Patch FabricResidencySlot FabricResidencySlotType :=
  Patch.setMany
    [ ⟨.radixTtlMs, ttl⟩
    , ⟨.subblockCap, sc⟩
    , ⟨.moeLookaheadWidth, mw⟩
    , ⟨.hostWorkers, sw⟩
    , ⟨.coneBankCap, cc⟩
    , ⟨.actorFanout, af⟩ ]

theorem rt180_fabric_patch_exact_unbounded
    (st : FabricResidencyState) (ttl sc mw sw cc af : Nat) :
    let st' := (recordFabricResidencyPatch ttl sc mw sw cc af).apply st
    st' .radixTtlMs = ttl ∧
    st' .subblockCap = sc ∧
    st' .moeLookaheadWidth = mw ∧
    st' .hostWorkers = sw ∧
    st' .coneBankCap = cc ∧
    st' .actorFanout = af := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordFabricResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem rt180_fabric_patch_batch_fold_sound
    (obj : ProofObject FabricResidencySlot FabricResidencySlotType)
    (patches : List (Patch FabricResidencySlot FabricResidencySlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

end Kontinuum.FabricResidencyZeroLegacySafety
