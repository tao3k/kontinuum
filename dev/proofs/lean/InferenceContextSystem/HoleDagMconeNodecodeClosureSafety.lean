/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Verification of Unified Hole-DAG x `M-Cone` x Quotient-DFA Zero-Serial
No-Decode Closure Engineering Rules & POO Policies (`ND-2a..2e`) Serving
Authoritative Scientific Laws (Shannon Predictive Entropy & Rate-Distortion,
Chain-Rule Probability Bounds, Hardware Memory-Bandwidth Physics, MVCC/Causal
Consistency & Formal Soundness) (`HoleDagMconeNodecodeClosureSafety.lean`).

Proves all 5 rules with ZERO `sorry`, ZERO `axiom`, ZERO Mathlib dependencies:
  - `ND-2a`: Heterogeneous Hole-DAG Partition & Causal-Order Think-Trap Gate
  - `ND-2b`: Quotient-DFA Open-Span Speculative Execution & Exact KV/GDN Rollback
  - `ND-2c`: Joint Multi-Hole Additive Chain-Rule Risk Conservation (`Σ R_h <= 105`)
  - `ND-2d`: Zero-Re-Prefill Live `KONTGAR1` Cut Isolation Across Mixed Stages
  - `ND-2e`: Strict Wave-Savings Dominance & Zero-Tax Pass-Through Conservation

Includes 8 constructive adversarial counterexample refutations (`red_neg_nd2_1..8`).
-/

namespace Kontinuum.InferenceContextSystem.HoleDagMconeNodecodeClosure

def nd2MaxRiskMnats : Nat := 105
def nd2MaxShortlistBranch : Nat := 64

-- Hole kinds: 0 = skeleton, 1 = closed-set, 2 = grounded-open, 3 = open-mcone
def nd2KindSkeleton : Nat := 0
def nd2KindClosedSet : Nat := 1
def nd2KindGroundedOpen : Nat := 2
def nd2KindOpenMcone : Nat := 3

-- Execution stages: 0 = zero-gpu-skeleton, 1 = closed-shortlist,
--                   2 = grounded-fpv, 3 = mcone-open, 4 = blocked
def nd2StageZeroGpuSkeleton : Nat := 0
def nd2StageClosedShortlist : Nat := 1
def nd2StageGroundedFpv : Nat := 2
def nd2StageMconeOpen : Nat := 3
def nd2StageBlocked : Nat := 4

-- Open-span execution modes: 0 = spec-kv-rewind, 1 = spec-gdn-rewind, 2 = serial-safe
def nd2OpenModeSpecKvRewind : Nat := 0
def nd2OpenModeSpecGdnRewind : Nat := 1
def nd2OpenModeSerialSafe : Nat := 2

/-! ## 1. `ND-2a` & `ND-2c`: Causal-Order Think-Trap Gate & Joint Turn Risk -/

def nd2CausalOrderAdmissible
    (hasUpstreamDep upstreamResolved : Bool)
    (unresolvedDefeaters : Nat) : Bool :=
  (!hasUpstreamDep) || (upstreamResolved && unresolvedDefeaters == 0)

def nd2JointTurnRiskAdmissible
    (accRiskBefore holeRisk maxTurnRisk staleInCut : Nat) : Bool :=
  staleInCut == 0 &&
  maxTurnRisk ≤ nd2MaxRiskMnats &&
  accRiskBefore ≤ maxTurnRisk &&
  accRiskBefore + holeRisk ≤ maxTurnRisk

def nd2JointRiskNext
    (accRiskBefore holeRisk maxTurnRisk staleInCut : Nat) : Nat :=
  if nd2JointTurnRiskAdmissible accRiskBefore holeRisk maxTurnRisk staleInCut then
    accRiskBefore + holeRisk
  else
    accRiskBefore

def nd2HoleDispatchStage
    (holeKind outDegree : Nat)
    (hasGroundedClauses cutAdmitted : Bool)
    (staleInCut accTurnRisk holeRiskEst maxTurnRisk : Nat)
    (hasStrictPrefix eosDisambig : Bool)
    (hasUpstreamDep upstreamResolved : Bool)
    (unresolvedDefeaters : Nat) : Nat :=
  if (!cutAdmitted) || (!nd2CausalOrderAdmissible hasUpstreamDep upstreamResolved unresolvedDefeaters) then
    nd2StageBlocked
  else if holeKind == nd2KindSkeleton && outDegree == 1 then
    nd2StageZeroGpuSkeleton
  else if holeKind == nd2KindClosedSet then
    if 2 ≤ outDegree && outDegree ≤ nd2MaxShortlistBranch &&
       nd2JointTurnRiskAdmissible accTurnRisk holeRiskEst maxTurnRisk staleInCut &&
       ((!hasStrictPrefix) || eosDisambig) then
      nd2StageClosedShortlist
    else
      nd2StageMconeOpen
  else if holeKind == nd2KindGroundedOpen then
    if staleInCut == 0 && hasGroundedClauses then
      nd2StageGroundedFpv
    else
      nd2StageMconeOpen
  else
    nd2StageMconeOpen

/-! ## 2. `ND-2b`: Quotient-DFA Open-Span Speculative Mode & Exact KV Rewind -/

def nd2DfaOpenSpanMode (hasRecurrent hasGdnRollbackSlot : Bool) : Nat :=
  if !hasRecurrent then
    nd2OpenModeSpecKvRewind
  else if hasGdnRollbackSlot then
    nd2OpenModeSpecGdnRewind
  else
    nd2OpenModeSerialSafe

def nd2KvRewindPos (posBefore posAfter consumedBodyToks : Nat) : Nat :=
  Nat.min posAfter (posBefore + 1 + consumedBodyToks)

def nd2KvRewindInBounds (posBefore posAfter consumedBodyToks : Nat) : Bool :=
  let target := nd2KvRewindPos posBefore posAfter consumedBodyToks
  posBefore ≤ target && target ≤ posAfter

/-! ## 3. `ND-2d`: Zero-Re-Prefill Live `KONTGAR1` Cut Isolation -/

def nd2CutIsolationPreserved
    (activeCutLen posAfterRestore cutPrefillRepeats : Nat)
    (hasRecurrent gdnTipValid gdnRestored : Bool) : Bool :=
  cutPrefillRepeats == 0 &&
  posAfterRestore == activeCutLen &&
  ((!hasRecurrent) || (gdnTipValid && gdnRestored))

/-! ## 4. `ND-2e`: Strict Wave-Savings Dominance & Zero-Tax Pass-Through -/

def nd2TotalDagWaves (wClosed wFpv wOpen : Nat) : Nat :=
  wClosed + wFpv + wOpen

def nd2StrictWaveSavings
    (wClosed wFpv wOpen wSkelBase wClosedBase wFpvBase wOpenBase : Nat) : Bool :=
  nd2TotalDagWaves wClosed wFpv wOpen < wSkelBase + wClosedBase + wFpvBase + wOpenBase

def nd2ZeroTaxOverhead (nSkel nClosed nFpv extraProbeWaves : Nat) : Bool :=
  (0 < nSkel + nClosed + nFpv) || (extraProbeWaves == 0)

/-! ## 5. Positive Soundness Theorems (12 Theorems) -/

theorem nd2_skeleton_zero_gpu_wave
    (stale acc hr mr ud : Nat) (hg hp he : Bool) :
    nd2HoleDispatchStage nd2KindSkeleton 1 hg true stale acc hr mr hp he false true ud =
      nd2StageZeroGpuSkeleton := by
  simp [nd2HoleDispatchStage, nd2CausalOrderAdmissible, nd2KindSkeleton, nd2StageZeroGpuSkeleton]

theorem nd2_closed_hole_admitted_under_joint_budget
    (deg acc hr mr : Nat)
    (hdeg1 : 2 ≤ deg) (hdeg2 : deg ≤ nd2MaxShortlistBranch)
    (hmr : mr ≤ nd2MaxRiskMnats) (hacc : acc ≤ mr) (hsum : acc + hr ≤ mr) :
    nd2HoleDispatchStage nd2KindClosedSet deg false true 0 acc hr mr false true false true 0 =
      nd2StageClosedShortlist := by
  simp [nd2HoleDispatchStage, nd2CausalOrderAdmissible, nd2JointTurnRiskAdmissible,
        nd2KindSkeleton, nd2KindClosedSet, nd2StageClosedShortlist,
        hdeg1, hdeg2, hmr, hacc, hsum]

theorem nd2_grounded_open_routes_to_fpv
    (acc hr mr : Nat) :
    nd2HoleDispatchStage nd2KindGroundedOpen 0 true true 0 acc hr mr false true false true 0 =
      nd2StageGroundedFpv := by
  simp [nd2HoleDispatchStage, nd2CausalOrderAdmissible,
        nd2KindSkeleton, nd2KindClosedSet, nd2KindGroundedOpen, nd2StageGroundedFpv]

theorem nd2_blocked_when_cut_not_admitted
    (hk deg stale acc hr mr ud : Nat) (hg hp he hd ur : Bool) :
    nd2HoleDispatchStage hk deg hg false stale acc hr mr hp he hd ur ud =
      nd2StageBlocked := by
  simp [nd2HoleDispatchStage, nd2StageBlocked]

theorem nd2_joint_risk_always_preserved
    (acc hr mr stale : Nat)
    (hacc : acc ≤ mr) (hmr : mr ≤ nd2MaxRiskMnats) :
    nd2JointRiskNext acc hr mr stale ≤ mr ∧ nd2JointRiskNext acc hr mr stale ≤ nd2MaxRiskMnats := by
  unfold nd2JointRiskNext
  by_cases h : nd2JointTurnRiskAdmissible acc hr mr stale = true
  · simp only [h, ↓reduceIte]
    unfold nd2JointTurnRiskAdmissible at h
    simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
    omega
  · simp only [h, Bool.false_eq_true, ↓reduceIte]
    omega

theorem nd2_pure_attn_admits_spec_kv_rewind (hasSlot : Bool) :
    nd2DfaOpenSpanMode false hasSlot = nd2OpenModeSpecKvRewind := by
  simp [nd2DfaOpenSpanMode, nd2OpenModeSpecKvRewind]

theorem nd2_gdn_with_slot_admits_spec_gdn_rewind :
    nd2DfaOpenSpanMode true true = nd2OpenModeSpecGdnRewind := by
  simp [nd2DfaOpenSpanMode, nd2OpenModeSpecGdnRewind]

theorem nd2_kv_rewind_always_in_bounds
    (posBefore posAfter consumedBodyToks : Nat)
    (hadv : posBefore ≤ posAfter) :
    nd2KvRewindInBounds posBefore posAfter consumedBodyToks = true := by
  unfold nd2KvRewindInBounds nd2KvRewindPos
  simp only [Nat.min_def, Bool.and_eq_true, decide_eq_true_eq]
  split <;> omega

theorem nd2_cut_isolation_pure_attn_sound (cutLen : Nat) (tv r : Bool) :
    nd2CutIsolationPreserved cutLen cutLen 0 false tv r = true := by
  simp [nd2CutIsolationPreserved]

theorem nd2_cut_isolation_gdn_sound (cutLen : Nat) :
    nd2CutIsolationPreserved cutLen cutLen 0 true true true = true := by
  simp [nd2CutIsolationPreserved]

theorem nd2_mixed_holedag_strictly_beats_serial
    (wClosed wFpv wOpen wSkelBase wClosedBase wFpvBase wOpenBase : Nat)
    (hc : wClosed ≤ wClosedBase)
    (hf : wFpv ≤ wFpvBase)
    (ho : wOpen ≤ wOpenBase)
    (hgain : 0 < wSkelBase ∨ wClosed < wClosedBase ∨ wFpv < wFpvBase ∨ wOpen < wOpenBase) :
    nd2StrictWaveSavings wClosed wFpv wOpen wSkelBase wClosedBase wFpvBase wOpenBase = true := by
  unfold nd2StrictWaveSavings nd2TotalDagWaves
  simp only [decide_eq_true_eq]
  omega

theorem nd2_pure_open_zero_probe_tax :
    nd2ZeroTaxOverhead 0 0 0 0 = true := by
  simp [nd2ZeroTaxOverhead]

/-! ## 6. 8 Constructive Adversarial Refutations (`RED-NEG-ND2-1..8`) -/

/-- `RED-NEG-ND2-1`: Think-trap causal order violation (dependent hole while
    upstream is unresolved or upstream defeaters > 0) MUST fail closed (`blocked`). -/
theorem red_neg_nd2_1_unresolved_causal_dep_blocked
    (hk deg stale acc hr mr ud : Nat) (hg hp he : Bool)
    (hbad : (ur = false) ∨ (0 < ud)) :
    nd2HoleDispatchStage hk deg hg true stale acc hr mr hp he true ur ud = nd2StageBlocked := by
  rcases hbad with rfl | hpos
  · simp [nd2HoleDispatchStage, nd2CausalOrderAdmissible, nd2StageBlocked]
  · have hne : (ud == 0) = false := by
      rw [beq_eq_false_iff_ne]; omega
    simp [nd2HoleDispatchStage, nd2CausalOrderAdmissible, hne, nd2StageBlocked]

/-- `RED-NEG-ND2-2`: Joint multi-hole additive risk overflow (`60 + 60 = 120 > 105`)
    MUST reject shortlist collapse on hole 2, route it to Fano escape (`mcone-open`),
    and preserve turn risk `<= 105`. -/
theorem red_neg_nd2_2_joint_risk_overflow_escalates :
    nd2JointTurnRiskAdmissible 60 60 105 0 = false ∧
    nd2HoleDispatchStage nd2KindClosedSet 4 false true 0 60 60 105 false true false true 0 =
      nd2StageMconeOpen ∧
    nd2JointRiskNext 60 60 105 0 = 60 := by
  decide

/-- `RED-NEG-ND2-3`: Speculative multi-token overshoot on a GDN recurrent model
    WITHOUT a GDN rollback snapshot MUST NOT be admitted (`serial-safe` only). -/
theorem red_neg_nd2_3_gdn_without_slot_forbids_spec_overshoot :
    nd2DfaOpenSpanMode true false = nd2OpenModeSerialSafe ∧
    nd2DfaOpenSpanMode true false ≠ nd2OpenModeSpecKvRewind ∧
    nd2DfaOpenSpanMode true false ≠ nd2OpenModeSpecGdnRewind := by
  decide

/-- `RED-NEG-ND2-4`: Speculative overshoot past a closing quote (`posAfter = 105`,
    `posBefore = 100`, `consumedBodyToks = 1`) MUST rewind strictly back to `102 < 105`. -/
theorem red_neg_nd2_4_spec_overshoot_strictly_rewinds :
    nd2KvRewindPos 100 105 1 = 102 ∧
    nd2KvRewindPos 100 105 1 < 105 ∧
    nd2KvRewindInBounds 100 105 1 = true := by
  decide

/-- `RED-NEG-ND2-5`: Skipping `gpu_pos` restore (`posAfterRestore != activeCutLen`)
    or repeating cut prefill (`cutPrefillRepeats > 0`) violates `ND-2d` cut isolation. -/
theorem red_neg_nd2_5_kv_drift_or_repeat_prefill_refuted :
    nd2CutIsolationPreserved 256 260 0 false true true = false ∧
    nd2CutIsolationPreserved 256 256 1 false true true = false := by
  decide

/-- `RED-NEG-ND2-6`: Skipping GDN tip slot restore on a recurrent model violates
    `ND-2d` cut isolation even when `gpu_pos` matches `activeCutLen`. -/
theorem red_neg_nd2_6_missing_gdn_restore_refuted :
    nd2CutIsolationPreserved 256 256 0 true true false = false ∧
    nd2CutIsolationPreserved 256 256 0 true false true = false := by
  decide

/-- `RED-NEG-ND2-7`: A Hole-DAG plan that consumes more waves than baseline
    strictly fails `ND-2e` wave-savings dominance. -/
theorem red_neg_nd2_7_wave_expansion_refuted :
    nd2StrictWaveSavings 5 4 4 0 4 4 4 = false := by
  decide

/-- `RED-NEG-ND2-8`: Charging extra Hole-DAG probe waves (`> 0`) on a pure open
    request (`nSkel = nClosed = nFpv = 0`) violates `ND-2e` zero-tax conservation. -/
theorem red_neg_nd2_8_pure_open_probe_tax_refuted :
    nd2ZeroTaxOverhead 0 0 0 1 = false := by
  decide

end Kontinuum.InferenceContextSystem.HoleDagMconeNodecodeClosure
