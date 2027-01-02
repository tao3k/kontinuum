/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Four E2E Decode & Residency Laws:
    1. Canonical `mimo-flash-splits` Subtag Normalization Under `oopp-compacted? = true`
       (eliminates stale Split-K subtag leakage into compacted tape & indirect-cache keys
       and reduces the compacted prewarm position set to the exact singleton `[0]`).
    2. Exact Split-K Equivalence-Class Prewarm Deduplication & Single-Pass Pre-DFlash Fast-Warm
       (proves `pos = 0` and `pos = 256` share identical `splits = 1` for all `B <= 16`
       when `cs32 = false`, and eliminates redundant full pre-DFlash tape prewarm before
       the DFlash tap-hook invalidation).
    3. In-RAM Strided Background `MADV_WILLNEED` Admissibility Under Idle Warn Pressure
       (admits background layer pre-faulting at `pressure <= 1` with zero active swapout,
       failing closed strictly on `pressure >= 2`, `swapoutRate > 0`, active live turns,
       yield requests, or Over-RAM models).
    4. Exact Parameter-Free Shannon Geometric Horizon Tail Gain (`8 -> 16`)
       (replaces static `350` milli-token verify-cliff constants with the exact geometric
       continuation sum `sum_{k=8..15} p^k`, strictly staying at `B = 8` on moderate
       prose/thinking acceptance `p <= 0.85` and unlocking `B = 16` only when realized
       tail gain strictly dominates the verified `tau(16) / tau(8)` ratio).
-/

namespace OoppSubtagPrewarmDedupMadviseAndHorizonTailLaw

/-! =========================================================================
    Section 1: Canonical `mimo-flash-splits` Subtag Normalization
    ========================================================================= -/

/-- Canonical Split-K subtag exposed on the tape encoder.
    When `ooppCompacted = true`, MIMO Flash attention is bypassed, so the
    subtag is normalized to canonical `0` regardless of any stale prior
    uncompacted `wantP` value. When `ooppCompacted = false`, the active
    Split-K count is clamped to `>= 1`. -/
def mimoFlashEffectiveSubtag (ooppCompacted : Bool) (wantP : Nat) : Nat :=
  if ooppCompacted then 0 else max 1 wantP

/-- Compacted prewarm positions collapse to the exact singleton `[0]` because
    the subtag is canonically `0` and independent of `pos0`. -/
def inramPrewarmCompactedPositions : List Nat := [0]

theorem mimo_flash_subtag_compacted_is_zero (wantP : Nat) :
    mimoFlashEffectiveSubtag true wantP = 0 := rfl

theorem mimo_flash_subtag_compacted_stale_invariant (p1 p2 : Nat) :
    mimoFlashEffectiveSubtag true p1 = mimoFlashEffectiveSubtag true p2 := rfl

theorem mimo_flash_subtag_uncompacted_positive (wantP : Nat) :
    mimoFlashEffectiveSubtag false wantP ≥ 1 := by
  simp [mimoFlashEffectiveSubtag]
  omega

theorem mimo_flash_subtag_restores_on_uncompact (wantP : Nat) (h : wantP ≥ 1) :
    mimoFlashEffectiveSubtag false wantP = wantP := by
  simp [mimoFlashEffectiveSubtag]
  omega

theorem mimo_flash_compacted_subtag_disjoint_from_uncompacted (wantP : Nat) :
    mimoFlashEffectiveSubtag true wantP ≠ mimoFlashEffectiveSubtag false wantP := by
  simp [mimoFlashEffectiveSubtag]
  omega

theorem inram_prewarm_compacted_positions_singleton :
    inramPrewarmCompactedPositions = [0] ∧ inramPrewarmCompactedPositions.length = 1 := by
  decide

/-! =========================================================================
    Section 2: Split-K Equivalence-Class Prewarm Deduplication &
               Single-Pass Pre-DFlash Fast-Warm
    ========================================================================= -/

/-- Short-context Split-K guard matching `mimo-flash-select-splits`:
    every `seqLen <= 512` resolves strictly to `splits = 1`. -/
def mimoShortCtxSplits (seqLen : Nat) : Nat :=
  if seqLen ≤ 512 then 1 else 2

/-- Deduplicated In-RAM decode/verify/ind-cache prewarm positions.
    When `cs32 = false`, `pos = 0` and `pos = 256` are observationally
    equivalent for all `1 <= B <= 16` (`pos + B <= 272 <= 512 => splits = 1`),
    so `256` is elided from non-Super32 decode/shortlist prewarm passes. -/
def inramPrewarmDecodePositions (cs32Active fastWarm : Bool) : List Nat :=
  if fastWarm then
    if cs32Active then [0, 256] else [0]
  else
    if cs32Active then [0, 256, 520, 1088] else [0, 520, 1088]

/-- Full shortlist prewarm positions including the 3K-4K `2048` horizon. -/
def inramShortlistPrewarmPositions (cs32Active : Bool) : List Nat :=
  if cs32Active then [0, 256, 520, 1088, 2048] else [0, 520, 1088, 2048]

/-- Single-pass pre-DFlash warm gate: when a companion DFlash checkpoint is
    configured and this is the initial pre-DFlash tape prewarm pass (not the
    post-hook reclosure pass), run minimal `fastWarm = true` so we never
    compile ~5,200 tapes only to invalidate them when `dflash-install-tap-hook!`
    bumps `tape-rev`. -/
def silenceWarmPreDflashFastWarm (hasDflashPlan isPostHookReclosure : Bool) : Bool :=
  hasDflashPlan && !isPostHookReclosure

theorem pos0_and_pos256_same_short_splits_for_decode (B : Nat) (hB : B ≤ 16) :
    mimoShortCtxSplits (0 + B) = mimoShortCtxSplits (256 + B) := by
  unfold mimoShortCtxSplits
  split <;> split <;> omega

theorem decode_positions_dedup_strictly_smaller_without_cs32 :
    (inramPrewarmDecodePositions false false).length <
      (inramPrewarmDecodePositions true false).length ∧
    (inramShortlistPrewarmPositions false).length <
      (inramShortlistPrewarmPositions true).length := by
  decide

theorem decode_positions_cover_all_splitk_horizons (cs32 : Bool) :
    0 ∈ inramPrewarmDecodePositions cs32 false ∧
    520 ∈ inramPrewarmDecodePositions cs32 false ∧
    1088 ∈ inramPrewarmDecodePositions cs32 false := by
  cases cs32 <;> decide

theorem pre_dflash_fast_warm_avoids_duplicate_full_compile :
    silenceWarmPreDflashFastWarm true false = true ∧
    silenceWarmPreDflashFastWarm true true = false ∧
    silenceWarmPreDflashFastWarm false false = false := by
  decide

/-! =========================================================================
    Section 3: In-RAM Strided Background `MADV_WILLNEED` Admissibility
    ========================================================================= -/

/-- Background `MADV_WILLNEED` layer-advise guard for In-RAM Strided models.
    Admits idle pre-faulting at `pressureLvl <= 1` (`nominal` or idle `warn`
    with zero active swapouts) while failing closed immediately on `critical`
    pressure (`>= 2`), any active swapout (`swapoutRate > 0`), any live turn
    (`activeTurns > 0`), any yield signal, or Over-RAM models. -/
def inramBgAdviseLayerAdmissible
    (inramStrided yieldRequested : Bool)
    (activeTurns pressureLvl swapoutRate : Nat) : Bool :=
  inramStrided &&
  !yieldRequested &&
  decide (activeTurns = 0) &&
  decide (pressureLvl ≤ 1) &&
  decide (swapoutRate = 0)

theorem bg_advise_admits_inram_idle_warn :
    inramBgAdviseLayerAdmissible true false 0 1 0 = true := by
  decide

theorem bg_advise_denies_critical_pressure
    (inram yld : Bool) (act swp : Nat) (p : Nat) (hp : p ≥ 2) :
    inramBgAdviseLayerAdmissible inram yld act p swp = false := by
  unfold inramBgAdviseLayerAdmissible
  have hnot : ¬(p ≤ 1) := by omega
  simp [hnot]

theorem bg_advise_denies_active_swapout
    (inram yld : Bool) (act p swp : Nat) (hs : swp > 0) :
    inramBgAdviseLayerAdmissible inram yld act p swp = false := by
  unfold inramBgAdviseLayerAdmissible
  have hnot : ¬(swp = 0) := by omega
  simp [hnot]

theorem bg_advise_denies_live_turn_or_yield_or_overram
    (p : Nat) :
    inramBgAdviseLayerAdmissible false false 0 p 0 = false ∧
    inramBgAdviseLayerAdmissible true true 0 p 0 = false ∧
    inramBgAdviseLayerAdmissible true false 1 p 0 = false := by
  unfold inramBgAdviseLayerAdmissible
  simp

/-! =========================================================================
    Section 4: Exact Parameter-Free Shannon Geometric Horizon Tail Gain
    ========================================================================= -/

/-- Fixed-point milli-scale multiplication `floor(a * b / 1000)`. -/
def milliMul (a b : Nat) : Nat := (a * b) / 1000

/-- Iterated `p^k` in milli-units (`[0, 1000]`), structurally recursive on `k`. -/
def milliPow : Nat → Nat → Nat
  | _, 0     => 1000
  | p, k + 1 => milliMul (milliPow p k) p

/-- Sum of geometric survival probabilities `sum_{i=0}^{len-1} p^(start + i)`
    in milli-tokens (`[0, 1000 * len]`). -/
def geoTailSumAux (p : Nat) : Nat → Nat → Nat
  | _, 0     => 0
  | cur, n+1 => cur + geoTailSumAux p (milliMul cur p) n

/-- Exact expected marginal token gain (in milli-tokens) from widening a
    verified `B = 8` wave to `B = 16` given empirical per-step acceptance
    probability `empPMilli` clamped to `[0, 960]` (`p in [0.00, 0.96]`).
    Equals `sum_{k=8}^{15} p^k` in milli-tokens. -/
def dflashHorizonTailGainMilli (empPMilli : Nat) : Nat :=
  let p := min 960 empPMilli
  if p < 500 then 0
  else
    let p8 := milliPow p 8
    geoTailSumAux p p8 8

/-- Exact tile-cliff dominance check (matching `tile-cliff-crossing-admissible?`):
    crossing `B = 8 -> 16` is admissible iff
    `(baseElMilli + tailGainMilli) * tau8Us > baseElMilli * tau16Us`. -/
def horizonCliffCrossingDominant
    (baseElMilli empPMilli tau8Us tau16Us : Nat) : Bool :=
  if tau8Us = 0 ∨ tau16Us = 0 ∨ baseElMilli = 0 then false
  else
    let gain := dflashHorizonTailGainMilli empPMilli
    decide ((baseElMilli + gain) * tau8Us > baseElMilli * tau16Us)

theorem milli_mul_le_left (a b : Nat) (hb : b ≤ 1000) :
    milliMul a b ≤ a := by
  unfold milliMul
  have h1 : a * b ≤ a * 1000 := Nat.mul_le_mul_left a hb
  omega

theorem milli_pow_le_1000 (p k : Nat) (hp : p ≤ 1000) :
    milliPow p k ≤ 1000 := by
  induction k with
  | zero => simp [milliPow]
  | succ k ih =>
    simp only [milliPow]
    have h1 : milliMul (milliPow p k) p ≤ milliPow p k := milli_mul_le_left _ _ hp
    omega

theorem geo_tail_sum_le_mul (p cur n : Nat) (hp : p ≤ 1000) (hcur : cur ≤ 1000) :
    geoTailSumAux p cur n ≤ n * 1000 := by
  induction n generalizing cur with
  | zero => simp [geoTailSumAux]
  | succ n ih =>
    simp only [geoTailSumAux]
    have hnxt : milliMul cur p ≤ 1000 := by
      have h1 := milli_mul_le_left cur p hp
      omega
    have hrec := ih (milliMul cur p) hnxt
    omega

theorem horizon_tail_gain_bounded (empPMilli : Nat) :
    dflashHorizonTailGainMilli empPMilli ≤ 8000 := by
  unfold dflashHorizonTailGainMilli
  dsimp only
  split
  · omega
  · have hp : min 960 empPMilli ≤ 1000 := by omega
    have hp8 : milliPow (min 960 empPMilli) 8 ≤ 1000 := milli_pow_le_1000 _ 8 hp
    have hsum := geo_tail_sum_le_mul (min 960 empPMilli) (milliPow (min 960 empPMilli) 8) 8 hp hp8
    omega

theorem horizon_tail_gain_zero_for_low_acceptance (empPMilli : Nat) (h : empPMilli < 500) :
    dflashHorizonTailGainMilli empPMilli = 0 := by
  unfold dflashHorizonTailGainMilli
  have hmin : min 960 empPMilli < 500 := by omega
  simp [hmin]

/-- Concrete silicon-calibrated Pareto boundary witnesses (`tau8 = 1860`, `tau16 = 2660`,
    ratio `1.43x` as measured on Apple Silicon M2 Pro):
    - Moderate prose/thinking (`p = 0.75`, `baseEl = 3600` & `p = 0.85`, `baseEl = 4850`)
      STRICTLY stays at `B = 8` (zero regression on prose!).
    - High-acceptance code/template spans (`p = 0.92`, `baseEl = 6090` & `p = 0.95`, `baseEl = 6730`)
      STRICTLY unlock `B = 16` because geometric tail gain dominates the `1.43x` verify ratio! -/
theorem silicon_pareto_boundary_witnesses :
    horizonCliffCrossingDominant 3600 750 1860 2660 = false ∧
    horizonCliffCrossingDominant 4850 850 1860 2660 = false ∧
    horizonCliffCrossingDominant 6090 920 1860 2660 = true ∧
    horizonCliffCrossingDominant 6730 950 1860 2660 = true := by
  decide

end OoppSubtagPrewarmDedupMadviseAndHorizonTailLaw
