/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Algebraic, Monotonicity, C4-Linearization & Patch-Composition Proofs
  for ExecutionResidencyGovernor (`REQ-DELC-57`, `RT-188..RT-194`).

  Strict Division of Labor:
    - Lean 4 (this file, built directly on `tao3k/lean-poo`): UNBOUNDED algebraic,
      inductive, antitone-contraction, C4-precedence, generational handle safety,
      and `Patch`/`Batch` composition laws over arbitrary `Nat` parameters.
    - Quint + Apalache BMC (`execution_residency_governor_spec.qnt`): BOUNDED
      concurrent multi-thread interleavings ONLY (zero duplication).
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ExecutionResidencyGovernorSafety

open LeanPoo.C4
open LeanPoo.Proof

inductive ExecMode where
  | zeroGpuReclaimBypass
  | failClosedBreakerDeny
  | pressureContractedExecution
  | platformBoundedExecution
  | fullPlatformExecution
  deriving DecidableEq, Repr

def clampLvl (lvl : Nat) : Nat :=
  if lvl >= 3 then 3 else lvl

def classifyExecMode (admitGpu memAdmit zeroGpu : Bool) (lvl : Nat) : ExecMode :=
  if zeroGpu then .zeroGpuReclaimBypass
  else if !admitGpu || !memAdmit then .failClosedBreakerDeny
  else if clampLvl lvl >= 2 then .pressureContractedExecution
  else if clampLvl lvl == 1 then .platformBoundedExecution
  else .fullPlatformExecution

def modeRank : ExecMode → Nat
  | .zeroGpuReclaimBypass        => 5
  | .failClosedBreakerDeny       => 4
  | .pressureContractedExecution => 3
  | .platformBoundedExecution    => 2
  | .fullPlatformExecution       => 1

-- RT-188: Decode wave admission & antitone gamma contraction bounded by active platform POO
def decodeWaveAdmit (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && (clampLvl lvl < 3)

def decodeGamma (reqGamma platMaxGamma : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  let base := min reqGamma platMaxGamma
  if !admitGpu || !memAdmit || clampLvl lvl >= 3 then 0
  else if clampLvl lvl == 2 then min base 2
  else if clampLvl lvl == 1 then min base 8
  else base

-- RT-189: Speculative dyadic prewarm gate (suppressed at lvl >= 2 or breaker OPEN)
def prewarmAdmit (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && (clampLvl lvl < 2)

-- RT-190 / RT-191: Inference batch & DRAM restore vs unconditionally breaker-immune DRAM reclaim
def dramRestoreAdmit (admitGpu memAdmit : Bool) (lvl : Nat) : Bool :=
  admitGpu && memAdmit && (clampLvl lvl < 3)

def dramReclaimAdmit (_admitGpu _memAdmit : Bool) (_lvl : Nat) : Bool :=
  true

-- RT-192: Antitone M-Cone stratum width & `<think>` continuation step budget
def mconeStratumWidth (reqWidth : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if !admitGpu || !memAdmit then 0
  else if clampLvl lvl >= 3 then min reqWidth 1
  else if clampLvl lvl == 2 then min reqWidth 2
  else if clampLvl lvl == 1 then min reqWidth 4
  else reqWidth

def thinkStepBudget (reqSteps : Nat) (admitGpu memAdmit : Bool) (lvl : Nat) : Nat :=
  if !admitGpu || !memAdmit then 0
  else if clampLvl lvl >= 3 then min reqSteps 16
  else if clampLvl lvl == 2 then min reqSteps (max 32 (reqSteps / 2))
  else reqSteps

-- RT-193: Cooperative ticket yield continuation (zero blocking `thread-sleep!`)
def ticketWaitContinue (admitGpu memAdmit : Bool) (lvl yieldCount maxYields : Nat) : Bool :=
  admitGpu && memAdmit && (clampLvl lvl < 3) && (yieldCount < maxYields)

-- RT-189 / RT-194: Generational logical device handle pool invariant
structure HandlePoolState where
  allocBufs : Nat
  liveBufs  : Nat
  platCap   : Nat
  curGen    : Nat
  deriving DecidableEq, Repr

def tokenValid (slotCurGen tokGen : Nat) : Bool :=
  slotCurGen == tokGen

def poolWellFormed (s : HandlePoolState) : Prop :=
  s.liveBufs <= s.allocBufs ∧ s.allocBufs <= s.platCap ∧ s.curGen >= 1

def poolAcquireFresh (s : HandlePoolState) : HandlePoolState :=
  if s.allocBufs < s.platCap then
    { allocBufs := s.allocBufs + 1, liveBufs := s.liveBufs + 1, platCap := s.platCap, curGen := s.curGen + 1 }
  else s

def poolAcquireRecycle (s : HandlePoolState) : HandlePoolState :=
  if s.liveBufs < s.allocBufs then
    { allocBufs := s.allocBufs, liveBufs := s.liveBufs + 1, platCap := s.platCap, curGen := s.curGen + 1 }
  else s

def poolRelease (s : HandlePoolState) : HandlePoolState :=
  if s.liveBufs > 0 then
    { allocBufs := s.allocBufs, liveBufs := s.liveBufs - 1, platCap := s.platCap, curGen := s.curGen + 1 }
  else s

-- ============================================================================
-- 1. Mode Precedence & Zero-GPU Reclaim Dominance Theorems (Thm 1..4)
-- ============================================================================

theorem thm1_zero_gpu_reclaim_always_dominates (ag ma : Bool) (lvl : Nat) :
    classifyExecMode ag ma true lvl = .zeroGpuReclaimBypass := by
  simp [classifyExecMode]

theorem thm2_zero_gpu_mode_max_rank (ag ma : Bool) (lvl : Nat) :
    modeRank (classifyExecMode ag ma true lvl) >= modeRank (classifyExecMode ag ma false lvl) := by
  cases ag <;> cases ma <;>
    simp [classifyExecMode, modeRank, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm3_breaker_open_classifies_fail_closed (ma : Bool) (lvl : Nat) :
    classifyExecMode false ma false lvl = .failClosedBreakerDeny := by
  simp [classifyExecMode]

theorem thm4_dram_reclaim_unconditionally_breaker_immune (ag ma : Bool) (lvl : Nat) :
    dramReclaimAdmit ag ma lvl = true := by
  rfl

-- ============================================================================
-- 2. RT-188..RT-193 Fail-Closed & Unbounded Antitonicity Theorems (Thm 5..15)
-- ============================================================================

theorem thm5_decode_wave_fail_closed_under_breaker (ma : Bool) (lvl : Nat) :
    decodeWaveAdmit false ma lvl = false := by
  simp [decodeWaveAdmit]

theorem thm6_decode_gamma_zero_under_breaker (rg pmg : Nat) (ma : Bool) (lvl : Nat) :
    decodeGamma rg pmg false ma lvl = 0 := by
  simp [decodeGamma]

theorem thm7_decode_gamma_bounded_by_platform (rg pmg : Nat) (ag ma : Bool) (lvl : Nat) :
    decodeGamma rg pmg ag ma lvl <= pmg := by
  cases ag <;> cases ma <;>
    simp [decodeGamma, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm8_decode_gamma_antitone_in_pressure (rg pmg : Nat) (ag ma : Bool) (l1 l2 : Nat)
    (h : l1 <= l2) :
    decodeGamma rg pmg ag ma l2 <= decodeGamma rg pmg ag ma l1 := by
  cases ag <;> cases ma <;>
    simp [decodeGamma, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm9_prewarm_suppressed_at_elevated_pressure (ag ma : Bool) (lvl : Nat) (h : lvl >= 2) :
    prewarmAdmit ag ma lvl = false := by
  cases ag <;> cases ma <;>
    simp [prewarmAdmit, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm10_dram_restore_fail_closed_under_mem_deny (ag : Bool) (lvl : Nat) :
    dramRestoreAdmit ag false lvl = false := by
  simp [dramRestoreAdmit]

theorem thm11_mcone_width_zero_under_breaker (rw : Nat) (ma : Bool) (lvl : Nat) :
    mconeStratumWidth rw false ma lvl = 0 := by
  simp [mconeStratumWidth]

theorem thm12_mcone_width_antitone_in_pressure (rw : Nat) (ag ma : Bool) (l1 l2 : Nat)
    (h : l1 <= l2) :
    mconeStratumWidth rw ag ma l2 <= mconeStratumWidth rw ag ma l1 := by
  cases ag <;> cases ma <;>
    simp [mconeStratumWidth, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm13_think_budget_zero_under_breaker (rs : Nat) (ma : Bool) (lvl : Nat) :
    thinkStepBudget rs false ma lvl = 0 := by
  simp [thinkStepBudget]

theorem thm14_think_budget_antitone_in_pressure (rs : Nat) (ag ma : Bool) (l1 l2 : Nat)
    (h : l1 <= l2) :
    thinkStepBudget rs ag ma l2 <= thinkStepBudget rs ag ma l1 := by
  cases ag <;> cases ma <;>
    simp [thinkStepBudget, clampLvl] <;>
    repeat (any_goals (first | split | omega))

theorem thm15_ticket_wait_aborts_on_breaker_or_budget (ag ma : Bool) (lvl y cap : Nat)
    (h : !ag || !ma || lvl >= 3 || y >= cap) :
    ticketWaitContinue ag ma lvl y cap = false := by
  unfold ticketWaitContinue clampLvl
  cases ag <;> cases ma <;> simp_all
  repeat (any_goals (first | split | omega))

-- ============================================================================
-- 3. Generational Handle Pool Invariants & ABA/UAF Fencing (Thm 16..20)
-- ============================================================================

theorem thm16_pool_acquire_fresh_preserves_well_formed (s : HandlePoolState)
    (h : poolWellFormed s) : poolWellFormed (poolAcquireFresh s) := by
  rcases h with ⟨h1, h2, h3⟩
  unfold poolAcquireFresh
  split
  · simp [poolWellFormed]; omega
  · exact ⟨h1, h2, h3⟩

theorem thm17_pool_acquire_recycle_preserves_well_formed (s : HandlePoolState)
    (h : poolWellFormed s) : poolWellFormed (poolAcquireRecycle s) := by
  rcases h with ⟨h1, h2, h3⟩
  unfold poolAcquireRecycle
  split
  · simp [poolWellFormed]; omega
  · exact ⟨h1, h2, h3⟩

theorem thm18_pool_release_preserves_well_formed (s : HandlePoolState)
    (h : poolWellFormed s) : poolWellFormed (poolRelease s) := by
  rcases h with ⟨h1, h2, h3⟩
  unfold poolRelease
  split
  · simp [poolWellFormed]; omega
  · exact ⟨h1, h2, h3⟩

theorem thm19_stale_generation_token_rejected (oldGen newGen : Nat) (h : oldGen < newGen) :
    tokenValid newGen oldGen = false := by
  unfold tokenValid
  exact decide_eq_false (by omega)

theorem thm20_release_invalidates_prior_generation (s : HandlePoolState) (h : s.liveBufs > 0) :
    tokenValid (poolRelease s).curGen s.curGen = false := by
  unfold poolRelease tokenValid
  simp [h]

-- ============================================================================
-- 4. Native `tao3k/lean-poo` C4-Linearization & Patch/Batch Laws (Thm 21..24)
-- ============================================================================

def execResidencyC4Graph : Graph :=
  ⟨[
    ⟨"DefaultExecutionResidencyPolicy", [["ExecutionResidencyPolicy"]], false⟩,
    ⟨"ExecutionResidencyPolicy",        [["ExecutionResidencyBase"]],   false⟩,
    ⟨"ExecutionResidencyBase",          [],                             true⟩
  ]⟩

def multiPlatformC4Graph : Graph :=
  ⟨[
    ⟨"MetalAppleSiliconPlatform",   [["ExecutionPlatformBase"]], false⟩,
    ⟨"CudaHopperBlackwellPlatform", [["ExecutionPlatformBase"]], false⟩,
    ⟨"RocmCdnaPlatform",            [["ExecutionPlatformBase"]], false⟩,
    ⟨"VulkanPortablePlatform",      [["ExecutionPlatformBase"]], false⟩,
    ⟨"AscendNpuPlatform",           [["ExecutionPlatformBase"]], false⟩,
    ⟨"CpuSimdPlatform",             [["ExecutionPlatformBase"]], false⟩,
    ⟨"ExecutionPlatformBase",       [],                          true⟩
  ]⟩

theorem thm21_c4_policy_hierarchy_linearizes :
    (linearizeVerified execResidencyC4Graph "DefaultExecutionResidencyPolicy").toOption.map (·.output) =
      some ["DefaultExecutionResidencyPolicy", "ExecutionResidencyPolicy", "ExecutionResidencyBase"] := by
  native_decide

theorem thm22_c4_metal_and_cuda_platforms_linearize :
    (linearizeVerified multiPlatformC4Graph "MetalAppleSiliconPlatform").toOption.map (·.output) =
      some ["MetalAppleSiliconPlatform", "ExecutionPlatformBase"] ∧
    (linearizeVerified multiPlatformC4Graph "CudaHopperBlackwellPlatform").toOption.map (·.output) =
      some ["CudaHopperBlackwellPlatform", "ExecutionPlatformBase"] := by
  native_decide

inductive ExecResidencySlot where
  | decodeGamma
  | mconeWidth
  | thinkBudget
  | platMaxBatch
  | poolLiveBufs
  | poolGen
  deriving Repr, DecidableEq

abbrev ExecResidencySlotType : ExecResidencySlot → Type
  | .decodeGamma  => Nat
  | .mconeWidth   => Nat
  | .thinkBudget  => Nat
  | .platMaxBatch => Nat
  | .poolLiveBufs => Nat
  | .poolGen      => Nat

abbrev ExecResidencyState := (s : ExecResidencySlot) → ExecResidencySlotType s

def recordExecResidencyPatch (dg mw tb pmb lb gen : Nat) :
    Patch ExecResidencySlot ExecResidencySlotType :=
  Patch.setMany
    [ ⟨.decodeGamma, dg⟩
    , ⟨.mconeWidth, mw⟩
    , ⟨.thinkBudget, tb⟩
    , ⟨.platMaxBatch, pmb⟩
    , ⟨.poolLiveBufs, lb⟩
    , ⟨.poolGen, gen⟩ ]

theorem thm23_exec_patch_exact_unbounded
    (st : ExecResidencyState) (dg mw tb pmb lb gen : Nat) :
    let st' := (recordExecResidencyPatch dg mw tb pmb lb gen).apply st
    st' .decodeGamma = dg ∧
    st' .mconeWidth = mw ∧
    st' .thinkBudget = tb ∧
    st' .platMaxBatch = pmb ∧
    st' .poolLiveBufs = lb ∧
    st' .poolGen = gen := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordExecResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem thm24_exec_patch_batch_fold_sound
    (obj : ProofObject ExecResidencySlot ExecResidencySlotType)
    (patches : List (Patch ExecResidencySlot ExecResidencySlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

/-! ## 5. Constructive `AlgorithmicRefutation` & Real-Code POO Contract Binding -/

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

def execHighPressureWitness : Bool × Bool × Nat :=
  (true, true, 3)

def execGuardedDecodeAdmit (p : Bool × Bool × Nat) : Bool :=
  let (ag, ma, lvl) := p
  decodeWaveAdmit ag ma lvl

def naiveAlwaysAdmitDecode (_p : Bool × Bool × Nat) : Bool :=
  true

theorem exec_unguarded_high_pressure_and_stale_release_refuted_constructively :
    ¬ (∀ p : Bool × Bool × Nat,
      (execGuardedDecodeAdmit p == naiveAlwaysAdmitDecode p) = true) :=
  refuteOptimization_disproves [execHighPressureWitness]
    execGuardedDecodeAdmit
    naiveAlwaysAdmitDecode
    (fun _ a b => a == b)
    execHighPressureWitness rfl

bind_code_contract executionResidencyGovernorContract
  entry: executionResidencyGovernorEntry
  require_probes: [conformanceProbe "execution-residency-governor:quint-loader-check",
                   goalAttackProbe "execution-residency-governor:goal:exec-residency-breaker-and-recycle-corner",
                   goalAttackProbe "execution-residency-governor:goal:execution-residency-governor-master-safety",
                   optimizationRefuteProbe "execution-residency-governor:attack:exec-residency-high-pressure-stale-release-counterexample"]
  proves: [thm4_dram_reclaim_unconditionally_breaker_immune,
           thm5_decode_wave_fail_closed_under_breaker,
           thm9_prewarm_suppressed_at_elevated_pressure,
           thm23_exec_patch_exact_unbounded,
           exec_unguarded_high_pressure_and_stale_release_refuted_constructively]

end RealCodeBinding

end Kontinuum.ExecutionResidencyGovernorSafety
