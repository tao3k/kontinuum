/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Roofline Occupancy Specification:
    1. 4-Warp (128t) BM=8 BK=64 Compact-SRAM Hot-MoE Indirect Kernels &
       Threadgroup-Cached Dual-Bucket Coalescer (`hotPkW4`, `coalTgCache`)
    2. Protected-Span Thought Exit & Asymmetric Root-Exact Margin Certification
       (`streamSpanExitThought`, `asymProtectedSpanNextCertState`)
    3. Scale-Invariant Near-RAM vs Deep Over-RAM Residency Budget &
       Proportional Split-Ind Miss Tolerance (`slabTieredOverRamCapClamp`,
       `slabTieredOverRamMmapReserve`, `splitIndProportionalMaxMisses`)

  Strictly pure Lean 4: constructive, zero holes, zero unsafe axioms.
-/

namespace ShannonEntropyBpat.HotMoeW4CoalescerAsymSpanAndNearRamSafety

-- ============================================================================
-- Section 1: 4-Warp BM=8 BK=64 Compact-SRAM Hot-MoE & Coalescer TG Cache
-- ============================================================================

def coalPkStride : Nat := 68
def appleTgSramBytes : Nat := 32768

/-- SRAM bytes for 4-warp `BM=8, BN=16, BK=64` Hot-MoE Gate+Up (`sA + sBg + sBu` in fp16). -/
def hotPkW4GuSramBytes : Nat :=
  (8 * coalPkStride + 16 * coalPkStride + 16 * coalPkStride) * 2

/-- SRAM bytes for 4-warp `BM=8, BN=32, BK=64` Hot-MoE Down (`sA + sB` in fp16). -/
def hotPkW4DnSramBytes : Nat :=
  (8 * coalPkStride + 32 * coalPkStride) * 2

/-- Legacy 8-warp `BM=16, BN=32, BK=64` Hot-MoE Gate+Up SRAM bytes. -/
def legacyHotPkGuSramBytes : Nat :=
  (16 * coalPkStride + 32 * coalPkStride + 32 * coalPkStride) * 2

/-- Admission guard for dedicated `BM=8` 4-warp Hot-MoE indirect kernels:
    every hot bucket has `2 <= cnt <= B <= 8`, eliminating `BM=16` SRAM and register bloat. -/
def hotPkW4BatchAdmissible (B H ffE : Nat) : Bool :=
  (3 <= B) && (B <= 8) && (H > 0) && (ffE > 0) && (H % 64 == 0) && (ffE % 64 == 0)

/-- Ceiling grid-X tile count covering all `N` output rows at tile width `bn`. -/
def ceilDiv (n d : Nat) : Nat :=
  if d == 0 then 0 else (n + d - 1) / d

/-- Coalescer threadgroup cache capacity bound (`B <= 16, K <= 8 => B * K <= 128`). -/
def coalTgCacheInBounds (B K : Nat) : Bool :=
  (1 <= B) && (B <= 16) && (1 <= K) && (K <= 8) && (B * K <= 128)

theorem hot_pk_w4_gu_sram_exact :
    hotPkW4GuSramBytes = 5440 := by
  decide

theorem hot_pk_w4_dn_sram_exact :
    hotPkW4DnSramBytes = 5440 := by
  decide

theorem hot_pk_w4_doubles_sram_occupancy_over_legacy :
    hotPkW4GuSramBytes * 2 = legacyHotPkGuSramBytes ∧
    appleTgSramBytes / hotPkW4GuSramBytes >= 6 ∧
    appleTgSramBytes / legacyHotPkGuSramBytes <= 3 := by
  decide

theorem hot_pk_w4_bm8_never_overflows_cnt
    (B H ffE cnt : Nat)
    (hadm : hotPkW4BatchAdmissible B H ffE = true)
    (hcnt : cnt <= B) :
    cnt <= 8 := by
  unfold hotPkW4BatchAdmissible at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  omega

theorem hot_pk_w4_grid_covers_all_rows
    (n bn row : Nat)
    (hbn : bn > 0)
    (hrow : row < n) :
    row < ceilDiv n bn * bn := by
  unfold ceilDiv
  have hne : (bn == 0) = false := by
    cases bn with
    | zero => omega
    | succ k => rfl
  rw [hne]
  simp only [Bool.false_eq_true, ↓reduceIte]
  have hdiv := Nat.div_add_mod (n + bn - 1) bn
  have hmod := Nat.mod_lt (n + bn - 1) hbn
  have hmul : bn * ((n + bn - 1) / bn) = ((n + bn - 1) / bn) * bn := Nat.mul_comm _ _
  omega

theorem coal_tg_cache_always_in_bounds
    (B K : Nat)
    (hb1 : 1 <= B) (hb2 : B <= 16)
    (hk1 : 1 <= K) (hk2 : K <= 8) :
    coalTgCacheInBounds B K = true ∧ B * K <= 128 := by
  have hprod : B * K <= 128 := by
    have h1 : B * K <= 16 * K := Nat.mul_le_mul_right K hb2
    have h2 : 16 * K <= 16 * 8 := Nat.mul_le_mul_left 16 hk2
    omega
  unfold coalTgCacheInBounds
  simp only [Bool.and_eq_true, decide_eq_true_eq]
  omega

-- ============================================================================
-- Section 2: Protected-Span Thought Exit & Asymmetric Margin Certification
-- ============================================================================

def certBoundedKl : Nat := 0
def certArgmax : Nat := 1
def certZeroUlp : Nat := 2

def hLoMbits : Nat := 1000
def hHiMbits : Nat := 3500
def hHystMbits : Nat := 250
def minMarginStrictMilli : Nat := 250
def minMarginAsymSpanMilli : Nat := 1000
def minCalmDwell : Nat := 2

structure SpanTrackerState where
  inThought : Bool
  inCodeFence : Bool
  deriving DecidableEq, Repr

def streamSpanExitThought (st : SpanTrackerState) : SpanTrackerState :=
  { inThought := false, inCodeFence := st.inCodeFence }

def streamSpanProtected (st : SpanTrackerState) (protectThink protectCode : Bool) : Bool :=
  (protectThink && st.inThought) || (protectCode && st.inCodeFence)

theorem stream_span_exit_thought_clears_thought_preserves_code
    (st : SpanTrackerState) :
    (streamSpanExitThought st).inThought = false ∧
    (streamSpanExitThought st).inCodeFence = st.inCodeFence := by
  simp [streamSpanExitThought]

theorem stream_span_exit_thought_exits_protection_outside_code
    (st : SpanTrackerState)
    (hcode : st.inCodeFence = false)
    (pt pc : Bool) :
    streamSpanProtected (streamSpanExitThought st) pt pc = false := by
  simp [streamSpanProtected, streamSpanExitThought, hcode]

def clampCert (r : Nat) : Nat := min certZeroUlp r

/-- Asymmetric Root-Exact protected-span transition (`inProtectedSpan = true`,
    `asymRootExact = true`):
    Row 0 + Attention + LM-Head are 100% 0-ULP exact (`65536/65536`).
      - Stale sensor, high entropy (`h > 3500`), or extreme near-tie (`margin < 250`):
        immediate 0-wave fail-closed snap to `max(floor, spanGuard)` (`ZeroUlpExact = 2`).
      - Moderate margin (`250 <= margin < 1000`) with fresh bounded entropy:
        tightens to `max(floor, ArgmaxInvariant = 1)`, preserving exact Row 0 + bounded `u_cap`
        without triggering the `+14 ms/wave` `ZeroUlp` cliff.
      - Wide margin (`margin >= 1000`): hysteresis + dwell down to `max(floor, ArgmaxInvariant)`.
    Returns `(nextGovRank, nextEffRank, nextDwell)`. -/
def asymProtectedSpanNextCertState
    (curGov floorRank spanGuard dwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat) : Nat × Nat × Nat :=
  let c := clampCert curGov
  let f := clampCert floorRank
  let g := clampCert spanGuard
  let sf := max f certArgmax
  if !fresh || hMbits > hHiMbits || marginMilli < minMarginStrictMilli then
    let snap := max f g
    (snap, snap, 0)
  else if marginMilli < minMarginAsymSpanMilli then
    (sf, sf, 0)
  else if hMbits > hLoMbits then
    if c < certArgmax then
      (certArgmax, sf, 0)
    else if c == certZeroUlp && hMbits + hHystMbits <= hHiMbits then
      if dwell >= minCalmDwell then (certArgmax, sf, 0)
      else (certZeroUlp, certZeroUlp, dwell + 1)
    else
      (max certArgmax c, max sf c, 0)
  else
    if c <= certArgmax then
      (certArgmax, sf, dwell + 1)
    else if hMbits + hHystMbits <= hLoMbits then
      if dwell >= minCalmDwell then
        let nxt := max certArgmax (c - 1)
        (nxt, max sf nxt, 0)
      else
        (c, max sf c, dwell + 1)
    else
      (c, max sf c, 0)

theorem asym_protected_span_never_violates_caller_floor
    (curGov floorRank spanGuard dwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat) :
    clampCert floorRank <= (asymProtectedSpanNextCertState curGov floorRank spanGuard dwell fresh hMbits marginMilli).2.1 := by
  unfold asymProtectedSpanNextCertState clampCert certArgmax certZeroUlp
  dsimp only
  repeat (first | (dsimp only; omega) | split)

theorem asym_protected_span_stale_or_tie_snaps_zero_ulp
    (curGov floorRank dwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat)
    (htrig : ((!fresh || decide (hMbits > hHiMbits) || decide (marginMilli < minMarginStrictMilli)) = true)) :
    (asymProtectedSpanNextCertState curGov floorRank certZeroUlp dwell fresh hMbits marginMilli).2.1 = certZeroUlp := by
  unfold asymProtectedSpanNextCertState
  dsimp only
  rw [htrig]
  simp only [↓reduceIte, clampCert, certZeroUlp]
  omega

theorem asym_protected_span_moderate_margin_stays_argmax_no_zero_ulp_cliff
    (curGov dwell hMbits marginMilli : Nat)
    (hlo : minMarginStrictMilli <= marginMilli)
    (hhi : marginMilli < minMarginAsymSpanMilli)
    (hent : hMbits <= hHiMbits) :
    asymProtectedSpanNextCertState curGov certBoundedKl certZeroUlp dwell true hMbits marginMilli =
      (certArgmax, certArgmax, 0) := by
  unfold asymProtectedSpanNextCertState
  dsimp only
  have h1 : (!true || decide (hMbits > hHiMbits) || decide (marginMilli < minMarginStrictMilli)) = false := by
    simp only [Bool.not_true, Bool.false_or, Bool.or_eq_false_iff, decide_eq_false_iff_not]
    omega
  rw [h1]
  simp only [Bool.false_eq_true, ↓reduceIte, hhi, clampCert, certBoundedKl, certArgmax, certZeroUlp]
  decide

theorem asym_protected_span_never_drops_below_argmax
    (curGov floorRank spanGuard dwell : Nat)
    (fresh : Bool) (hMbits marginMilli : Nat)
    (hguard : spanGuard >= certArgmax) :
    certArgmax <= (asymProtectedSpanNextCertState curGov floorRank spanGuard dwell fresh hMbits marginMilli).2.1 := by
  unfold asymProtectedSpanNextCertState clampCert certArgmax certZeroUlp at *
  dsimp only
  repeat (first | (dsimp only; omega) | split)

-- ============================================================================
-- Section 3: Tiered Near-RAM vs Deep Over-RAM Residency & Split-Ind Budget
-- ============================================================================

def nearRamMinPct : Nat := 55
def deepOverRamMinPct : Nat := 95

/-- Tiered Over-RAM mmap headroom reserve (MiB):
    - In-RAM (`<= 50%` RAM): `0`
    - Near-RAM (`50% < model < 95%` RAM): `nearResMib` (preserves OS cache without starving hot pool)
    - Deep Over-RAM (`>= 95%` RAM): `max(nearResMib, deepResMib)` (full swap-storm shield). -/
def slabTieredOverRamMmapReserve
    (totalModelBytes totalRamMib nearResMib deepResMib : Nat) : Nat :=
  if totalRamMib == 0 then 0
  else if totalModelBytes * 100 >= totalRamMib * 1048576 * deepOverRamMinPct then
    max nearResMib deepResMib
  else if totalModelBytes * 2 > totalRamMib * 1048576 then
    nearResMib
  else 0

/-- Tiered Over-RAM expert cap clamp:
    - `< 55%` RAM: untouched (`rawCap`)
    - `55% <= model < 95%` RAM (Near-RAM): bounded by `nearMaxCapPct` (`<= 75%`, strictly `<= rawCap`)
    - `>= 95%` RAM (Deep Over-RAM): bounded by `deepMaxCapPct` (`<= 50%`). -/
def slabTieredOverRamCapClamp
    (rawCap nExperts topK totalModelBytes totalRamMib
     minPct nearMaxCapPct deepMaxCapPct : Nat) : Nat :=
  if totalRamMib == 0 || nExperts == 0 then rawCap
  else if totalModelBytes * 100 >= totalRamMib * 1048576 * deepOverRamMinPct then
    min rawCap (max topK ((nExperts * deepMaxCapPct) / 100))
  else if totalModelBytes * 100 >= totalRamMib * 1048576 * minPct then
    min rawCap (max topK ((nExperts * nearMaxCapPct) / 100))
  else
    rawCap

/-- Layer-proportional Split-Ind miss tolerance preventing premature bailout to
    40-sync serial micro-waves while strictly bounding `<= m` layers. -/
def splitIndProportionalMaxMisses (m rawMm cfgMin : Nat) : Nat :=
  let prop := min 12 (max cfgMin (m / 4))
  min m (max rawMm prop)

theorem slab_tiered_mmap_reserve_monotone
    (b1 b2 ramMib nearRes deepRes : Nat)
    (hle : b1 <= b2) :
    slabTieredOverRamMmapReserve b1 ramMib nearRes deepRes <=
    slabTieredOverRamMmapReserve b2 ramMib nearRes deepRes := by
  unfold slabTieredOverRamMmapReserve deepOverRamMinPct
  by_cases hz : ramMib == 0
  · simp [hz]
  · simp only [hz, Bool.false_eq_true, ↓reduceIte]
    by_cases h1 : b1 * 100 >= ramMib * 1048576 * 95
    · have h2 : b2 * 100 >= ramMib * 1048576 * 95 := by omega
      simp [h1, h2]
    · by_cases h2 : b2 * 100 >= ramMib * 1048576 * 95
      · simp only [h1, h2, ↓reduceIte]
        by_cases h1m : b1 * 2 > ramMib * 1048576
        · simp only [h1m, ↓reduceIte]; omega
        · simp only [h1m, ↓reduceIte]; omega
      · simp only [h1, h2, ↓reduceIte]
        by_cases h1m : b1 * 2 > ramMib * 1048576
        · have h2m : b2 * 2 > ramMib * 1048576 := by omega
          simp [h1m, h2m]
        · simp only [h1m, ↓reduceIte]; omega

theorem slab_tiered_cap_clamp_never_exceeds_raw_cap
    (rawCap nExperts topK modelBytes ramMib minPct nearPct deepPct : Nat) :
    slabTieredOverRamCapClamp rawCap nExperts topK modelBytes ramMib minPct nearPct deepPct <= rawCap := by
  unfold slabTieredOverRamCapClamp
  split
  · omega
  · split
    · exact Nat.min_le_left _ _
    · split
      · exact Nat.min_le_left _ _
      · omega

theorem slab_tiered_cap_clamp_deep_overram_strict_safety
    (rawCap nExperts topK modelBytes ramMib minPct nearPct deepPct : Nat)
    (hram : ramMib > 0) (he : nExperts > 0)
    (hdeep : modelBytes * 100 >= ramMib * 1048576 * deepOverRamMinPct) :
    slabTieredOverRamCapClamp rawCap nExperts topK modelBytes ramMib minPct nearPct deepPct =
      min rawCap (max topK ((nExperts * deepPct) / 100)) := by
  unfold slabTieredOverRamCapClamp
  have hz : (ramMib == 0 || nExperts == 0) = false := by
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne]
    omega
  rw [hz]
  simp only [Bool.false_eq_true, ↓reduceIte, hdeep]

theorem slab_tiered_cap_clamp_near_ram_unlocks_higher_cap_than_deep
    (rawCap nExperts topK modelBytes ramMib : Nat)
    (hram : ramMib > 0) (he : nExperts > 0)
    (hnear1 : modelBytes * 100 >= ramMib * 1048576 * nearRamMinPct)
    (hnear2 : modelBytes * 100 < ramMib * 1048576 * deepOverRamMinPct)
    (hdeepPct : 50 <= 72) :
    min rawCap (max topK ((nExperts * 50) / 100)) <=
    slabTieredOverRamCapClamp rawCap nExperts topK modelBytes ramMib nearRamMinPct 72 50 := by
  unfold slabTieredOverRamCapClamp
  have hz : (ramMib == 0 || nExperts == 0) = false := by
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne]
    omega
  have hnd : ¬ (modelBytes * 100 >= ramMib * 1048576 * deepOverRamMinPct) := by omega
  rw [hz]
  simp only [Bool.false_eq_true, ↓reduceIte, hnd, hnear1]
  have hdiv : (nExperts * 50) / 100 <= (nExperts * 72) / 100 :=
    Nat.div_le_div_right (Nat.mul_le_mul_left nExperts hdeepPct)
  omega

theorem split_ind_proportional_misses_bounded
    (m rawMm cfgMin : Nat) :
    splitIndProportionalMaxMisses m rawMm cfgMin <= m := by
  unfold splitIndProportionalMaxMisses
  exact Nat.min_le_left _ _

theorem split_ind_proportional_misses_40L_exact :
    splitIndProportionalMaxMisses 40 4 6 = 10 := by
  decide

end ShannonEntropyBpat.HotMoeW4CoalescerAsymSpanAndNearRamSafety
