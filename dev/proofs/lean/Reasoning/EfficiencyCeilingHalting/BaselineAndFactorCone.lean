/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Baseline Calibration and Factor-Cone Formal Proofs
  (`dev/proofs/lean/Reasoning/EfficiencyCeilingHalting/BaselineAndFactorCone.lean`):
    - Attack 20 & Theorem 29: Median-of-3 Baseline Calibration Soundness
      (`opt-calibrate-baseline-report`, immune to single cold-start or thermal spikes).
    - Attack 21 & Theorem 30: Unsaturated-Axis Continuation & Binding-Bound-Aligned
      Deterministic Priority (`%pf-smart-axis-val` + `opt-select-det-move`, preventing
      premature axis freezing while preserving saturated non-default winners).
-/
import LeanPoo.Verification.AlgorithmicRefutation
import Reasoning.EfficiencyCeilingHalting.CoreBoundsAndCircuitBreaker
import Reasoning.EfficiencyCeilingHalting.EvolutionLoopAndTransfer
import Reasoning.EfficiencyCeilingHalting.ContextAndHaltCalculus

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting

-- =========================================================================
-- Attack 20 & Theorem 29:
-- Median-of-3 Baseline Calibration Soundness (`opt-calibrate-baseline-report`)
-- =========================================================================

structure BaselineCalibrationProbe where
  p1            : Nat  -- Probe 1 baseline latency (us) — vulnerable to cold/thermal spike
  p2            : Nat  -- Probe 2 steady-state baseline latency (us)
  p3            : Nat  -- Probe 3 steady-state baseline latency (us)
  entBytes      : Nat  -- Irreducible entropy-floor bytes H_min
  peakL2Bw      : Nat  -- Reachable tier peak bandwidth (GB/s)
  boostPct      : Nat  -- Conservative boost factor in % (e.g. 108 = 1.08x)
  targetSpMilli : Nat  -- Target speedup * 1000 (e.g. 10000 = 10.0x)
  deriving DecidableEq, Repr

/-- Naive single-probe baseline calibration (uses Probe 1 alone). -/
def naiveSingleProbeBaselineUs (p : BaselineCalibrationProbe) : Nat := p.p1

/-- Median-of-3 baseline calibration (`opt-calibrate-baseline-report`). -/
def median3BaselineUs (p : BaselineCalibrationProbe) : Nat := median3 p.p1 p.p2 p.p3

/-- Exact integer speedup infeasibility check at baseline latency `baseUs`:
    `10000 * baseUs * peakL2Bw * boostPct < targetSpMilli * entBytes`. -/
def baselineTargetInfeasible (baseUs entBytes peakL2Bw boostPct targetSpMilli : Nat) : Bool :=
  decide (entBytes > 0) && decide (peakL2Bw > 0) && decide (boostPct ≥ 100) &&
  decide (10000 * baseUs * peakL2Bw * boostPct < targetSpMilli * entBytes)

/-- Empirical Softmax baseline spike witness:
    Probe 1 spiked to `180us` after heavy GPU traffic, while steady probes are `166us, 167us`.
    At `entBytes = 11468800`, `peakL2Bw = 600`, `boostPct = 108`, `target = 10000m (10.0x)`:
      - Single-probe `180us`: `10000 * 180 * 600 * 108 = 116640000000 > 114688000000` (missed)
      - Median-of-3 `167us`: `10000 * 167 * 600 * 108 = 108216000000 < 114688000000` (certified). -/
def liveS2BaselineSpikeWitness : BaselineCalibrationProbe :=
  { p1 := 180, p2 := 166, p3 := 167,
    entBytes := 11468800, peakL2Bw := 600, boostPct := 108, targetSpMilli := 10000 }

/-- Empirical Shannon-arena cold-start baseline spike witness (`951us` vs steady `738us, 742us`). -/
def liveS1BaselineSpikeWitness : BaselineCalibrationProbe :=
  { p1 := 951, p2 := 738, p3 := 742,
    entBytes := 16777216, peakL2Bw := 180, boostPct := 108, targetSpMilli := 7000 }

/-- Attack 20 (Constructive Kernel Refutation via `refuteBeq`):
    Single-probe baseline measurement allows a single cold/thermal spike on Probe 1
    (`180us` vs steady `166-167us`) to inflate `U_speedup` above `10.0x` and defeat
    physical target-infeasibility certification on Metal 3 Softmax. -/
theorem single_probe_baseline_spike_corrupts_infeasibility_refuted :
    ¬ (∀ p : BaselineCalibrationProbe,
        p.p2 ≤ 170 → p.p3 ≤ 170 →
        baselineTargetInfeasible (naiveSingleProbeBaselineUs p) p.entBytes p.peakL2Bw p.boostPct p.targetSpMilli =
        baselineTargetInfeasible (median3BaselineUs p) p.entBytes p.peakL2Bw p.boostPct p.targetSpMilli) := by
  intro hAll
  have hRef := refuteBeq liveS2BaselineSpikeWitness
    (fun p => if decide (p.p2 ≤ 170) && decide (p.p3 ≤ 170)
              then baselineTargetInfeasible (median3BaselineUs p) p.entBytes p.peakL2Bw p.boostPct p.targetSpMilli
              else baselineTargetInfeasible (naiveSingleProbeBaselineUs p) p.entBytes p.peakL2Bw p.boostPct p.targetSpMilli)
    (fun p => baselineTargetInfeasible (naiveSingleProbeBaselineUs p) p.entBytes p.peakL2Bw p.boostPct p.targetSpMilli)
    (by decide)
  apply hRef; intro p
  by_cases h2 : p.p2 ≤ 170
  · by_cases h3 : p.p3 ≤ 170
    · have hEq := hAll p h2 h3
      simp [h2, h3, hEq]
    · simp [h2, h3]
  · simp [h2]

/-- Theorem 29 (Single-Spike Immunity of Median-of-3 Baseline Calibration):
    (a) For ANY 3 baseline probes `(a, b, c)` bounded on at least two probes by `steadyCap`,
        `median3 a b c ≤ steadyCap` — a single transient upward spike on ANY probe NEVER
        corrupts baseline latency, `speedup-vs-base`, or physical infeasibility;
    (b) On the Softmax witness (`180, 166, 167`), `median3 = 167us` certifies `10.0x` infeasible;
    (c) On the Shannon-arena witness (`951, 738, 742`), `median3 = 742us` eliminates the `+28%` spike. -/
theorem median3_baseline_calibration_single_spike_immune :
    (∀ a b c steadyCap : Nat,
      ((b ≤ steadyCap ∧ c ≤ steadyCap) ∨
       (a ≤ steadyCap ∧ c ≤ steadyCap) ∨
       (a ≤ steadyCap ∧ b ≤ steadyCap)) →
      median3 a b c ≤ steadyCap) ∧
    (median3BaselineUs liveS2BaselineSpikeWitness = 167 ∧
     baselineTargetInfeasible (median3BaselineUs liveS2BaselineSpikeWitness)
       liveS2BaselineSpikeWitness.entBytes liveS2BaselineSpikeWitness.peakL2Bw
       liveS2BaselineSpikeWitness.boostPct liveS2BaselineSpikeWitness.targetSpMilli = true) ∧
    median3BaselineUs liveS1BaselineSpikeWitness = 742 := by
  refine ⟨?_, by decide, by decide⟩
  intro a b c cap hTwo
  unfold median3
  repeat (split <;> try omega)

-- =========================================================================
-- Attack 21 & Theorem 30:
-- Unsaturated-Axis Continuation & Binding-Bound-Aligned Deterministic Priority
-- (`%pf-smart-axis-val` in `pareto-frontier.ss` + `opt-select-det-move`)
-- =========================================================================

structure AxisAdvanceProbe where
  curIsDefault       : Bool -- `cur == defv`
  verdictProvenGain  : Bool -- `verdict == 'proven-gain` (or `best-v == cur`)
  axisHeadroomMilli  : Nat  -- Diagnosed remaining headroom on this axis * 1000
  headroomFreezeEps  : Nat  -- Threshold below which a non-default winning axis freezes (e.g. 150m = 0.15)
  hasUntriedBetter   : Bool -- Whether an untried non-taboo higher-leverage value exists
  deriving DecidableEq, Repr

/-- Headroom-blind `%pf-smart-axis-val` freeze predicate: froze ANY non-default axis
    whose verdict was `proven-gain` regardless of remaining axis headroom — trapping
    `coding-mode` at `fp16-packed` (`headroom = 500m`) and blocking `int8-affine`. -/
def headroomBlindAxisAdvances (p : AxisAdvanceProbe) : Bool :=
  p.hasUntriedBetter && (p.curIsDefault || !p.verdictProvenGain)

/-- Headroom-aware `%pf-smart-axis-val` continuation predicate:
    only freezes a non-default winning axis when its diagnosed remaining headroom
    is ALREADY saturated (`axisHeadroomMilli ≤ headroomFreezeEps`); an unsaturated
    axis (`axisHeadroomMilli > headroomFreezeEps`) continues advancing to untried
    higher-leverage values (`fp16-packed -> int8-affine`). -/
def headroomAwareAxisAdvances (p : AxisAdvanceProbe) : Bool :=
  p.hasUntriedBetter &&
  (p.curIsDefault || !p.verdictProvenGain || decide (p.axisHeadroomMilli > p.headroomFreezeEps))

/-- Empirical `coding-mode = fp16-packed` witness (non-default, `proven-gain`,
    `axisHeadroomMilli = 500 > 150`, untried `int8-affine` available). -/
def liveS1CodingAxisFreezeWitness : AxisAdvanceProbe :=
  { curIsDefault := false, verdictProvenGain := true,
    axisHeadroomMilli := 500, headroomFreezeEps := 150, hasUntriedBetter := true }

/-- Saturated non-default winning axis (`arena-mode = persistent-reg-arena`, `headroom = 0 <= 150`):
    MUST remain frozen so we never downgrade a saturated winner. -/
def saturatedWinningAxisWitness : AxisAdvanceProbe :=
  { curIsDefault := false, verdictProvenGain := true,
    axisHeadroomMilli := 0, headroomFreezeEps := 150, hasUntriedBetter := true }

/-- Attack 21 (Constructive Kernel Refutation via `refuteBeq`):
    A headroom-blind freeze blocks advancing `coding-mode` from `fp16-packed`
    to `int8-affine` even when `axisHeadroomMilli = 500 > 150`. -/
theorem headroom_blind_axis_freeze_blocks_shannon_advance_refuted :
    ¬ (∀ p : AxisAdvanceProbe,
        p.hasUntriedBetter = true → p.axisHeadroomMilli > p.headroomFreezeEps →
        headroomBlindAxisAdvances p = true) := by
  intro hAll
  have hRef := refuteBeq liveS1CodingAxisFreezeWitness
    (fun p => if p.hasUntriedBetter && decide (p.axisHeadroomMilli > p.headroomFreezeEps)
              then true else headroomBlindAxisAdvances p)
    headroomBlindAxisAdvances (by decide)
  apply hRef; intro p
  by_cases h1 : p.hasUntriedBetter = true
  · by_cases h2 : p.axisHeadroomMilli > p.headroomFreezeEps
    · have hEq := hAll p h1 h2
      simp [h1, h2, hEq]
    · simp [h1, h2]
  · simp [h1]

/-- Theorem 30 (Unsaturated-Axis Continuation & Saturated-Winner Preservation):
    (a) Every unsaturated axis (`axisHeadroomMilli > headroomFreezeEps`) with an
        untried non-taboo value strictly advances (`true`);
    (b) Every saturated non-default winning axis (`axisHeadroomMilli ≤ headroomFreezeEps`)
        strictly stays frozen (`false`, never downgraded);
    (c) On `fp16-packed` (`500m > 150m`), headroom-aware continuation advances to
        `int8-affine`, while on saturated `persistent-reg-arena` (`0m <= 150m`) it stays anchored. -/
theorem headroom_aware_axis_continuation_sound :
    (∀ p : AxisAdvanceProbe,
      p.hasUntriedBetter = true → p.axisHeadroomMilli > p.headroomFreezeEps →
      headroomAwareAxisAdvances p = true) ∧
    (∀ p : AxisAdvanceProbe,
      p.curIsDefault = false → p.verdictProvenGain = true →
      p.axisHeadroomMilli ≤ p.headroomFreezeEps →
      headroomAwareAxisAdvances p = false) ∧
    headroomAwareAxisAdvances liveS1CodingAxisFreezeWitness = true ∧
    headroomAwareAxisAdvances saturatedWinningAxisWitness = false := by
  refine ⟨?_, ?_, by decide, by decide⟩
  · intro p hU hGt
    unfold headroomAwareAxisAdvances
    have hB : decide (p.axisHeadroomMilli > p.headroomFreezeEps) = true := decide_eq_true hGt
    simp [hU, hB]
  · intro p hD hV hLe
    unfold headroomAwareAxisAdvances
    have hB : decide (p.axisHeadroomMilli > p.headroomFreezeEps) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [hD, hV, hB]

end Kontinuum.Reasoning.EfficiencyCeilingHalting
