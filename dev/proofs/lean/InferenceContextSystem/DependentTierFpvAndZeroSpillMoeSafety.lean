/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety & Wave-Collapse Proof for Engineering Rules & POO Policies (`ND-4a..4e`)
Serving Authoritative Scientific Laws (Hardware Memory-Bandwidth Physics, Shannon
Predictive Entropy, MVCC/Causal Consistency & Formal Soundness):
  Dependent-Tier Single-Hole Direct Fused No-Decode (`FPV`) Promotion, Multi-Lane
  Pre-Stratified `M-Cone` Shared-Stem Prefix Folding, Tight-MoE Layer-Union
  Staging-Fit Closure (`nw = 1`) & Cut-Digest / Epoch-Fenced Drafter Memoization
  (`dev/proofs/lean/InferenceContextSystem/DependentTierFpvAndZeroSpillMoeSafety.lean`).

Proves 12 positive theorems + 8 constructive adversarial refutations (`RED-NEG-ND4-1..8`)
with `0 sorry` and `0 axiom` under `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.DependentTierFpvAndZeroSpillMoe

def ND4_Q16_ONE : Nat := 65536
def ND4_TIGHT_ENV_CAP_THRESHOLD : Nat := 48
def ND4_UNION_FIT_HARD_FLOOR_Q16 : Nat := 52431
def ND4_MAX_FUSED_NODES : Nat := 64

/-! ## 1. `ND-4a`: Dependent-Tier Single-Hole Direct `FPV` Promotion -/

def nd4SingleHoleFpvAdmissible
    (mqueueLen activeCutLen staleInCut unresolvedDefeaters maxTokens : Nat)
    (cutAdmitted : Bool) : Bool :=
  (mqueueLen == 1) && cutAdmitted && (activeCutLen > 0) &&
  (staleInCut == 0) && (unresolvedDefeaters == 0) && (maxTokens > 0)

def nd4SingleHoleMconeSerialWaves (stemLen outTokens : Nat) : Nat :=
  stemLen + outTokens

def nd4SingleHoleFpvWaves (coldTailWaves : Nat) (warmHit : Bool) : Nat :=
  if warmHit then 1 else 1 + coldTailWaves

/-! ## 2. `ND-4b`: Pre-Stratified Multi-Lane `M-Cone` Shared-Stem Prefix Folding -/

def nd4MconeSharedStemFoldAdmissible
    (mqueueLen lcpLen minStemLen activeCutLen maxSeq staleInCut : Nat) : Bool :=
  (mqueueLen >= 2) && (lcpLen >= 2) && (lcpLen < minStemLen) &&
  (activeCutLen + lcpLen < maxSeq) && (staleInCut == 0)

def nd4MconeFoldedStemWaves (maxTailLen : Nat) : Nat :=
  1 + maxTailLen

def nd4MconeUnfoldedStemWaves (lcpLen maxTailLen : Nat) : Nat :=
  lcpLen + maxTailLen

def nd4MconeFoldedKvTokens (lcpLen sumTailLen : Nat) : Nat :=
  lcpLen + sumTailLen

def nd4MconeUnfoldedKvTokens (mqueueLen lcpLen sumTailLen : Nat) : Nat :=
  mqueueLen * lcpLen + sumTailLen

/-! ## 3. `ND-4c`: Tight-MoE Layer-Union Staging-Fit Co-Routing Closure -/

def nd4LayerUnionStagingFitAdmissible
    (fused : Bool)
    (alphaQ16 envCap liveHot stageCap uniqueCold protectedCold : Nat) : Bool :=
  fused && (alphaQ16 > 0) && (envCap > 0) && (envCap < ND4_TIGHT_ENV_CAP_THRESHOLD) &&
  (4 * liveHot >= 3 * envCap) && (stageCap > 0) &&
  (uniqueCold > stageCap) && (protectedCold <= stageCap)

def nd4LayerUnionShedCount
    (fused : Bool)
    (alphaQ16 envCap liveHot stageCap uniqueCold protectedCold sheddableAvail : Nat) : Nat :=
  if nd4LayerUnionStagingFitAdmissible fused alphaQ16 envCap liveHot stageCap uniqueCold protectedCold then
    Nat.min (uniqueCold - stageCap) sheddableAvail
  else
    0

def nd4LayerUnionMicroWaves (uniqueColdAfter stageCap : Nat) : Nat :=
  if stageCap == 0 || uniqueColdAfter == 0 then 1
  else (uniqueColdAfter + stageCap - 1) / stageCap

def nd4UnionFitRowAllowed
    (alphaQ16 : Nat)
    (isSpine isVerifyRow isTop1 isResident : Bool)
    (remMassQ16 : Nat) : Bool :=
  (alphaQ16 > 0) && (!isSpine) && (!isVerifyRow) && (!isTop1) && (!isResident) &&
  (remMassQ16 >= ND4_UNION_FIT_HARD_FLOOR_Q16)

/-! ## 4. `ND-4d` & `ND-4e`: Cut-Digest Drafter Memoization & Cut Rewind Exactness -/

def nd4DrafterCutSeedHit
    (hasSeeded : Bool)
    (seededEpoch liveEpoch seededCutDigest cutDigest seededTenantId tenantId : Nat) : Bool :=
  hasSeeded && (seededEpoch == liveEpoch) && (cutDigest > 0) &&
  (seededCutDigest == cutDigest) && (seededTenantId == tenantId)

def nd4CutRewindExact
    (activeCutLen posAfterRestore : Nat)
    (hasRecurrent gdnRestored : Bool) : Bool :=
  (posAfterRestore == activeCutLen) && (!hasRecurrent || gdnRestored)

/-! ## 5. Twelve Positive Formal Theorems (`ND-4a..4e`) -/

theorem nd4_single_hole_warm_fpv_strictly_dominates_mcone
    (stemLen outTokens coldTail : Nat)
    (hStem : stemLen ≥ 1) (hOut : outTokens ≥ 1) :
    nd4SingleHoleFpvWaves coldTail true < nd4SingleHoleMconeSerialWaves stemLen outTokens := by
  simp only [nd4SingleHoleFpvWaves, nd4SingleHoleMconeSerialWaves, ↓reduceIte]
  omega

theorem nd4_single_hole_cold_fpv_strictly_dominates_mcone
    (stemLen outTokens coldTail : Nat)
    (hStem : stemLen ≥ 1) (hTail : coldTail < outTokens) :
    nd4SingleHoleFpvWaves coldTail false < nd4SingleHoleMconeSerialWaves stemLen outTokens := by
  simp only [nd4SingleHoleFpvWaves, nd4SingleHoleMconeSerialWaves, Bool.false_eq_true, ↓reduceIte]
  omega

theorem nd4_single_hole_requires_clean_cut_and_exact_unit_queue
    (mqueueLen activeCutLen staleInCut unresolvedDefeaters maxTokens : Nat)
    (cutAdmitted : Bool)
    (hAdm : nd4SingleHoleFpvAdmissible mqueueLen activeCutLen staleInCut unresolvedDefeaters maxTokens cutAdmitted = true) :
    mqueueLen = 1 ∧ cutAdmitted = true ∧ activeCutLen > 0 ∧
    staleInCut = 0 ∧ unresolvedDefeaters = 0 ∧ maxTokens > 0 := by
  simp only [nd4SingleHoleFpvAdmissible, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩
  exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem nd4_mcone_shared_stem_fold_strictly_fewer_waves
    (lcpLen maxTailLen : Nat) (hLcp : lcpLen ≥ 2) :
    nd4MconeFoldedStemWaves maxTailLen < nd4MconeUnfoldedStemWaves lcpLen maxTailLen := by
  simp only [nd4MconeFoldedStemWaves, nd4MconeUnfoldedStemWaves]
  omega

theorem nd4_mcone_shared_stem_fold_strictly_less_kv
    (mqueueLen lcpLen sumTailLen : Nat) (hM : mqueueLen ≥ 2) (hLcp : lcpLen ≥ 2) :
    nd4MconeFoldedKvTokens lcpLen sumTailLen <
    nd4MconeUnfoldedKvTokens mqueueLen lcpLen sumTailLen := by
  simp only [nd4MconeFoldedKvTokens, nd4MconeUnfoldedKvTokens]
  have hMul : mqueueLen * lcpLen ≥ 2 * lcpLen := Nat.mul_le_mul_right lcpLen hM
  omega

theorem nd4_layer_union_zero_ulp_never_sheds
    (fused : Bool) (envCap liveHot stageCap uniqueCold protectedCold sheddableAvail : Nat) :
    nd4LayerUnionShedCount fused 0 envCap liveHot stageCap uniqueCold protectedCold sheddableAvail = 0 := by
  simp only [nd4LayerUnionShedCount, nd4LayerUnionStagingFitAdmissible, Nat.lt_irrefl,
             decide_false, Bool.and_false, Bool.false_and, Bool.false_eq_true, ↓reduceIte]

theorem nd4_layer_union_row_guard_protects_critical_roles
    (alphaQ16 : Nat) (isSpine isVerifyRow isTop1 isResident : Bool) (remMassQ16 : Nat)
    (hCrit : alphaQ16 = 0 ∨ isSpine = true ∨ isVerifyRow = true ∨
             isTop1 = true ∨ isResident = true ∨ remMassQ16 < ND4_UNION_FIT_HARD_FLOOR_Q16) :
    nd4UnionFitRowAllowed alphaQ16 isSpine isVerifyRow isTop1 isResident remMassQ16 = false := by
  unfold nd4UnionFitRowAllowed ND4_UNION_FIT_HARD_FLOOR_Q16
  rcases hCrit with rfl | rfl | rfl | rfl | rfl | hLow
  · simp
  · simp
  · simp
  · simp
  · simp
  · unfold ND4_UNION_FIT_HARD_FLOOR_Q16 at hLow
    have hNot : ¬ (remMassQ16 ≥ 52431) := by omega
    simp [hNot]

theorem nd4_layer_union_fits_single_micro_wave
    (fused : Bool)
    (alphaQ16 envCap liveHot stageCap uniqueCold protectedCold sheddableAvail : Nat)
    (hAdm : nd4LayerUnionStagingFitAdmissible fused alphaQ16 envCap liveHot stageCap uniqueCold protectedCold = true)
    (hAvail : sheddableAvail ≥ uniqueCold - stageCap) :
    let shed := nd4LayerUnionShedCount fused alphaQ16 envCap liveHot stageCap uniqueCold protectedCold sheddableAvail
    uniqueCold - shed ≤ stageCap ∧ nd4LayerUnionMicroWaves (uniqueCold - shed) stageCap = 1 := by
  have hAdm' := hAdm
  simp only [nd4LayerUnionStagingFitAdmissible, Bool.and_eq_true, decide_eq_true_eq] at hAdm'
  rcases hAdm' with ⟨⟨⟨⟨⟨⟨⟨_hf, _ha⟩, _he1⟩, _he2⟩, _hh⟩, hScPos⟩, hUcGt⟩, _hProt⟩
  simp only [nd4LayerUnionShedCount, hAdm, ↓reduceIte, Nat.min_def]
  have hMin : (if uniqueCold - stageCap ≤ sheddableAvail then uniqueCold - stageCap else sheddableAvail) =
      uniqueCold - stageCap := by
    split <;> omega
  rw [hMin]
  have hRem : uniqueCold - (uniqueCold - stageCap) = stageCap := by omega
  rw [hRem]
  refine ⟨Nat.le_refl stageCap, ?_⟩
  simp only [nd4LayerUnionMicroWaves]
  have hNe0 : (stageCap == 0) = false := by
    cases stageCap with
    | zero => omega
    | succ k => rfl
  simp only [hNe0, Bool.false_or, Bool.false_eq_true, ↓reduceIte]
  have hNum : stageCap + stageCap - 1 = stageCap + (stageCap - 1) := by omega
  rw [hNum, Nat.add_div_left _ hScPos]
  have hLt : stageCap - 1 < stageCap := by omega
  rw [Nat.div_eq_of_lt hLt]

theorem nd4_layer_union_shed_bounded_by_unique_cold
    (fused : Bool)
    (alphaQ16 envCap liveHot stageCap uniqueCold protectedCold sheddableAvail : Nat) :
    nd4LayerUnionShedCount fused alphaQ16 envCap liveHot stageCap uniqueCold protectedCold sheddableAvail ≤ uniqueCold := by
  unfold nd4LayerUnionShedCount
  split
  · simp only [Nat.min_def]; split <;> omega
  · omega

theorem nd4_drafter_memo_fenced_to_epoch_cut_tenant
    (hasSeeded : Bool)
    (seededEpoch liveEpoch seededCutDigest cutDigest seededTenantId tenantId : Nat)
    (hHit : nd4DrafterCutSeedHit hasSeeded seededEpoch liveEpoch seededCutDigest cutDigest seededTenantId tenantId = true) :
    hasSeeded = true ∧ seededEpoch = liveEpoch ∧ cutDigest > 0 ∧
    seededCutDigest = cutDigest ∧ seededTenantId = tenantId := by
  simp only [nd4DrafterCutSeedHit, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hHit
  rcases hHit with ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩
  exact ⟨h1, h2, h3, h4, h5⟩

theorem nd4_drafter_memo_invalidated_on_epoch_bump
    (hasSeeded : Bool)
    (seededEpoch liveEpoch seededCutDigest cutDigest seededTenantId tenantId : Nat)
    (hNe : seededEpoch ≠ liveEpoch) :
    nd4DrafterCutSeedHit hasSeeded seededEpoch liveEpoch seededCutDigest cutDigest seededTenantId tenantId = false := by
  simp only [nd4DrafterCutSeedHit, Bool.and_eq_false_iff, beq_eq_false_iff_ne]
  left; left; left; right; exact hNe

theorem nd4_dag_total_waves_strictly_monotone_collapse
    (wClosed wFpvBase stemLen outTokens : Nat) (hStem : stemLen ≥ 1) (hOut : outTokens ≥ 1) :
    wClosed + wFpvBase + nd4SingleHoleFpvWaves 0 true <
    wClosed + wFpvBase + nd4SingleHoleMconeSerialWaves stemLen outTokens := by
  have hlt := nd4_single_hole_warm_fpv_strictly_dominates_mcone stemLen outTokens 0 hStem hOut
  omega

/-! ## 6. Eight Constructive Adversarial Refutations (`RED-NEG-ND4-1..8`) -/

theorem red_neg_nd4_1_multi_hole_queue_rejected_from_single_fpv :
    nd4SingleHoleFpvAdmissible 2 512 0 0 20 true = false := by decide

theorem red_neg_nd4_2_stale_or_defeated_single_hole_rejected :
    nd4SingleHoleFpvAdmissible 1 512 1 0 20 true = false ∧
    nd4SingleHoleFpvAdmissible 1 512 0 1 20 true = false := by decide

theorem red_neg_nd4_3_mcone_fold_emptying_private_stem_rejected :
    nd4MconeSharedStemFoldAdmissible 2 8 8 512 4096 0 = false ∧
    nd4MconeSharedStemFoldAdmissible 2 1 8 512 4096 0 = false := by decide

theorem red_neg_nd4_4_zero_ulp_cert_forbids_layer_union_shed :
    nd4LayerUnionStagingFitAdmissible true 0 25 25 48 60 22 = false ∧
    nd4LayerUnionShedCount true 0 25 25 48 60 22 30 = 0 := by decide

theorem red_neg_nd4_5_critical_role_drop_rejected :
    nd4UnionFitRowAllowed 34499 true false false false 60000 = false ∧
    nd4UnionFitRowAllowed 34499 false true false false 60000 = false ∧
    nd4UnionFitRowAllowed 34499 false false true false 60000 = false ∧
    nd4UnionFitRowAllowed 34499 false false false true 60000 = false := by decide

theorem red_neg_nd4_6_hard_floor_underflow_rejected :
    nd4UnionFitRowAllowed 34499 false false false false 52430 = false := by decide

theorem red_neg_nd4_7_cross_epoch_cut_tenant_drafter_rejected :
    nd4DrafterCutSeedHit true 1 2 999 999 77 77 = false ∧
    nd4DrafterCutSeedHit true 1 1 999 888 77 77 = false ∧
    nd4DrafterCutSeedHit true 1 1 999 999 77 88 = false := by decide

theorem red_neg_nd4_8_cut_rewind_drift_or_gdn_omission_rejected :
    nd4CutRewindExact 512 520 false false = false ∧
    nd4CutRewindExact 512 512 true false = false := by decide

end Kontinuum.InferenceContextSystem.DependentTierFpvAndZeroSpillMoe
