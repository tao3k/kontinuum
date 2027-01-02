/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Dual-Horizon Super-Wave Speculation, Core-Calibrated
  Hardware-Quantum Dark-Slot Filling, Deep-Verbatim Preemption, and Wide-Batch
  Pareto MoE Union Budgeting (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean`).
-/

namespace DualHorizonSuperWaveAndCoreCalibratedQuantumLaw

/-! ## Section 1: Core-Calibrated M=8 Tile-Quantum Dark-Slot Filling -/

/-- Pure Tier-1 hardware-quantum fill rule for flat M=8 tile regimes:
    expands a core admitted width `coreN in [3, 7]` up to `min(added, 8)`
    iff `tau8 <= tauCore * 112 / 100` (within 12% of the core wave latency,
    matching post-AMX-GQA `B=4 -> B=8` silicon ratios while rejecting steep cliffs). -/
def coreCalibratedM8FillWidth
    (coreN added tauCoreMilli tau8Milli : Nat) : Nat :=
  let lim := min added 8
  if coreN >= 3 && coreN < lim && tauCoreMilli > 0 &&
     tau8Milli * 100 <= tauCoreMilli * 112 then
    lim
  else
    min coreN added

/-- Unbiased right-censored core observation count: caps realized acceptance
    at `coreSpineW` when updating calibration EWMAs so dark-slot fill tails
    cannot bias `diff-cal-q16` or `emp-p-ewma` downward. -/
def coreCalibratedObsCount (nAcc coreSpineW : Nat) : Nat :=
  min nAcc coreSpineW

theorem core_m8_fill_never_exceeds_tile_or_added
    (coreN added tauCore tau8 : Nat)
    (hCore : coreN <= 8) :
    coreCalibratedM8FillWidth coreN added tauCore tau8 <= min added 8 := by
  unfold coreCalibratedM8FillWidth
  dsimp only
  split
  · exact Nat.le_refl _
  · exact Nat.le_min.mpr ⟨Nat.min_le_right coreN added,
      Nat.le_trans (Nat.min_le_left coreN added) hCore⟩

theorem core_m8_fill_never_shrinks_admitted_core
    (coreN added tauCore tau8 : Nat)
    (hFit : coreN <= added) :
    coreN <= coreCalibratedM8FillWidth coreN added tauCore tau8 := by
  unfold coreCalibratedM8FillWidth
  dsimp only
  split
  · rename_i h
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    omega
  · exact Nat.le_min.mpr ⟨Nat.le_refl coreN, hFit⟩

theorem core_m8_fill_admits_flat_quantum
    (coreN added tauCore tau8 : Nat)
    (hGe3 : coreN >= 3)
    (hLt : coreN < min added 8)
    (hPos : tauCore > 0)
    (hFlat : tau8 * 100 <= tauCore * 112) :
    coreCalibratedM8FillWidth coreN added tauCore tau8 = min added 8 := by
  unfold coreCalibratedM8FillWidth
  have hCond : (coreN >= 3 && coreN < min added 8 && tauCore > 0 &&
                tau8 * 100 <= tauCore * 112) = true := by
    simp [hGe3, hLt, hPos, hFlat]
  simp [hCond]

theorem core_m8_fill_rejects_steep_cliff
    (coreN added tauCore tau8 : Nat)
    (hSteep : tau8 * 100 > tauCore * 112) :
    coreCalibratedM8FillWidth coreN added tauCore tau8 = min coreN added := by
  unfold coreCalibratedM8FillWidth
  have hNotFlat : ¬ (tau8 * 100 <= tauCore * 112) := by omega
  simp [hNotFlat]

theorem core_obs_count_bounded_by_core_spine
    (nAcc coreSpineW : Nat) :
    coreCalibratedObsCount nAcc coreSpineW <= coreSpineW := by
  exact Nat.min_le_right nAcc coreSpineW

/-! ## Section 2: Predictive B=16 Super-Wave Escalation & Instant Demotion -/

/-- Canonical dead-token horizon cap in `{4, 8, 16}`. -/
def deadTokenHorizonCap (cfgBlk maxVerifyCap : Nat) : Nat :=
  let raw := if maxVerifyCap > 0 then min cfgBlk maxVerifyCap else cfgBlk
  if raw >= 16 then 16
  else if raw >= 8 then 8
  else 4

/-- Sustained-saturation super-wave block size transition:
    escalates `8 -> 16` only on sustained saturation (`satStreak >= 3`, i.e., 24
    consecutive exact draft tokens) when `top >= 16` and `obsWaves >= 2`,
    preventing single-wave fluke escalations that inflate both diffusion and
    verify latency, and demotes `16 -> 8` immediately on the first wave whose
    realized demand fits inside `B=8` (`needK <= 8`). -/
def superWaveBlockSize
    (cfgBlk curBlk needK obsWaves satStreak maxVerifyCap : Nat) : Nat :=
  let top := deadTokenHorizonCap cfgBlk maxVerifyCap
  let cur := min top (if curBlk >= 16 then 16 else if curBlk >= 8 then 8 else 4)
  if top <= 8 then top
  else if obsWaves < 2 then cur
  else if cur <= 8 then
    if satStreak >= 3 then 16 else 8
  else if needK <= 8 then 8
  else 16

/-- Super-wave verify cap: unlocks full `min(rawCap, 16)` whenever active
    diffusion block size is already `>= 16` so stale EWMA cannot lock out
    Bellman-evaluated `B=16` trees, while preserving `tileCliffCap <= 8`
    for `activeBlk <= 8`. -/
def superWaveVerifyCap
    (activeBlk rawCap tileCliffCap : Nat) : Nat :=
  if activeBlk >= 16 && rawCap >= 16 then 16
  else min rawCap tileCliffCap

theorem super_wave_block_size_bounded_by_horizon
    (cfgBlk curBlk needK obsWaves satStreak maxVerifyCap : Nat) :
    superWaveBlockSize cfgBlk curBlk needK obsWaves satStreak maxVerifyCap <=
      deadTokenHorizonCap cfgBlk maxVerifyCap := by
  unfold superWaveBlockSize
  have hTopCases :
      deadTokenHorizonCap cfgBlk maxVerifyCap = 16 ∨
      deadTokenHorizonCap cfgBlk maxVerifyCap = 8 ∨
      deadTokenHorizonCap cfgBlk maxVerifyCap = 4 := by
    unfold deadTokenHorizonCap
    dsimp only
    by_cases h16 : (if maxVerifyCap > 0 then min cfgBlk maxVerifyCap else cfgBlk) >= 16
    · left; simp [h16]
    · by_cases h8 : (if maxVerifyCap > 0 then min cfgBlk maxVerifyCap else cfgBlk) >= 8
      · right; left; simp [h16, h8]
      · right; right; simp [h16, h8]
  rcases hTopCases with h16 | h8 | h4
  · dsimp only
    rw [h16]
    have hNotLe8 : ¬ (16 <= 8) := by omega
    simp only [hNotLe8, ↓reduceIte]
    by_cases hObs : obsWaves < 2
    · simp only [hObs, ↓reduceIte]
      exact Nat.min_le_left _ _
    · simp only [hObs, ↓reduceIte]
      by_cases hCur : min 16 (if curBlk >= 16 then 16 else if curBlk >= 8 then 8 else 4) <= 8
      · simp only [hCur, ↓reduceIte]
        by_cases hSat : satStreak >= 3 <;> simp [hSat]
      · simp only [hCur, ↓reduceIte]
        by_cases hLow : needK <= 8 <;> simp [hLow]
  · dsimp only; rw [h8]; simp
  · dsimp only; rw [h4]; simp

theorem super_wave_rejects_transient_saturation
    (cfgBlk needK obsWaves satStreak maxVerifyCap : Nat)
    (hTop : deadTokenHorizonCap cfgBlk maxVerifyCap = 16)
    (hObs : obsWaves >= 2)
    (hShort : satStreak < 3) :
    superWaveBlockSize cfgBlk 8 needK obsWaves satStreak maxVerifyCap = 8 := by
  unfold superWaveBlockSize
  have hNotLt : ¬ (obsWaves < 2) := Nat.not_lt.mpr hObs
  have hNotSat : ¬ (satStreak >= 3) := by omega
  simp [hTop, hNotLt, hNotSat]

theorem super_wave_escalates_on_sustained_saturation
    (cfgBlk needK obsWaves satStreak maxVerifyCap : Nat)
    (hTop : deadTokenHorizonCap cfgBlk maxVerifyCap = 16)
    (hObs : obsWaves >= 2)
    (hSat : satStreak >= 3) :
    superWaveBlockSize cfgBlk 8 needK obsWaves satStreak maxVerifyCap = 16 := by
  unfold superWaveBlockSize
  have hNotLt : ¬ (obsWaves < 2) := Nat.not_lt.mpr hObs
  simp [hTop, hNotLt, hSat]

theorem super_wave_instant_demotion_on_b8_demand
    (cfgBlk needK obsWaves satStreak maxVerifyCap : Nat)
    (hTop : deadTokenHorizonCap cfgBlk maxVerifyCap = 16)
    (hObs : obsWaves >= 2)
    (hLow : needK <= 8) :
    superWaveBlockSize cfgBlk 16 needK obsWaves satStreak maxVerifyCap = 8 := by
  unfold superWaveBlockSize
  have hNotLt : ¬ (obsWaves < 2) := Nat.not_lt.mpr hObs
  simp [hTop, hNotLt, hLow]

theorem super_wave_sustains_above_b8_demand
    (cfgBlk needK obsWaves satStreak maxVerifyCap : Nat)
    (hTop : deadTokenHorizonCap cfgBlk maxVerifyCap = 16)
    (hObs : obsWaves >= 2)
    (hHigh : needK >= 9) :
    superWaveBlockSize cfgBlk 16 needK obsWaves satStreak maxVerifyCap = 16 := by
  unfold superWaveBlockSize
  have hNotLt : ¬ (obsWaves < 2) := Nat.not_lt.mpr hObs
  have hNotLow : ¬ (needK <= 8) := by omega
  simp [hTop, hNotLt, hNotLow]

theorem super_wave_verify_cap_unlocks_b16
    (activeBlk rawCap tileCliffCap : Nat)
    (hBlk : activeBlk >= 16)
    (hRaw : rawCap >= 16) :
    superWaveVerifyCap activeBlk rawCap tileCliffCap = 16 := by
  unfold superWaveVerifyCap
  simp [hBlk, hRaw]

theorem super_wave_verify_cap_bounded_by_raw
    (activeBlk rawCap tileCliffCap : Nat) :
    superWaveVerifyCap activeBlk rawCap tileCliffCap <= rawCap := by
  unfold superWaveVerifyCap
  split
  · rename_i h
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    exact h.2
  · exact Nat.min_le_left rawCap tileCliffCap

/-! ## Section 3: Deep-Context Verbatim B=16 Super-Wave Preemption -/

/-- Deep-context exact verbatim super-wave admission:
    permits a verbatim match (`auxN >= 12`, `matchLen >= 6`) to preempt even a
    ready `B=8` neural prefetch because a single `B=16` exact super-wave
    strictly dominates multiple serial `B=8` waves. -/
def deepVerbatimSuperWaveAdmissible
    (auxN matchLen rawCap : Nat) (baseEligible : Bool) : Bool :=
  baseEligible && decide (auxN >= 12) && decide (matchLen >= 6) && decide (rawCap >= 12)

/-- Effective verification match-rate prior in basis points (`0..10000`):
    elevates deep-context verbatim matches (`matchLen >= 6`, `auxN >= 12`) to
    `8500` bps so cliff-cap arithmetic naturally admits `B=16`. -/
def deepVerbatimEffectiveRBps
    (auxN matchLen rawCap baseRBps : Nat) (baseEligible : Bool) : Nat :=
  if deepVerbatimSuperWaveAdmissible auxN matchLen rawCap baseEligible then
    max baseRBps 8500
  else
    baseRBps

theorem deep_verbatim_rejects_short_context
    (auxN matchLen rawCap : Nat) (baseEligible : Bool)
    (hShort : matchLen < 6) :
    deepVerbatimSuperWaveAdmissible auxN matchLen rawCap baseEligible = false := by
  unfold deepVerbatimSuperWaveAdmissible
  have hNot : ¬ (matchLen >= 6) := Nat.not_le.mpr hShort
  simp [hNot]

theorem deep_verbatim_elevates_r_bps_monotone
    (auxN matchLen rawCap baseRBps : Nat) (baseEligible : Bool) :
    baseRBps <= deepVerbatimEffectiveRBps auxN matchLen rawCap baseRBps baseEligible := by
  unfold deepVerbatimEffectiveRBps
  split
  · exact Nat.le_max_left baseRBps 8500
  · exact Nat.le_refl baseRBps

/-! ## Section 4: Wide-Batch (B=9..16) Pareto MoE Wave-Union Cap -/

/-- Wide-batch Pareto-optimal MoE wave-union cap percentage:
    - `ZeroUlpExact` (`certRank >= 2`), `B <= 1`, `B > 16`, or `basePct == 0`: `0` (unbounded)
    - `BoundedKl` (`certRank == 0`) on `B in 9..16`:
        calm (`H <= 1500` mbits) -> `150%` (`u-cap = 12` for `K=8`),
        otherwise -> `175%` (`u-cap = 14` for `K=8`),
      preserving `100%` 0-ULP exact Row 0 while cutting MoE bytes on wide super-waves. -/
def b16ParetoUnionCapPct
    (B certRank : Nat) (liveHValid : Bool) (liveHMbits basePct b8CapPct : Nat) : Nat :=
  if certRank >= 2 || basePct == 0 || B <= 1 || B > 16 then
    0
  else if certRank == 0 && B > 8 then
    if liveHValid && liveHMbits <= 1500 then 150 else 175
  else
    b8CapPct

theorem b16_pareto_zero_ulp_always_unbounded
    (B certRank : Nat) (liveHValid : Bool) (liveHMbits basePct b8CapPct : Nat)
    (hExact : certRank >= 2) :
    b16ParetoUnionCapPct B certRank liveHValid liveHMbits basePct b8CapPct = 0 := by
  unfold b16ParetoUnionCapPct
  simp [hExact]

theorem b16_pareto_bounded_kl_within_150_175
    (B : Nat) (liveHValid : Bool) (liveHMbits basePct b8CapPct : Nat)
    (hB9 : B >= 9) (hB16 : B <= 16) (hBase : basePct > 0) :
    150 <= b16ParetoUnionCapPct B 0 liveHValid liveHMbits basePct b8CapPct ∧
    b16ParetoUnionCapPct B 0 liveHValid liveHMbits basePct b8CapPct <= 175 := by
  unfold b16ParetoUnionCapPct
  have hNotB1 : ¬ (B <= 1) := by omega
  have hNotB16 : ¬ (B > 16) := by omega
  have hBaseNe : ¬ (basePct = 0) := by omega
  have hBgt8 : B > 8 := by omega
  simp [hNotB1, hNotB16, hBaseNe, hBgt8]
  by_cases hc : liveHValid = true ∧ liveHMbits <= 1500
  · simp [hc]
  · simp [hc]

end DualHorizonSuperWaveAndCoreCalibratedQuantumLaw
