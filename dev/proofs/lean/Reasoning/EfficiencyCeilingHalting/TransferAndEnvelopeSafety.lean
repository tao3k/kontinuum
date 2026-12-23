/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum Formal Safety Proofs — Submodule 7:
  Transfer-Envelope Harvest, Filtered Factor-Cone Calibration &
  Toggle-Independent Admissibility Safety
  (`dev/proofs/lean/Reasoning/EfficiencyCeilingHalting/TransferAndEnvelopeSafety.lean`).

  Pure zero-Mathlib Lean 4 (Core/Std only):
    - Attack 45 & Theorem 54: Source-Spec-Envelope Harvest Gate & Gain-Ranked
      Multi-Axis Transfer Projection (`silicon-law-transfer.ss`).
    - Attack 46 & Theorem 55: Quarantine- & Envelope-Filtered Empirical Causal
      Factor-Cone & Admissible-Incumbent Guard (`halt-target-envelope.ss`).
    - Attack 47 & Theorem 56: Ceiling-Toggle-Independent Admissibility Guard &
      Tail-Admissible Feasibility Recovery (`epistemic-graph-loop.ss`,
      `graph-loop-projection.ss`).
-/
import Reasoning.EfficiencyCeilingHalting.MultiEpochAndQuarantineSafety

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

-- ============================================================================
-- Attack 45 & Theorem 54:
-- Source-Spec-Envelope Harvest Gate & Gain-Ranked Multi-Axis Transfer Projection
-- (`silicon-law-registry-harvest-session!` & `silicon-law-project-transfer-moves`
--  in `silicon-law-transfer.ss`)
-- ============================================================================

structure SourceHarvestTrial where
  passingBasic      : Bool
  gainGt101         : Bool
  hwQuarantined     : Bool
  sealedRank3       : Bool
  obsErrMilli       : Nat
  specRdBudgetMilli : Nat
  obsJrMilli        : Nat
  specMaxJrMilli    : Nat   -- active when > 1000
  deriving DecidableEq, Repr

/-- Naive harvest predicate: checks only basic compile/audit/parity/nan=0,
    gain > 1.01, non-quarantine, and Rank-3 seal — leaking post-tightening
    trials that violate the active source spec's RD or tail-jitter envelope! -/
def naiveHarvestTrialAdmitted (t : SourceHarvestTrial) : Bool :=
  t.passingBasic && t.gainGt101 && !t.hwQuarantined && t.sealedRank3

/-- Sound harvest predicate: jointly enforces source-spec RD budget and active
    tail-jitter envelope (`specMaxJrMilli <= 1000 ∨ obsJrMilli <= specMaxJrMilli`). -/
def soundHarvestTrialAdmitted (t : SourceHarvestTrial) : Bool :=
  t.passingBasic && t.gainGt101 && !t.hwQuarantined && t.sealedRank3 &&
  decide (t.obsErrMilli ≤ t.specRdBudgetMilli) &&
  (decide (t.specMaxJrMilli ≤ 1000) || decide (t.obsJrMilli ≤ t.specMaxJrMilli))

structure TransferAxisLaw where
  axisId     : Nat
  gainMilli  : Nat
  jrMilli    : Nat
  errMilli   : Nat
  deriving DecidableEq, Repr

/-- Strict deterministic Pareto-priority comparator for single-axis transfer fallbacks:
    `(gain DESC, tail-jitter ASC, max-abs-err ASC)`. -/
def transferLawBeats (a b : TransferAxisLaw) : Bool :=
  if a.gainMilli != b.gainMilli then decide (a.gainMilli > b.gainMilli)
  else if a.jrMilli != b.jrMilli then decide (a.jrMilli < b.jrMilli)
  else decide (a.errMilli < b.errMilli)

/-- First single-axis fallback (`T2`) chosen from two admissible laws `[l1, l2]`
    under tight `maxTransferMoves = 2` (after composite `T1`):
    - Naive declaration-order emits `l1` unconditionally, starving a higher-gain `l2`;
    - Gain-ranked projection emits whichever law wins `transferLawBeats`. -/
def naiveDeclOrderFirstFallback (l1 _l2 : TransferAxisLaw) : Nat := l1.axisId

def soundGainRankedFirstFallback (l1 l2 : TransferAxisLaw) : Nat :=
  if transferLawBeats l2 l1 then l2.axisId else l1.axisId

def postTightenJitteryHarvestWitness : SourceHarvestTrial :=
  { passingBasic := true, gainGt101 := true, hwQuarantined := false,
    sealedRank3 := true, obsErrMilli := 1, specRdBudgetMilli := 10,
    obsJrMilli := 1600, specMaxJrMilli := 1150 }

def lowGainDeclFirstLaw : TransferAxisLaw :=
  { axisId := 1, gainMilli := 1040, jrMilli := 1020, errMilli := 1 }

def highGainDeclLastLaw : TransferAxisLaw :=
  { axisId := 4, gainMilli := 2850, jrMilli := 1020, errMilli := 1 }

/-- Attack 45 (Constructive Refutation):
    (a) Naive harvesting admits a trial violating active source spec tail-jitter (`1.60x > 1.15x`);
    (b) Declaration-order transfer fallback starves `ax4` (`2.85x`) behind `ax1` (`1.04x`). -/
theorem naive_unfiltered_harvest_and_decl_order_transfer_refuted :
    naiveHarvestTrialAdmitted postTightenJitteryHarvestWitness = true ∧
    soundHarvestTrialAdmitted postTightenJitteryHarvestWitness = false ∧
    naiveDeclOrderFirstFallback lowGainDeclFirstLaw highGainDeclLastLaw = 1 ∧
    soundGainRankedFirstFallback lowGainDeclFirstLaw highGainDeclLastLaw = 4 := by
  decide

/-- Theorem 54 (Source-Spec-Envelope Harvest & Gain-Ranked Multi-Axis Transfer Soundness):
    (a) Any trial violating active source RD (`obsErrMilli > specRdBudgetMilli`) or active
        tail-jitter (`specMaxJrMilli > 1000 ∧ obsJrMilli > specMaxJrMilli`) is rejected
        by `soundHarvestTrialAdmitted`;
    (b) Every admitted trial satisfies basic pass, gain, non-quarantine, Rank-3 seal,
        RD budget, and active tail-jitter envelope;
    (c) For any two admissible laws `l1, l2`, if `l2.gainMilli > l1.gainMilli`, then
        `soundGainRankedFirstFallback l1 l2 = l2.axisId` (never starved by declaration order). -/
theorem source_spec_envelope_harvest_and_gain_ranked_transfer_sound :
    (∀ t : SourceHarvestTrial,
      (t.obsErrMilli > t.specRdBudgetMilli ∨
       (t.specMaxJrMilli > 1000 ∧ t.obsJrMilli > t.specMaxJrMilli)) →
      soundHarvestTrialAdmitted t = false) ∧
    (∀ t : SourceHarvestTrial,
      soundHarvestTrialAdmitted t = true →
      t.passingBasic = true ∧ t.hwQuarantined = false ∧ t.sealedRank3 = true ∧
      t.obsErrMilli ≤ t.specRdBudgetMilli ∧
      (t.specMaxJrMilli ≤ 1000 ∨ t.obsJrMilli ≤ t.specMaxJrMilli)) ∧
    (∀ l1 l2 : TransferAxisLaw,
      l2.gainMilli > l1.gainMilli →
      soundGainRankedFirstFallback l1 l2 = l2.axisId) := by
  refine ⟨?_, ?_, ?_⟩
  · intro t hBad
    unfold soundHarvestTrialAdmitted
    rcases hBad with hRd | ⟨hAct, hJr⟩
    · have h1 : decide (t.obsErrMilli ≤ t.specRdBudgetMilli) = false :=
        decide_eq_false (by omega)
      simp [h1]
    · have h1 : decide (t.specMaxJrMilli ≤ 1000) = false := decide_eq_false (by omega)
      have h2 : decide (t.obsJrMilli ≤ t.specMaxJrMilli) = false := decide_eq_false (by omega)
      simp [h1, h2]
  · intro t hOk
    unfold soundHarvestTrialAdmitted at hOk
    simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hOk
    rcases hOk with ⟨⟨⟨⟨⟨hP, _⟩, hQ⟩, hS⟩, hRd⟩, hJr⟩
    exact ⟨hP, hQ, hS, hRd, hJr⟩
  · intro l1 l2 hGt
    unfold soundGainRankedFirstFallback transferLawBeats
    have hNe : (l2.gainMilli != l1.gainMilli) = true := by
      simp [bne_iff_ne]; omega
    have hGtB : decide (l2.gainMilli > l1.gainMilli) = true := decide_eq_true hGt
    simp [hNe, hGtB]

-- ============================================================================
-- Attack 46 & Theorem 55:
-- Quarantine- & Envelope-Filtered Empirical Causal Factor-Cone Calibration
-- (`%hte-empirical-axis-gain` & `opt-assess-causal-factor-cone-infeasibility`
--  in `halt-target-envelope.ss`)
-- ============================================================================

structure EmpiricalConeSample where
  cleanBasic        : Bool
  hwQuarantined     : Bool
  obsErrMilli       : Nat
  specRdBudgetMilli : Nat
  obsJrMilli        : Nat
  specMaxJrMilli    : Nat
  obsGainMilli      : Nat   -- ceteris-paribus latency ratio * 1000
  deriving DecidableEq, Repr

/-- Sound eligibility for empirical ceteris-paribus factor-cone calibration:
    rejects quarantined, RD-violating, and tail-jitter-violating historical reports. -/
def soundEmpiricalConeSampleEligible (s : EmpiricalConeSample) : Bool :=
  s.cleanBasic && !s.hwQuarantined &&
  decide (s.obsErrMilli ≤ s.specRdBudgetMilli) &&
  (decide (s.specMaxJrMilli ≤ 1000) || decide (s.obsJrMilli ≤ s.specMaxJrMilli))

def clampedEmpMultMilli (priorMilli obsGainMilli : Nat) : Nat :=
  Nat.min priorMilli (Nat.max 1120 ((1080 * obsGainMilli) / 1000))

/-- Naive empirical axis multiplier: trusts any `cleanBasic` pair even if quarantined
    or spec-inadmissible. -/
def naiveEmpiricalAxisMultMilli (priorMilli : Nat) (s : EmpiricalConeSample) : Nat :=
  if s.cleanBasic then clampedEmpMultMilli priorMilli s.obsGainMilli else 1300

/-- Sound empirical axis multiplier: ignores quarantined/inadmissible ghosts and falls
    back to conservative probed default (`1300`) when no live admissible pair exists. -/
def soundEmpiricalAxisMultMilli (priorMilli : Nat) (s : EmpiricalConeSample) : Nat :=
  if soundEmpiricalConeSampleEligible s then clampedEmpMultMilli priorMilli s.obsGainMilli else 1300

/-- Sound causal factor-cone infeasibility check:
    NEVER declares `infeasible = true` when the active incumbent itself is inadmissible
    (`incJointAdm = false` — RD, tail-jitter, or hardware-quarantine breach)! -/
def naiveConeInfeasible (targetSpMilli uCausalMilli : Nat) : Bool :=
  decide (targetSpMilli > uCausalMilli)

def soundConeInfeasible (incJointAdm : Bool) (targetSpMilli uCausalMilli : Nat) : Bool :=
  incJointAdm && decide (targetSpMilli > uCausalMilli)

def quarantinedFastGhostConeSample : EmpiricalConeSample :=
  { cleanBasic := true, hwQuarantined := true,
    obsErrMilli := 1, specRdBudgetMilli := 10,
    obsJrMilli := 1040, specMaxJrMilli := 1150,
    obsGainMilli := 3800 }

/-- Attack 46 (Constructive Refutation):
    (a) A dead hardware-quarantined 25us ghost (`3.8x` vs `95us`) inflates naive
        `M_rem` to full prior `2.0x` (`2000`), whereas filtered calibration stays at `1.30x` (`1300`);
    (b) Naive cone assessment falsely declares infeasibility from an inadmissible incumbent. -/
theorem naive_unfiltered_factor_cone_and_inadm_incumbent_refuted :
    naiveEmpiricalAxisMultMilli 2000 quarantinedFastGhostConeSample = 2000 ∧
    soundEmpiricalAxisMultMilli 2000 quarantinedFastGhostConeSample = 1300 ∧
    naiveConeInfeasible 2500 1800 = true ∧
    soundConeInfeasible false 2500 1800 = false := by
  decide

/-- Theorem 55 (Quarantine- & Envelope-Filtered Causal Factor-Cone Soundness):
    (a) Any hardware-quarantined, RD-violating, or tail-jitter-violating sample is
        excluded (`soundEmpiricalConeSampleEligible = false`) and can NEVER inflate
        `soundEmpiricalAxisMultMilli` beyond the neutral default `1300`;
    (b) For every admissible sample with `priorMilli >= 1120`, `soundEmpiricalAxisMultMilli`
        is bounded in `[1120, priorMilli]`;
    (c) Whenever the active incumbent is inadmissible (`incJointAdm = false`),
        `soundConeInfeasible` ALWAYS returns `false` (preserving feasibility recovery). -/
theorem filtered_empirical_causal_factor_cone_and_admissible_incumbent_sound :
    (∀ priorMilli s,
      (s.hwQuarantined = true ∨
       s.obsErrMilli > s.specRdBudgetMilli ∨
       (s.specMaxJrMilli > 1000 ∧ s.obsJrMilli > s.specMaxJrMilli)) →
      soundEmpiricalConeSampleEligible s = false ∧
      soundEmpiricalAxisMultMilli priorMilli s = 1300) ∧
    (∀ priorMilli s,
      soundEmpiricalConeSampleEligible s = true → priorMilli ≥ 1120 →
      1120 ≤ soundEmpiricalAxisMultMilli priorMilli s ∧
      soundEmpiricalAxisMultMilli priorMilli s ≤ priorMilli) ∧
    (∀ targetSpMilli uCausalMilli,
      soundConeInfeasible false targetSpMilli uCausalMilli = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro priorMilli s hBad
    have hElig : soundEmpiricalConeSampleEligible s = false := by
      unfold soundEmpiricalConeSampleEligible
      rcases hBad with hQ | hRd | ⟨hAct, hJr⟩
      · simp [hQ]
      · have h1 : decide (s.obsErrMilli ≤ s.specRdBudgetMilli) = false :=
          decide_eq_false (by omega)
        simp [h1]
      · have h1 : decide (s.specMaxJrMilli ≤ 1000) = false := decide_eq_false (by omega)
        have h2 : decide (s.obsJrMilli ≤ s.specMaxJrMilli) = false := decide_eq_false (by omega)
        simp [h1, h2]
    refine ⟨hElig, ?_⟩
    unfold soundEmpiricalAxisMultMilli
    simp [hElig]
  · intro priorMilli s hElig hPrior
    unfold soundEmpiricalAxisMultMilli clampedEmpMultMilli
    simp only [hElig, ↓reduceIte]
    refine ⟨Nat.le_min.mpr ⟨hPrior, Nat.le_max_left _ _⟩, Nat.min_le_left _ _⟩
  · intro t u
    unfold soundConeInfeasible
    simp

-- ============================================================================
-- Attack 47 & Theorem 56:
-- Ceiling-Toggle-Independent Admissibility & Tail-Admissible Feasibility Recovery
-- (`evaluate-epistemic-loop-halt` in `epistemic-graph-loop.ss` &
--  `%glp-project-obligation-graph` in `graph-loop-projection.ss`)
-- ============================================================================

/-- Modeled outcome of halt evaluation when ceiling-saturation halting is toggled:
    0 = continue, 1 = lyapunovPlateau (converged), 2 = blockedOnHuman (unrecoverable). -/
def evalPlateauWithAllAdm (allAdm openPlateau : Bool) : Nat :=
  if allAdm && openPlateau then 1
  else if !allAdm && openPlateau then 2
  else 0

def naiveToggleAllAdm (enableCeil hasSnap ceilAdm : Bool) : Bool :=
  if enableCeil && hasSnap then ceilAdm else true

def soundToggleAllAdm (enableCeil hasSnap ceilAdm snapAdm : Bool) : Bool :=
  if !hasSnap then true
  else if enableCeil then ceilAdm
  else snapAdm

/-- Kontinuum projection incumbent admissibility & evidence endorsement:
    naive omits `tailOk`; sound conjoins `cleanOk && tailOk`. -/
def naiveProjIncAdmissible (cleanOk _tailOk : Bool) : Bool := cleanOk
def soundProjIncAdmissible (cleanOk tailOk : Bool) : Bool := cleanOk && tailOk

/-- Attack 47 (Constructive Refutation):
    (a) With `enableCeil = false`, `hasSnap = true`, `snapAdm = false`, `openPlateau = true`,
        naive toggle coupling halts as `lyapunovPlateau (1)` instead of `blockedOnHuman (2)`;
    (b) With `cleanOk = true`, `tailOk = false`, naive projection marks incumbent admissible. -/
theorem naive_ceiling_toggle_admissibility_bypass_and_jitter_blind_clean_refuted :
    evalPlateauWithAllAdm (naiveToggleAllAdm false true false) true = 1 ∧
    evalPlateauWithAllAdm (soundToggleAllAdm false true false false) true = 2 ∧
    naiveProjIncAdmissible true false = true ∧
    soundProjIncAdmissible true false = false := by
  decide

/-- Theorem 56 (Ceiling-Toggle-Independent Admissibility & Tail-Recovery Soundness):
    (a) Whenever a snapshot is inadmissible (`hasSnap = true`, `snapAdm = false`, `ceilAdm = false`),
        `soundToggleAllAdm` ALWAYS yields `false` regardless of `enableCeil`, so
        `evalPlateauWithAllAdm` NEVER produces false convergence (`≠ 1`) and escalates
        an open-headroom plateau to `blockedOnHuman (2)`;
    (b) Whenever `tailOk = false`, `soundProjIncAdmissible` strictly returns `false`,
        preventing false evidence endorsement and unlocking feasibility-first recovery. -/
theorem ceiling_toggle_independent_admissibility_and_tail_recovery_sound :
    (∀ enableCeil openPlateau,
      soundToggleAllAdm enableCeil true false false = false ∧
      evalPlateauWithAllAdm (soundToggleAllAdm enableCeil true false false) openPlateau ≠ 1) ∧
    (∀ enableCeil,
      evalPlateauWithAllAdm (soundToggleAllAdm enableCeil true false false) true = 2) ∧
    (∀ cleanOk, soundProjIncAdmissible cleanOk false = false) ∧
    (∀ cleanOk tailOk,
      soundProjIncAdmissible cleanOk tailOk = true → cleanOk = true ∧ tailOk = true) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro en op
    have hF : soundToggleAllAdm en true false false = false := by
      unfold soundToggleAllAdm; cases en <;> rfl
    refine ⟨hF, ?_⟩
    rw [hF]; unfold evalPlateauWithAllAdm; cases op <;> decide
  · intro en
    have hF : soundToggleAllAdm en true false false = false := by
      unfold soundToggleAllAdm; cases en <;> rfl
    rw [hF]; decide
  · intro c; unfold soundProjIncAdmissible; simp
  · intro c t h; unfold soundProjIncAdmissible at h; simpa [Bool.and_eq_true] using h

end Kontinuum.Reasoning.EfficiencyCeilingHalting
