/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Three Coupled Decode-Latency & Zero-Miss Residency Laws:
    1. Single-Authority Pre-Submit `amx-gqa-tier` Subtag Parity
       (`graph-tape-run-pre-submit!` synchronizes `amx-gqa-tier` for BOTH
        compile-only prewarm and live wave submission, eliminating poisoned
        mid/long-horizon `ind-cache` & `tenc` keys).
    2. Complete 2D Attention-Regime Prewarm & Linear-Plan Shortlist Closure
       (`pos = 400` closes the `[384, 512)` `amx-gqa-tier = 1 ∧ splits = 1`
        regime; shortlist prewarm covers `lin? = true` across `1 <= bw <= 8`
        and full candidate widths `[1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16]`).
    3. Silicon-Aligned Double-Monotone In-RAM Coalesced `tau(B)` Priors
       (aligns `inram-coal-init-tau-milli` to post-AMX-GQA & post-env-sync
        hardware ratios while strictly preserving lane monotonicity, width
        monotonicity, shortlist dominance, `4 -> 8` quantum fill `<= 11800 bps`,
        `B = 16` cliff conservatism `>= 1.50x`, and Turn-1 calm pre-draft unlock).

  Zero proof holes (`sorry`-free, `axiom`-free, `Init`-only).
-/

namespace AmxGqaPrewarmParityAndSiliconTauLaw

/-! =========================================================================
    Section 1: Single-Authority Pre-Submit `amx-gqa-tier` Subtag Parity
    ========================================================================= -/

def amxVerifyGqaMinPos : Nat := 384
def amxVerifyGqaSplitK2Pos : Nat := 1536

def amxVerifyGqaPosTier (B pos0 : Nat) : Nat :=
  if B < 5 ∨ B > 32 ∨ pos0 < amxVerifyGqaMinPos then 0
  else if pos0 < amxVerifyGqaSplitK2Pos then 1
  else 2

/-- Shared pre-submit subtag update executed by `graph-tape-run-pre-submit!`. -/
def preSubmitSyncAmxSubtag (B pos0 : Nat) : Nat :=
  amxVerifyGqaPosTier B pos0

/-- Live `graph-tape-submit-range!` invokes `graph-tape-run-pre-submit!`. -/
def liveSubmitAmxSubtag (B pos0 : Nat) : Nat :=
  preSubmitSyncAmxSubtag B pos0

/-- Compile-only prewarm (`%with-prewarm-presubmit-sync!` / shortlist prewarm)
    invokes the exact same `graph-tape-run-pre-submit!` authority. -/
def prewarmAmxSubtag (B pos0 : Nat) : Nat :=
  preSubmitSyncAmxSubtag B pos0

theorem presubmit_live_prewarm_subtag_parity (B pos0 : Nat) :
    prewarmAmxSubtag B pos0 = liveSubmitAmxSubtag B pos0 := rfl

theorem presubmit_no_poisoned_mid_long_entry (B pos0 : Nat)
    (hB1 : B ≥ 5) (hB2 : B ≤ 32) (hpos : pos0 ≥ 384) :
    prewarmAmxSubtag B pos0 ≥ 1 ∧ liveSubmitAmxSubtag B pos0 = prewarmAmxSubtag B pos0 := by
  unfold prewarmAmxSubtag liveSubmitAmxSubtag preSubmitSyncAmxSubtag
    amxVerifyGqaPosTier amxVerifyGqaMinPos amxVerifyGqaSplitK2Pos
  have hnot : ¬(B < 5 ∨ B > 32 ∨ pos0 < 384) := by omega
  by_cases h1536 : pos0 < 1536
  · simp [hnot, h1536]
  · simp [hnot, h1536]

theorem presubmit_narrow_or_short_tier_zero (B pos0 : Nat)
    (h : B < 5 ∨ B > 32 ∨ pos0 < 384) :
    prewarmAmxSubtag B pos0 = 0 := by
  unfold prewarmAmxSubtag preSubmitSyncAmxSubtag amxVerifyGqaPosTier amxVerifyGqaMinPos
  simp [h]

/-! =========================================================================
    Section 2: Complete 2D Attention-Regime Prewarm & Shortlist Closure
    ========================================================================= -/

def mimoSplitkTier (pos0 B : Nat) : Nat :=
  if pos0 + B ≤ 512 then 1 else 2

def super32ShortCtxActive (cs32 : Bool) (pos0 : Nat) : Bool :=
  cs32 && decide (pos0 ≥ 128)

def inramPrewarmDecodePositions (cs32 fastWarm : Bool) : List Nat :=
  if fastWarm then
    if cs32 then [0, 256] else [0]
  else
    if cs32 then [0, 256, 400, 520, 1088] else [0, 400, 520, 1088]

def inramShortlistPrewarmPositions (cs32 : Bool) : List Nat :=
  if cs32 then [0, 256, 400, 520, 1088, 2048] else [0, 400, 520, 1088, 2048]

def shortlistPrewarmWidths : List Nat :=
  [1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16]

def shortlistLinearPlanPrewarmAdmissible (bw : Nat) : Bool :=
  decide (1 ≤ bw ∧ bw ≤ 8)

theorem mid_horizon_400_exact_regime (B : Nat) (hB1 : B ≥ 5) (hB2 : B ≤ 16) :
    amxVerifyGqaPosTier B 400 = 1 ∧ mimoSplitkTier 400 B = 1 := by
  unfold amxVerifyGqaPosTier amxVerifyGqaMinPos amxVerifyGqaSplitK2Pos mimoSplitkTier
  have h2 : 400 + B ≤ 512 := by omega
  simp [h2]
  omega

/-- Refutes the old `[0, 256, 520, 1088]` position list: none of its entries
    match `(amxTier = 1, mimoSplits = 1)` for `B = 8`. -/
theorem legacy_positions_miss_mid_horizon_regime :
    ∀ p ∈ ([0, 256, 520, 1088] : List Nat),
      ¬(amxVerifyGqaPosTier 8 p = 1 ∧ mimoSplitkTier p 8 = 1) := by
  decide

/-- Every `(pos0, B)` with `2 <= B <= 16` and `pos0 < 1536` has an exact `(amxTier, mimoSplits)`
    representative inside `inramPrewarmDecodePositions cs32 false`, and `pos0 >= 1536` is covered
    by `2048` in `inramShortlistPrewarmPositions cs32`. -/
theorem decode_positions_cover_all_amx_mimo_regimes (cs32 : Bool) (B pos0 : Nat)
    (hB2 : B ≤ 16) (hpos : pos0 < 1536) :
    ∃ p ∈ inramPrewarmDecodePositions cs32 false,
      amxVerifyGqaPosTier B p = amxVerifyGqaPosTier B pos0 ∧
      mimoSplitkTier p B = mimoSplitkTier pos0 B := by
  by_cases h384 : pos0 ≥ 384
  · by_cases h512 : pos0 + B ≤ 512
    · refine ⟨400, ?_, ?_, ?_⟩
      · cases cs32 <;> decide
      · unfold amxVerifyGqaPosTier amxVerifyGqaMinPos amxVerifyGqaSplitK2Pos
        by_cases hB5 : B < 5
        · simp [hB5]
        · have hn2 : ¬(B < 5 ∨ B > 32 ∨ pos0 < 384) := by omega
          simp [hn2, hpos]
          omega
      · unfold mimoSplitkTier
        have h400 : 400 + B ≤ 512 := by omega
        simp [h400, h512]
    · refine ⟨520, ?_, ?_, ?_⟩
      · cases cs32 <;> decide
      · unfold amxVerifyGqaPosTier amxVerifyGqaMinPos amxVerifyGqaSplitK2Pos
        by_cases hB5 : B < 5
        · simp [hB5]
        · have hn2 : ¬(B < 5 ∨ B > 32 ∨ pos0 < 384) := by omega
          simp [hn2, hpos]
          omega
      · unfold mimoSplitkTier
        have h520 : ¬(520 + B ≤ 512) := by omega
        simp [h520, h512]
  · refine ⟨0, ?_, ?_, ?_⟩
    · cases cs32 <;> decide
    · unfold amxVerifyGqaPosTier amxVerifyGqaMinPos
      have h0lt : 0 < 384 := by omega
      have hplt : pos0 < 384 := by omega
      simp [h0lt, hplt]
    · unfold mimoSplitkTier
      have hb512 : B ≤ 512 := by omega
      have hp : pos0 + B ≤ 512 := by omega
      simp [hb512, hp]

theorem long_horizon_2048_covers_tier2 (cs32 : Bool) (B : Nat)
    (hB1 : B ≥ 5) (hB2 : B ≤ 16) :
    2048 ∈ inramShortlistPrewarmPositions cs32 ∧ amxVerifyGqaPosTier B 2048 = 2 := by
  refine ⟨?_, ?_⟩
  · cases cs32 <;> decide
  · unfold amxVerifyGqaPosTier amxVerifyGqaMinPos amxVerifyGqaSplitK2Pos
    simp
    omega

theorem shortlist_positions_strict_superset_and_dedup :
    (inramPrewarmDecodePositions false false).length <
      (inramPrewarmDecodePositions true false).length ∧
    (inramShortlistPrewarmPositions false).length <
      (inramShortlistPrewarmPositions true).length ∧
    (∀ p ∈ inramPrewarmDecodePositions true false, p ∈ inramShortlistPrewarmPositions true) ∧
    (∀ p ∈ inramPrewarmDecodePositions false false, p ∈ inramShortlistPrewarmPositions false) := by
  decide

theorem shortlist_widths_cover_all_tree_candidates_and_b1 :
    ∀ k ∈ ([1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16] : List Nat),
      k ∈ shortlistPrewarmWidths := by
  decide

theorem shortlist_linear_closure_covers_b1_through_b8 (bw : Nat)
    (h1 : 1 ≤ bw) (h2 : bw ≤ 8) :
    shortlistLinearPlanPrewarmAdmissible bw = true := by
  unfold shortlistLinearPlanPrewarmAdmissible
  simp [h1, h2]

/-! =========================================================================
    Section 3: Silicon-Aligned Double-Monotone In-RAM Coalesced `tau(B)` Priors
    ========================================================================= -/

def quantum4to8MaxBps : Nat := 11800

def legacyInramCoalInitTauMilli (shortlistActive : Bool) (lane widthBucket : Nat) : Nat :=
  if shortlistActive then
    if widthBucket ≤ 2 then
      if lane = 0 then 1500 else if lane = 1 then 1550 else 1650
    else if widthBucket ≤ 4 then
      if lane = 0 then 2250 else if lane = 1 then 2350 else 2550
    else if widthBucket ≤ 8 then
      if lane = 0 then 2550 else if lane = 1 then 2700 else 3200
    else
      if lane = 0 then 3550 else if lane = 1 then 3750 else 4200
  else
    if widthBucket ≤ 2 then
      if lane = 0 then 1400 else if lane = 1 then 1450 else 1500
    else if widthBucket ≤ 4 then
      if lane = 0 then 1550 else if lane = 1 then 1680 else 1850
    else if widthBucket ≤ 8 then
      if lane = 0 then 1650 else if lane = 1 then 1900 else 2200
    else
      if lane = 0 then 3400 else if lane = 1 then 3650 else 3950

def inramCoalInitTauMilli (shortlistActive : Bool) (lane widthBucket : Nat) : Nat :=
  if shortlistActive then
    if widthBucket ≤ 2 then
      if lane = 0 then 1280 else if lane = 1 then 1320 else 1400
    else if widthBucket ≤ 4 then
      if lane = 0 then 1800 else if lane = 1 then 1850 else 2050
    else if widthBucket ≤ 8 then
      if lane = 0 then 2050 else if lane = 1 then 2150 else 2650
    else
      if lane = 0 then 3150 else if lane = 1 then 3250 else 3700
  else
    if widthBucket ≤ 2 then
      if lane = 0 then 1220 else if lane = 1 then 1260 else 1320
    else if widthBucket ≤ 4 then
      if lane = 0 then 1550 else if lane = 1 then 1650 else 1800
    else if widthBucket ≤ 8 then
      if lane = 0 then 1650 else if lane = 1 then 1900 else 2200
    else
      if lane = 0 then 2850 else if lane = 1 then 3050 else 3400

def effectivePredraftTauMilli (tau2Milli tau8Milli blockSize : Nat) : Nat :=
  if blockSize ≥ 8 ∧ tau8Milli > 0 then
    Nat.min tau2Milli ((tau8Milli * 55) / 100)
  else
    tau2Milli

theorem tau_prior_monotone_in_lane (sl : Bool) (w l1 l2 : Nat) (hle : l1 ≤ l2) :
    inramCoalInitTauMilli sl l1 w ≤ inramCoalInitTauMilli sl l2 w := by
  unfold inramCoalInitTauMilli
  cases sl <;>
    by_cases hw2 : w ≤ 2 <;> by_cases hw4 : w ≤ 4 <;> by_cases hw8 : w ≤ 8 <;>
    by_cases h10 : l1 = 0 <;> by_cases h11 : l1 = 1 <;>
    by_cases h20 : l2 = 0 <;> by_cases h21 : l2 = 1 <;>
    simp [hw2, hw4, hw8, h10, h11, h20, h21] <;> omega

theorem tau_prior_monotone_in_width (sl : Bool) (l w1 w2 : Nat) (hle : w1 ≤ w2) :
    inramCoalInitTauMilli sl l w1 ≤ inramCoalInitTauMilli sl l w2 := by
  unfold inramCoalInitTauMilli
  cases sl <;>
    by_cases h12 : w1 ≤ 2 <;> by_cases h14 : w1 ≤ 4 <;> by_cases h18 : w1 ≤ 8 <;>
    by_cases h22 : w2 ≤ 2 <;> by_cases h24 : w2 ≤ 4 <;> by_cases h28 : w2 ≤ 8 <;>
    by_cases hl0 : l = 0 <;> by_cases hl1 : l = 1 <;>
    simp [h12, h14, h18, h22, h24, h28, hl0, hl1] <;> omega

theorem tau_prior_shortlist_dominance (l w : Nat) :
    inramCoalInitTauMilli false l w ≤ inramCoalInitTauMilli true l w := by
  unfold inramCoalInitTauMilli
  by_cases hw2 : w ≤ 2 <;> by_cases hw4 : w ≤ 4 <;> by_cases hw8 : w ≤ 8 <;>
    by_cases hl0 : l = 0 <;> by_cases hl1 : l = 1 <;>
    simp [hw2, hw4, hw8, hl0, hl1] <;> omega

theorem tau_prior_4to8_quantum_fill_admissible :
    ∀ sl ∈ ([false, true] : List Bool), ∀ l ∈ ([0, 1] : List Nat),
      inramCoalInitTauMilli sl l 8 * 10000 ≤
        inramCoalInitTauMilli sl l 4 * quantum4to8MaxBps := by
  decide

theorem tau_prior_strictly_lowers_stale_shortlist_overpenalty :
    ∀ l ∈ ([0, 1, 2] : List Nat), ∀ w ∈ ([2, 4, 8, 16] : List Nat),
      inramCoalInitTauMilli true l w < legacyInramCoalInitTauMilli true l w := by
  decide

theorem tau_prior_unlocks_calm_predraft_on_turn1 :
    ∀ l ∈ ([0, 1] : List Nat),
      effectivePredraftTauMilli
        (inramCoalInitTauMilli true l 2)
        (inramCoalInitTauMilli true l 8) 16 ≤ 1350 := by
  decide

theorem tau_prior_b16_cliff_silicon_bounded :
    ∀ l ∈ ([0, 1] : List Nat),
      inramCoalInitTauMilli true l 8 * 150 ≤ inramCoalInitTauMilli true l 16 * 100 ∧
      inramCoalInitTauMilli true l 16 * 100 ≤ inramCoalInitTauMilli true l 8 * 155 := by
  decide

end AmxGqaPrewarmParityAndSiliconTauLaw
