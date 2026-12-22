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
    - Attack 22 & Theorem 31: Bitemporal Causal Taboo Stratification (`causal-context.ss`
      + `constraint-revision.ss` + `objects.ss`, anchoring intrinsic Rate-Distortion
      taboos to `OPT:CONSTRAINT:<rev>` so incumbent promotions never resurrect
      invalidated coding rungs while constraint revisions cleanly retract stale epochs).
    - Attack 23 & Theorem 32: Unprobed-Structural-Axis Exploration Guard for Dynamic
      Causal Factor-Cone Refutation (`opt-assess-causal-factor-cone-infeasibility`).
    - Attack 24 & Theorem 33: Non-Downgrading Quarantine Saddle-Escape Admission
      (`causal-optimizer-action-frontier`, preventing historical baseline defaults
      such as `arena-mode=unfused` or `coding-mode=fp32-raw` from hijacking
      highest-priority `'quarantine-saddle-escape` deterministic dispatch).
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

-- =========================================================================
-- Attack 22 & Theorem 31:
-- Bitemporal Causal Taboo Stratification (`causal-context.ss` + `constraint-revision.ss`)
-- =========================================================================

structure TabooStratificationProbe where
  isRdViolation        : Bool -- True for intrinsic Rate-Distortion parity violation on coding axis
  incumbentPromoted    : Bool -- True when a new incumbent superseded `prev-inc-id` within epoch
  constraintRevChanged : Bool -- True when `OPT:CONSTRAINT:<rev+1>` invalidated `OPT:CONSTRAINT:<rev>`
  deriving DecidableEq, Repr

/-- Unstratified incumbent-only taboo anchoring: attaches EVERY taboo (including
    intrinsic Rate-Distortion parity violations such as `coding-mode=q4-block32`)
    to `prev-inc-id`. Promoting `fp16-packed` causes DReD to retract the RD taboo,
    resurrecting `q4-block32` repeatedly and blocking `int8-affine`. -/
def unstratifiedIncumbentOnlyTabooActive (p : TabooStratificationProbe) : Bool :=
  !p.incumbentPromoted && !p.constraintRevChanged

/-- Stratified bitemporal taboo anchoring:
    - Intrinsic Rate-Distortion taboos depend on `OPT:CONSTRAINT:<rev>` ->
      IMMUNE to incumbent promotions within the same constraint epoch,
      retracted ONLY when `constraintRevChanged = true`.
    - Performance-regression taboos depend on `prev-inc-id` ->
      retracted on incumbent promotion OR constraint revision so enabling
      promotions unlock previously regressing configurations. -/
def stratifiedBitemporalTabooActive (p : TabooStratificationProbe) : Bool :=
  if p.isRdViolation then
    !p.constraintRevChanged
  else
    !p.incumbentPromoted && !p.constraintRevChanged

/-- Empirical live S1 witness: `coding-mode=q4-block32` failed Rate-Distortion
    (`err = 0.54 > 0.08`) in `rev = 0`, then `fp16-packed` promoted (`incumbentPromoted = true`,
    `constraintRevChanged = false`). `q4-block32` MUST remain taboo! -/
def liveS1RdTabooPromotionWitness : TabooStratificationProbe :=
  { isRdViolation := true, incumbentPromoted := true, constraintRevChanged := false }

/-- Empirical performance-regression witness (`vec=4` regressed before `arena=persistent`
    promoted): MUST retract on incumbent promotion (`false`). -/
def perfRegressionTabooPromotionWitness : TabooStratificationProbe :=
  { isRdViolation := false, incumbentPromoted := true, constraintRevChanged := false }

/-- Empirical bitemporal constraint-relaxation witness (`D_max: 0.08 -> 0.75`):
    `OPT:CONSTRAINT:1 --invalidates--> OPT:CONSTRAINT:0` MUST retract stale `rev=0` RD taboo (`false`). -/
def rdTabooConstraintRevisionWitness : TabooStratificationProbe :=
  { isRdViolation := true, incumbentPromoted := false, constraintRevChanged := true }

/-- Attack 22 (Constructive Kernel Refutation via `refuteBeq`):
    Incumbent-only taboo anchoring erroneously retracts an intrinsic Rate-Distortion
    taboo (`q4-block32`) when `fp16-packed` promotes within the same constraint epoch. -/
theorem unstratified_taboo_retracts_rd_violation_on_promotion_refuted :
    ¬ (∀ p : TabooStratificationProbe,
        p.isRdViolation = true → p.constraintRevChanged = false →
        unstratifiedIncumbentOnlyTabooActive p = true) := by
  intro hAll
  have hRef := refuteBeq liveS1RdTabooPromotionWitness
    (fun p => if p.isRdViolation && !p.constraintRevChanged
              then true else unstratifiedIncumbentOnlyTabooActive p)
    unstratifiedIncumbentOnlyTabooActive (by decide)
  apply hRef; intro p
  by_cases h1 : p.isRdViolation = true
  · by_cases h2 : p.constraintRevChanged = false
    · have hEq := hAll p h1 h2
      simp [h1, h2, hEq]
    · simp [h1, h2]
  · simp [h1]

/-- Theorem 31 (Bitemporal Causal Taboo Stratification Soundness):
    (a) Every intrinsic Rate-Distortion taboo persists across arbitrary incumbent
        promotions while `constraintRevChanged = false`;
    (b) Every performance-regression taboo retracts cleanly on incumbent promotion;
    (c) Every stale taboo (RD or performance) retracts cleanly on constraint revision. -/
theorem stratified_bitemporal_taboo_anchoring_sound :
    (∀ p : TabooStratificationProbe,
      p.isRdViolation = true → p.constraintRevChanged = false →
      stratifiedBitemporalTabooActive p = true) ∧
    (∀ p : TabooStratificationProbe,
      p.isRdViolation = false → p.incumbentPromoted = true →
      stratifiedBitemporalTabooActive p = false) ∧
    (∀ p : TabooStratificationProbe,
      p.constraintRevChanged = true →
      stratifiedBitemporalTabooActive p = false) ∧
    stratifiedBitemporalTabooActive liveS1RdTabooPromotionWitness = true ∧
    stratifiedBitemporalTabooActive perfRegressionTabooPromotionWitness = false ∧
    stratifiedBitemporalTabooActive rdTabooConstraintRevisionWitness = false := by
  refine ⟨?_, ?_, ?_, by decide, by decide, by decide⟩
  · intro p hRd hRev; unfold stratifiedBitemporalTabooActive; simp [hRd, hRev]
  · intro p hRd hProm; unfold stratifiedBitemporalTabooActive; simp [hRd, hProm]
  · intro p hRev; unfold stratifiedBitemporalTabooActive
    cases hRd : p.isRdViolation <;> simp [hRev]

-- =========================================================================
-- Attack 23 & Theorem 32:
-- Unprobed-Structural-Axis Exploration Guard for Causal Factor-Cone Refutation
-- (`opt-assess-causal-factor-cone-infeasibility` in `halt-target-envelope.ss`)
-- =========================================================================

structure StructuralConeGuardProbe where
  unprobedStructuralAxis : Bool -- Major structural axis (`transcendental`/`pipeline-sync`/`fusion`/`shannon-coding`) unprobed
  spIncMilli             : Nat  -- Incumbent speedup * 1000
  etaShanMilli           : Nat  -- Shannon efficiency * 1000 in [1, 1000]
  remNonShanMultMilli    : Nat  -- Remaining non-Shannon multiplier product * 1000
  boostPct               : Nat  -- Conservative boost factor in % (>= 100)
  targetSpMilli          : Nat  -- Target speedup * 1000
  deriving DecidableEq, Repr

/-- Unguarded causal factor-cone check: ignores whether a major structural axis
    (`transcendental` `exp-mode`, `fusion`, `shannon-coding`) has ever been probed
    off baseline — halting Softmax at `0.87x` before discovering `exp2-clamped` (`2.52x+`). -/
def unguardedStructuralConeInfeasible (p : StructuralConeGuardProbe) : Bool :=
  decide (p.targetSpMilli > 0) && decide (p.spIncMilli > 0) &&
  decide (p.etaShanMilli > 0) && decide (p.etaShanMilli ≤ 1000) &&
  decide (p.remNonShanMultMilli ≥ 1000) && decide (p.boostPct ≥ 100) &&
  decide (p.spIncMilli * p.remNonShanMultMilli * p.boostPct < p.targetSpMilli * p.etaShanMilli * 100)

/-- Structurally guarded causal factor-cone check (`opt-assess-causal-factor-cone-infeasibility`):
    defers early causal-cone infeasibility (`false`) while any structural axis remains
    unprobed off baseline, and certifies infeasibility immediately once probed. -/
def structurallyGuardedConeInfeasible (p : StructuralConeGuardProbe) : Bool :=
  !p.unprobedStructuralAxis && unguardedStructuralConeInfeasible p

/-- Live S2 Softmax step-3 witness BEFORE `exp-mode` is probed (`sp=0.87x`, `rem=8.0x`,
    `0.87 * 8.0 * 1.08 = 7.52x < 10.0x`): unguarded check prematurely halts at `0.87x`. -/
def liveS2UnprobedExpModeWitness : StructuralConeGuardProbe :=
  { unprobedStructuralAxis := true, spIncMilli := 870, etaShanMilli := 1000,
    remNonShanMultMilli := 8000, boostPct := 108, targetSpMilli := 10000 }

/-- Live S2 Softmax step-4 witness AFTER `exp-mode=exp2-clamped` is probed (`sp=2.52x`,
    `rem=1.82x`, `2.52 * 1.82 * 1.08 = 4.95x < 10.0x`): guarded check certifies infeasible! -/
def liveS2ProbedExpModeWitness : StructuralConeGuardProbe :=
  { unprobedStructuralAxis := false, spIncMilli := 2520, etaShanMilli := 1000,
    remNonShanMultMilli := 1820, boostPct := 108, targetSpMilli := 10000 }

/-- Attack 23 (Constructive Kernel Refutation via `refuteBeq`):
    An unguarded causal factor-cone check prematurely halts Softmax before probing
    the `transcendental` (`exp-mode`) axis. -/
theorem unguarded_factor_cone_halts_before_structural_probe_refuted :
    ¬ (∀ p : StructuralConeGuardProbe,
        p.unprobedStructuralAxis = true →
        unguardedStructuralConeInfeasible p = false) := by
  intro hAll
  have hRef := refuteBeq liveS2UnprobedExpModeWitness
    (fun p => if p.unprobedStructuralAxis then false else unguardedStructuralConeInfeasible p)
    unguardedStructuralConeInfeasible (by decide)
  apply hRef; intro p
  by_cases h1 : p.unprobedStructuralAxis = true
  · have hEq := hAll p h1
    simp [h1, hEq]
  · simp [h1]

/-- Theorem 32 (Unprobed-Structural-Axis Exploration Guard Soundness):
    (a) Whenever any major structural axis remains unprobed off baseline,
        `structurallyGuardedConeInfeasible` strictly returns `false`;
    (b) Once all structural axes are probed (`unprobedStructuralAxis = false`),
        `structurallyGuardedConeInfeasible` coincides identically with `unguardedStructuralConeInfeasible`;
    (c) Confirmed on both live S2 Softmax witnesses (`false` before `exp-mode`, `true` after). -/
theorem structurally_guarded_factor_cone_sound :
    (∀ p : StructuralConeGuardProbe,
      p.unprobedStructuralAxis = true →
      structurallyGuardedConeInfeasible p = false) ∧
    (∀ p : StructuralConeGuardProbe,
      p.unprobedStructuralAxis = false →
      structurallyGuardedConeInfeasible p = unguardedStructuralConeInfeasible p) ∧
    structurallyGuardedConeInfeasible liveS2UnprobedExpModeWitness = false ∧
    structurallyGuardedConeInfeasible liveS2ProbedExpModeWitness = true := by
  refine ⟨?_, ?_, by decide, by decide⟩
  · intro p hU; unfold structurallyGuardedConeInfeasible; simp [hU]
  · intro p hP; unfold structurallyGuardedConeInfeasible; simp [hP]

-- =========================================================================
-- Attack 24 & Theorem 33:
-- Non-Downgrading Quarantine Saddle-Escape Admission (`causal-context.ss`)
-- =========================================================================

structure QuarantineEscapeSeedProbe where
  configAlreadyTried   : Bool -- 1-factor neighbor `cand-cfg` exists in `tried-configs` / `noneOf`
  targetIsDefault      : Bool -- Target value `v == defv` (e.g. `unfused`, `fp32-raw`)
  isShannonAxis        : Bool -- Axis kind is `shannon-coding`
  targetIdx            : Nat  -- Domain index of target value `v` (higher = higher compression)
  curIdx               : Nat  -- Domain index of incumbent value `cur`
  deriving DecidableEq, Repr

/-- Downgrade-blind `blocked-1f` seed admission: admits ANY already-tried 1-factor
    neighbor into `blocked-1f`, causing historical baseline defaults (`arena-mode=unfused`,
    `coding-mode=fp32-raw`) to spawn Priority-1 `'quarantine-saddle-escape` moves that
    hijack deterministic dispatch and downgrade active winners. -/
def downgradeBlindQuarantineSeed (p : QuarantineEscapeSeedProbe) : Bool :=
  p.configAlreadyTried

/-- Non-downgrading `blocked-1f` seed admission:
    ONLY admits an already-tried 1-factor neighbor into `blocked-1f` when:
      1. `v != defv` (never treat a tried baseline default as a quarantined winner), AND
      2. For `shannon-coding` axes, `targetIdx > curIdx` (strictly higher compression
         rung, e.g. `fp16-packed -> int8-affine`, never downgrading `fp16 -> fp32`). -/
def nonDowngradingQuarantineSeed (p : QuarantineEscapeSeedProbe) : Bool :=
  p.configAlreadyTried && !p.targetIsDefault &&
  (!p.isShannonAxis || decide (p.targetIdx > p.curIdx))

/-- Empirical live S1 hijack witness: incumbent is `coding-mode=fp16-packed` (`curIdx=1`),
    1-factor neighbor `fp32-raw` (`targetIdx=0`, `targetIsDefault=true`) is already in
    `tried-configs` -> MUST NOT enter `blocked-1f`! -/
def liveS1BaselineDowngradeHijackWitness : QuarantineEscapeSeedProbe :=
  { configAlreadyTried := true, targetIsDefault := true,
    isShannonAxis := true, targetIdx := 0, curIdx := 1 }

/-- Empirical live S7 quarantine witness: incumbent rolled back to `fp16-packed` (`curIdx=1`),
    quarantined `int8-affine` (`targetIdx=2`, `targetIsDefault=false`) is in `noneOf` ->
    MUST enter `blocked-1f` to synthesize a 2-factor saddle escape! -/
def liveS7Int8QuarantineSeedWitness : QuarantineEscapeSeedProbe :=
  { configAlreadyTried := true, targetIsDefault := false,
    isShannonAxis := true, targetIdx := 2, curIdx := 1 }

/-- Attack 24 (Constructive Kernel Refutation via `refuteBeq`):
    Downgrade-blind `blocked-1f` admission promotes historical baseline defaults
    (`fp32-raw`, `unfused`) into Priority-1 `'quarantine-saddle-escape` dispatch. -/
theorem downgrade_blind_quarantine_seed_hijacks_det_dispatch_refuted :
    ¬ (∀ p : QuarantineEscapeSeedProbe,
        p.targetIsDefault = true → downgradeBlindQuarantineSeed p = false) := by
  intro hAll
  have hRef := refuteBeq liveS1BaselineDowngradeHijackWitness
    (fun p => if p.targetIsDefault then false else downgradeBlindQuarantineSeed p)
    downgradeBlindQuarantineSeed (by decide)
  apply hRef; intro p
  by_cases h1 : p.targetIsDefault = true
  · have hEq := hAll p h1
    simp [h1, hEq]
  · simp [h1]

/-- Theorem 33 (Non-Downgrading Quarantine Saddle-Escape Soundness):
    (a) No baseline default (`targetIsDefault = true`) EVER enters `blocked-1f`;
    (b) No lower-compression Shannon downgrade (`targetIdx ≤ curIdx`) EVER enters `blocked-1f`;
    (c) Every quarantined higher-compression Shannon rung (like S7 `int8-affine`) IS admitted. -/
theorem non_downgrading_quarantine_seed_sound :
    (∀ p : QuarantineEscapeSeedProbe,
      p.targetIsDefault = true → nonDowngradingQuarantineSeed p = false) ∧
    (∀ p : QuarantineEscapeSeedProbe,
      p.isShannonAxis = true → p.targetIdx ≤ p.curIdx →
      nonDowngradingQuarantineSeed p = false) ∧
    nonDowngradingQuarantineSeed liveS1BaselineDowngradeHijackWitness = false ∧
    nonDowngradingQuarantineSeed liveS7Int8QuarantineSeedWitness = true := by
  refine ⟨?_, ?_, by decide, by decide⟩
  · intro p hDef; unfold nonDowngradingQuarantineSeed; simp [hDef]
  · intro p hSh hLe
    unfold nonDowngradingQuarantineSeed
    have hGt : decide (p.targetIdx > p.curIdx) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [hSh, hGt]

end Kontinuum.Reasoning.EfficiencyCeilingHalting
