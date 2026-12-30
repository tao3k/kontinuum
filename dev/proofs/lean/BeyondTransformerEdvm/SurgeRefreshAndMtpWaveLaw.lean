import LeanPoo

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Bounded Hysteresis In-Place Elastic Surge Replacement, Zero-NVMe Tier-2 to Surge
GPU Blit Promotion, and Dynamic Elastic-Surge-Coupled Native MTP Wave-Union
Formal Constitution (`SurgeRefreshAndMtpWaveLaw.lean`).

Proves four closed-form hardware-adaptive laws with zero hardcoded memory floors,
zero model names, zero domain keywords, and complete constructive proofs:
1. `srmSurgeMtpTurnAdmissible`: Surge-inclusive Over-RAM Split-Ind MTP turn
   admission over combined GPU residency `min(E, base + surge)`, unlocking
   `B = 2..4` native MTP wave-union when Elastic Surge is mounted while keeping
   Base-Floor cold boot and OS-pressure states strictly guarded.
2. `srmDynamicMtpSlotAction`: Lock-free dynamic attach/detach transition keeping
   cached wave sessions synchronized with Elastic Surge mount and contraction.
3. `srmSurgeReplaceBudget` and `srmSurgeReplaceAdmissible`: Bounded hysteresis
   in-place cold-Surge replacement preserving `0 B` extra `MTLBuffer` growth,
   strict `Tier-1 ∩ Surge = ∅` disjointness, and anti-thrash stability.
4. `srmT2ToSurgeBlitAdmissible`: Strict QSBR quiescence and non-inflight guard
   for `0-NVMe` GPU-to-GPU Tier-2 ring to Elastic Surge blit promotion.
-/

namespace BeyondTransformerEdvm.SurgeRefreshAndMtpWaveLaw

open LeanPoo

/-! ## Law SRM-1: Surge-Inclusive Effective Residency and MTP Turn Admission -/

/-- Effective GPU-resident expert count combining Base Tier-1 and Elastic Surge,
    capped at total layer expert count `nExperts`. -/
def srmEffectiveResidency (baseCount surgeCount nExperts : Nat) : Nat :=
  Nat.min nExperts (baseCount + surgeCount)

theorem srm_effective_residency_bounded (baseCount surgeCount nExperts : Nat) :
    srmEffectiveResidency baseCount surgeCount nExperts ≤ nExperts := by
  exact Nat.min_le_left _ _

theorem srm_effective_residency_monotone_surge
    (baseCount surge1 surge2 nExperts : Nat) (hLe : surge1 ≤ surge2) :
    srmEffectiveResidency baseCount surge1 nExperts ≤
    srmEffectiveResidency baseCount surge2 nExperts := by
  unfold srmEffectiveResidency
  exact Nat.le_min.mpr
    ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) (Nat.add_le_add_left hLe baseCount)⟩

/-- Surge-inclusive Over-RAM Split-Ind native MTP turn admission predicate.
    Evaluates combined Tier-1 + Elastic Surge residency (`effHot`, `effCap`)
    instead of static Base-Floor Tier-1 alone, while immediately failing closed
    under OS memory pressure or swapout. -/
def srmSurgeMtpTurnAdmissible
    (overRam splitIndReady mtpWarm mtpKvSynced : Bool)
    (pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK : Nat) : Bool :=
  if !overRam then
    true
  else if pressureLevel > 0 || swapoutPps > 0 then
    false
  else
    let effHot := srmEffectiveResidency baseHot surgeLive nExperts
    let effCap := srmEffectiveResidency baseCap surgeCap nExperts
    splitIndReady &&
    mtpWarm &&
    mtpKvSynced &&
    decide (0 < nExperts) &&
    decide (0 < topK) &&
    (decide (nExperts * 30 ≤ effHot * 100) ||
     (decide (nExperts * 28 ≤ effCap * 100) && decide (nExperts * 15 ≤ effHot * 100)) ||
     (decide (topK ≤ surgeLive) && decide (topK * 2 ≤ effHot) && decide (topK * 2 ≤ effCap)))

theorem srm_surge_mtp_denied_under_pressure
    (splitIndReady mtpWarm mtpKvSynced : Bool)
    (pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK : Nat)
    (hPrs : pressureLevel > 0) :
    srmSurgeMtpTurnAdmissible true splitIndReady mtpWarm mtpKvSynced
      pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK = false := by
  simp [srmSurgeMtpTurnAdmissible, hPrs]

theorem srm_surge_mtp_denied_under_swapout
    (splitIndReady mtpWarm mtpKvSynced : Bool)
    (pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK : Nat)
    (hSwp : swapoutPps > 0) :
    srmSurgeMtpTurnAdmissible true splitIndReady mtpWarm mtpKvSynced
      pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK = false := by
  simp [srmSurgeMtpTurnAdmissible, hSwp]

theorem srm_surge_mtp_inram_always_admitted
    (splitIndReady mtpWarm mtpKvSynced : Bool)
    (pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK : Nat) :
    srmSurgeMtpTurnAdmissible false splitIndReady mtpWarm mtpKvSynced
      pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK = true := by
  simp [srmSurgeMtpTurnAdmissible]

theorem srm_surge_mtp_monotone_in_surge_live
    (overRam splitIndReady mtpWarm mtpKvSynced : Bool)
    (pressureLevel swapoutPps baseHot surge1 surge2 baseCap surgeCap nExperts topK : Nat)
    (hLe : surge1 ≤ surge2)
    (hAdmit : srmSurgeMtpTurnAdmissible overRam splitIndReady mtpWarm mtpKvSynced
      pressureLevel swapoutPps baseHot surge1 baseCap surgeCap nExperts topK = true) :
    srmSurgeMtpTurnAdmissible overRam splitIndReady mtpWarm mtpKvSynced
      pressureLevel swapoutPps baseHot surge2 baseCap surgeCap nExperts topK = true := by
  cases overRam
  · simp [srmSurgeMtpTurnAdmissible]
  · by_cases hP : pressureLevel > 0 ∨ swapoutPps > 0
    · rcases hP with hPr | hSw
      · simp [srmSurgeMtpTurnAdmissible, hPr] at hAdmit
      · simp [srmSurgeMtpTurnAdmissible, hSw] at hAdmit
    · have hP0 : ¬ (pressureLevel > 0) := fun h => hP (Or.inl h)
      have hS0 : ¬ (swapoutPps > 0) := fun h => hP (Or.inr h)
      have hEff : srmEffectiveResidency baseHot surge1 nExperts ≤
                  srmEffectiveResidency baseHot surge2 nExperts :=
        srm_effective_residency_monotone_surge baseHot surge1 surge2 nExperts hLe
      unfold srmSurgeMtpTurnAdmissible at hAdmit ⊢
      have hCondF : (pressureLevel > 0 || swapoutPps > 0) = false := by
        simp [hP0, hS0]
      simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, hCondF] at hAdmit ⊢
      simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hAdmit ⊢
      rcases hAdmit with ⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, hOr⟩
      refine ⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, ?_⟩
      rcases hOr with (hA | ⟨hB1, hB2⟩) | ⟨⟨hC1, hC2⟩, hC3⟩
      · left; left
        exact Nat.le_trans hA (Nat.mul_le_mul_right 100 hEff)
      · left; right
        exact ⟨hB1, Nat.le_trans hB2 (Nat.mul_le_mul_right 100 hEff)⟩
      · right
        exact ⟨⟨Nat.le_trans hC1 hLe, Nat.le_trans hC2 hEff⟩, hC3⟩

/-- Concrete witness: 13/256 Base Floor stays guarded, while mounting +23 Elastic
    Surge experts under moderate 5.7 GiB MacBook RAM (`36/256`, `4.5x K`) unlocks
    native MTP wave-union cleanly without requiring `15% * E`! -/
theorem srm_surge_mtp_unlocked_by_elastic_surge :
    srmSurgeMtpTurnAdmissible true true true true 0 0 13 0 13 0 256 8 = false ∧
    srmSurgeMtpTurnAdmissible true true true true 0 0 13 23 13 23 256 8 = true ∧
    srmSurgeMtpTurnAdmissible true true true true 0 0 31 60 31 60 256 8 = true := by
  decide

/-! ## Law SRM-2: Dynamic MTP Slot Attach / Detach Lifecycle -/

/-- Dynamic MTP sub-ms slot transition for persistent cached wave sessions:
    - `0` = KEEP (no slot mutation)
    - `1` = ATTACH (lock-free attach of live MTP slot + presync/postsync hooks)
    - `2` = DETACH (detach MTP slot on Surge contraction or OS pressure) -/
def srmDynamicMtpSlotAction
    (hasDraftFn overRam currentlyAttached roiAdmissible : Bool)
    (pressureLevel swapoutPps : Nat) : Nat :=
  if !hasDraftFn then
    if currentlyAttached then 2 else 0
  else if overRam && (pressureLevel > 0 || swapoutPps > 0) then
    if currentlyAttached then 2 else 0
  else if roiAdmissible then
    if currentlyAttached then 0 else 1
  else
    if currentlyAttached then 2 else 0

theorem srm_dynamic_slot_no_draft_never_attaches
    (overRam currentlyAttached roiAdmissible : Bool)
    (pressureLevel swapoutPps : Nat) :
    srmDynamicMtpSlotAction false overRam currentlyAttached roiAdmissible
      pressureLevel swapoutPps ≠ 1 := by
  cases currentlyAttached <;> simp [srmDynamicMtpSlotAction]

theorem srm_dynamic_slot_attaches_on_surge_roi_unlock :
    srmDynamicMtpSlotAction true true false true 0 0 = 1 := by
  decide

theorem srm_dynamic_slot_detaches_on_pressure
    (roiAdmissible : Bool) (pressureLevel swapoutPps : Nat)
    (hPrs : pressureLevel > 0) :
    srmDynamicMtpSlotAction true true true roiAdmissible pressureLevel swapoutPps = 2 := by
  simp [srmDynamicMtpSlotAction, hPrs]

theorem srm_dynamic_slot_detaches_on_contraction (overRam : Bool) :
    srmDynamicMtpSlotAction true overRam true false 0 0 = 2 := by
  cases overRam <;> decide

/-! ## Law SRM-3: Bounded Hysteresis In-Place Elastic Surge Slot Replacement -/

/-- Per-layer turn-boundary in-place Surge replacement cap (`0` under pressure,
    swapout, or unmounted Surge; otherwise `min(8, max(1, surgeCap / 4))`). -/
def srmSurgeReplaceBudget (surgeCap pressureLevel swapoutPps : Nat) : Nat :=
  if pressureLevel > 0 || swapoutPps > 0 || surgeCap = 0 then
    0
  else
    Nat.min 8 (Nat.max 1 (surgeCap / 4))

theorem srm_replace_budget_zero_under_pressure
    (surgeCap pressureLevel swapoutPps : Nat) (hPrs : pressureLevel > 0) :
    srmSurgeReplaceBudget surgeCap pressureLevel swapoutPps = 0 := by
  simp [srmSurgeReplaceBudget, hPrs]

theorem srm_replace_budget_le_surge_cap (surgeCap pressureLevel swapoutPps : Nat) :
    srmSurgeReplaceBudget surgeCap pressureLevel swapoutPps ≤ surgeCap := by
  unfold srmSurgeReplaceBudget
  by_cases h : pressureLevel > 0 || swapoutPps > 0 || surgeCap = 0
  · simp [h]
  · simp only [h, Bool.false_eq_true, ↓reduceIte]
    have hPos : surgeCap ≠ 0 := by
      intro hZ
      apply h
      simp [hZ]
    have hGe1 : 1 ≤ surgeCap := Nat.pos_of_ne_zero hPos
    have hDiv : surgeCap / 4 ≤ surgeCap := Nat.div_le_self surgeCap 4
    exact Nat.le_trans (Nat.min_le_right 8 _) (Nat.max_le.mpr ⟨hGe1, hDiv⟩)

/-- Bounded hysteresis in-place cold-Surge slot replacement admissibility.
    Enforces `0 B` extra allocation, strict `Tier-1 ∩ Surge = ∅` disjointness,
    bounded per-layer replacement count, and multiplicative hysteresis
    `candAffinity * 100 >= victimAffinity * (100 + hystPct)`. -/
def srmSurgeReplaceAdmissible
    (inTier1 inSurge victimPinned : Bool)
    (pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct : Nat) : Bool :=
  let budget := srmSurgeReplaceBudget surgeCap pressureLevel swapoutPps
  (!inTier1) &&
  (!inSurge) &&
  (!victimPinned) &&
  decide (0 < budget) &&
  decide (replacedInLayer < budget) &&
  decide (0 < candAffinity) &&
  decide (victimAffinity * (100 + hystPct) ≤ candAffinity * 100)

theorem srm_replace_disjoint_tier1_denied
    (inSurge victimPinned : Bool)
    (pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct : Nat) :
    srmSurgeReplaceAdmissible true inSurge victimPinned
      pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct = false := by
  simp [srmSurgeReplaceAdmissible]

theorem srm_replace_disjoint_surge_denied
    (inTier1 victimPinned : Bool)
    (pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct : Nat) :
    srmSurgeReplaceAdmissible inTier1 true victimPinned
      pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct = false := by
  simp [srmSurgeReplaceAdmissible]

theorem srm_replace_zero_allocation_bound
    (inTier1 inSurge victimPinned : Bool)
    (pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct : Nat)
    (hAdmit : srmSurgeReplaceAdmissible inTier1 inSurge victimPinned
      pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct = true) :
    replacedInLayer < surgeCap := by
  unfold srmSurgeReplaceAdmissible at hAdmit
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  have hLt : replacedInLayer < srmSurgeReplaceBudget surgeCap pressureLevel swapoutPps :=
    hAdmit.1.1.2
  exact Nat.lt_of_lt_of_le hLt (srm_replace_budget_le_surge_cap surgeCap pressureLevel swapoutPps)

theorem srm_replace_hysteresis_blocks_equal_affinity
    (inTier1 inSurge victimPinned : Bool)
    (pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct : Nat)
    (hPos : 0 < victimAffinity) (hLe : candAffinity ≤ victimAffinity) (hHyst : 0 < hystPct) :
    srmSurgeReplaceAdmissible inTier1 inSurge victimPinned
      pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct = false := by
  have hGt : candAffinity * 100 < victimAffinity * (100 + hystPct) := by
    have h1 : candAffinity * 100 ≤ victimAffinity * 100 := Nat.mul_le_mul_right 100 hLe
    have h2 : victimAffinity * 100 < victimAffinity * (100 + hystPct) := by
      rw [Nat.mul_add]
      have h3 : 0 < victimAffinity * hystPct := Nat.mul_pos hPos hHyst
      omega
    exact Nat.lt_of_le_of_lt h1 h2
  have hNot : ¬ (victimAffinity * (100 + hystPct) ≤ candAffinity * 100) := Nat.not_le.mpr hGt
  simp [srmSurgeReplaceAdmissible, hNot]

theorem srm_replace_zero_affinity_victim_admitted
    (surgeCap candAffinity hystPct : Nat)
    (hCap : 0 < surgeCap) (hCand : 0 < candAffinity) :
    srmSurgeReplaceAdmissible false false false 0 0 0 surgeCap candAffinity 0 hystPct = true := by
  have hNe : surgeCap ≠ 0 := Nat.ne_of_gt hCap
  have hBudPos : 0 < srmSurgeReplaceBudget surgeCap 0 0 := by
    unfold srmSurgeReplaceBudget
    simp only [Nat.not_lt_zero, hNe, Bool.false_or, decide_false, Bool.false_eq_true, ↓reduceIte]
    exact Nat.lt_min.mpr ⟨by omega, Nat.lt_of_lt_of_le (by omega) (Nat.le_max_left 1 _)⟩
  unfold srmSurgeReplaceAdmissible
  simp only [Bool.not_false, Bool.true_and, Bool.and_eq_true, decide_eq_true_eq, Nat.zero_mul]
  exact ⟨⟨⟨hBudPos, hBudPos⟩, hCand⟩, Nat.zero_le _⟩

/-! ## Law SRM-4: Zero-NVMe Tier-2 Ring to Elastic Surge GPU Blit Admission -/

/-- Strict QSBR quiescence, layer/expert identity, and non-inflight admission for
    `0-NVMe` GPU-to-GPU blit promotion (`gpu-prog-copy-buf!`) directly from the
    Tier-2 staging ring into an Elastic Surge slot. -/
def srmT2ToSurgeBlitAdmissible
    (slabClosed t2Inflight : Bool)
    (surgeCap t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp : Nat) : Bool :=
  (!slabClosed) &&
  (!t2Inflight) &&
  decide (0 < surgeCap) &&
  decide (t2Slot < stageCap) &&
  decide (t2Layer = targetLayer) &&
  decide (t2Eid = targetEid) &&
  decide (t2GpuEp ≤ completedEp)

theorem srm_t2_blit_inflight_denied
    (slabClosed : Bool)
    (surgeCap t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp : Nat) :
    srmT2ToSurgeBlitAdmissible slabClosed true
      surgeCap t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp = false := by
  simp [srmT2ToSurgeBlitAdmissible]

theorem srm_t2_blit_unquiesced_denied
    (slabClosed t2Inflight : Bool)
    (surgeCap t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp : Nat)
    (hUnq : completedEp < t2GpuEp) :
    srmT2ToSurgeBlitAdmissible slabClosed t2Inflight
      surgeCap t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp = false := by
  have hNot : ¬ (t2GpuEp ≤ completedEp) := Nat.not_le.mpr hUnq
  simp [srmT2ToSurgeBlitAdmissible, hNot]

theorem srm_t2_blit_closed_or_zero_surge_denied
    (t2Inflight : Bool)
    (t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp : Nat) :
    srmT2ToSurgeBlitAdmissible true t2Inflight
      16 t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp = false ∧
    srmT2ToSurgeBlitAdmissible false t2Inflight
      0 t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp = false := by
  constructor <;> simp [srmT2ToSurgeBlitAdmissible]

end BeyondTransformerEdvm.SurgeRefreshAndMtpWaveLaw
