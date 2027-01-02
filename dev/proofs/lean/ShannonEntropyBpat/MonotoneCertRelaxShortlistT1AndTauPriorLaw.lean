/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of:
    1. Strict Entropy-Monotone ZeroUlpExact Relaxation & Asymmetric Root-Exact
       Fast 2->1 Recovery (refuting the non-monotone (750, 1000] mbits dead zone),
    2. Certificate-Consistent Shortlist B=1 Baseline Calibration (`t1-ms-ewma`
       isolation from transient full-vocab ZeroUlpExact anomalies + 1-wave snap),
    3. Shortlist-Aware Double-Monotone In-RAM Coalesced `tau(B)` Priors preserving
       4->8 Hardware-Tile Quantum Dark-Slot Fill Admissibility.

  Complete constructive proofs with zero unproven obligations.
-/

namespace MonotoneCertRelaxShortlistT1AndTauPriorLaw

/-! ## Section 1: Strict Entropy-Monotone Certificate Relaxation -/

def rankBoundedKl : Nat := 0
def rankArgmax : Nat := 1
def rankZeroUlp : Nat := 2

def hLoMbits : Nat := 1000
def hHiMbits : Nat := 3500
def hystMbits : Nat := 250
def minMarginM : Nat := 250
def minMarginAsymSpanM : Nat := 1000
def baseMinDwell : Nat := 2

def clampRank (r : Nat) : Nat := min rankZeroUlp r

/-- Required calm confirmation dwell before relaxing one certificate tier:
    Under Asymmetric Root-Exact (`asym = true`), Row 0 and `B=1` remain strictly
    0-ULP exact under `ArgmaxInvariant (1)`, so `2 -> 1` requires 1 calm confirmation
    wave (`dwell >= 1`), while `1 -> 0` and all non-asymmetric regimes keep `2`. -/
def certRelaxDwellThreshold (asymRootExact : Bool) (curRank : Nat) : Nat :=
  if asymRootExact && (curRank == rankZeroUlp) then 1 else baseMinDwell

/-- Exact hysteresis relaxation predicate for certificate tier `curRank`:
    - `ZeroUlpExact (2)` relaxes `2 -> 1` whenever `h + hyst <= h_hi (3500)`,
      eliminating the non-monotone `(750, 1000]` dead zone.
    - `ArgmaxInvariant (1)` relaxes `1 -> 0` strictly when `h + hyst <= h_lo (1000)`. -/
def certRelaxHAdmissible (curRank hMbits : Nat) : Bool :=
  if curRank >= rankZeroUlp then
    hMbits + hystMbits <= hHiMbits
  else
    hMbits + hystMbits <= hLoMbits

structure CertStep where
  gov : Nat
  eff : Nat
  dwell : Nat
deriving Repr, DecidableEq

def nonAsymCertNext (inProtectedSpan fresh : Bool)
    (curGov floorRank spanGuardRank calmDwell hMbits marginMilli : Nat) : CertStep :=
  let c := clampRank curGov
  let f := clampRank floorRank
  let g := clampRank spanGuardRank
  let dw := calmDwell
  if inProtectedSpan then
    let snap := max f g
    { gov := snap, eff := snap, dwell := 0 }
  else if !fresh || hMbits > hHiMbits || marginMilli < minMarginM then
    { gov := rankZeroUlp, eff := rankZeroUlp, dwell := 0 }
  else if hMbits > hLoMbits then
    if c < rankArgmax then
      { gov := rankArgmax, eff := max f rankArgmax, dwell := 0 }
    else if c == rankZeroUlp && certRelaxHAdmissible c hMbits then
      if dw >= certRelaxDwellThreshold false c then
        { gov := rankArgmax, eff := max f rankArgmax, dwell := 0 }
      else
        { gov := rankZeroUlp, eff := rankZeroUlp, dwell := dw + 1 }
    else
      { gov := c, eff := max f c, dwell := 0 }
  else
    if c == rankBoundedKl then
      { gov := rankBoundedKl, eff := f, dwell := dw + 1 }
    else if certRelaxHAdmissible c hMbits then
      if dw >= certRelaxDwellThreshold false c then
        let nxt := c - 1
        { gov := nxt, eff := max f nxt, dwell := 0 }
      else
        { gov := c, eff := max f c, dwell := dw + 1 }
    else
      { gov := c, eff := max f c, dwell := 0 }

def asymProseCertNext (fresh : Bool)
    (curGov floorRank calmDwell hMbits marginMilli : Nat) : CertStep :=
  let c := clampRank curGov
  let f := clampRank floorRank
  let dw := calmDwell
  if !fresh || hMbits > hHiMbits then
    { gov := rankZeroUlp, eff := rankZeroUlp, dwell := 0 }
  else if marginMilli < minMarginM then
    let tgt := max f rankArgmax
    { gov := tgt, eff := tgt, dwell := 0 }
  else if hMbits > hLoMbits then
    if c < rankArgmax then
      let tgt := max f rankArgmax
      { gov := tgt, eff := tgt, dwell := 0 }
    else if c == rankZeroUlp && certRelaxHAdmissible c hMbits then
      if dw >= certRelaxDwellThreshold true c then
        let tgt := max f rankArgmax
        { gov := tgt, eff := tgt, dwell := 0 }
      else
        { gov := rankZeroUlp, eff := rankZeroUlp, dwell := dw + 1 }
    else
      let tgt := max f c
      { gov := tgt, eff := tgt, dwell := 0 }
  else
    if c <= f then
      { gov := f, eff := f, dwell := dw + 1 }
    else if certRelaxHAdmissible c hMbits then
      if dw >= certRelaxDwellThreshold true c then
        let nxt := max f (c - 1)
        { gov := nxt, eff := nxt, dwell := 0 }
      else
        { gov := c, eff := max f c, dwell := dw + 1 }
    else
      { gov := c, eff := max f c, dwell := 0 }

def asymSpanCertNext (fresh : Bool)
    (curGov floorRank spanGuardRank calmDwell hMbits marginMilli : Nat) : CertStep :=
  let c := clampRank curGov
  let f := clampRank floorRank
  let g := clampRank spanGuardRank
  let dw := calmDwell
  let sf := max f rankArgmax
  if !fresh || hMbits > hHiMbits then
    let snap := max f g
    { gov := snap, eff := snap, dwell := 0 }
  else if marginMilli < minMarginAsymSpanM then
    { gov := sf, eff := sf, dwell := 0 }
  else if hMbits > hLoMbits then
    if c < rankArgmax then
      { gov := rankArgmax, eff := sf, dwell := 0 }
    else if c == rankZeroUlp && certRelaxHAdmissible c hMbits then
      if dw >= certRelaxDwellThreshold true c then
        { gov := rankArgmax, eff := sf, dwell := 0 }
      else
        { gov := rankZeroUlp, eff := rankZeroUlp, dwell := dw + 1 }
    else
      { gov := max rankArgmax c, eff := max sf c, dwell := 0 }
  else
    if c <= rankArgmax then
      { gov := rankArgmax, eff := sf, dwell := dw + 1 }
    else if certRelaxHAdmissible c hMbits then
      if dw >= certRelaxDwellThreshold true c then
        let nxt := max rankArgmax (c - 1)
        { gov := nxt, eff := max sf nxt, dwell := 0 }
      else
        { gov := c, eff := max sf c, dwell := dw + 1 }
    else
      { gov := c, eff := max sf c, dwell := 0 }

/-- Unified monotone certificate transition across non-asymmetric, asymmetric prose,
    and asymmetric protected-span regimes. -/
def monotoneCertNextState
    (asymRootExact inProtectedSpan fresh : Bool)
    (curGov floorRank spanGuardRank calmDwell hMbits marginMilli : Nat) : CertStep :=
  if !asymRootExact then
    nonAsymCertNext inProtectedSpan fresh curGov floorRank spanGuardRank calmDwell hMbits marginMilli
  else if !inProtectedSpan then
    asymProseCertNext fresh curGov floorRank calmDwell hMbits marginMilli
  else
    asymSpanCertNext fresh curGov floorRank spanGuardRank calmDwell hMbits marginMilli

/-- Theorem 1: `certRelaxHAdmissible` is strictly antitone in entropy `hMbits`. -/
theorem certRelaxHAdmissible_antitone (c h1 h2 : Nat)
    (hle : h1 <= h2) (hadm : certRelaxHAdmissible c h2 = true) :
    certRelaxHAdmissible c h1 = true := by
  unfold certRelaxHAdmissible at *
  by_cases hc : c >= rankZeroUlp <;>
    simp only [hc, ↓reduceIte, decide_eq_true_eq] at hadm ⊢ <;> omega

/-- Theorem 2: Dead-zone refutation — under `ZeroUlpExact (2)`, EVERY calm wave
    in `(750, 1000]` (and all `[0, 1000]`) is strictly admissible for `2 -> 1`
    relaxation (never resetting `calm-dwell` to `0`). -/
theorem zeroUlp_no_dead_zone_750_to_1000 (h : Nat) (hlo : h <= hLoMbits) :
    certRelaxHAdmissible rankZeroUlp h = true := by
  unfold certRelaxHAdmissible rankZeroUlp hLoMbits hHiMbits hystMbits at *
  simp only [Nat.le_refl, ↓reduceIte, decide_eq_true_eq]
  omega

/-- Theorem 3: `ArgmaxInvariant (1)` relaxation to `BoundedKl (0)` strictly
    preserves the `h + 250 <= 1000` (`h <= 750`) hysteresis guard. -/
theorem argmax_relax_preserves_h_lo_hyst (h : Nat) :
    certRelaxHAdmissible rankArgmax h = decide (h + hystMbits <= hLoMbits) := by
  unfold certRelaxHAdmissible rankArgmax rankZeroUlp hLoMbits hystMbits
  simp

/-- Theorem 4: Dwell threshold bounds — `asym = false` and `c = 1` always keep
    full `baseMinDwell = 2`; `asym = true` with `c = 2` uses `1`-wave confirmation. -/
theorem certRelaxDwellThreshold_bounds (asym : Bool) (c : Nat) :
    1 <= certRelaxDwellThreshold asym c ∧ certRelaxDwellThreshold asym c <= baseMinDwell := by
  unfold certRelaxDwellThreshold baseMinDwell rankZeroUlp
  cases asym <;> simp only [Bool.false_and, Bool.true_and, Bool.false_eq_true, ↓reduceIte]
  · omega
  · by_cases hc : (c == 2) = true <;> simp [hc]

/-- Theorem 5: Asymmetric Root-Exact prose wave at `ZeroUlpExact (2)` in the former
    `(750, 1000]` dead zone relaxes cleanly `2 -> 1` after 1 calm confirmation wave. -/
theorem asym_prose_dead_zone_relaxes_to_argmax
    (h margin dw : Nat)
    (hh : h <= hLoMbits) (hm : margin >= minMarginM) (hdw : dw >= 1) :
    (monotoneCertNextState true false true rankZeroUlp rankBoundedKl rankZeroUlp dw h margin).eff
      = rankArgmax := by
  unfold monotoneCertNextState asymProseCertNext clampRank certRelaxHAdmissible certRelaxDwellThreshold
    rankZeroUlp rankArgmax rankBoundedKl hLoMbits hHiMbits hystMbits minMarginM baseMinDwell at *
  have h1 : ¬ (h > 3500) := by omega
  have h2 : ¬ (margin < 250) := by omega
  have h3 : ¬ (h > 1000) := by omega
  have h4 : h + 250 <= 3500 := by omega
  simp [h1, h2, h3, h4, hdw]

/-- Theorem 6: Asymmetric Root-Exact protected-span wave at `ZeroUlpExact (2)` in
    `(750, 1000]` relaxes cleanly `2 -> 1` when margin >= 1000 and `dw >= 1`. -/
theorem asym_span_dead_zone_relaxes_to_argmax
    (h margin dw : Nat)
    (hh : h <= hLoMbits) (hm : margin >= minMarginAsymSpanM) (hdw : dw >= 1) :
    (monotoneCertNextState true true true rankZeroUlp rankBoundedKl rankZeroUlp dw h margin).eff
      = rankArgmax := by
  unfold monotoneCertNextState asymSpanCertNext clampRank certRelaxHAdmissible certRelaxDwellThreshold
    rankZeroUlp rankArgmax rankBoundedKl hLoMbits hHiMbits hystMbits minMarginAsymSpanM baseMinDwell at *
  have h1 : ¬ (h > 3500) := by omega
  have h2 : ¬ (margin < 1000) := by omega
  have h3 : ¬ (h > 1000) := by omega
  have h4 : h + 250 <= 3500 := by omega
  simp [h1, h2, h3, h4, hdw]

/-- Theorem 7: Fail-closed safety — stale sensors (`fresh = false`) or high entropy
    (`h > 3500`) ALWAYS snap with `dwell = 0`. -/
theorem stale_or_high_entropy_always_fails_closed
    (asym inSpan : Bool) (c f g dw h m : Nat)
    (hbad : h > hHiMbits) :
    (monotoneCertNextState asym inSpan true c f g dw h m).dwell = 0 ∧
    (monotoneCertNextState asym inSpan false c f g dw h m).dwell = 0 := by
  unfold monotoneCertNextState nonAsymCertNext asymProseCertNext asymSpanCertNext clampRank hHiMbits at *
  cases asym <;> cases inSpan <;> simp [hbad]

private theorem nonAsym_respects_floor (inSpan fresh : Bool) (c f g dw h m : Nat) :
    clampRank f <= (nonAsymCertNext inSpan fresh c f g dw h m).eff := by
  unfold nonAsymCertNext
  dsimp only
  have hf : clampRank f <= rankZeroUlp := Nat.min_le_left _ _
  split
  · exact Nat.le_max_left _ _
  · split
    · exact hf
    · split
      · split
        · exact Nat.le_max_left _ _
        · split
          · split
            · exact Nat.le_max_left _ _
            · exact hf
          · exact Nat.le_max_left _ _
      · split
        · exact Nat.le_refl _
        · split
          · split
            · exact Nat.le_max_left _ _
            · exact Nat.le_max_left _ _
          · exact Nat.le_max_left _ _

private theorem asymProse_respects_floor (fresh : Bool) (c f dw h m : Nat) :
    clampRank f <= (asymProseCertNext fresh c f dw h m).eff := by
  unfold asymProseCertNext
  dsimp only
  have hf : clampRank f <= rankZeroUlp := Nat.min_le_left _ _
  split
  · exact hf
  · split
    · exact Nat.le_max_left _ _
    · split
      · split
        · exact Nat.le_max_left _ _
        · split
          · split
            · exact Nat.le_max_left _ _
            · exact hf
          · exact Nat.le_max_left _ _
      · split
        · exact Nat.le_refl _
        · split
          · split
            · exact Nat.le_max_left _ _
            · exact Nat.le_max_left _ _
          · exact Nat.le_max_left _ _

private theorem asymSpan_respects_floor (fresh : Bool) (c f g dw h m : Nat) :
    clampRank f <= (asymSpanCertNext fresh c f g dw h m).eff := by
  unfold asymSpanCertNext
  dsimp only
  have hf : clampRank f <= rankZeroUlp := Nat.min_le_left _ _
  have hsf : clampRank f <= max (clampRank f) rankArgmax := Nat.le_max_left _ _
  split
  · exact Nat.le_max_left _ _
  · split
    · exact hsf
    · split
      · split
        · exact hsf
        · split
          · split
            · exact hsf
            · exact hf
          · exact Nat.le_trans hsf (Nat.le_max_left _ _)
      · split
        · exact hsf
        · split
          · split
            · exact Nat.le_trans hsf (Nat.le_max_left _ _)
            · exact Nat.le_trans hsf (Nat.le_max_left _ _)
          · exact Nat.le_trans hsf (Nat.le_max_left _ _)

/-- Theorem 8: Immutable caller floor — `eff >= clampRank floorRank` ALWAYS holds. -/
theorem monotoneCertNextState_respects_caller_floor
    (asym inSpan fresh : Bool) (c f g dw h m : Nat) :
    clampRank f <= (monotoneCertNextState asym inSpan fresh c f g dw h m).eff := by
  unfold monotoneCertNextState
  cases asym
  · exact nonAsym_respects_floor inSpan fresh c f g dw h m
  · cases inSpan
    · exact asymProse_respects_floor fresh c f dw h m
    · exact asymSpan_respects_floor fresh c f g dw h m

/-- Theorem 9: Non-asymmetric protected-span invariant — `eff = max(floor, spanGuard)`
    and `dwell = 0` ALWAYS hold when `asym = false, inSpan = true`. -/
theorem non_asym_protected_span_invariant
    (fresh : Bool) (c f g dw h m : Nat) :
    let st := monotoneCertNextState false true fresh c f g dw h m
    st.eff = max (clampRank f) (clampRank g) ∧ st.dwell = 0 := by
  unfold monotoneCertNextState nonAsymCertNext
  simp

/-! ## Section 2: Certificate-Consistent Shortlist `B=1` `t1-ms-ewma` Calibration -/

inductive B1T1CalMode where
  | skip
  | seed
  | ewma
deriving Repr, DecidableEq

/-- Pure Tier-1 `Std.Decoding` `B=1` baseline calibration mode. -/
def stdDecodingB1T1CalMode
    (cold slCapable dfSl slCalibrated : Bool) (obsCount : Nat) : B1T1CalMode :=
  if cold then
    B1T1CalMode.skip
  else if slCapable && dfSl && !slCalibrated then
    B1T1CalMode.seed
  else if slCapable && !dfSl && (obsCount > 0) then
    B1T1CalMode.skip
  else if obsCount == 0 then
    B1T1CalMode.seed
  else
    B1T1CalMode.ewma

/-- Theorem 10: Cold tapes NEVER contaminate `t1-ms-ewma`. -/
theorem b1_t1_cal_cold_always_skips
    (slCapable dfSl slCal : Bool) (obs : Nat) :
    stdDecodingB1T1CalMode true slCapable dfSl slCal obs = B1T1CalMode.skip := by
  rfl

/-- Theorem 11: Non-shortlist / Over-RAM models (`slCapable = false`) preserve exact
    legacy behavior (`seed` on `obs = 0`, `ewma` on `obs > 0`). -/
theorem b1_t1_cal_overram_exact_parity
    (dfSl slCal : Bool) (obs : Nat) :
    stdDecodingB1T1CalMode false false dfSl slCal obs =
      if obs == 0 then B1T1CalMode.seed else B1T1CalMode.ewma := by
  unfold stdDecodingB1T1CalMode
  simp

/-- Theorem 12: Zero `ZeroUlpExact` full-vocab pollution on shortlist-capable models
    once any baseline observation exists (`obs > 0`). -/
theorem b1_t1_cal_blocks_zeroulp_inflation
    (slCal : Bool) (obs : Nat) (hobs : obs > 0) :
    stdDecodingB1T1CalMode false true false slCal obs = B1T1CalMode.skip := by
  unfold stdDecodingB1T1CalMode
  simp [hobs]

/-- Theorem 13: Immediate 1-wave exact snap on the first warm shortlist `B=1` wave,
    even if a prior `ZeroUlpExact` bootstrap had already set `obs > 0`. -/
theorem b1_t1_cal_first_shortlist_snaps_immediately (obs : Nat) :
    stdDecodingB1T1CalMode false true true false obs = B1T1CalMode.seed := by
  rfl

/-- Theorem 14: Liveness — the first warm `B=1` wave on ANY model NEVER skips. -/
theorem b1_t1_cal_first_warm_never_skips (slCapable dfSl slCal : Bool) :
    stdDecodingB1T1CalMode false slCapable dfSl slCal 0 = B1T1CalMode.seed := by
  cases slCapable <;> cases dfSl <;> cases slCal <;> rfl

/-! ## Section 3: Shortlist-Aware Double-Monotone In-RAM Coalesced `tau(B)` Priors -/

def quantum4To8MaxBps : Nat := 11800

/-- Pure Tier-1 `Std.Decoding` milli-tau initial priors for In-RAM coalesced silicon. -/
def stdDecodingInramCoalInitTauMilli
    (shortlistActive : Bool) (lane widthBucket : Nat) : Nat :=
  if shortlistActive then
    if widthBucket <= 2 then
      if lane == 0 then 1500 else if lane == 1 then 1550 else 1650
    else if widthBucket <= 4 then
      if lane == 0 then 2250 else if lane == 1 then 2350 else 2550
    else if widthBucket <= 8 then
      if lane == 0 then 2550 else if lane == 1 then 2700 else 3200
    else
      if lane == 0 then 3550 else if lane == 1 then 3750 else 4200
  else
    if widthBucket <= 2 then
      if lane == 0 then 1400 else if lane == 1 then 1450 else 1500
    else if widthBucket <= 4 then
      if lane == 0 then 1550 else if lane == 1 then 1680 else 1850
    else if widthBucket <= 8 then
      if lane == 0 then 1650 else if lane == 1 then 1900 else 2200
    else
      if lane == 0 then 3400 else if lane == 1 then 3650 else 3950

/-- Theorem 15: Strict monotonicity in width (`B=2 <= B=4 <= B=8 <= B=16`) across
    all lanes and both shortlist regimes. -/
theorem tau_prior_monotone_in_width (sl : Bool) (lane : Nat) :
    stdDecodingInramCoalInitTauMilli sl lane 2 <= stdDecodingInramCoalInitTauMilli sl lane 4 ∧
    stdDecodingInramCoalInitTauMilli sl lane 4 <= stdDecodingInramCoalInitTauMilli sl lane 8 ∧
    stdDecodingInramCoalInitTauMilli sl lane 8 <= stdDecodingInramCoalInitTauMilli sl lane 16 := by
  unfold stdDecodingInramCoalInitTauMilli
  cases sl <;> by_cases h0 : lane = 0 <;> by_cases h1 : lane = 1 <;> simp [h0, h1]

/-- Theorem 16: Strict monotonicity in certificate lane (`0 <= 1 <= 2`) across all
    widths and both shortlist regimes. -/
theorem tau_prior_monotone_in_lane (sl : Bool) (w : Nat) :
    stdDecodingInramCoalInitTauMilli sl 0 w <= stdDecodingInramCoalInitTauMilli sl 1 w ∧
    stdDecodingInramCoalInitTauMilli sl 1 w <= stdDecodingInramCoalInitTauMilli sl 2 w := by
  unfold stdDecodingInramCoalInitTauMilli
  cases sl <;> by_cases w2 : w <= 2 <;> by_cases w4 : w <= 4 <;> by_cases w8 : w <= 8 <;>
    simp [w2, w4, w8]

/-- Theorem 17: Strict shortlist dominance — shortlist-active `tau` priors dominate
    non-shortlist priors at every `(lane, width)`. -/
theorem tau_prior_shortlist_dominates_legacy (lane w : Nat) :
    stdDecodingInramCoalInitTauMilli false lane w <=
      stdDecodingInramCoalInitTauMilli true lane w := by
  unfold stdDecodingInramCoalInitTauMilli
  by_cases w2 : w <= 2
  · simp only [w2, ↓reduceIte, Bool.false_eq_true]
    by_cases h0 : lane = 0 <;> by_cases h1 : lane = 1 <;> simp [h0, h1]
  · by_cases w4 : w <= 4
    · simp only [w2, w4, ↓reduceIte, Bool.false_eq_true]
      by_cases h0 : lane = 0 <;> by_cases h1 : lane = 1 <;> simp [h0, h1]
    · by_cases w8 : w <= 8
      · simp only [w2, w4, w8, ↓reduceIte, Bool.false_eq_true]
        by_cases h0 : lane = 0 <;> by_cases h1 : lane = 1 <;> simp [h0, h1]
      · simp only [w2, w4, w8, ↓reduceIte, Bool.false_eq_true]
        by_cases h0 : lane = 0 <;> by_cases h1 : lane = 1 <;> simp [h0, h1]

/-- Theorem 18: `4 -> 8` hardware-tile quantum dark-slot fill remains strictly
    admitted (`tau(8) / tau(4) <= 1.18 = 11800 bps`) on BOTH calm lanes (`0, 1`)
    under shortlist-active priors. -/
theorem shortlist_tau_preserves_4to8_quantum_fill :
    stdDecodingInramCoalInitTauMilli true 0 8 * 10000 <=
      stdDecodingInramCoalInitTauMilli true 0 4 * quantum4To8MaxBps ∧
    stdDecodingInramCoalInitTauMilli true 1 8 * 10000 <=
      stdDecodingInramCoalInitTauMilli true 1 4 * quantum4To8MaxBps := by
  unfold stdDecodingInramCoalInitTauMilli quantum4To8MaxBps
  simp

end MonotoneCertRelaxShortlistT1AndTauPriorLaw
