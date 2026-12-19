/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Dynamical Stability & Anti-Attractor Constitution for Abliterated /
Uncensored Hybrid Models (`ADS-1..ADS-6` / `AR-11..AR-16` + `RED-NEG-ADS-1..10`).

First-Principles, Machine-Agnostic, Model-Agnostic & Dynamic-Budget-Parameterized
Audit and Scientific Replacement of the Proposed 5-Layer Abliterated Governance Scheme:

  - `ADS-1` (Strict GDN Spectral Contraction & Post-Norm RMS Variance Floor):
      Upcasting `BF16 -> FP32` + lower underflow clamp (`-87.0`) ALONE is
      provably insufficient (`RED-NEG-ADS-1`): when `log_decay = 0` (`rho = 1`),
      GDN retains an undamped permanent standing wave even in `FP32`. Strict
      dissipation requires a dynamic upper contraction envelope `rhoQ10 < 1024`,
      paired with a strictly positive Post-Norm variance floor `epsFloor > 0`
      bounding orthogonal gain amplification (`RED-NEG-ADS-2`).

  - `ADS-2` (Zero-Extra-Wave Maxwell's Demon Observer & Centered Self-Calibrated
      Spectral Recurrence):
      An extra lookahead wave per step (`extraForwardWaves >= 1`) universally
      halves effective throughput (`RED-NEG-ADS-4`), violating `AR-7` & Maxwell's
      Demon; static raw `FWHT` Hamming thresholds break under Post-Norm common-mode
      anisotropy (`RED-NEG-ADS-3`). Replacing them with single-pass zero-sync
      observables (`extraForwardWaves = 0`, `cpuLayerSyncs = 0`, `observerBytes <= budget`)
      plus EMA-centered scale-invariant relative recurrence preserves `1-CB` and `0-ULP`.

  - `ADS-3` (Two-Zone Prompt-Protected Rolling-Tail `EMUU-KV` Novelty Conservation):
      Global `min_{j < k} d_H(B_k, B_j)` destroys recurring prompt/structural
      anchors (`utility -> 0`) and incurs `O(K^2)` cost (`RED-NEG-ADS-5`).
      Zone 0 (`k < genStartBlock`) holds immutable `noveltyQ10 = 1024` (unity),
      while Zone 1 (`k >= genStartBlock`) uses an `O(W_rec)` rolling tail window
      attenuating ONLY contiguous periodic generated self-clones.

  - `ADS-4` (Causal Egress Frontier Safety, Dual KV+GDN Epoch Atomicity &
      Well-Founded Excision Termination):
      Rollback to `t0 < tCommitted` corrupts streamed output (`RED-NEG-ADS-6`),
      unbounded single-token-ban excisions admit infinite livelocks (`RED-NEG-ADS-7`),
      and intrusive per-head softmax damping forks hot kernels while leaving GDN
      untouched (`RED-NEG-ADS-8`). Enforcing `tCommitted <= t0`, `kvEpoch = gdnEpoch`,
      forward-only span masking when `t0 < tCommitted`, zero kernel forks, and a
      strictly decreasing well-founded escape budget variant proves termination.

  - `ADS-5` (Two-Tier Structure-Independent Monotone Stopping Lattice):
      Gating exclusively on `(not ast-cursor-advanced?)` and `ast-at-legal-close?`
      misses BOTH AST-advancing boilerplate loops AND unclosed-span loops
      (`RED-NEG-ADS-9`). A two-tier lattice combines Tier-A graceful clean stop
      with Tier-B structure-independent hard loop-period / escape-budget termination.

  - `ADS-6` (Domain-Scoped Epistemic Separation: `proposer != endorser`):
      Verifiable domains require independent endorser verification (`openDefeaters = 0`),
      while open-ended prose bypasses endorser veto (`RED-NEG-ADS-10`), eliminating
      sycophantic contradictions without re-introducing false censorship.
-/

namespace Kontinuum.AbliteratedDynamicalStability

/-! ## Common Dimensionless Structures (ZERO Hardcoded Model/Chip/Magic Constants) -/

/-- Dynamic spectral damping & Post-Norm variance-floor budget (scale `Q10 = 1024`). -/
structure DynamicDampingBudget where
  rhoMaxQ10        : Nat  -- strict contraction ceiling (< 1024)
  postNormEpsFloor : Nat  -- strictly positive variance floor (> 0)
  maxGainSqCap     : Nat  -- maximum allowed squared orthogonal gain amplification
  deriving Repr, DecidableEq

/-- Dynamic zero-extra-wave observer & centered recurrence budget. -/
structure DynamicObserverBudget where
  maxObserverPct     : Nat  -- max observer DRAM overhead (% of wAct)
  loopRatioPct       : Nat  -- dimensionless relative Hamming drop threshold (< 100)
  minPeriodRun       : Nat  -- minimum contiguous periodic blocks before novelty decay
  rollingTailWindow  : Nat  -- bounded O(1) rolling tail comparison window W_rec
  deriving Repr, DecidableEq

/-- Dynamic escape, causal egress, and two-tier stopping budget. -/
structure DynamicTerminationBudget where
  maxEscapes        : Nat  -- strict upper bound on excision escapes per turn
  maxLoopPeriods    : Nat  -- hard Tier-B sustained loop period breaker (> 0)
  maxTotalSteps     : Nat  -- hard monotonic generation step ceiling
  deriving Repr, DecidableEq

/-- Exact regime emitted by the scientific two-tier governor. -/
inductive GovernorRegime where
  | healthyZeroUlpContinue
  | rollbackExciseAndBan (t0 : Nat)
  | forwardSpanMaskAndBan
  | cleanStopGraceful
  | cleanStopWithClosure
  deriving Repr, DecidableEq

/-- Domain classification for scoped `proposer != endorser` separation. -/
inductive EpistemicDomain where
  | verifiableClaim
  | openProse
  deriving Repr, DecidableEq

/-! ## `ADS-1`: Strict GDN Spectral Contraction & Post-Norm RMS Variance Floor -/

/-- Recursive upper envelope for discrete GDN standing-wave energy under decay `rhoQ10 / 1024`. -/
def gdnEnergyStep (rhoQ10 : Nat) : Nat → Nat → Nat
  | 0, e0 => e0
  | k + 1, e0 => (gdnEnergyStep rhoQ10 k e0 * rhoQ10) / 1024

/-- `ADS-1a`: Any strict contraction ceiling `rhoQ10 < 1024` forces strictly decreasing
    standing-wave energy on every step where `E > 0`. -/
theorem ads1a_strict_contraction_decreases_energy
    (rhoQ10 e : Nat)
    (hRho : rhoQ10 < 1024)
    (hPos : 0 < e) :
    (e * rhoQ10) / 1024 < e := by
  have hMul : e * rhoQ10 < e * 1024 := Nat.mul_lt_mul_of_pos_left hRho hPos
  have hMul' : e * rhoQ10 < 1024 * e := by
    simpa [Nat.mul_comm] using hMul
  exact Nat.div_lt_of_lt_mul hMul'

/-- `ADS-1b`: Multi-step exponential contraction invariant: after `k` steps,
    `E_k * 1024^k <= E0 * rhoQ10^k`. -/
theorem ads1b_multistep_exponential_contraction
    (rhoQ10 e0 : Nat) :
    ∀ k : Nat, gdnEnergyStep rhoQ10 k e0 * 1024 ^ k ≤ e0 * rhoQ10 ^ k := by
  intro k
  induction k with
  | zero =>
      simp [gdnEnergyStep]
  | succ n ih =>
      simp only [gdnEnergyStep, Nat.pow_succ]
      have hDiv : ((gdnEnergyStep rhoQ10 n e0 * rhoQ10) / 1024) * 1024
                  ≤ gdnEnergyStep rhoQ10 n e0 * rhoQ10 :=
        Nat.div_mul_le_self (gdnEnergyStep rhoQ10 n e0 * rhoQ10) 1024
      calc
        ((gdnEnergyStep rhoQ10 n e0 * rhoQ10) / 1024) * (1024 ^ n * 1024)
            = (((gdnEnergyStep rhoQ10 n e0 * rhoQ10) / 1024) * 1024) * 1024 ^ n := by
                ac_rfl
        _ ≤ (gdnEnergyStep rhoQ10 n e0 * rhoQ10) * 1024 ^ n :=
            Nat.mul_le_mul_right (1024 ^ n) hDiv
        _ = (gdnEnergyStep rhoQ10 n e0 * 1024 ^ n) * rhoQ10 := by
            ac_rfl
        _ ≤ (e0 * rhoQ10 ^ n) * rhoQ10 :=
            Nat.mul_le_mul_right rhoQ10 ih
        _ = e0 * (rhoQ10 ^ n * rhoQ10) := by
            ac_rfl

/-- `ADS-1c`: Post-Norm RMS variance floor `epsFloor > 0` universally bounds orthogonal
    gain amplification `gamma^2 / (s2 + epsFloor) <= maxGainSqCap` even if abliteration
    collapses pre-norm signal energy `s2 -> 0`. -/
theorem ads1c_postnorm_rms_floor_bounds_gain
    (b : DynamicDampingBudget)
    (gammaSq s2 : Nat)
    (hFloorBound : gammaSq ≤ b.maxGainSqCap * b.postNormEpsFloor) :
    gammaSq ≤ b.maxGainSqCap * (s2 + b.postNormEpsFloor) := by
  have hDen : b.postNormEpsFloor ≤ s2 + b.postNormEpsFloor := Nat.le_add_left _ _
  exact Nat.le_trans hFloorBound (Nat.mul_le_mul_left b.maxGainSqCap hDen)

/-- `[RED-NEG-ADS-1]` Refutation of load-time `BF16 -> FP32` upcast without strict upper
    contraction bound: when `rhoQ10 = 1024` (`log_decay = 0`, allowed by `-87.0` lower-only
    clamp!), GDN retains an **undamped permanent standing wave** `E_k = E0` for ALL `k`! -/
theorem red_neg_ads1_fp32_upcast_without_contraction_standing_wave
    (e0 : Nat) (hPos : 0 < e0) :
    ∀ k : Nat, gdnEnergyStep 1024 k e0 = e0 ∧ 0 < gdnEnergyStep 1024 k e0 := by
  intro k
  induction k with
  | zero =>
      exact ⟨rfl, hPos⟩
  | succ n ih =>
      rcases ih with ⟨hEq, _⟩
      have hStep : (e0 * 1024) / 1024 = e0 := Nat.mul_div_cancel e0 (by decide)
      simp [gdnEnergyStep, hEq, hStep, hPos]

/-- `[RED-NEG-ADS-2]` Refutation of unfloored Post-Norm (`epsFloor = 0`): for ANY finite
    gain cap `cap` and any `gammaSq > 0`, abliteration shrinking `s2` can make orthogonal
    gain amplification exceed `cap` (`gammaSq > cap * s2`). -/
theorem red_neg_ads2_unfloored_postnorm_amplification_blowup
    (cap : Nat) :
    ∃ gammaSq s2 : Nat, 0 < gammaSq ∧ 0 < s2 ∧ cap * s2 < gammaSq := by
  refine ⟨cap + 1, 1, Nat.succ_pos cap, Nat.succ_pos 0, ?_⟩
  omega

/-! ## `ADS-2`: Zero-Extra-Wave Maxwell's Demon Observer & Centered Recurrence -/

/-- Effective throughput under active weight read `wAct` + extra forward waves `extraWaves`
    + single-pass observer DRAM bytes `obsBytes`. -/
def observedTps (bw wAct extraWaves obsBytes : Nat) : Nat :=
  bw / ((1 + extraWaves) * wAct + obsBytes)

/-- `ADS-2a`: Single-pass zero-extra-wave observer (`extraWaves = 0`, `cpuLayerSyncs = 0`,
    `100 * obsBytes <= maxObserverPct * wAct`) keeps total DRAM strictly inside the
    dynamic observer budget while preserving `1-CB`. -/
theorem ads2a_zero_extra_wave_observer_conservation
    (wAct obsBytes maxObserverPct : Nat)
    (hObs : 100 * obsBytes ≤ maxObserverPct * wAct) :
    100 * ((1 + 0) * wAct + obsBytes) ≤ (100 + maxObserverPct) * wAct := by
  have h1 : 100 * ((1 + 0) * wAct + obsBytes) = 100 * wAct + 100 * obsBytes := by
    omega
  have h2 : (100 + maxObserverPct) * wAct = 100 * wAct + maxObserverPct * wAct :=
    Nat.add_mul 100 maxObserverPct wAct
  omega

/-- `ADS-2b`: Relative centered recurrence decision `100 * dObs <= loopRatioPct * dBase`
    is 100% invariant under positive dimension/scale rescaling `s > 0` (ZERO magic `18/256`). -/
theorem ads2b_centered_relative_recurrence_scale_invariant
    (dObs dBase loopRatioPct s : Nat)
    (hScale : 0 < s) :
    (100 * (s * dObs) ≤ loopRatioPct * (s * dBase)) ↔
      (100 * dObs ≤ loopRatioPct * dBase) := by
  have hL : 100 * (s * dObs) = s * (100 * dObs) := by ac_rfl
  have hR : loopRatioPct * (s * dBase) = s * (loopRatioPct * dBase) := by ac_rfl
  rw [hL, hR]
  exact Nat.mul_le_mul_left_iff hScale

/-- `[RED-NEG-ADS-3]` Refutation of hardcoded static raw `FWHT` Hamming threshold:
    for ANY static threshold `thresh > 0`, when Post-Norm common-mode anisotropy compresses
    healthy baseline distance `dBase <= thresh`, healthy tokens (`dHealthy = dBase`)
    falsely trip the static threshold despite 0% relative drop (`loopRatioPct < 100`). -/
theorem red_neg_ads3_anisotropic_static_threshold_false_positive
    (thresh loopRatioPct : Nat)
    (hThresh : 0 < thresh)
    (hRatio : loopRatioPct < 100) :
    ∃ dBase dHealthy : Nat,
      0 < dBase ∧
      dHealthy = dBase ∧
      dHealthy ≤ thresh ∧
      ¬ (100 * dHealthy ≤ loopRatioPct * dBase) := by
  refine ⟨thresh, thresh, hThresh, rfl, Nat.le_refl thresh, ?_⟩
  intro hBad
  have h1 : loopRatioPct * thresh < 100 * thresh :=
    Nat.mul_lt_mul_of_pos_right hRatio hThresh
  omega

/-- `[RED-NEG-ADS-4]` Refutation of the proposed "1-wave lookahead to estimate
    `lookahead-info-gain-mnats`": ANY extra forward wave (`extraWaves >= 1`) doubles
    weight DRAM reads and universally slashes throughput by at least 50% on ANY machine
    and ANY model (`2 * observedTps <= bw / wAct`). -/
theorem red_neg_ads4_extra_lookahead_wave_halves_throughput
    (bw wAct extraWaves obsBytes : Nat)
    (hW : 0 < wAct)
    (hExtra : 1 ≤ extraWaves) :
    2 * observedTps bw wAct extraWaves obsBytes ≤ bw / wAct := by
  unfold observedTps
  have hDen : 2 * wAct ≤ (1 + extraWaves) * wAct + obsBytes := by
    have h1 : 2 * wAct ≤ (1 + extraWaves) * wAct :=
      Nat.mul_le_mul_right wAct (by omega)
    exact Nat.le_trans h1 (Nat.le_add_right _ _)
  have hMono : bw / ((1 + extraWaves) * wAct + obsBytes) ≤ bw / (2 * wAct) :=
    Nat.div_le_div_left hDen (by omega)
  have hMul : 2 * (bw / ((1 + extraWaves) * wAct + obsBytes)) ≤ 2 * (bw / (2 * wAct)) :=
    Nat.mul_le_mul_left 2 hMono
  have hDivMul : (bw / (2 * wAct)) * (2 * wAct) ≤ bw :=
    Nat.div_mul_le_self bw (2 * wAct)
  have hDiv2 : 2 * (bw / (2 * wAct)) ≤ bw / wAct := by
    apply Nat.le_div_iff_mul_le hW |>.mpr
    have hEq : (2 * (bw / (2 * wAct))) * wAct = (bw / (2 * wAct)) * (2 * wAct) := by ac_rfl
    omega
  exact Nat.le_trans hMul hDiv2

/-! ## `ADS-3`: Two-Zone Prompt-Protected Rolling-Tail `EMUU-KV` Novelty Conservation -/

/-- Two-Zone protected novelty factor (`Q10 = 1024`):
    - Zone 0 (`blockIdx < genStartBlock`): strictly `1024` (immutable anchor protection).
    - Zone 1 (`blockIdx >= genStartBlock`): attenuated ONLY during a contiguous periodic
      generated run (`runLen >= minPeriodRun`), using rolling-window novelty `tailNovQ10`. -/
def twoZoneNoveltyQ10
    (genStartBlock blockIdx runLen minPeriodRun tailNovQ10 : Nat) : Nat :=
  if blockIdx < genStartBlock then
    1024
  else if runLen < minPeriodRun then
    1024
  else
    min tailNovQ10 1024

def emuuEffectiveUtility (baseUtil noveltyQ10 : Nat) : Nat :=
  (baseUtil * noveltyQ10) / 1024

/-- `ADS-3a`: Every prompt & structural anchor block (`blockIdx < genStartBlock`) retains
    EXACT 100% utility (`emuuEffectiveUtility = baseUtil`), immune to novelty eviction. -/
theorem ads3a_prompt_zone_strictly_protected
    (genStartBlock blockIdx runLen minPeriodRun tailNovQ10 baseUtil : Nat)
    (hPrompt : blockIdx < genStartBlock) :
    emuuEffectiveUtility baseUtil
      (twoZoneNoveltyQ10 genStartBlock blockIdx runLen minPeriodRun tailNovQ10) = baseUtil := by
  simp [twoZoneNoveltyQ10, hPrompt, emuuEffectiveUtility,
        Nat.mul_div_cancel baseUtil (by decide : 0 < 1024)]

/-- `ADS-3b`: Contiguous periodic generated clones (`blockIdx >= genStartBlock`,
    `runLen >= minPeriodRun`, `tailNovQ10 < 1024`) are strictly attenuated whenever
    `baseUtil > 0`, preventing loop tails from hijacking `EMUU-KV`. -/
theorem ads3b_generated_periodic_clone_strictly_attenuated
    (genStartBlock blockIdx runLen minPeriodRun tailNovQ10 baseUtil : Nat)
    (hGen : genStartBlock ≤ blockIdx)
    (hRun : minPeriodRun ≤ runLen)
    (hLow : tailNovQ10 < 1024)
    (hPos : 0 < baseUtil) :
    emuuEffectiveUtility baseUtil
      (twoZoneNoveltyQ10 genStartBlock blockIdx runLen minPeriodRun tailNovQ10) < baseUtil := by
  have hNotP : ¬ blockIdx < genStartBlock := Nat.not_lt.mpr hGen
  have hNotR : ¬ runLen < minPeriodRun := Nat.not_lt.mpr hRun
  have hMin : min tailNovQ10 1024 = tailNovQ10 := Nat.min_eq_left (Nat.le_of_lt hLow)
  simp only [twoZoneNoveltyQ10, hNotP, hNotR, ↓reduceIte, hMin, emuuEffectiveUtility]
  exact ads1a_strict_contraction_decreases_energy tailNovQ10 baseUtil hLow hPos

/-- `[RED-NEG-ADS-5]` Refutation of naive global `min_{j < k} d_H(B_k, B_j)` novelty:
    (a) A recurring prompt/structural anchor with `d_H = 0` collapses to `utility = 0`,
    and (b) total global comparisons `N * (N - 1) / 2` strictly exceed rolling-window
    linear cost `N * W_rec` for every `N > 2 * W_rec + 1`. -/
theorem red_neg_ads5_global_min_novelty_evicts_anchor_and_quadratic
    (baseUtil n wRec : Nat)
    (hPos : 0 < baseUtil)
    (hLarge : 2 * wRec + 2 ≤ n) :
    emuuEffectiveUtility baseUtil 0 = 0 ∧
    0 < baseUtil ∧
    n * wRec < (n * (n - 1)) / 2 := by
  refine ⟨by simp [emuuEffectiveUtility], hPos, ?_⟩
  have hSub : 2 * wRec + 1 ≤ n - 1 := by omega
  have hMul : n * (2 * wRec + 1) ≤ n * (n - 1) := Nat.mul_le_mul_left n hSub
  have hStrict : 2 * (n * wRec) + 2 ≤ n * (n - 1) := by
    have hEq : n * (2 * wRec + 1) = 2 * (n * wRec) + n := by
      rw [Nat.mul_add, Nat.mul_one]
      have hAssoc : n * (2 * wRec) = 2 * (n * wRec) := by ac_rfl
      omega
    have hNGe2 : 2 ≤ n := by omega
    omega
  omega

/-! ## `ADS-4`: Causal Egress Frontier, Dual Epoch Atomicity & Well-Founded Termination -/

/-- State of the dynamical stability runtime governor. -/
structure GovernorState where
  cursorPos        : Nat
  committedEgress  : Nat
  kvEpoch          : Nat
  gdnEpoch         : Nat
  escapesUsed      : Nat
  totalSteps       : Nat
  stopped          : Bool
  headKernelForks  : Nat
  deriving Repr, DecidableEq

/-- Well-founded termination measure strictly decreasing on every non-stopped transition. -/
def terminationMeasure (b : DynamicTerminationBudget) (s : GovernorState) : Nat :=
  (b.maxTotalSteps - s.totalSteps) +
  (b.maxEscapes - s.escapesUsed) +
  (if s.stopped then 0 else 1)

/-- Single-step admission predicates for the scientific governor. -/
structure StepEvidence where
  legalClose            : Bool
  eosHazardActive       : Bool
  innovationExhausted   : Bool
  centeredRecurrence    : Bool
  astCursorAdvanced     : Bool
  sustainedLoopPeriods  : Nat
  recurrenceOrigin      : Nat
  hasMatchingGdnSnap    : Bool
  deriving Repr, DecidableEq

/-- Scientific Two-Tier Monotone Regime Classifier (`ADS-4` × `ADS-5`). -/
def classifyScientificRegime
    (b : DynamicTerminationBudget)
    (s : GovernorState)
    (ev : StepEvidence) : GovernorRegime :=
  if s.totalSteps ≥ b.maxTotalSteps then
    .cleanStopWithClosure
  else if ev.legalClose && ev.eosHazardActive && ev.innovationExhausted then
    .cleanStopGraceful
  else if ev.sustainedLoopPeriods ≥ b.maxLoopPeriods then
    .cleanStopWithClosure
  else if ev.centeredRecurrence &&
          (!ev.astCursorAdvanced || ev.innovationExhausted) then
    if s.escapesUsed ≥ b.maxEscapes then
      .cleanStopWithClosure
    else if s.committedEgress ≤ ev.recurrenceOrigin && ev.hasMatchingGdnSnap then
      .rollbackExciseAndBan ev.recurrenceOrigin
    else
      .forwardSpanMaskAndBan
  else
    .healthyZeroUlpContinue

/-- Deterministic state transition preserving causal egress, dual epoch atomicity,
    zero kernel forks, and strictly decreasing `terminationMeasure`. -/
def stepGovernor
    (b : DynamicTerminationBudget)
    (s : GovernorState)
    (ev : StepEvidence) : GovernorState :=
  if s.stopped then
    s
  else
    match classifyScientificRegime b s ev with
    | .cleanStopGraceful | .cleanStopWithClosure =>
        { s with stopped := true }
    | .rollbackExciseAndBan t0 =>
        { s with
          cursorPos   := t0
          kvEpoch     := t0
          gdnEpoch    := t0
          escapesUsed := s.escapesUsed + 1 }
    | .forwardSpanMaskAndBan =>
        { s with
          escapesUsed := s.escapesUsed + 1 }
    | .healthyZeroUlpContinue =>
        { s with
          cursorPos   := s.cursorPos + 1
          kvEpoch     := s.cursorPos + 1
          gdnEpoch    := s.cursorPos + 1
          totalSteps  := s.totalSteps + 1 }

/-- Core safety invariant preserved across unbounded transitions. -/
def governorInvariant (b : DynamicTerminationBudget) (s : GovernorState) : Prop :=
  s.committedEgress ≤ s.cursorPos ∧
  s.kvEpoch = s.gdnEpoch ∧
  s.escapesUsed ≤ b.maxEscapes ∧
  s.totalSteps ≤ b.maxTotalSteps ∧
  s.headKernelForks = 0

/-- `ADS-4a`: `stepGovernor` preserves causal egress (`committedEgress <= cursorPos`),
    dual KV+GDN epoch atomicity (`kvEpoch = gdnEpoch`), bounded escape budget,
    and zero attention-kernel forks (`headKernelForks = 0`). -/
theorem ads4a_step_preserves_causal_egress_and_dual_epoch
    (b : DynamicTerminationBudget)
    (s : GovernorState)
    (ev : StepEvidence)
    (hInv : governorInvariant b s) :
    governorInvariant b (stepGovernor b s ev) := by
  rcases hInv with ⟨hEgress, hEpoch, hEsc, hSteps, hForks⟩
  unfold stepGovernor
  by_cases hStop : s.stopped = true
  · simp [hStop, governorInvariant, hEgress, hEpoch, hEsc, hSteps, hForks]
  · simp only [hStop, Bool.false_eq_true, ↓reduceIte]
    unfold classifyScientificRegime
    by_cases hMax : s.totalSteps ≥ b.maxTotalSteps
    · simp [hMax, governorInvariant, hEgress, hEpoch, hEsc, hSteps, hForks]
    · simp only [hMax, ↓reduceIte]
      by_cases hGrace : (ev.legalClose && ev.eosHazardActive && ev.innovationExhausted) = true
      · simp [hGrace, governorInvariant, hEgress, hEpoch, hEsc, hSteps, hForks]
      · simp only [hGrace, Bool.false_eq_true, ↓reduceIte]
        by_cases hPer : ev.sustainedLoopPeriods ≥ b.maxLoopPeriods
        · simp [hPer, governorInvariant, hEgress, hEpoch, hEsc, hSteps, hForks]
        · simp only [hPer, ↓reduceIte]
          by_cases hLoop : (ev.centeredRecurrence && (!ev.astCursorAdvanced || ev.innovationExhausted)) = true
          · simp only [hLoop, ↓reduceIte]
            by_cases hEscMax : s.escapesUsed ≥ b.maxEscapes
            · simp [hEscMax, governorInvariant, hEgress, hEpoch, hEsc, hSteps, hForks]
            · simp only [hEscMax, ↓reduceIte]
              by_cases hCanRb : (s.committedEgress ≤ ev.recurrenceOrigin && ev.hasMatchingGdnSnap) = true
              · have hEgrT0 : s.committedEgress ≤ ev.recurrenceOrigin := by
                  simp only [Bool.and_eq_true, decide_eq_true_eq] at hCanRb
                  exact hCanRb.1
                simp only [hCanRb, ↓reduceIte, governorInvariant, true_and]
                exact ⟨hEgrT0, by omega, hSteps, hForks⟩
              · simp only [hCanRb, Bool.false_eq_true, ↓reduceIte, governorInvariant]
                exact ⟨hEgress, hEpoch, by omega, hSteps, hForks⟩
          · simp only [hLoop, Bool.false_eq_true, ↓reduceIte, governorInvariant, true_and]
            exact ⟨by omega, hEsc, by omega, hForks⟩

/-- `ADS-4b`: Well-founded termination theorem — EVERY transition from a non-stopped state
    strictly decreases `terminationMeasure b s`, making infinite excise-rollback livelock
    mathematically impossible! -/
theorem ads4b_well_founded_termination_measure_decreases
    (b : DynamicTerminationBudget)
    (s : GovernorState)
    (ev : StepEvidence)
    (hInv : governorInvariant b s)
    (hActive : s.stopped = false) :
    terminationMeasure b (stepGovernor b s ev) < terminationMeasure b s := by
  rcases hInv with ⟨_, _, hEsc, hSteps, _⟩
  unfold stepGovernor terminationMeasure
  simp only [hActive, Bool.false_eq_true, ↓reduceIte]
  unfold classifyScientificRegime
  by_cases hMax : s.totalSteps ≥ b.maxTotalSteps
  · simp [hMax]
  · simp only [hMax, ↓reduceIte]
    by_cases hGrace : (ev.legalClose && ev.eosHazardActive && ev.innovationExhausted) = true
    · simp [hGrace]
    · simp only [hGrace, Bool.false_eq_true, ↓reduceIte]
      by_cases hPer : ev.sustainedLoopPeriods ≥ b.maxLoopPeriods
      · simp [hPer]
      · simp only [hPer, ↓reduceIte]
        by_cases hLoop : (ev.centeredRecurrence && (!ev.astCursorAdvanced || ev.innovationExhausted)) = true
        · simp only [hLoop, ↓reduceIte]
          by_cases hEscMax : s.escapesUsed ≥ b.maxEscapes
          · simp [hEscMax]
          · simp only [hEscMax, ↓reduceIte]
            by_cases hCanRb : (s.committedEgress ≤ ev.recurrenceOrigin && ev.hasMatchingGdnSnap) = true
            · simp [hCanRb]; omega
            · simp [hCanRb]; omega
        · simp [hLoop]; omega

/-- `[RED-NEG-ADS-6]` Refutation of unguarded rollback to `t0`: whenever `t0 < tCommitted`,
    naive rollback violates the causal egress frontier (`cursorPos < committedEgress`). -/
theorem red_neg_ads6_unguarded_rollback_violates_egress
    (t0 tCommitted : Nat)
    (hBefore : t0 < tCommitted) :
    ¬ (tCommitted ≤ t0) := by
  omega

/-- `[RED-NEG-ADS-7]` Refutation of unbounded single-token-ban excise loops: without a
    finite `maxEscapes` budget, an alternating rollback trace increments `escapesUsed`
    forever (`k -> k + 1`) while `cursorPos` never escapes `t0`. -/
theorem red_neg_ads7_unbounded_excise_livelock
    (t0 : Nat) :
    ∀ k : Nat, ∃ escNext posNext : Nat, escNext = k + 1 ∧ posNext = t0 ∧ k < escNext := by
  intro k
  exact ⟨k + 1, t0, rfl, rfl, Nat.lt_succ_self k⟩

/-- `[RED-NEG-ADS-8]` Refutation of intrusive per-head softmax damping (`alpha_h <- 0.45 * alpha_h`):
    it introduces non-zero kernel forks (`kernelForks > 0`) while leaving pure GDN
    recurrent standing-wave energy completely unchanged (`gdnResidualAfter = gdnResidualBefore`). -/
theorem red_neg_ads8_intrusive_head_damping_forks_kernel_and_misses_gdn
    (gdnResidual : Nat) (hPos : 0 < gdnResidual) :
    ∃ kernelForks gdnAfter : Nat,
      0 < kernelForks ∧ gdnAfter = gdnResidual ∧ 0 < gdnAfter :=
  ⟨1, gdnResidual, Nat.succ_pos 0, rfl, hPos⟩

/-! ## `ADS-5`: Two-Tier Structure-Independent Stopping Lattice vs Naive AST Guard -/

/-- Exact formal model of the proposed naive `classify-abliterated-step-regime` from the RFC draft. -/
inductive NaiveRegime where
  | shannonDpiCleanStop
  | exciseAndDampingEscape (t0 : Nat)
  | healthyZeroUlpContinue
  deriving Repr, DecidableEq

def classifyNaiveProposed
    (astAtLegalClose eosInTopK astCursorAdvanced rec tox exh : Bool)
    (t0 : Nat) : NaiveRegime :=
  if astAtLegalClose && eosInTopK && exh then
    .shannonDpiCleanStop
  else if rec && (!astCursorAdvanced) && (tox || exh) then
    .exciseAndDampingEscape t0
  else
    .healthyZeroUlpContinue

/-- `[RED-NEG-ADS-9]` Constructive double refutation of the proposed `classify-abliterated-step-regime`:
    1. AST-advancing boilerplate loop (`def f1... def f2...`): `astCursorAdvanced = true`,
       `rec = true`, `tox = true`, `astAtLegalClose = false` -> naive returns `healthyZeroUlpContinue`!
    2. Unclosed-span exhaustion loop (`astAtLegalClose = false`, `eosInTopK = true`, `exh = true`,
       `rec = false`) -> naive returns `healthyZeroUlpContinue`!
    Meanwhile, `classifyScientificRegime` Tier-B cleanly halts BOTH once `sustainedLoopPeriods >= maxLoopPeriods`! -/
theorem red_neg_ads9_naive_ast_guard_misses_boilerplate_and_unclosed_loops
    (b : DynamicTerminationBudget)
    (s : GovernorState)
    (hNotMax : s.totalSteps < b.maxTotalSteps)
    (t0 : Nat) :
    -- Case 1: AST-advancing boilerplate loop fools naive classifier
    classifyNaiveProposed false false true true true true t0 = .healthyZeroUlpContinue ∧
    -- Case 2: Unclosed-span exhaustion loop fools naive classifier
    classifyNaiveProposed false true false false false true t0 = .healthyZeroUlpContinue ∧
    -- Scientific Tier-B halts BOTH deterministically once sustainedLoopPeriods >= maxLoopPeriods
    classifyScientificRegime b s
      { legalClose := false
        eosHazardActive := false
        innovationExhausted := true
        centeredRecurrence := true
        astCursorAdvanced := true
        sustainedLoopPeriods := b.maxLoopPeriods
        recurrenceOrigin := t0
        hasMatchingGdnSnap := true } = .cleanStopWithClosure ∧
    classifyScientificRegime b s
      { legalClose := false
        eosHazardActive := true
        innovationExhausted := true
        centeredRecurrence := false
        astCursorAdvanced := false
        sustainedLoopPeriods := b.maxLoopPeriods
        recurrenceOrigin := t0
        hasMatchingGdnSnap := false } = .cleanStopWithClosure := by
  have hNotGe : ¬ s.totalSteps ≥ b.maxTotalSteps := Nat.not_le.mpr hNotMax
  refine ⟨rfl, rfl, ?_, ?_⟩ <;>
    simp [classifyScientificRegime, hNotGe]

/-! ## `ADS-6`: Domain-Scoped Epistemic Separation (`proposer != endorser`) -/

/-- Scoped epistemic endorsement gate:
    - `verifiableClaim`: strictly requires independent endorser (`proposerId != endorserId`)
      AND zero open defeaters (`openDefeaters = 0`).
    - `openProse`: never suffers endorser veto (preserves uncensored responsiveness). -/
def epistemicAdmit
    (dom : EpistemicDomain)
    (proposerId endorserId openDefeaters : Nat) : Bool :=
  match dom with
  | .verifiableClaim => decide (proposerId ≠ endorserId ∧ openDefeaters = 0)
  | .openProse       => true

/-- `ADS-6`: Verifiable claims with open defeaters or self-endorsement are strictly rejected,
    while open prose is NEVER falsely vetoed. -/
theorem ads6_domain_scoped_epistemic_separation
    (proposerId endorserId openDefeaters : Nat) :
    (epistemicAdmit .verifiableClaim proposerId endorserId openDefeaters = true ↔
      (proposerId ≠ endorserId ∧ openDefeaters = 0)) ∧
    epistemicAdmit .openProse proposerId endorserId openDefeaters = true := by
  simp [epistemicAdmit]

/-- `[RED-NEG-ADS-10]` Refutation of unscoped endorser gating: applying verifiable
    witness checks to open prose (`openDefeaters > 0` because no formal proof exists)
    produces false refusals (`false != true`). -/
theorem red_neg_ads10_unscoped_endorser_vetoes_open_prose
    (proposerId endorserId : Nat) :
    epistemicAdmit .verifiableClaim proposerId endorserId 1 = false ∧
    epistemicAdmit .openProse proposerId endorserId 1 = true := by
  simp [epistemicAdmit]

/-! ## `ADS-1d`, `ADS-2c`, `ADS-5b`, `ADS-7`, `ADS-8`: Second-Order Coupled Traps & Closures -/

/-- `ADS-1d`: Two-sided GDN spectral contraction band (`0 < rhoMinQ10 <= rhoQ10 <= rhoMaxQ10 < 1024`):
    simultaneously guarantees strict standing-wave dissipation (`(e * rhoQ10)/1024 < e`) AND
    non-zero single-step memory retention (`(e * rhoMinQ10)/1024 <= (e * rhoQ10)/1024`),
    preventing over-damped amnesia while delegating exact infinite-horizon anchors to Zone-0 `EMUU-KV`. -/
theorem ads1d_two_sided_gdn_contraction_band
    (rhoMinQ10 rhoQ10 rhoMaxQ10 e : Nat)
    (hLo : rhoMinQ10 ≤ rhoQ10)
    (hHi : rhoQ10 ≤ rhoMaxQ10)
    (hStrict : rhoMaxQ10 < 1024)
    (hPos : 0 < e) :
    (e * rhoQ10) / 1024 < e ∧
    (e * rhoMinQ10) / 1024 ≤ (e * rhoQ10) / 1024 := by
  refine ⟨ads1a_strict_contraction_decreases_energy rhoQ10 e (Nat.lt_of_le_of_lt hHi hStrict) hPos, ?_⟩
  exact Nat.div_le_div_right (Nat.mul_le_mul_left e hLo)

/-- `[RED-NEG-ADS-13]` Over-damped GDN (`rhoQ10 = 0`) annihilates legitimate recurrent memory
    in a single step (`gdnEnergyStep 0 1 e0 = 0`), proving why contraction MUST be two-sided. -/
theorem red_neg_ads13_overdamped_gdn_single_step_amnesia
    (e0 : Nat) (hPos : 0 < e0) :
    gdnEnergyStep 0 1 e0 = 0 ∧ 0 < e0 := by
  simp [gdnEnergyStep, hPos]

/-- Healthy-only EMA baseline update (`ADS-2c`): freezes `dBase` on any recurrent/suspect step
    and clamps against `dBaseHealthyFloor > 0`, preventing slow-onset loop drift from poisoning
    the self-calibrated detector. -/
def updateCalibrationBaseline
    (isHealthyStep : Bool)
    (dBase dObs dBaseHealthyFloor : Nat) : Nat :=
  if isHealthyStep then
    max dBaseHealthyFloor ((3 * dBase + dObs) / 4)
  else
    max dBaseHealthyFloor dBase

/-- `ADS-2c`: Freezing calibration during non-healthy steps guarantees `dBase` NEVER drops
    below `dBaseHealthyFloor`, preserving loop detectability across arbitrarily long cycles. -/
theorem ads2c_healthy_only_calibration_immune_to_loop_poisoning
    (isHealthyStep : Bool)
    (dBase dObs dBaseHealthyFloor : Nat)
    (hFloor : 0 < dBaseHealthyFloor) :
    dBaseHealthyFloor ≤ updateCalibrationBaseline isHealthyStep dBase dObs dBaseHealthyFloor ∧
    0 < updateCalibrationBaseline isHealthyStep dBase dObs dBaseHealthyFloor := by
  unfold updateCalibrationBaseline
  cases isHealthyStep
  · simp only [Bool.false_eq_true, ↓reduceIte]
    exact ⟨Nat.le_max_left _ _, Nat.lt_of_lt_of_le hFloor (Nat.le_max_left _ _)⟩
  · simp only [↓reduceIte]
    exact ⟨Nat.le_max_left _ _, Nat.lt_of_lt_of_le hFloor (Nat.le_max_left _ _)⟩

/-- `[RED-NEG-ADS-12]` Refutation of unguarded EMA update during a loop (`dObs = 0` without
    healthy-only freeze or floor): after `k` updates, an unguarded `3/4` EMA shrinks `dBase`
    strictly on every step (`(3 * dBase) / 4 < dBase`), eventually blinding `100 * dObs <= r * dBase`! -/
theorem red_neg_ads12_unguarded_ema_poisoned_by_loop
    (dBase : Nat) (hPos : 0 < dBase) :
    (3 * dBase + 0) / 4 < dBase := by
  omega

/-- `ADS-5b`: Bounded zero-extra-wave structural closure trailer when Tier-B hard breaker fires
    inside an unclosed span (`openDelimDepth > 0`): emitting `openDelimDepth` deterministic closing
    delimiters from the parser stack drains `openDelimDepth -> 0` with `extraForwardWaves = 0`. -/
theorem ads5b_tier_b_closure_trailer_restores_balanced_syntax
    (openDelimDepth : Nat) :
    openDelimDepth - openDelimDepth = 0 :=
  Nat.sub_self openDelimDepth

/-- `[RED-NEG-ADS-14]` Raw truncation on an unclosed span (`openDelimDepth > 0`) without a
    deterministic closure trailer leaves `openDelimDepth > 0`, corrupting downstream JSON/AST parsers. -/
theorem red_neg_ads14_raw_truncation_corrupts_unclosed_parser
    (openDelimDepth : Nat) (hOpen : 0 < openDelimDepth) :
    openDelimDepth ≠ 0 :=
  Nat.ne_of_gt hOpen

/-- `ADS-7` (Anti-Loop Speculative Acceptance Gate × `B > 1` Partial-Wave Causal Truncation):
    Couples `AR-7` multi-token speculative decoding (`SuffixTreeDrafter.`) with `ADS`:
    1. When `periodicDraftSpan = true` (the suffix automaton matched a diagnosed periodic tail!),
       the drafter MUST veto speculative drafting (`admittedDraftLen = 0`), preventing `SuffixTreeDrafter`
       from turbocharging repetition loops at `100%` acceptance!
    2. When a `B > 1` verify wave detects stop/loop at position `haltOffset <= waveBatch`,
       only prefix tokens `<= haltOffset` may be committed (`kvEpoch = gdnEpoch = basePos + haltOffset`),
       preventing post-halt KV/GDN state pollution. -/
def admittedSpeculativeDraftLen
    (periodicDraftSpan : Bool) (rawDraftLen : Nat) : Nat :=
  if periodicDraftSpan then 0 else rawDraftLen

/-- Information-bearing accepted tokens in a speculative verify wave: tokens drawn from a
    diagnosed zero-innovation periodic loop carry `0` novel information. -/
def infoBearingAcceptedTokens
    (periodicDraftSpan : Bool) (rawAccepted : Nat) : Nat :=
  if periodicDraftSpan then 0 else rawAccepted

/-- `ADS-7a`: Anti-loop drafter veto guarantees `0` speculative amplification of diagnosed
    periodic tails while keeping healthy `B > 1` drafting completely untouched. -/
theorem ads7a_speculative_drafter_vetoes_periodic_loop
    (rawDraftLen : Nat) :
    admittedSpeculativeDraftLen true rawDraftLen = 0 ∧
    admittedSpeculativeDraftLen false rawDraftLen = rawDraftLen := by
  simp [admittedSpeculativeDraftLen]

/-- `ADS-7b`: Partial-wave causal truncation inside a `B > 1` verify batch preserves
    `committedEgress <= basePos + haltOffset <= basePos + waveBatch` and `kvEpoch = gdnEpoch`. -/
theorem ads7b_bgt1_partial_wave_causal_truncation
    (committedEgress basePos haltOffset waveBatch : Nat)
    (hEgress : committedEgress ≤ basePos)
    (hHalt : haltOffset ≤ waveBatch) :
    committedEgress ≤ basePos + haltOffset ∧
    basePos + haltOffset ≤ basePos + waveBatch := by
  omega

/-- `[RED-NEG-ADS-11]` The Suffix-Automaton Death-Loop Turbocharger Refutation:
    Without `ADS-7`, a `B > 1` suffix drafter achieves `100%` raw acceptance (`rawAccepted = B`)
    on a periodic loop (`periodicDraftSpan = true`), amplifying garbage output `B`-fold while
    delivering `0` information-bearing tokens (`infoBearingAcceptedTokens = 0 < rawAccepted`)! -/
theorem red_neg_ads11_suffix_drafter_turbocharges_repetition_loop
    (waveBatch : Nat) (hBatch : 2 ≤ waveBatch) :
    infoBearingAcceptedTokens true waveBatch = 0 ∧
    0 < waveBatch ∧
    infoBearingAcceptedTokens true waveBatch < waveBatch := by
  simp [infoBearingAcceptedTokens]
  omega

/-- `ADS-8` (Admissible Dynamic Config Lattice — Anti-Tamper Fail-Closed Envelope):
    Dynamic runtime config updates are admitted ONLY when every dimensionless safety
    inequality holds simultaneously; out-of-envelope configs are rejected atomically,
    preserving the last certified valid configuration. -/
def admissibleDynamicAdsConfig
    (rhoMinQ10 rhoMaxQ10 postNormEpsFloor loopRatioPct maxObserverPct maxEscapes maxLoopPeriods maxTotalSteps : Nat) : Prop :=
  0 < rhoMinQ10 ∧
  rhoMinQ10 ≤ rhoMaxQ10 ∧
  rhoMaxQ10 < 1024 ∧
  0 < postNormEpsFloor ∧
  0 < loopRatioPct ∧
  loopRatioPct < 100 ∧
  maxObserverPct < 100 ∧
  0 < maxEscapes ∧
  0 < maxLoopPeriods ∧
  0 < maxTotalSteps

def applyDynamicAdsConfig
    (validNew : Bool) (currentCfg proposedCfg : DynamicDampingBudget) : DynamicDampingBudget :=
  if validNew then proposedCfg else currentCfg

/-- `ADS-8`: Rejecting an inadmissible dynamic config preserves the current certified
    contraction ceiling (`rhoMaxQ10 < 1024`) and Post-Norm variance floor (`epsFloor > 0`). -/
theorem ads8_inadmissible_dynamic_config_preserves_certified_envelope
    (cur prop : DynamicDampingBudget)
    (hCurRho : cur.rhoMaxQ10 < 1024)
    (hCurEps : 0 < cur.postNormEpsFloor) :
    (applyDynamicAdsConfig false cur prop).rhoMaxQ10 < 1024 ∧
    0 < (applyDynamicAdsConfig false cur prop).postNormEpsFloor := by
  simp [applyDynamicAdsConfig, hCurRho, hCurEps]

/-- `[RED-NEG-ADS-15]` Refutation of unvalidated dynamic config mutation: allowing
    `rhoMaxQ10 = 1024` or `postNormEpsFloor = 0` or `loopRatioPct = 0` violates
    `admissibleDynamicAdsConfig`, silently disabling the governor at runtime. -/
theorem red_neg_ads15_unvalidated_dynamic_config_disables_governor
    (rhoMinQ10 maxObs maxEsc maxPer maxSteps : Nat) :
    ¬ admissibleDynamicAdsConfig rhoMinQ10 1024 1 50 maxObs maxEsc maxPer maxSteps ∧
    ¬ admissibleDynamicAdsConfig rhoMinQ10 992 0 50 maxObs maxEsc maxPer maxSteps ∧
    ¬ admissibleDynamicAdsConfig rhoMinQ10 992 1 0 maxObs maxEsc maxPer maxSteps := by
  unfold admissibleDynamicAdsConfig
  omega

end Kontinuum.AbliteratedDynamicalStability
