/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs for Zero-Legacy Slice, KV-Worker, Spec-Verify,
  Pareto-KDT, 4D-Credit/VSync & L0-Relief Residency Governance
  (`REQ-DELC-52`, `RT-160..RT-166`).

  Strictly owns UNBOUNDED algebraic, order-theoretic, C4-linearization, and
  arbitrary-list patch-composition properties directly on `tao3k/lean-poo`.
  Bounded concurrent runtime interleavings are verified orthogonally in
  `dev/proofs/quint/slice_residency_governor_spec.qnt`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.SliceResidencyZeroLegacySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Linearization of SliceResidencyPolicy. < SliceResidencyBase. (RT-166)
-- ============================================================================

def sliceResidencyC4Graph : Graph :=
  ⟨[
    ⟨"SliceResidencyPolicy", [["SliceResidencyBase"]], false⟩,
    ⟨"SliceResidencyBase",   [],                       true⟩
  ]⟩

theorem c4_slice_residency_policy_verified :
    (linearizeVerified sliceResidencyC4Graph "SliceResidencyPolicy").toOption.map (·.output)
      = some ["SliceResidencyPolicy", "SliceResidencyBase"] := by
  native_decide

theorem c4_slice_residency_policy_head_strict :
    ((linearizeVerified sliceResidencyC4Graph "SliceResidencyPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "SliceResidencyPolicy" := by
  native_decide

-- ============================================================================
-- 2. 5-Mode Precedence Lattice (RT-166)
--    l0-zero-gpu-relief (4) > fail-closed-deny (3) > offload-reclaim-only (2)
--    > pressure-contracted (1) > adaptive-roofline (0)
-- ============================================================================

def classifySliceModeRank (admitGpu : Bool) (pressureLevel : Nat)
    (memAdmit : Bool) (zeroGpu : Bool) : Nat :=
  if zeroGpu then 4
  else if !admitGpu || !memAdmit || decide (pressureLevel ≥ 3) then 3
  else if decide (pressureLevel ≥ 2) then 2
  else if decide (pressureLevel = 1) then 1
  else 0

theorem l0_zero_gpu_relief_strictly_dominates
    (admitGpu memAdmit : Bool) (pressureLevel : Nat) :
    classifySliceModeRank admitGpu pressureLevel memAdmit true = 4 ∧
    classifySliceModeRank admitGpu pressureLevel memAdmit true >
      classifySliceModeRank admitGpu pressureLevel memAdmit false := by
  unfold classifySliceModeRank
  cases admitGpu <;> cases memAdmit <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               Bool.false_eq_true, ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

theorem fail_closed_dominates_under_breaker_or_critical
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 3) :
    classifySliceModeRank admitGpu pressureLevel memAdmit false = 3 := by
  unfold classifySliceModeRank
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [hge]

theorem mode_rank_monotone_in_pressure
    (admitGpu memAdmit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    classifySliceModeRank admitGpu p1 memAdmit false ≤
      classifySliceModeRank admitGpu p2 memAdmit false := by
  unfold classifySliceModeRank
  cases admitGpu <;> cases memAdmit <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               Bool.false_eq_true, ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

-- ============================================================================
-- 3. RT-160: Layer-Slice Segment & Lookahead Prefetch Admissibility
-- ============================================================================

def segmentAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 3)

def lookaheadAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 2)

theorem segment_denies_breaker_open_or_critical
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 3) :
    segmentAdmissible admitGpu pressureLevel memAdmit = false := by
  unfold segmentAdmissible
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [Nat.not_lt.mpr hge]

theorem lookahead_implies_segment
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : lookaheadAdmissible admitGpu pressureLevel memAdmit = true) :
    segmentAdmissible admitGpu pressureLevel memAdmit = true := by
  unfold lookaheadAdmissible segmentAdmissible at *
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h ⊢
  exact ⟨h.1, by omega⟩

theorem lookahead_suppresses_hard_or_open
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 2) :
    lookaheadAdmissible admitGpu pressureLevel memAdmit = false := by
  unfold lookaheadAdmissible
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [Nat.not_lt.mpr hge]

-- ============================================================================
-- 4. RT-161: KV Slice Restore vs Offload Reclaim, Adaptive Cap & Victim Horizon
-- ============================================================================

def kvRestoreAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 3)

def kvOffloadAdmissible (_admitGpu : Bool) (_pressureLevel : Nat) (_memAdmit : Bool) : Bool :=
  true

def kvSliceCap (baseSlabs : Nat) (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Nat :=
  if !admitGpu || !memAdmit || decide (pressureLevel ≥ 3) then 0
  else if decide (pressureLevel ≥ 2) then min baseSlabs 32
  else if decide (pressureLevel = 1) then min baseSlabs 96
  else baseSlabs

def victimHorizonMs (baseMs : Nat) (admitGpu : Bool) (pressureLevel : Nat) : Nat :=
  let b := max 500 baseMs
  if !admitGpu || decide (pressureLevel ≥ 3) then max b 5000
  else if decide (pressureLevel ≥ 2) then max b 4000
  else if decide (pressureLevel = 1) then max b 3000
  else b

theorem kv_restore_fails_closed_while_offload_always_reclaims
    (admitGpu memAdmit : Bool) (pressureLevel : Nat) (baseSlabs : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 3) :
    kvRestoreAdmissible admitGpu pressureLevel memAdmit = false ∧
    kvSliceCap baseSlabs admitGpu pressureLevel memAdmit = 0 ∧
    kvOffloadAdmissible admitGpu pressureLevel memAdmit = true := by
  unfold kvRestoreAdmissible kvSliceCap kvOffloadAdmissible
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [hge, Nat.not_lt.mpr hge]

theorem kv_slice_cap_antitone_and_bounded
    (baseSlabs : Nat) (admitGpu memAdmit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    kvSliceCap baseSlabs admitGpu p2 memAdmit ≤ kvSliceCap baseSlabs admitGpu p1 memAdmit ∧
    kvSliceCap baseSlabs admitGpu p1 memAdmit ≤ baseSlabs := by
  unfold kvSliceCap
  cases admitGpu <;> cases memAdmit <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

theorem victim_horizon_monotone_in_pressure
    (baseMs : Nat) (admitGpu : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    victimHorizonMs baseMs admitGpu p1 ≤ victimHorizonMs baseMs admitGpu p2 ∧
    victimHorizonMs baseMs admitGpu p1 ≥ 500 := by
  unfold victimHorizonMs
  dsimp only
  cases admitGpu <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

-- ============================================================================
-- 5. RT-162: Speculative Verification Wave Cap & Worker Fanout
-- ============================================================================

def specVerifyCap (reqW : Nat) (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Int :=
  if !admitGpu || !memAdmit || decide (pressureLevel ≥ 3) then -1
  else if decide (pressureLevel ≥ 2) then 0
  else if decide (pressureLevel = 1) then ((min reqW 2 : Nat) : Int)
  else (reqW : Int)

def workerFanout (reqWorkers : Nat) (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Nat :=
  let r := max 1 reqWorkers
  if !admitGpu || !memAdmit || decide (pressureLevel ≥ 2) then 1
  else if decide (pressureLevel = 1) then max 1 (min r 2)
  else r

theorem spec_verify_denies_open_and_collapses_hard
    (reqW : Nat) (admitGpu memAdmit : Bool) (pressureLevel : Nat) :
    ((admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 3) →
      specVerifyCap reqW admitGpu pressureLevel memAdmit = -1) ∧
    (admitGpu = true → memAdmit = true → pressureLevel = 2 →
      specVerifyCap reqW admitGpu pressureLevel memAdmit = 0) := by
  unfold specVerifyCap
  constructor
  · intro h
    rcases h with rfl | rfl | hge
    · simp
    · simp
    · simp [hge]
  · intro ha hm hp
    subst ha hm hp
    simp

theorem spec_verify_cap_antitone_and_bounded
    (reqW : Nat) (admitGpu memAdmit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    specVerifyCap reqW admitGpu p2 memAdmit ≤ specVerifyCap reqW admitGpu p1 memAdmit ∧
    specVerifyCap reqW admitGpu p1 memAdmit ≤ (reqW : Int) := by
  unfold specVerifyCap
  cases admitGpu <;> cases memAdmit <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

theorem worker_fanout_bounded_and_collapses_to_one
    (reqWorkers : Nat) (admitGpu memAdmit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    1 ≤ workerFanout reqWorkers admitGpu p2 memAdmit ∧
    workerFanout reqWorkers admitGpu p2 memAdmit ≤ workerFanout reqWorkers admitGpu p1 memAdmit ∧
    workerFanout reqWorkers admitGpu p1 memAdmit ≤ max 1 reqWorkers := by
  unfold workerFanout
  dsimp only
  cases admitGpu <;> cases memAdmit <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

-- ============================================================================
-- 6. RT-163: Pareto KDT Sweep Admissibility & Adaptive SRAM Ceiling
-- ============================================================================

def kdtSweepAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 2)

def kdtSramCeiling (baseSram : Nat) (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Nat :=
  if !admitGpu || !memAdmit || decide (pressureLevel ≥ 3) then 0
  else if decide (pressureLevel ≥ 2) then min baseSram 16384
  else if decide (pressureLevel = 1) then min baseSram 24576
  else baseSram

theorem kdt_sweep_fails_closed_under_hard_or_open
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 2) :
    kdtSweepAdmissible admitGpu pressureLevel memAdmit = false := by
  unfold kdtSweepAdmissible
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [Nat.not_lt.mpr hge]

theorem kdt_sram_ceiling_antitone_and_zero_on_open
    (baseSram : Nat) (admitGpu memAdmit : Bool) (p1 p2 : Nat) (hle : p1 ≤ p2) :
    kdtSramCeiling baseSram admitGpu p2 memAdmit ≤ kdtSramCeiling baseSram admitGpu p1 memAdmit ∧
    kdtSramCeiling baseSram admitGpu p1 memAdmit ≤ baseSram ∧
    kdtSramCeiling baseSram false p1 memAdmit = 0 := by
  unfold kdtSramCeiling
  cases admitGpu <;> cases memAdmit <;>
    simp only [Bool.not_true, Bool.not_false, Bool.false_or, Bool.true_or,
               ↓reduceIte, decide_eq_true_eq]
  repeat (any_goals (first | split | apply And.intro | exact trivial | omega))

-- ============================================================================
-- 7. RT-164: 4D Credit Admission & Background VSync Guard
-- ============================================================================

def creditAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 3)

def bgVsyncAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) (fgWaiting : Nat) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 2) && decide (fgWaiting = 0)

theorem credit_fails_closed_under_open_or_critical
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 3) :
    creditAdmissible admitGpu pressureLevel memAdmit = false := by
  unfold creditAdmissible
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [Nat.not_lt.mpr hge]

theorem bg_vsync_fails_closed_under_fg_or_pressure
    (admitGpu memAdmit : Bool) (pressureLevel fgWaiting : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 2 ∨ fgWaiting > 0) :
    bgVsyncAdmissible admitGpu pressureLevel memAdmit fgWaiting = false := by
  unfold bgVsyncAdmissible
  rcases h with rfl | rfl | hge | hfg
  · simp
  · simp
  · simp [Nat.not_lt.mpr hge]
  · have hne : fgWaiting ≠ 0 := by omega
    simp [hne]

-- ============================================================================
-- 8. RT-165: L0 Zero-GPU Immunity, Lane-B Distillation Gate & Avoided DRAM
-- ============================================================================

def l0ShortCircuitAdmissible (_admitGpu : Bool) (_pressureLevel : Nat) (_memAdmit : Bool) : Bool :=
  true

def distillAdmissible (admitGpu : Bool) (pressureLevel : Nat) (memAdmit : Bool) : Bool :=
  admitGpu && memAdmit && decide (pressureLevel < 2)

def avoidedDramBytes (modelFootprintBytes activeFootprintBytes promptBytes : Nat) : Nat :=
  let base := if modelFootprintBytes > 0 then modelFootprintBytes else activeFootprintBytes
  max 1048576 (base + 4 * promptBytes)

theorem l0_always_immune_while_distill_fails_closed
    (admitGpu memAdmit : Bool) (pressureLevel : Nat)
    (h : admitGpu = false ∨ memAdmit = false ∨ pressureLevel ≥ 2) :
    l0ShortCircuitAdmissible admitGpu pressureLevel memAdmit = true ∧
    distillAdmissible admitGpu pressureLevel memAdmit = false := by
  unfold l0ShortCircuitAdmissible distillAdmissible
  rcases h with rfl | rfl | hge
  · simp
  · simp
  · simp [Nat.not_lt.mpr hge]

theorem avoided_dram_positive_and_monotone_in_prompt
    (mf af p1 p2 : Nat) (hle : p1 ≤ p2) :
    1048576 ≤ avoidedDramBytes mf af p1 ∧
    avoidedDramBytes mf af p1 ≤ avoidedDramBytes mf af p2 := by
  unfold avoidedDramBytes
  dsimp only
  split <;> omega

-- ============================================================================
-- 9. RT-166: Unbounded POO Patch-Batch Composition (`LeanPoo.Proof.Batch`)
-- ============================================================================

inductive SliceSlot where
  | kvSliceCap
  | victimHorizonMs
  | kdtSramCeiling
  | workerFanout
  | activeFootprintBytes
  deriving Repr, DecidableEq

abbrev SliceSlotType : SliceSlot → Type
  | .kvSliceCap           => Nat
  | .victimHorizonMs      => Nat
  | .kdtSramCeiling       => Nat
  | .workerFanout         => Nat
  | .activeFootprintBytes => Nat

abbrev SliceState := (s : SliceSlot) → SliceSlotType s

def recordSliceResidencyPatch (kv vh sram wf fp : Nat) :
    Patch SliceSlot SliceSlotType :=
  Patch.setMany
    [ ⟨.kvSliceCap, kv⟩
    , ⟨.victimHorizonMs, vh⟩
    , ⟨.kdtSramCeiling, sram⟩
    , ⟨.workerFanout, wf⟩
    , ⟨.activeFootprintBytes, fp⟩ ]

theorem slice_residency_patch_exact_unbounded
    (st : SliceState) (kv vh sram wf fp : Nat) :
    let st' := (recordSliceResidencyPatch kv vh sram wf fp).apply st
    st' .kvSliceCap = kv ∧
    st' .victimHorizonMs = vh ∧
    st' .kdtSramCeiling = sram ∧
    st' .workerFanout = wf ∧
    st' .activeFootprintBytes = fp := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordSliceResidencyPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem slice_residency_patch_batch_fold_sound
    (obj : ProofObject SliceSlot SliceSlotType)
    (patches : List (Patch SliceSlot SliceSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

-- ============================================================================
-- 10. Constructive Backward State-Space Refutation (`LeanPoo.Verification.BackwardSearch`)
-- ============================================================================

open LeanPoo.Verification in
private def buggySliceSramStep : (Nat × Nat) → List (String × (Nat × Nat))
  | (0, 32768) => [("escalate-1", (1, 24576))]
  | (1, 24576) => [("escalate-2", (2, 16384))]
  | (2, 16384) => [("trip-missing-zero-clamp-bug", (3, 16384))]
  | _ => []

open LeanPoo.Verification in
private def fixedSliceSramStep : (Nat × Nat) → List (String × (Nat × Nat))
  | (0, 32768) => [("escalate-1", (1, 24576))]
  | (1, 24576) => [("escalate-2", (2, 16384))]
  | (2, 16384) => [("trip-zero-clamp-fixed", (3, 0))]
  | _ => []

open LeanPoo.Verification in
private def sliceSramUniverse : List (Nat × Nat) :=
  [(0, 32768), (1, 24576), (2, 16384), (3, 0), (3, 16384)]

open LeanPoo.Verification in
private def buggySliceSramSys : BackwardSystem (Nat × Nat) String :=
  BackwardSystem.ofForwardStep (fun s => s == (0, 32768)) sliceSramUniverse buggySliceSramStep

open LeanPoo.Verification in
private def fixedSliceSramSys : BackwardSystem (Nat × Nat) String :=
  BackwardSystem.ofForwardStep (fun s => s == (0, 32768)) sliceSramUniverse fixedSliceSramStep

/-- Constructive backward-BFS refutation: starting from the forbidden critical-pressure
non-zero SRAM corner `(3, 16384)`, `LeanPoo.Verification.backwardSearch` automatically
synthesizes the 3-step attack trace refuting a buggy governor missing the zero clamp. -/
theorem thm_backward_search_refutes_buggy_open_sram_leak :
    ¬ (∀ s : Nat × Nat,
        LeanPoo.Verification.Reachable buggySliceSramSys.isInit buggySliceSramSys.stepRel s →
        (s.1 ≥ 3 → s.2 = 0)) := by
  apply LeanPoo.Verification.backwardSearch_refutes_invariant
    buggySliceSramSys [(3, 16384)] (fun s => s.1 ≥ 3 → s.2 = 0) 6 32 ((32 + 1 + 1) * 16)
    { initial := (0, 32768)
      steps := [("escalate-1", (1, 24576)),
                ("escalate-2", (2, 16384)),
                ("trip-missing-zero-clamp-bug", (3, 16384))] }
  · intro s hs hInv
    simp only [List.mem_singleton] at hs
    subst hs
    have hZ := hInv (by omega)
    omega
  · rfl

/-- Fixed governor: backward BFS from `(3, 16384)` exhausts with zero attack trace. -/
theorem thm_backward_search_fixed_sram_exhausts :
    (LeanPoo.Verification.backwardSearch fixedSliceSramSys [(3, 16384)] 6 32).isRefuted = false :=
  rfl

private def exportedSliceAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggySliceSramSys [(3, 16384)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("pressureLevel", Lean.Json.num s.1),
           ("sramBytes", Lean.Json.num s.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedSliceAttackJson).isOk == true
#guard (exportedSliceAttackJson.splitOn "trip-missing-zero-clamp-bug").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  sliceResidencyGovernorEntry
  proves: [c4_slice_residency_policy_verified, l0_zero_gpu_relief_strictly_dominates,
           fail_closed_dominates_under_breaker_or_critical, mode_rank_monotone_in_pressure,
           segment_denies_breaker_open_or_critical, lookahead_implies_segment,
           thm_backward_search_refutes_buggy_open_sram_leak,
           thm_backward_search_fixed_sram_exhausts]

end Kontinuum.SliceResidencyZeroLegacySafety
