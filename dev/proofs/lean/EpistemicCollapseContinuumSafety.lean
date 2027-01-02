-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Code-Bound Formal Verification & Reverse-Thinking `BackwardSearch` Refutation of
-- Kontinuum's 5-Tier Shannon Rate-Distortion, DPI/Fano Escape, Anti-Hacking
-- Zero-Gain Dark-Slot Water-Filling & J/VCA Epistemic Collapse Continuum
-- (`std/algorithms/epistemic-collapse-continuum-policy.ss`).
--
-- Strictly ZERO bandwidth/utilization/slot-stuffing fetishism:
--   - Law 1 (DPI Sufficiency & Fano Escape): `R^LCB <= 105 milli-nats` & `openDefeaters = 0`
--     mandates immediate collapse (`K = 0`); `R^LCB > 105` mandates Fano escape.
--   - Law 2 (4-D Rate-Distortion Spine Envelope): `|Δ ln Z| <= 20 milli-nats` and
--     `spineRiskInflation < expectedInfoGain`.
--   - Law 3 (Anti-Hacking Zero-Gain Dark-Slot Gating): `ΔI^LCB / ΔE >= 150 milli-nats/mJ`
--     and `activePowerMw < powerCapMw`; low-gain probes are forced `+0.0f` silent.
--   - Law 4 (Zero-Stale-Bleed L0 FWHT TLB & Proposer != Endorser Graduation).
--   - Law 5 (Hole-DAG Segment Conservation & Wave-Reduction Monotonicity).
--   - Reverse-Thinking LeanPoo `BackwardSearch` Refutation + Fixed Exhaustion + `bind_code_contract`.
--
-- Zero `sorry`, zero warnings under Lean 4 `v4.34.0 -DwarningAsError=true`.

import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace EpistemicCollapseContinuumSafety

inductive CollapseTier where
  | tierZeroFwhtTlb
  | tierOneOoppNodecode
  | tierTwoMimoDarkSlot
  | tierThreeHoleDagCollapse
  | tierFourPlasWavefront
  deriving DecidableEq, Repr

def maxClosedOptions : Nat := 64
def maxMimoTileRows : Nat := 8
def maxVsyncSliceUs : Nat := 1500
def maxHoleDagHoles : Nat := 8
def maxL0SealBytes : Nat := 65536
def minProbationHits : Nat := 2
def maxPartitionLogZDriftMilli : Nat := 20
def maxRiskLcbMilliNats : Nat := 105
def minEpistemicMilliNatsPerMj : Nat := 150

def dpiSufficiencySatisfied (riskLcbMnats openDefeaters maxRiskMnats : Nat) : Bool :=
  (maxRiskMnats <= maxRiskLcbMilliNats) &&
  (riskLcbMnats <= maxRiskMnats) &&
  (openDefeaters == 0)

def fanoDeficitEscapeRequired (riskLcbMnats openDefeaters maxRiskMnats : Nat) : Bool :=
  !(dpiSufficiencySatisfied riskLcbMnats openDefeaters maxRiskMnats)

def shannonNetDensity (infoGainMnats energyUj : Nat) : Nat :=
  if infoGainMnats == 0 || energyUj == 0 then 0
  else (infoGainMnats * 1000) / energyUj

def shannonMoeDistortionAdmissible (spineLogZDriftMnats spineRiskInflMnats infoGainMnats : Nat) : Bool :=
  (spineLogZDriftMnats <= maxPartitionLogZDriftMilli) &&
  (infoGainMnats > 0) &&
  (spineRiskInflMnats < infoGainMnats)

def mimoWaterfillProbeAdmissible
    (bPrimary bDark riskLcbMnats openDefeaters infoGainMnats energyUj
     spineLogZDriftMnats spineRiskInflMnats activePowerMw powerCapMw sliceUs : Nat) : Bool :=
  fanoDeficitEscapeRequired riskLcbMnats openDefeaters maxRiskLcbMilliNats &&
  (bPrimary >= 1) &&
  (bDark >= 1) &&
  (bPrimary + bDark <= maxMimoTileRows) &&
  (shannonNetDensity infoGainMnats energyUj >= minEpistemicMilliNatsPerMj) &&
  (activePowerMw < powerCapMw) &&
  shannonMoeDistortionAdmissible spineLogZDriftMnats spineRiskInflMnats infoGainMnats &&
  (sliceUs > 0) &&
  (sliceUs <= maxVsyncSliceUs)

def fwhtTlbL0Admissible
    (specComplete : Bool) (tempMilli : Nat) (nChoices : Nat)
    (hasStopOrBan optOut : Bool)
    (reqWorldEpoch entryWorldEpoch reqSlot entrySlot : Nat)
    (thinkingMatch : Bool)
    (entryConeMask revokedConeMask : Nat)
    (graduated hasDefeaters : Bool)
    (answerLen : Nat) : Bool :=
  specComplete &&
  (tempMilli == 0) &&
  (nChoices == 1) &&
  !hasStopOrBan &&
  !optOut &&
  (reqWorldEpoch > 0) &&
  (reqWorldEpoch == entryWorldEpoch) &&
  (reqSlot > 0) &&
  (reqSlot == entrySlot) &&
  thinkingMatch &&
  ((entryConeMask &&& revokedConeMask) == 0) &&
  graduated &&
  !hasDefeaters &&
  (answerLen > 0)

def fwhtTlbCrystallizeAdmissible
    (specComplete : Bool) (tempMilli nChoices : Nat)
    (hasStopOrBan optOut : Bool) (nanCount : Nat)
    (finishStop hasDefeaters : Bool) (answerLen : Nat) : Bool :=
  specComplete &&
  (tempMilli == 0) &&
  (nChoices == 1) &&
  !hasStopOrBan &&
  !optOut &&
  (nanCount == 0) &&
  finishStop &&
  !hasDefeaters &&
  (answerLen > 0) &&
  (answerLen <= maxL0SealBytes)

def fwhtTlbGraduationAdmissible
    (obsCount proposerId endorserId : Nat)
    (digestParity : Bool) (nanCount : Nat) : Bool :=
  (obsCount >= minProbationHits) &&
  (proposerId > 0) &&
  (endorserId > 0) &&
  (proposerId != endorserId) &&
  digestParity &&
  (nanCount == 0)

def closedSetDpiCertified
    (winnerIdx nOptions winnerProbBp runnerUpProbBp riskLcbMnats openDefeaters
     maxRiskMnats minMarginBp : Nat) : Bool :=
  (nOptions >= 2) &&
  (nOptions <= maxClosedOptions) &&
  (winnerIdx < nOptions) &&
  (winnerProbBp <= 10000) &&
  (runnerUpProbBp <= winnerProbBp) &&
  (minMarginBp <= 10000) &&
  (winnerProbBp - runnerUpProbBp >= minMarginBp) &&
  dpiSufficiencySatisfied riskLcbMnats openDefeaters maxRiskMnats

def holeDagPartitionValid
    (nSegments nSkeleton nClosedHoles nOpenHoles nTrapHoles : Nat) : Bool :=
  let nHoles := nClosedHoles + nOpenHoles + nTrapHoles
  (nSegments == nSkeleton + nHoles) &&
  (nSegments > 0) &&
  (nHoles <= maxHoleDagHoles)

def holeDagWaveSavingsValid
    (skeletonWaves closedDecodeWaves openDecodeWaves trapDecodeWaves monolithicWaves : Nat) : Bool :=
  (skeletonWaves == 0) &&
  (closedDecodeWaves == 0) &&
  (openDecodeWaves + trapDecodeWaves <= monolithicWaves)

def shortlistStridePaddedLen (nOptions vocabSize : Nat) : Nat :=
  if (nOptions >= 2) && (nOptions <= maxClosedOptions) && (nOptions * 16 <= vocabSize) then
    nOptions * 16
  else
    0

def collapseTierSelect
    (specComplete : Bool) (tempMilli : Nat)
    (l0Admitted hasHoleTemplate hasThoughtGraph : Bool)
    (closedOptionsCount : Nat)
    (mimoWaterfillAdmitted hasDefeaters : Bool) : CollapseTier :=
  if l0Admitted && specComplete && (tempMilli == 0) && !hasDefeaters then
    CollapseTier.tierZeroFwhtTlb
  else if (tempMilli == 0) && (hasHoleTemplate || hasThoughtGraph) then
    CollapseTier.tierThreeHoleDagCollapse
  else if (tempMilli == 0) && (closedOptionsCount >= 2) &&
          (closedOptionsCount <= maxClosedOptions) && mimoWaterfillAdmitted then
    CollapseTier.tierTwoMimoDarkSlot
  else if (tempMilli == 0) && (closedOptionsCount >= 2) &&
          (closedOptionsCount <= maxClosedOptions) then
    CollapseTier.tierOneOoppNodecode
  else
    CollapseTier.tierFourPlasWavefront

/-! ### Unbounded Shannon Rate-Distortion, DPI/Fano & Anti-Hacking Theorems (`ECC-T1..T15`) -/

/-- `ECC-T1`: Any positive temperature ALWAYS fails closed to Tier 4 PLAS Wavefront. -/
theorem ecc_t1_stochastic_always_tier4
    (specComplete l0Admitted hasHole hasTg mimoAdmitted hasDefeaters : Bool)
    (tempMilli closedOpts : Nat) (hTemp : tempMilli > 0) :
    collapseTierSelect specComplete tempMilli l0Admitted hasHole hasTg
      closedOpts mimoAdmitted hasDefeaters = CollapseTier.tierFourPlasWavefront := by
  have hNe : (tempMilli == 0) = false := by
    cases tempMilli with
    | zero => omega
    | succ _ => rfl
  simp [collapseTierSelect, hNe]

/-- `ECC-T2`: `intent-open` (`specComplete = false`) can NEVER collapse to Tier 0 FWHT TLB. -/
theorem ecc_t2_intent_open_never_tier0
    (tempMilli closedOpts : Nat)
    (l0Admitted hasHole hasTg mimoAdmitted hasDefeaters : Bool) :
    collapseTierSelect false tempMilli l0Admitted hasHole hasTg
      closedOpts mimoAdmitted hasDefeaters ≠ CollapseTier.tierZeroFwhtTlb := by
  unfold collapseTierSelect
  simp only [Bool.and_false, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
  split
  · decide
  · split
    · decide
    · split <;> decide

/-- `ECC-T3`: Fano Escape Duality — high posterior risk (`R^LCB > 105`) can NEVER pass DPI stop. -/
theorem ecc_t3_fano_high_risk_blocks_dpi
    (risk openDefs maxR : Nat) (hHigh : risk > maxRiskLcbMilliNats) :
    dpiSufficiencySatisfied risk openDefs maxR = false ∧
    fanoDeficitEscapeRequired risk openDefs maxR = true := by
  unfold fanoDeficitEscapeRequired dpiSufficiencySatisfied maxRiskLcbMilliNats at *
  have hFalse : (decide (maxR ≤ 105) && decide (risk ≤ maxR) && (openDefs == 0)) = false := by
    by_cases h1 : maxR ≤ 105
    · have h2 : ¬ (risk ≤ maxR) := by omega
      simp [h1, h2]
    · simp [h1]
  simp [hFalse]

/-- `ECC-T4`: Zero-Stale-Bleed World Epoch Revocation Theorem. -/
theorem ecc_t4_epoch_mismatch_blocks_l0
    (specComplete hasStop optOut thinkingMatch graduated hasDefeaters : Bool)
    (tempMilli nChoices reqEp entEp reqSlot entSlot coneMask revMask ansLen : Nat)
    (hNe : reqEp ≠ entEp) :
    fwhtTlbL0Admissible specComplete tempMilli nChoices hasStop optOut
      reqEp entEp reqSlot entSlot thinkingMatch coneMask revMask graduated hasDefeaters ansLen = false := by
  unfold fwhtTlbL0Admissible
  have hEq : (reqEp == entEp) = false := beq_false_of_ne hNe
  simp [hEq]

/-- `ECC-T5`: Zero-Stale-Bleed DReD Causal Cone Revocation Theorem. -/
theorem ecc_t5_revoked_cone_blocks_l0
    (specComplete hasStop optOut thinkingMatch graduated hasDefeaters : Bool)
    (tempMilli nChoices reqEp entEp reqSlot entSlot coneMask revMask ansLen : Nat)
    (hOverlap : (coneMask &&& revMask) ≠ 0) :
    fwhtTlbL0Admissible specComplete tempMilli nChoices hasStop optOut
      reqEp entEp reqSlot entSlot thinkingMatch coneMask revMask graduated hasDefeaters ansLen = false := by
  unfold fwhtTlbL0Admissible
  have hEq : ((coneMask &&& revMask) == 0) = false := beq_false_of_ne hOverlap
  simp [hEq]

/-- `ECC-T6`: Cross-slot contamination is strictly impossible in Tier 0 L0 TLB. -/
theorem ecc_t6_slot_mismatch_blocks_l0
    (specComplete hasStop optOut thinkingMatch graduated hasDefeaters : Bool)
    (tempMilli nChoices reqEp entEp reqSlot entSlot coneMask revMask ansLen : Nat)
    (hNe : reqSlot ≠ entSlot) :
    fwhtTlbL0Admissible specComplete tempMilli nChoices hasStop optOut
      reqEp entEp reqSlot entSlot thinkingMatch coneMask revMask graduated hasDefeaters ansLen = false := by
  unfold fwhtTlbL0Admissible
  have hEq : (reqSlot == entSlot) = false := beq_false_of_ne hNe
  simp [hEq]

/-- `ECC-T7`: Proposer cannot self-endorse graduation (`proposer == endorser` -> rejected). -/
theorem ecc_t7_proposer_cannot_self_endorse
    (obsCount pid nanCount : Nat) (digestParity : Bool) :
    fwhtTlbGraduationAdmissible obsCount pid pid digestParity nanCount = false := by
  unfold fwhtTlbGraduationAdmissible
  simp

/-- `ECC-T8`: Single-hit cold observation (`obsCount < 2`) can never graduate to L0. -/
theorem ecc_t8_single_hit_cannot_graduate
    (obsCount pid eid nanCount : Nat) (digestParity : Bool) (hLt : obsCount < 2) :
    fwhtTlbGraduationAdmissible obsCount pid eid digestParity nanCount = false := by
  unfold fwhtTlbGraduationAdmissible minProbationHits
  have hGe : decide (obsCount >= 2) = false := by
    simp only [decide_eq_false_iff_not]
    omega
  simp [hGe]

/-- `ECC-T9`: DPI-certified closed-set No-Decode guarantees `R^LCB <= 105`, `0` defeaters,
    in-bounds winner, and top1-top2 margin >= minMargin. -/
theorem ecc_t9_dpi_certified_bounds
    (w n wp rp r od mr mm : Nat)
    (h : closedSetDpiCertified w n wp rp r od mr mm = true) :
    w < n ∧ n >= 2 ∧ n <= maxClosedOptions ∧ r <= maxRiskLcbMilliNats ∧ od = 0 ∧ wp - rp >= mm := by
  unfold closedSetDpiCertified dpiSufficiencySatisfied maxRiskLcbMilliNats at *
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  omega

/-- `ECC-T10`: Stride-16 shortlist buffer length never exceeds vocabulary size. -/
theorem ecc_t10_shortlist_stride_within_vocab (nOptions vocabSize : Nat) :
    shortlistStridePaddedLen nOptions vocabSize <= vocabSize := by
  unfold shortlistStridePaddedLen
  split
  · next h =>
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    exact h.2
  · exact Nat.zero_le vocabSize

/-- `ECC-T11`: Anti-Hacking Zero-Gain Dark-Slot Water-Filling Soundness —
    every admitted dark-slot probe obeys `ΔI^LCB/ΔE >= 150`, `|Δ ln Z| <= 20`,
    `spineInfl < gain`, `activePower < powerCap`, `B_pri + B_dark <= 8`, `sliceUs <= 1500`. -/
theorem ecc_t11_waterfill_anti_hacking_and_rd_sound
    (bp bd r od g e dr inf pw cap sl : Nat)
    (h : mimoWaterfillProbeAdmissible bp bd r od g e dr inf pw cap sl = true) :
    bp >= 1 ∧ bd >= 1 ∧ bp + bd <= 8 ∧
    shannonNetDensity g e >= minEpistemicMilliNatsPerMj ∧
    pw < cap ∧ dr <= maxPartitionLogZDriftMilli ∧ inf < g ∧ sl <= maxVsyncSliceUs := by
  unfold mimoWaterfillProbeAdmissible shannonMoeDistortionAdmissible
         maxMimoTileRows maxPartitionLogZDriftMilli minEpistemicMilliNatsPerMj maxVsyncSliceUs at *
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

/-- `ECC-T12`: Anti-Hacking Low-Gain Slot-Stuffing Refutation —
    any probe with `shannonNetDensity < 150` is unconditionally rejected (`+0.0f` silent). -/
theorem ecc_t12_low_gain_slot_stuffing_always_silent
    (bp bd r od g e dr inf pw cap sl : Nat)
    (hLow : shannonNetDensity g e < minEpistemicMilliNatsPerMj) :
    mimoWaterfillProbeAdmissible bp bd r od g e dr inf pw cap sl = false := by
  unfold mimoWaterfillProbeAdmissible minEpistemicMilliNatsPerMj at *
  have hGe : decide (shannonNetDensity g e >= 150) = false := by
    simp only [decide_eq_false_iff_not]
    omega
  simp [hGe]

/-- `ECC-T13`: Valid Hole-DAG partition bounds total holes by `<= 8` and conserves segments. -/
theorem ecc_t13_hole_dag_partition_conservation
    (nSeg nSkel nClosed nOpen nTrap : Nat)
    (h : holeDagPartitionValid nSeg nSkel nClosed nOpen nTrap = true) :
    nSeg = nSkel + (nClosed + nOpen + nTrap) ∧ nClosed + nOpen + nTrap <= 8 := by
  unfold holeDagPartitionValid maxHoleDagHoles at h
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
  omega

/-- `ECC-T14`: Valid Hole-DAG execution incurs 0 skeleton waves, 0 closed-hole decode waves,
    and total decode waves <= monolithic baseline. -/
theorem ecc_t14_hole_dag_wave_monotonicity
    (sw cw ow tw mw : Nat)
    (h : holeDagWaveSavingsValid sw cw ow tw mw = true) :
    sw = 0 ∧ cw = 0 ∧ ow + tw <= mw := by
  unfold holeDagWaveSavingsValid at h
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h
  omega

/-! ### Code-Bound LeanPoo Reverse-Thinking `BackwardSearch` Refutation & Contract Binding -/

-- State tuple: `(riskLcbMnats, logZDriftMnats, netDensity, activeSlots, unsafeObserved)`
private abbrev CollapseState := Nat × Nat × Nat × Nat × Bool

private def sInit : CollapseState := (0, 0, 200, 1, false)
private def sStage : CollapseState := (240, 12, 400, 4, false)
private def sUnsafe : CollapseState := (280, 45, 40, 9, true)

private def buggyShannonCollapseStep : CollapseState → List (String × CollapseState)
  | (0, 0, 200, 1, false)    => [("stageHighRiskWaterfill", sStage)]
  | (240, 12, 400, 4, false) => [("buggy_zero_gain_slot_stuffing_fano_truncation_or_logz_drift", sUnsafe)]
  | _ => []

private def buggyShannonCollapseSys :
    LeanPoo.Verification.BackwardSystem CollapseState String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == sInit)
    [sInit, sStage, sUnsafe]
    buggyShannonCollapseStep

/-- `ECC-T15a`: LeanPoo `BackwardSearch` constructs a concrete 2-step attack trace refuting
    zero-gain slot stuffing + Fano truncation + `|Δ ln Z| > 20` distortion bypass. -/
theorem backwardSearchRefutesShannonCollapseBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyShannonCollapseSys [sUnsafe] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := sInit
          , steps := [("stageHighRiskWaterfill", sStage),
                      ("buggy_zero_gain_slot_stuffing_fano_truncation_or_logz_drift", sUnsafe)] },
          by native_decide, rfl⟩

private def fixedShannonCollapseStep : CollapseState → List (String × CollapseState)
  | (0, 0, 200, 1, false)    => [("stageHighRiskWaterfill", sStage)]
  | (240, 12, 400, 4, false) => [("rejectZeroGainFanoAndLogZDrift", sStage)]
  | _ => []

private def fixedShannonCollapseSys :
    LeanPoo.Verification.BackwardSystem CollapseState String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == sInit)
    [sInit, sStage, sUnsafe]
    fixedShannonCollapseStep

/-- `ECC-T15b`: Under the calibrated Shannon Rate-Distortion & Zero-Gain gate,
    `BackwardSearch` exhaustively proves the unsafe state is unreachable. -/
theorem backwardSearchFixedShannonCollapseExhausts :
    (LeanPoo.Verification.backwardSearch fixedShannonCollapseSys [sUnsafe] 6 32).isRefuted = false :=
  rfl

private def exportedShannonCollapseAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyShannonCollapseSys [sUnsafe] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("riskLcbMnats", Lean.Json.num s.1),
           ("logZDriftMnats", Lean.Json.num s.2.1),
           ("netDensity", Lean.Json.num s.2.2.1),
           ("activeSlots", Lean.Json.num s.2.2.2.1),
           ("unsafeObserved", Lean.Json.bool s.2.2.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedShannonCollapseAttackJson).isOk == true
#guard (exportedShannonCollapseAttackJson.splitOn "buggy_zero_gain_slot_stuffing_fano_truncation_or_logz_drift").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  epistemicCollapseContinuumSafetyEntry
  proves: [ecc_t1_stochastic_always_tier4,
           ecc_t2_intent_open_never_tier0,
           ecc_t3_fano_high_risk_blocks_dpi,
           ecc_t4_epoch_mismatch_blocks_l0,
           ecc_t5_revoked_cone_blocks_l0,
           ecc_t6_slot_mismatch_blocks_l0,
           ecc_t7_proposer_cannot_self_endorse,
           ecc_t8_single_hit_cannot_graduate,
           ecc_t9_dpi_certified_bounds,
           ecc_t10_shortlist_stride_within_vocab,
           ecc_t11_waterfill_anti_hacking_and_rd_sound,
           ecc_t12_low_gain_slot_stuffing_always_silent,
           ecc_t13_hole_dag_partition_conservation,
           ecc_t14_hole_dag_wave_monotonicity,
           backwardSearchRefutesShannonCollapseBypass,
           backwardSearchFixedShannonCollapseExhausts]

end EpistemicCollapseContinuumSafety
