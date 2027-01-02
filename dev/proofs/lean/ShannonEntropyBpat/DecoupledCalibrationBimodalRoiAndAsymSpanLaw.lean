/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of:
    Part A: Decoupled Dual-Regime Diffusion Calibration (`k <= 2` non-Frechet vs
            `k >= 3` Frechet-coupled), eliminating cross-regime `eblk` starvation
            while preserving strict OOD retreat and bounded headroom.
    Part B: Bimodal In-RAM ROI Fast-Exit Guard (preserving 8-wave bimodal smoothing
            while keeping Shannon 1-wave oracle-impossibility unconditional),
            aligned `4 -> 8` quantum fill (`<= 11800` bps under Renewal-Reward
            dominance), and single-wave swap-jitter tau outlier clamp.
    Part C: Asymmetric Root-Exact Protected-Span Margin Certification (preserving
            0-wave fail-closed `ZeroUlpExact` snap on stale/high-entropy waves
            and non-asymmetric mode, while tightening bounded-entropy narrow-margin
            asymmetric spans to `ArgmaxInvariant` without `u_cap = 0` cliffs).

  Verified with zero unproven assumptions (`-DwarningAsError=true`).
-/

namespace ShannonEntropyBpat.DecoupledCalBimodalRoiAsymSpan

/-! ## Shared Helpers -/

def clampNat (lo hi x : Nat) : Nat :=
  if x < lo then lo else if x > hi then hi else x

def maxNat (a b : Nat) : Nat :=
  if a >= b then a else b

theorem clampNat_bounds (lo hi x : Nat) (h : lo <= hi) :
    lo <= clampNat lo hi x ∧ clampNat lo hi x <= hi := by
  unfold clampNat
  split
  · exact ⟨Nat.le_refl lo, h⟩
  · split
    · exact ⟨h, Nat.le_refl hi⟩
    · omega

theorem clampNat_id (lo hi x : Nat) (hLo : lo <= x) (hHi : x <= hi) :
    clampNat lo hi x = x := by
  unfold clampNat
  split
  · omega
  · split
    · omega
    · rfl

theorem maxNat_ge_left (a b : Nat) : maxNat a b >= a := by
  unfold maxNat
  split <;> omega

theorem maxNat_ge_right (a b : Nat) : maxNat a b >= b := by
  unfold maxNat
  split <;> omega

/-! ## Part A: Decoupled Dual-Regime Diffusion Calibration -/

def calMinQ16 : Nat := 65536
def calB2InitQ16 : Nat := 98304
def calFrechetInitQ16 : Nat := 78643
def calFrechetMaxQ16 : Nat := 88474
def calRcMaxQ16 : Nat := 147456
def calRcStepQ16 : Nat := 8192
def calObsFloorQ16 : Nat := 55705

/-- Width-partitioned calibration selector: `k <= 2` reads the non-Frechet `calB2`
    lane (up to 2.25x); `k >= 3` with active Frechet reads `calFrechet` (up to 1.35x). -/
def decoupledCalSelect (k : Nat) (empPos : Bool) (calB2 calFrechet : Nat) : Nat :=
  if k >= 3 && empPos then
    clampNat calMinQ16 calFrechetMaxQ16 calFrechet
  else
    clampNat calMinQ16 calRcMaxQ16 calB2

/-- Laplace-smoothed marginal ratio update (in Q16, with `rawElM` in milli-tokens). -/
def rcCalStepQ16 (prevQ16 realAcc rawElM propWidth maxCap : Nat) : Nat :=
  let pq := clampNat calMinQ16 maxCap prevQ16
  let dR := if realAcc > 1 then (realAcc - 1) * 1000 else 0
  let d0 := if rawElM > 1000 then rawElM - 1000 else 0
  let obs := ((dR + 250) * 65536) / (d0 + 250)
  let oc := clampNat calObsFloorQ16 maxCap obs
  let ewma := (3 * pq + oc) / 4
  let nxt :=
    if propWidth >= 2 && realAcc >= propWidth then
      if ewma >= pq + calRcStepQ16 then ewma else pq + calRcStepQ16
    else
      ewma
  clampNat calMinQ16 maxCap nxt

/-- Decoupled `r = 1` (`B = 2`) non-Frechet calibration update:
    uses exact first-slot acceptance (`min(2, realAcc)`) against `1 + p0[1]` (`rawB2M`),
    strictly immune to `k >= 3` Frechet residuals. -/
def decoupledCalUpdateB2 (prevB2 realAcc rawB2M propWidth : Nat) : Nat :=
  if propWidth >= 2 then
    let accB2 := if realAcc >= 2 then 2 else 1
    rcCalStepQ16 prevB2 accB2 rawB2M 2 calRcMaxQ16
  else
    clampNat calMinQ16 calRcMaxQ16 prevB2

/-- Decoupled `k >= 3` Frechet-coupled calibration update:
    strictly invariant on `propWidth <= 2` waves; bounded in `[1.00x, 1.35x]`. -/
def decoupledCalUpdateFrechet (prevFr realAcc rawElM propWidth : Nat) : Nat :=
  if propWidth >= 3 then
    rcCalStepQ16 prevFr realAcc rawElM propWidth calFrechetMaxQ16
  else
    clampNat calMinQ16 calFrechetMaxQ16 prevFr

theorem decoupled_b2_select_independent_of_frechet (empPos : Bool) (calB2 calFr1 calFr2 : Nat) :
    decoupledCalSelect 2 empPos calB2 calFr1 = decoupledCalSelect 2 empPos calB2 calFr2 := by
  unfold decoupledCalSelect
  rfl

theorem decoupled_frechet_select_bounded (calB2 calFr : Nat) :
    calMinQ16 <= decoupledCalSelect 4 true calB2 calFr ∧
    decoupledCalSelect 4 true calB2 calFr <= calFrechetMaxQ16 := by
  unfold decoupledCalSelect
  exact clampNat_bounds calMinQ16 calFrechetMaxQ16 calFr (by decide)

theorem decoupled_b2_update_bounded (prevB2 realAcc rawB2M propWidth : Nat) :
    calMinQ16 <= decoupledCalUpdateB2 prevB2 realAcc rawB2M propWidth ∧
    decoupledCalUpdateB2 prevB2 realAcc rawB2M propWidth <= calRcMaxQ16 := by
  unfold decoupledCalUpdateB2 rcCalStepQ16
  split
  · exact clampNat_bounds calMinQ16 calRcMaxQ16 _ (by decide)
  · exact clampNat_bounds calMinQ16 calRcMaxQ16 _ (by decide)

theorem decoupled_frechet_update_bounded (prevFr realAcc rawElM propWidth : Nat) :
    calMinQ16 <= decoupledCalUpdateFrechet prevFr realAcc rawElM propWidth ∧
    decoupledCalUpdateFrechet prevFr realAcc rawElM propWidth <= calFrechetMaxQ16 := by
  unfold decoupledCalUpdateFrechet rcCalStepQ16
  split
  · exact clampNat_bounds calMinQ16 calFrechetMaxQ16 _ (by decide)
  · exact clampNat_bounds calMinQ16 calFrechetMaxQ16 _ (by decide)

theorem decoupled_frechet_invariant_on_b2_wave (prevFr realAcc rawElM : Nat)
    (hLo : calMinQ16 <= prevFr) (hHi : prevFr <= calFrechetMaxQ16) :
    decoupledCalUpdateFrechet prevFr realAcc rawElM 2 = prevFr := by
  unfold decoupledCalUpdateFrechet
  exact clampNat_id calMinQ16 calFrechetMaxQ16 prevFr hLo hHi

theorem decoupled_b2_monotone_ood_retreat (prevB2 rawB2M propWidth : Nat)
    (hLo : calMinQ16 <= prevB2) (hHi : prevB2 <= calRcMaxQ16)
    (hProp : propWidth >= 2) :
    decoupledCalUpdateB2 prevB2 1 rawB2M propWidth <= prevB2 := by
  unfold decoupledCalUpdateB2 rcCalStepQ16
  simp only [hProp, ↓reduceIte, Nat.not_le.mpr (by decide : 1 < 2),
             Nat.not_lt.mpr (by decide : 1 <= 1)]
  rw [clampNat_id calMinQ16 calRcMaxQ16 prevB2 hLo hHi]
  simp only [decide_false, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
  generalize hD0 : (if rawB2M > 1000 then rawB2M - 1000 else 0) = d0
  have hDen : 250 <= d0 + 250 := by omega
  have hDiv : (0 + 250) * 65536 / (d0 + 250) <= 65536 := by
    have hStep := Nat.div_le_div_left (a := (0 + 250) * 65536) hDen (by decide : 0 < 250)
    have hEq : (0 + 250) * 65536 / 250 = 65536 := by decide
    omega
  generalize hObs : (0 + 250) * 65536 / (d0 + 250) = obs at *
  have hOc : clampNat calObsFloorQ16 calRcMaxQ16 obs <= 65536 := by
    unfold clampNat calObsFloorQ16 calRcMaxQ16
    split
    · omega
    · split <;> omega
  generalize hOcV : clampNat calObsFloorQ16 calRcMaxQ16 obs = oc at *
  unfold clampNat calMinQ16 calRcMaxQ16 at *
  split
  · omega
  · split <;> omega

/-- Constructive refutation of shared-scalar poisoning: when `k >= 3` Frechet drives
    `calFr` down to `67009` (1.02x), shared-scalar `k = 2` sees `67009`, whereas
    decoupled `calB2 = 114688` (1.75x) preserves full `B = 2` calibration headroom. -/
theorem refutation_shared_scalar_starves_b2 :
    decoupledCalSelect 2 true 114688 67009 = 114688 ∧
    decoupledCalSelect 4 true 114688 67009 = 67009 ∧
    decoupledCalSelect 2 true 114688 67009 > decoupledCalSelect 4 true 114688 67009 := by
  decide

/-! ## Part B: Bimodal In-RAM ROI Gate, Aligned `4 -> 8` Quantum Fill, & Outlier-Clamped Tau -/

/-- Bimodal catastrophic-loss fast-exit guard: disabled for multi-wave bimodal
    In-RAM gates (`probeWaves >= 3`), preserved for low-window Over-RAM gates (`<= 2`). -/
def bimodalCatastrophicFastExit (probeWaves obsCnt minObs timeM toksM thrM : Nat) : Bool :=
  let effToks := if toksM > 1000 then toksM else 1000
  probeWaves <= 2 && obsCnt >= 2 && obsCnt < minObs &&
    timeM * 4000 > 7 * thrM * effToks

/-- Unconditional Shannon 1-wave oracle-impossibility fast-exit (active for ALL `probeWaves`). -/
def oracleImpossibleFastExit (obsCnt minObs rawTM toksM thrM propWidth : Nat) : Bool :=
  let effW := (if propWidth > 2 then propWidth else 2) * 1000
  let nBound := if effW >= toksM then (if effW >= 1000 then effW else 1000)
                else (if toksM >= 1000 then toksM else 1000)
  obsCnt == 1 && obsCnt < minObs && rawTM * 1000 > nBound * thrM

theorem bimodal_inram_immune_to_early_catastrophic_lockout
    (probeWaves obsCnt minObs timeM toksM thrM : Nat)
    (hBim : probeWaves >= 3) :
    bimodalCatastrophicFastExit probeWaves obsCnt minObs timeM toksM thrM = false := by
  unfold bimodalCatastrophicFastExit
  have hF : ¬ (probeWaves <= 2) := by omega
  simp [hF]

theorem oracle_impossible_unconditional_even_for_bimodal :
    oracleImpossibleFastExit 1 8 300000 1000 28000 4 = true := by
  decide

def hwTauBucket (b : Nat) : Nat :=
  if b <= 2 then 2 else if b <= 4 then 4 else if b <= 8 then 8 else 16

def adaptiveQuantumRatioBpsV2 (bestK ceilK : Nat) : Nat :=
  if hwTauBucket bestK == hwTauBucket ceilK then 10800
  else if bestK == 4 && ceilK == 8 then 11800
  else 10800

def initTauCoalLane0Milli (widthBucket : Nat) : Nat :=
  if widthBucket <= 2 then 1200
  else if widthBucket <= 4 then 1450
  else if widthBucket <= 8 then 1650
  else 2250

/-- Aligned Wave-1 `4 -> 8` prior ratio satisfies `1650 / 1450 <= 11800 / 10000`
    while strictly rejecting Over-RAM `12500` bps (`1.25x`) spikes. -/
theorem aligned_prior_admits_4_to_8_and_rejects_overram :
    initTauCoalLane0Milli 8 * 10000 <= initTauCoalLane0Milli 4 * adaptiveQuantumRatioBpsV2 4 8 ∧
    initTauCoalLane0Milli 2 <= initTauCoalLane0Milli 4 ∧
    initTauCoalLane0Milli 4 <= initTauCoalLane0Milli 8 ∧
    initTauCoalLane0Milli 8 <= initTauCoalLane0Milli 16 ∧
    ¬ (2500 * 10000 <= 2000 * adaptiveQuantumRatioBpsV2 4 8) := by
  decide

/-- Single-wave swap-jitter outlier-clamped tau EWMA (`curM`, `obsM` in milli-tau):
    bounds upward innovation to `curM * 135 / 100` while preserving full `[850, 6000]`
    range and unrestricted downward convergence. -/
def outlierClampedTauUpdateMilli (curM obsM : Nat) : Nat :=
  let c := clampNat 850 6000 curM
  let hiStep := (c * 135) / 100
  let oCapped := if obsM > hiStep then hiStep else obsM
  let cl := clampNat 850 6000 oCapped
  clampNat 850 6000 ((4 * c + cl) / 5)

theorem outlier_clamped_tau_bounded (curM obsM : Nat) :
    850 <= outlierClampedTauUpdateMilli curM obsM ∧
    outlierClampedTauUpdateMilli curM obsM <= 6000 := by
  unfold outlierClampedTauUpdateMilli
  exact clampNat_bounds 850 6000 _ (by decide)

theorem outlier_clamped_tau_absorbs_swap_spike :
    outlierClampedTauUpdateMilli 1940 4300 <= 2076 ∧
    outlierClampedTauUpdateMilli 1940 4300 < (4 * 1940 + 4300) / 5 := by
  decide

/-! ## Part C: Asymmetric Root-Exact Protected-Span Margin Certification -/

def certBkl : Nat := 0
def certArgmax : Nat := 1
def certZeroUlp : Nat := 2
def hLoMbits : Nat := 1000
def hHiMbits : Nat := 3500
def hHystMbits : Nat := 250
def marginAsymSpanMilli : Nat := 1000
def minDwell : Nat := 2

/-- Protected-span certificate transition under `asymRootExact = true`:
    - Stale sensor (`fresh = false`) or high entropy (`h > 3500`): immediate 0-wave
      fail-closed snap to `max(floor, spanGuard)`.
    - Fresh bounded entropy (`h <= 3500`) with narrow margin (`< 1000`): tightens to
      `max(floor, ArgmaxInvariant)` because Row 0 + Attention + LM-Head remain 0-ULP exact! -/
def asymProtectedSpanNextCert (curGov floor spanGuard dwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat) : Nat × Nat × Nat :=
  let c := clampNat 0 2 curGov
  let f := clampNat 0 2 floor
  let g := clampNat 0 2 spanGuard
  let sf := maxNat f certArgmax
  if !fresh || hMbits > hHiMbits then
    let snap := maxNat f g
    (snap, snap, 0)
  else if marginMilli < marginAsymSpanMilli then
    (sf, sf, 0)
  else if hMbits > hLoMbits then
    if c < certArgmax then (certArgmax, sf, 0)
    else if c == certZeroUlp && hMbits + hHystMbits <= hHiMbits then
      if dwell >= minDwell then (certArgmax, sf, 0)
      else (certZeroUlp, certZeroUlp, dwell + 1)
    else
      (maxNat certArgmax c, maxNat sf c, 0)
  else
    if c <= certArgmax then (certArgmax, sf, dwell + 1)
    else if hMbits + hHystMbits <= hLoMbits then
      if dwell >= minDwell then
        let nxt := maxNat certArgmax (c - 1)
        (nxt, maxNat sf nxt, 0)
      else (c, maxNat sf c, dwell + 1)
    else (c, maxNat sf c, 0)

theorem asym_span_stale_fails_closed (curGov floor spanGuard dwell hMbits marginMilli : Nat) :
    (asymProtectedSpanNextCert curGov floor spanGuard dwell false hMbits marginMilli).2.1 =
      maxNat (clampNat 0 2 floor) (clampNat 0 2 spanGuard) := by
  unfold asymProtectedSpanNextCert
  simp

theorem asym_span_high_entropy_fails_closed (curGov floor spanGuard dwell hMbits marginMilli : Nat)
    (hHigh : hMbits > hHiMbits) :
    (asymProtectedSpanNextCert curGov floor spanGuard dwell true hMbits marginMilli).2.1 =
      maxNat (clampNat 0 2 floor) (clampNat 0 2 spanGuard) := by
  unfold asymProtectedSpanNextCert
  simp [hHigh]

theorem asym_span_narrow_margin_avoids_zero_ulp_cliff (curGov dwell hMbits marginMilli : Nat)
    (hBounded : hMbits <= hHiMbits) (hNarrow : marginMilli < marginAsymSpanMilli) :
    (asymProtectedSpanNextCert curGov certBkl certZeroUlp dwell true hMbits marginMilli).2.1 =
      certArgmax := by
  unfold asymProtectedSpanNextCert
  have hNotHigh : ¬ (hMbits > hHiMbits) := by omega
  simp [hNotHigh, hNarrow, certBkl, certArgmax, clampNat, maxNat]

theorem asym_span_respects_caller_floor (curGov floor spanGuard dwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat)
    (hSg : clampNat 0 2 spanGuard >= certArgmax) :
    (asymProtectedSpanNextCert curGov floor spanGuard dwell fresh hMbits marginMilli).2.1 >=
      maxNat (clampNat 0 2 floor) certArgmax := by
  unfold asymProtectedSpanNextCert
  have hfB := clampNat_bounds 0 2 floor (by decide)
  have hcB := clampNat_bounds 0 2 curGov (by decide)
  generalize clampNat 0 2 floor = f at *
  generalize clampNat 0 2 curGov = c at *
  generalize clampNat 0 2 spanGuard = g at *
  dsimp only
  split
  · dsimp only; unfold maxNat at *; split <;> (split <;> omega)
  · split
    · exact Nat.le_refl _
    · split
      · split
        · exact Nat.le_refl _
        · split
          · split
            · exact Nat.le_refl _
            · dsimp only; unfold maxNat certArgmax certZeroUlp at *; split <;> omega
          · exact maxNat_ge_left _ _
      · split
        · exact Nat.le_refl _
        · split
          · split
            · exact maxNat_ge_left _ _
            · exact maxNat_ge_left _ _
          · exact maxNat_ge_left _ _

end ShannonEntropyBpat.DecoupledCalBimodalRoiAsymSpan
