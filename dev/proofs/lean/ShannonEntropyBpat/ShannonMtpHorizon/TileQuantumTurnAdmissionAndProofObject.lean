-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 2/3 of `ShannonMtpHorizonAndStagingRingLaw`:
--   5b. M=4 Tile-Quantum Affine Cost & Strict Neural-Origin MTP ROI Attribution
--   5c. Over-RAM Linear MTP Purity, Warm-Cap Turn Admission & Active Rollout Floor
--   6.  Native `LeanPoo` ProofObject Composition (`C3.linearize` + `closePending`)

import ShannonEntropyBpat.ShannonMtpHorizon.CensoredSurvivalAndThreeTensorStaging

namespace Kontinuum.ShannonEntropyBpat.ShannonMtpHorizonAndStagingRingLaw

open LeanPoo.Prototype
open LeanPoo.Proof

-- ============================================================================
-- 5b. M=4 Tile-Quantum Affine Cost & Strict Neural-Origin MTP ROI Attribution
-- ============================================================================

/-- Two-part affine Over-RAM speculative wave latency inside the `M = 4` Metal tile quantum:
    `T(1 + dr) = baseB1Us + tileStepUs + dr * draftLinUs`, where `tileStepUs` is the fixed
    `B = 1 -> M = 4` tile/commit jump and `draftLinUs` is per-draft `blk.N` cost. -/
def affineTileWaveUs (baseB1Us tileStepUs draftLinUs dr : Nat) : Nat :=
  baseB1Us + tileStepUs + dr * draftLinUs

/-- Naive linear marginal cost extrapolation measured at `B = 2` (`dr = 1`):
    blames the entire fixed `tileStepUs` jump on a single draft token (`(T(2) - T(1)) / T(1)`). -/
def naiveLinearDeltaBpAtB2 (baseB1Us tileStepUs draftLinUs : Nat) : Nat :=
  if baseB1Us == 0 then 10000
  else ((tileStepUs + draftLinUs) * 10000) / baseB1Us

/-- True amortized marginal cost at `B = 3` (`dr = 2`, inside `M = 4` tile quantum). -/
def amortizedDeltaBpAtB3 (baseB1Us tileStepUs draftLinUs : Nat) : Nat :=
  if baseB1Us == 0 then 10000
  else ((tileStepUs + 2 * draftLinUs) * 10000) / (2 * baseB1Us)

/-- Initial seed width before EWMA calibration (`SMH-8b`):
    anchors Wave 1 at `B = 2` (`min(hwCap, min(2, 1 + maxRollout))`) so the zero-barrier
    `M = 2` fast path (`37.58 ms` vs `53.57 ms` at `B = 3`) is measured directly without
    triggering false ROI lockout on moderate-entropy prompts (`4K+80`, `p = 0.44`), while
    `shannonMtpPiecewiseOptimalWidth` immediately probes `B = 3` on Wave 2 whenever
    `c2 >= 14500` (concave `M = 4` entry cliff) or `p >= 7500`. -/
def shannonMtpInitialSeedWidth (hwCap maxRollout : Nat) (_splitIndBatchReady : Bool) : Nat :=
  let effHw := max 1 hwCap
  min effHw (min 2 (1 + maxRollout))

/-- Live silicon counterexample (`Qwen4-35B-A3B`: `T_b1 = 44410 us`, `C_step = 14800 us`,
    `C_lin = 4500 us`, `p = 6500 bp`): naive linear extrapolation from `B = 2` inflates
    `delta_bp` to `4345 bp` and traps `shannonMtpAdaptiveWidth` at `B = 2` (`1.65 tok / 63.69 ms`
    = `25.9 tok/s`), whereas `B = 3` (`dr = 2`) has amortized `delta_bp = 2679 bp`, expands to
    `B = 3`, and strictly dominates throughput (`2.07 tok / 64.15 ms` = `32.3 tok/s`)! -/
theorem counterexample_m4_tile_step_traps_b2_while_b3_dominates :
    naiveLinearDeltaBpAtB2 44410 14800 4500 = 4345 ∧
    amortizedDeltaBpAtB3 44410 14800 4500 = 2679 ∧
    shannonMtpAdaptiveWidth 6500 4345 4 2 = 2 ∧
    shannonMtpAdaptiveWidth 6500 2679 4 2 = 3 ∧
    shannonMtpInitialSeedWidth 4 2 true = 2 ∧
    shannonMtpInitialSeedWidth 4 2 false = 2 ∧
    207 * 6369 > 165 * 6415 := by
  decide

theorem shannon_mtp_initial_seed_width_bounded (hwCap maxRollout : Nat) (spl : Bool) :
    1 <= shannonMtpInitialSeedWidth hwCap maxRollout spl ∧
    shannonMtpInitialSeedWidth hwCap maxRollout spl <= max 1 hwCap := by
  unfold shannonMtpInitialSeedWidth
  dsimp only
  omega

/-- Strict neural-origin MTP draft source attribution:
    returns `2` (`'mtp`) iff the neural `SubMsDraftSlotIface` actually produced `neuralN >= 1`
    tokens; returns `1` (`'other`) if `neuralN == 0 ∧ totalVn >= 2`; returns `0` (`'none`)
    otherwise. Prevents desynced-cooldown `mb-pool` bigram waves (`neuralN == 0`) from
    charging `mtp-roi-gate` and locking MTP into `32 -> 64 -> 128` cooldown! -/
def mtpEffectiveDraftSourceCode (neuralN totalVn : Nat) : Nat :=
  if neuralN >= 1 then 2
  else if totalVn >= 2 then 1
  else 0

theorem counterexample_desynced_bigram_never_charged_to_mtp_roi :
    mtpEffectiveDraftSourceCode 0 4 ≠ 2 ∧
    mtpEffectiveDraftSourceCode 0 1 = 0 ∧
    mtpEffectiveDraftSourceCode 2 3 = 2 := by
  decide

theorem mtp_roi_charge_requires_nonzero_neural_draft (neuralN totalVn : Nat) :
    mtpEffectiveDraftSourceCode neuralN totalVn = 2 ↔ neuralN >= 1 := by
  unfold mtpEffectiveDraftSourceCode
  split
  · constructor <;> intro <;> omega
  · split <;> constructor <;> intro <;> omega

-- ============================================================================
-- 5c. Over-RAM Linear MTP Purity, Warm-Cap Turn Admission & Active Rollout Floor
-- ============================================================================

/-- Grafting branching auxiliary siblings onto a linear neural MTP chain is admissible
    only outside Over-RAM recurrent MoE (`!(overRam && hasRec && hasMoe)`), where
    branching forces `gdn-ro = 2` tree compaction and crosses the `M = 4` tile cliff. -/
def overramLinearMtpAuxGraftAdmissible (overRam hasRec hasMoe : Bool) : Bool :=
  !(overRam && hasRec && hasMoe)

/-- Cap-monotonic Split-Ind Over-RAM MTP turn-entry admission:
    preserves `>= 30% * E` global warm residency AND admits warmed `C_env`-bounded pools
    (`cap >= 28% * E ∧ hot0 >= 15% * E`) when `Split-Ind` batch hardware-indirect is
    ready, while strictly rejecting cold boot (`hot0 = 16 / 256`) and staying strictly
    monotone in BOTH `hot0` and `cap` (generous RAM `cap = 128` never locks out MTP!). -/
def overramSplitIndMtpTurnAdmissible
    (overRam splitIndReady mtpWarm mtpKvSynced : Bool)
    (hot0 cap nExp : Nat) : Bool :=
  if !overRam then true
  else
    splitIndReady && mtpWarm && mtpKvSynced && decide (nExp > 0) &&
      (decide (hot0 * 100 >= nExp * 30) ||
       (decide (cap * 100 >= nExp * 28) && decide (hot0 * 100 >= nExp * 15)))

/-- Legacy non-monotonic rule (`hot0 * 100 >= cap * 45`) kept purely for counterexample refutation. -/
def legacyNonMonotonicOverramMtpTurnAdmissible
    (overRam splitIndReady mtpWarm mtpKvSynced : Bool)
    (hot0 cap nExp : Nat) : Bool :=
  if !overRam then true
  else
    splitIndReady && mtpWarm && mtpKvSynced && decide (nExp > 0) &&
      (decide (hot0 * 100 >= nExp * 30) ||
       (decide (cap > 0) && decide (hot0 * 100 >= cap * 45) && decide (hot0 * 100 >= nExp * 15)))

/-- Under hardware-indirect Split-Ind Over-RAM MoE, preserve `min(cfgRoll, 2)` (`B = 3`
    inside the `M = 4` tile quantum) across `active` entropy waves instead of dropping
    to the `B = 2` step-cliff local minimum; adaptive Renewal-Reward width still contracts
    smoothly if observed `p_bp` falls below break-even. -/
def overramSplitIndMtpActiveRolloutFloor
    (hasMoe hasRec overRam splitIndReady : Bool) (cfgRoll entRoll : Nat) : Nat :=
  if hasMoe && hasRec && overRam && splitIndReady then
    max entRoll (min cfgRoll 2)
  else
    entRoll

theorem counterexample_overram_linear_mtp_turn1_and_active_m4_quantum :
    overramLinearMtpAuxGraftAdmissible true true true = false ∧
    overramLinearMtpAuxGraftAdmissible false true true = true ∧
    overramSplitIndMtpTurnAdmissible true true true true 41 84 256 = true ∧
    overramSplitIndMtpTurnAdmissible true true true true 41 128 256 = true ∧
    overramSplitIndMtpTurnAdmissible true true true true 16 84 256 = false ∧
    overramSplitIndMtpTurnAdmissible true true false true 80 84 256 = false ∧
    overramSplitIndMtpActiveRolloutFloor true true true true 2 1 = 2 ∧
    overramSplitIndMtpActiveRolloutFloor true true true false 2 1 = 1 := by
  decide

/-- Counterexample refuting the legacy `hot0 >= 45% * cap` predicate:
    at identical warm residency `hot0 = 50 / 256`, generous free RAM `cap = 128`
    was paradoxically REJECTED while tighter `cap = 84` was ADMITTED! -/
theorem counterexample_legacy_cap45_violates_ram_monotonicity :
    legacyNonMonotonicOverramMtpTurnAdmissible true true true true 50 84 256 = true ∧
    legacyNonMonotonicOverramMtpTurnAdmissible true true true true 50 128 256 = false ∧
    overramSplitIndMtpTurnAdmissible true true true true 50 84 256 = true ∧
    overramSplitIndMtpTurnAdmissible true true true true 50 128 256 = true := by
  decide

theorem overram_split_ind_turn_admissible_monotone_in_cap
    (overRam splitIndReady mtpWarm mtpKvSynced : Bool) (hot0 cap1 cap2 nExp : Nat)
    (hCap : cap1 <= cap2)
    (hAdm : overramSplitIndMtpTurnAdmissible overRam splitIndReady mtpWarm mtpKvSynced hot0 cap1 nExp = true) :
    overramSplitIndMtpTurnAdmissible overRam splitIndReady mtpWarm mtpKvSynced hot0 cap2 nExp = true := by
  cases overRam with
  | false => simp [overramSplitIndMtpTurnAdmissible]
  | true =>
    simp only [overramSplitIndMtpTurnAdmissible, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hAdm ⊢
    obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := hAdm
    refine ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, ?_⟩
    rcases h5 with hGlob | ⟨hC1, hH15⟩
    · exact Or.inl hGlob
    · exact Or.inr ⟨by omega, hH15⟩

theorem overram_split_ind_turn_admissible_monotone_in_hot
    (overRam splitIndReady mtpWarm mtpKvSynced : Bool) (hot1 hot2 cap nExp : Nat)
    (hHot : hot1 <= hot2)
    (hAdm : overramSplitIndMtpTurnAdmissible overRam splitIndReady mtpWarm mtpKvSynced hot1 cap nExp = true) :
    overramSplitIndMtpTurnAdmissible overRam splitIndReady mtpWarm mtpKvSynced hot2 cap nExp = true := by
  cases overRam with
  | false => simp [overramSplitIndMtpTurnAdmissible]
  | true =>
    simp only [overramSplitIndMtpTurnAdmissible, Bool.not_true, Bool.false_eq_true, ↓reduceIte,
      Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hAdm ⊢
    obtain ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩ := hAdm
    refine ⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, ?_⟩
    rcases h5 with hGlob | ⟨hC, hH15⟩
    · exact Or.inl (by omega)
    · exact Or.inr ⟨hC, by omega⟩

theorem overram_split_ind_turn_admissible_rejects_cold_boot
    (splitIndReady mtpWarm mtpKvSynced : Bool) (cap : Nat) :
    overramSplitIndMtpTurnAdmissible true splitIndReady mtpWarm mtpKvSynced 16 cap 256 = false := by
  unfold overramSplitIndMtpTurnAdmissible
  simp

-- ============================================================================
-- 6. Native LeanPoo ProofObject Composition (`C3.linearize` + `closePending`)
-- ============================================================================

def smhInheritanceDAG : List (String × List String) :=
  [ ("SmhUnifiedLaw", ["SmhAdaptiveMtpHorizon", "SmhSplitIndRoiPolicy", "Smh3TensorActorStaging", "SmhStagingRingCache"])
  , ("SmhAdaptiveMtpHorizon", ["ShannonBpatCoreLaw"])
  , ("SmhSplitIndRoiPolicy", ["ShannonBpatCoreLaw"])
  , ("Smh3TensorActorStaging", ["ShannonBpatCoreLaw"])
  , ("SmhStagingRingCache", ["ShannonBpatCoreLaw"])
  , ("ShannonBpatCoreLaw", [])
  ]

#guard match C3.linearize smhInheritanceDAG "SmhUnifiedLaw" with
  | .ok xs => xs == [ "SmhUnifiedLaw"
                    , "SmhAdaptiveMtpHorizon"
                    , "SmhSplitIndRoiPolicy"
                    , "Smh3TensorActorStaging"
                    , "SmhStagingRingCache"
                    , "ShannonBpatCoreLaw" ]
  | .error _ => false

abbrev SmhState := State SmhSlot SmhVal
abbrev SmhPatch := Patch SmhSlot SmhVal

def oblAdaptiveMtpHorizon : Obligation SmhSlot SmhVal where
  dependencies := [.adaptiveMtpHorizon]
  holds := fun st =>
    shannonMtpAdaptiveWidth (st .adaptiveMtpHorizon) 2800 4 3 <= 4
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .adaptiveMtpHorizon (by simp)
    rw [← h1]
    exact hHolds

def oblSplitIndRoi : Obligation SmhSlot SmhVal where
  dependencies := [.splitIndRoiPolicy]
  holds := fun st =>
    overramMtpRoiMinBackoff (st .splitIndRoiPolicy) >= 16
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .splitIndRoiPolicy (by simp)
    rw [← h1]
    exact hHolds

def oblThreeTensorStaging : Obligation SmhSlot SmhVal where
  dependencies := [.threeTensorActorStaging]
  holds := fun st =>
    actorStaging3TensorFanout (st .threeTensorActorStaging) 12 1 true <= 1
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .threeTensorActorStaging (by simp)
    rw [← h1]
    exact hHolds

def oblStagingRingCache : Obligation SmhSlot SmhVal where
  dependencies := [.stagingRingCache]
  holds := fun st =>
    stagingRingExtraWiredBytes (st .stagingRingCache) (st .stagingRingCache) = 0
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .stagingRingCache (by simp)
    rw [← h1]
    exact hHolds

def canonicalSmhObligations : List (Obligation SmhSlot SmhVal) :=
  [ oblAdaptiveMtpHorizon, oblSplitIndRoi, oblThreeTensorStaging, oblStagingRingCache ]

def horizonPatch (newPBp : Nat) : SmhPatch :=
  Patch.set (Key := SmhSlot) (Value := SmhVal) .adaptiveMtpHorizon newPBp

theorem smh_selective_recertification_frames_staging_on_horizon_patch
    (st : SmhState) (newPBp : Nat)
    (hCert : Certificate ⟨st, canonicalSmhObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, canonicalSmhObligations⟩ (horizonPatch newPBp)) := by
  apply LeanPoo.Proof.closePending ⟨st, canonicalSmhObligations⟩ (horizonPatch newPBp) hCert
  intro obl hPending
  have hElem : obl ∈ canonicalSmhObligations.filter (fun o =>
      !(changedDependencies o (horizonPatch newPBp)).isEmpty) := by
    simpa [pending, horizonPatch, Patch.set] using hPending
  have hOnly : obl = oblAdaptiveMtpHorizon := by
    simp [canonicalSmhObligations, changedDependencies, horizonPatch, Patch.set,
          oblAdaptiveMtpHorizon, oblSplitIndRoi, oblThreeTensorStaging, oblStagingRingCache] at hElem
    exact hElem
  subst hOnly
  have hB := (smh1a_width_bounded newPBp 2800 4 3 (by decide)).2.1
  simpa [oblAdaptiveMtpHorizon, horizonPatch, Patch.set, LeanPoo.Proof.append] using hB

end Kontinuum.ShannonEntropyBpat.ShannonMtpHorizonAndStagingRingLaw
