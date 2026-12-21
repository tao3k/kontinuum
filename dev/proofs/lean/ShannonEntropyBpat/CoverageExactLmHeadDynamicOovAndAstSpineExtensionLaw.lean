/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Coverage-Exact Target LM-Head, Extended 131K Drafter FR-Spec with Dynamic
  Mid-Turn OOV Tail-Pinning, Streaming-AST Spine-Tip Tail-Extension, and
  Fresh-Turn KV-Regime Calibration Hygiene Laws (`Std.Decoding` SSOT).

  Pure constructive Lean 4 kernel proofs.
-/

namespace ShannonEntropyBpat.CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw

-- ============================================================================
-- Section 1: Coverage-Exact Target LM-Head & 131K Drafter FR-Spec Capacity
-- ============================================================================

/-- Target LM-head shortlist is allowed ONLY when:
    1. `certRank < 2` (calm `BoundedKl` / `ArgmaxInvariant`; NEVER `ZeroUlpExact`),
    2. `!hardEsc` and `!tempPos` (greedy non-escape),
    3. valid buffer and `16384 <= slLen < vocabSize`, `vocabSize > 65536`, AND
    4. EITHER mathematically `certifiedZeroUlp = true` OR the high-coverage
       bilingual floor `slLen * 3 >= vocabSize` holds (e.g. `>= 98304` on `262144`
       vocab, strictly forbidding lossy `32K` truncation that drops `18.3%` of
       English technical tokens while keeping target LM-head bandwidth bounded). -/
def targetLmheadShortlistCoverageAdmissible
    (certRank : Nat) (hardEsc tempPos slBufValid certifiedZeroUlp : Bool)
    (slLen vocabSize : Nat) : Bool :=
  (certifiedZeroUlp || (slLen * 3 >= vocabSize)) &&
  (certRank < 2) &&
  (!hardEsc) &&
  (!tempPos) &&
  slBufValid &&
  (vocabSize > 65536) &&
  (slLen >= 16384) &&
  (slLen < vocabSize)

/-- 64-aligned RAM-budget-derived drafter `FR-Spec` capacity with extended
    `131072` ceiling (`0-ULP` safe on drafter because target verifies full vocab).
    For hidden dimension `H >= 64`, each 64-row tile pair occupies
    `(H / 64) * 1152 * 2` bytes in `Q4_0_GPU` layout. -/
def frspecAdaptiveKV2
    (vocabSize reqK ramLimMb baseMb hiddenDim : Nat) : Nat :=
  let clampedReq := Nat.min 131072 (Nat.max 256 ((reqK / 64) * 64))
  let rawCap := Nat.min vocabSize clampedReq
  let alignedCap := (rawCap / 64) * 64
  if hiddenDim < 64 || ramLimMb <= baseMb then
    Nat.min alignedCap 256
  else
    let availBytes := (ramLimMb - baseMb) * 1048576
    let rowPairBytes := (hiddenDim / 64) * 1152 * 2
    if rowPairBytes == 0 then
      alignedCap
    else
      let fitK := (availBytes / rowPairBytes) * 64
      let eff := Nat.min alignedCap (Nat.min 131072 fitK)
      if eff >= 256 then eff else Nat.min alignedCap 256

theorem target_lmhead_low_coverage_shortlist_always_forbidden
    (certRank : Nat) (hardEsc tempPos slBufValid : Bool)
    (slLen vocabSize : Nat) (hLow : slLen * 3 < vocabSize) :
    targetLmheadShortlistCoverageAdmissible certRank hardEsc tempPos slBufValid false slLen vocabSize = false := by
  unfold targetLmheadShortlistCoverageAdmissible
  have hge : ¬ (slLen * 3 >= vocabSize) := by omega
  simp [hge]

theorem target_lmhead_98k_on_262k_admitted_under_bkl :
    targetLmheadShortlistCoverageAdmissible 0 false false true false 98304 262144 = true ∧
    targetLmheadShortlistCoverageAdmissible 0 false false true false 32768 262144 = false := by
  simp [targetLmheadShortlistCoverageAdmissible]

theorem target_lmhead_zero_ulp_rank_always_forbidden
    (hardEsc tempPos slBufValid cert0 : Bool) (slLen vocabSize : Nat)
    (hRank : certRank >= 2) :
    targetLmheadShortlistCoverageAdmissible certRank hardEsc tempPos slBufValid cert0 slLen vocabSize = false := by
  unfold targetLmheadShortlistCoverageAdmissible
  have hlt : ¬ (certRank < 2) := by omega
  simp [hlt]

theorem target_lmhead_hard_escape_always_forbidden
    (certRank : Nat) (tempPos slBufValid cert0 : Bool) (slLen vocabSize : Nat) :
    targetLmheadShortlistCoverageAdmissible certRank true tempPos slBufValid cert0 slLen vocabSize = false := by
  simp [targetLmheadShortlistCoverageAdmissible]

theorem frspec_adaptive_k_v2_le_vocab_and_cap
    (vocabSize reqK ramLimMb baseMb hiddenDim : Nat) :
    frspecAdaptiveKV2 vocabSize reqK ramLimMb baseMb hiddenDim <= vocabSize ∧
    frspecAdaptiveKV2 vocabSize reqK ramLimMb baseMb hiddenDim <= 131072 := by
  unfold frspecAdaptiveKV2
  dsimp only
  have h1 : (Nat.min vocabSize (Nat.min 131072 (Nat.max 256 (reqK / 64 * 64))) / 64) * 64
            <= Nat.min vocabSize (Nat.min 131072 (Nat.max 256 (reqK / 64 * 64))) := by omega
  have hV : (Nat.min vocabSize (Nat.min 131072 (Nat.max 256 (reqK / 64 * 64))) / 64) * 64 <= vocabSize :=
    Nat.le_trans h1 (Nat.min_le_left _ _)
  have hC : (Nat.min vocabSize (Nat.min 131072 (Nat.max 256 (reqK / 64 * 64))) / 64) * 64 <= 131072 :=
    Nat.le_trans h1 (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _))
  split
  · exact ⟨Nat.le_trans (Nat.min_le_left _ _) hV, Nat.le_trans (Nat.min_le_left _ _) hC⟩
  · split
    · exact ⟨hV, hC⟩
    · split
      · exact ⟨Nat.le_trans (Nat.min_le_left _ _) hV, Nat.le_trans (Nat.min_le_left _ _) hC⟩
      · exact ⟨Nat.le_trans (Nat.min_le_left _ _) hV, Nat.le_trans (Nat.min_le_left _ _) hC⟩

theorem frspec_adaptive_k_v2_ram_bounded
    (vocabSize reqK ramLimMb baseMb hiddenDim : Nat)
    (hH : hiddenDim >= 64) (hRam : ramLimMb > baseMb)
    (hFit : ((ramLimMb - baseMb) * 1048576 / ((hiddenDim / 64) * 1152 * 2)) * 64 >= 256) :
    frspecAdaptiveKV2 vocabSize reqK ramLimMb baseMb hiddenDim <=
      ((ramLimMb - baseMb) * 1048576 / ((hiddenDim / 64) * 1152 * 2)) * 64 := by
  unfold frspecAdaptiveKV2
  dsimp only
  have hNotSmall : (hiddenDim < 64 || ramLimMb <= baseMb) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not]
    omega
  have hRpPos : (hiddenDim / 64) * 1152 * 2 > 0 := by
    have : hiddenDim / 64 >= 1 := by omega
    omega
  have hRpNe : ((hiddenDim / 64) * 1152 * 2 == 0) = false := by
    simp only [beq_eq_false_iff_ne]
    omega
  simp only [hNotSmall, hRpNe, Bool.false_eq_true, ↓reduceIte]
  split
  · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
  · exact Nat.le_trans (Nat.min_le_right _ _) hFit

theorem frspec_adaptive_k_v2_multiple_of_64
    (vocabSize reqK ramLimMb baseMb hiddenDim : Nat)
    (_hV : vocabSize >= 256) :
    frspecAdaptiveKV2 vocabSize reqK ramLimMb baseMb hiddenDim % 64 = 0 := by
  have min_mod : ∀ a b, a % 64 = 0 → b % 64 = 0 → Nat.min a b % 64 = 0 := by
    intro a b ha hb
    unfold Nat.min
    rw [Nat.min_def]
    split <;> assumption
  unfold frspecAdaptiveKV2
  dsimp only
  have hAl : ((Nat.min vocabSize (Nat.min 131072 (Nat.max 256 (reqK / 64 * 64))) / 64) * 64) % 64 = 0 := by
    omega
  have h256 : (256 : Nat) % 64 = 0 := by decide
  have h131 : (131072 : Nat) % 64 = 0 := by decide
  have hFit : (((ramLimMb - baseMb) * 1048576 / ((hiddenDim / 64) * 1152 * 2)) * 64) % 64 = 0 := by
    omega
  split
  · exact min_mod _ _ hAl h256
  · split
    · exact hAl
    · split
      · exact min_mod _ _ hAl (min_mod _ _ h131 hFit)
      · exact min_mod _ _ hAl h256

-- ============================================================================
-- Section 2: Rate-Limited Online Mid-Turn OOV Tail-Pinning Law
-- ============================================================================

/-- Mid-turn OOV tail repack is allowed strictly when `hasPackedFr = true`,
    a tail-only tile-sliced repack kernel is active (`tailSliceSupported = true`),
    no live GPU prefetch is in flight (`prefetchActive = false`), no cooldown is
    active (`cooldownRem = 0`), and either `pendingCount >= 8` (burst OOV) OR
    `(pendingCount >= 2 ∧ wavesSinceRepack >= 8)` (rate-limited amortization).
    NEVER discards a live GPU prefetch or triggers full-shortlist mid-turn repacks! -/
def oovTailRepackAdmissible
    (hasPackedFr tailSliceSupported prefetchActive : Bool)
    (cooldownRem pendingCount wavesSinceRepack : Nat) : Bool :=
  hasPackedFr &&
  tailSliceSupported &&
  (!prefetchActive) &&
  (cooldownRem == 0) &&
  (pendingCount >= 8 || (pendingCount >= 2 && wavesSinceRepack >= 8))

/-- Immutable bilingual core prefix boundary: preserves at least `7/8` of `kFr`
    as immutable universal core `[0 .. kHead)` while reserving `[kHead .. kFr)`
    for dynamic prompt + mid-turn OOV tail-pinning (`<= 2048` slots). -/
def frspecDynamicHeadSize (kFr : Nat) : Nat :=
  let maxPin := Nat.min 2048 (kFr / 8)
  if kFr >= 256 then kFr - maxPin else kFr

theorem oov_repack_blocked_when_unpacked_no_slice_prefetch_or_cooldown
    (pendingCount wavesSinceRepack : Nat) :
    oovTailRepackAdmissible false true false 0 pendingCount wavesSinceRepack = false ∧
    oovTailRepackAdmissible true false false 0 pendingCount wavesSinceRepack = false ∧
    oovTailRepackAdmissible true true true 0 pendingCount wavesSinceRepack = false ∧
    ∀ cd, cd > 0 → oovTailRepackAdmissible true true false cd pendingCount wavesSinceRepack = false := by
  refine ⟨by simp [oovTailRepackAdmissible],
          by simp [oovTailRepackAdmissible],
          by simp [oovTailRepackAdmissible], ?_⟩
  intro cd hcd
  unfold oovTailRepackAdmissible
  have hne : (cd == 0) = false := by simp only [beq_eq_false_iff_ne]; omega
  simp [hne]

theorem oov_repack_never_thrashes_single_token
    (hasPackedFr tailSlice prefetchAct : Bool) (cooldownRem wavesSinceRepack : Nat) :
    oovTailRepackAdmissible hasPackedFr tailSlice prefetchAct cooldownRem 1 wavesSinceRepack = false ∧
    oovTailRepackAdmissible hasPackedFr tailSlice prefetchAct cooldownRem 0 wavesSinceRepack = false := by
  simp [oovTailRepackAdmissible]

theorem oov_repack_rate_limited_below_burst
    (pendingCount wavesSinceRepack : Nat)
    (hSmall : pendingCount < 8) (hRecent : wavesSinceRepack < 8) :
    oovTailRepackAdmissible true true false 0 pendingCount wavesSinceRepack = false := by
  unfold oovTailRepackAdmissible
  have h1 : ¬ (pendingCount >= 8) := by omega
  have h2 : ¬ (wavesSinceRepack >= 8) := by omega
  simp [h1, h2]

theorem oov_repack_admits_amortized_or_burst :
    oovTailRepackAdmissible true true false 0 2 8 = true ∧
    oovTailRepackAdmissible true true false 0 8 0 = true := by
  simp [oovTailRepackAdmissible]

theorem frspec_dynamic_head_preserves_seven_eighths (kFr : Nat) :
    frspecDynamicHeadSize kFr <= kFr ∧
    (kFr >= 256 → 8 * frspecDynamicHeadSize kFr >= 7 * kFr) := by
  unfold frspecDynamicHeadSize
  dsimp only
  have hle : Nat.min 2048 (kFr / 8) <= kFr / 8 := Nat.min_le_right _ _
  split <;> omega

-- ============================================================================
-- Section 3: Streaming-AST / Suffix Spine-Tip Tail-Extension Law
-- ============================================================================

/-- Spine-tip tail extension appends zero-GPU AST/suffix tokens directly onto
    the tip of DFlash's primary spine (`dn -> dn + ext`), strictly requiring:
    1. Non-collapsed base spine (`dn >= 4`) and spare capacity (`dn < dfCap`),
    2. Valid spine tip (`1 <= tipIdx < dn`),
    3. Meaningful continuation (`extLen >= 2`),
    4. High-confidence source (`inCode = true` OR `matchLen >= 4`),
    5. Bounded verification latency ratio (`tauExtMilli * 1000 <= tauBaseMilli * 1250`). -/
def spineTipExtensionAdmissible
    (dn dfCap tipIdx extLen matchLen tauBaseMilli tauExtMilli : Nat)
    (inCode : Bool) : Bool :=
  (dn >= 4) &&
  (dn < dfCap) &&
  (tipIdx >= 1) &&
  (tipIdx < dn) &&
  (extLen >= 2) &&
  (inCode || matchLen >= 4) &&
  (tauBaseMilli >= 1000) &&
  (tauExtMilli * 1000 <= tauBaseMilli * 1250)

/-- Final verify node count after bounded spine-tip extension:
    never shrinks `dn` and never exceeds `dfCap`. -/
def spineTipExtendedNodes (dn extLen dfCap : Nat) : Nat :=
  if dn >= dfCap then dfCap else Nat.min dfCap (dn + extLen)

/-- Parent index assigned to the `i`-th appended tail node (`0 <= i < added`):
    `i = 0` links directly to `tipIdx < dn`; `i > 0` links to `dn + i - 1`. -/
def spineTipParentIndex (dn tipIdx i : Nat) : Nat :=
  if i == 0 then tipIdx else dn + i - 1

theorem spine_tip_extension_rejects_collapsed_or_full
    (dfCap tipIdx extLen matchLen tauBase tauExt : Nat) (inCode : Bool) :
    (∀ dn, dn < 4 → spineTipExtensionAdmissible dn dfCap tipIdx extLen matchLen tauBase tauExt inCode = false) ∧
    (∀ dn, dn >= dfCap → spineTipExtensionAdmissible dn dfCap tipIdx extLen matchLen tauBase tauExt inCode = false) := by
  constructor
  · intro dn hlt
    unfold spineTipExtensionAdmissible
    have : ¬ (dn >= 4) := by omega
    simp [this]
  · intro dn hge
    unfold spineTipExtensionAdmissible
    have : ¬ (dn < dfCap) := by omega
    simp [this]

theorem spine_tip_extension_rejects_excessive_tau_ratio
    (dn dfCap tipIdx extLen matchLen tauBase tauExt : Nat) (inCode : Bool)
    (hTooSlow : tauExt * 1000 > tauBase * 1250) :
    spineTipExtensionAdmissible dn dfCap tipIdx extLen matchLen tauBase tauExt inCode = false := by
  unfold spineTipExtensionAdmissible
  have : ¬ (tauExt * 1000 <= tauBase * 1250) := by omega
  simp [this]

theorem spine_tip_extended_nodes_bounded
    (dn extLen dfCap : Nat) (hLe : dn <= dfCap) :
    dn <= spineTipExtendedNodes dn extLen dfCap ∧
    spineTipExtendedNodes dn extLen dfCap <= dfCap := by
  unfold spineTipExtendedNodes
  split
  · omega
  · simp only [Nat.min_def]
    split <;> omega

theorem spine_tip_parent_strictly_acyclic
    (dn tipIdx i : Nat) (hTip : tipIdx < dn) :
    spineTipParentIndex dn tipIdx i < dn + i := by
  unfold spineTipParentIndex
  split <;> omega

-- ============================================================================
-- Section 4: Fresh-Turn Calibration Reset & KV-Regime Tau Damping Law
-- ============================================================================

/-- Fresh turn without KV prefix reuse (`savedToks = 0 ∧ oldPos > 0`) requires
    resetting turn-local DFlash acceptance/calibration state so a prior long-turn
    collapse cannot pollute a fresh short turn. -/
def freshTurnCalibrationResetRequired (savedToks oldPos : Nat) : Bool :=
  (savedToks == 0) && (oldPos > 0)

/-- Sharp KV-length contraction (`oldPos >= 512 ∧ oldPos >= 4 * max(1, newPos)`)
    indicates transition from a long-context attention regime to a short-context
    regime where prior attention-inflated `tau` should be damped toward the regime prior. -/
def kvRegimeContractionDetected (oldPos newPos : Nat) : Bool :=
  (oldPos >= 512) && (oldPos >= 4 * Nat.max 1 newPos)

/-- Damped `tau` in milli-units: on sharp KV contraction, moves halfway toward
    `priorMilli`, clamped below at `1000` (`1.000x` physical lower bound). -/
def kvRegimeTauDampMilli (curMilli priorMilli oldPos newPos : Nat) : Nat :=
  let base := if kvRegimeContractionDetected oldPos newPos then
                (curMilli + priorMilli) / 2
              else
                curMilli
  Nat.max 1000 base

theorem fresh_turn_reset_iff_zero_saved_and_prior_pos (savedToks oldPos : Nat) :
    freshTurnCalibrationResetRequired savedToks oldPos = true ↔
    (savedToks = 0 ∧ oldPos > 0) := by
  unfold freshTurnCalibrationResetRequired
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq]

theorem kv_regime_tau_damp_floor_and_between
    (curMilli priorMilli oldPos newPos : Nat)
    (hCur : curMilli >= 1000) (hPri : priorMilli >= 1000) :
    kvRegimeTauDampMilli curMilli priorMilli oldPos newPos >= 1000 ∧
    kvRegimeTauDampMilli curMilli priorMilli oldPos newPos <= Nat.max curMilli priorMilli := by
  unfold kvRegimeTauDampMilli
  dsimp only
  split <;> simp only [Nat.max_def] <;> split <;> try split <;> omega

theorem kv_regime_tau_damp_preserves_width_monotonicity
    (c1 c2 p1 p2 oldPos newPos : Nat)
    (hC : c1 <= c2) (hP : p1 <= p2) :
    kvRegimeTauDampMilli c1 p1 oldPos newPos <=
    kvRegimeTauDampMilli c2 p2 oldPos newPos := by
  unfold kvRegimeTauDampMilli
  dsimp only
  split <;> simp only [Nat.max_def] <;> split <;> try split <;> omega

theorem kv_regime_tau_damp_identity_when_no_contraction
    (curMilli priorMilli oldPos newPos : Nat)
    (hCur : curMilli >= 1000)
    (hNo : kvRegimeContractionDetected oldPos newPos = false) :
    kvRegimeTauDampMilli curMilli priorMilli oldPos newPos = curMilli := by
  unfold kvRegimeTauDampMilli
  simp [hNo, Nat.max_def]
  omega

-- ============================================================================
-- Section 5: 16-Register Split-K TopK Full-131K Coverage Law
-- ============================================================================

/-- Split-K TopK stage-1 threadgroup count `S = clamp(cdiv(kFr, 2048), 1, 32)`. -/
def topkSplitKCount (kFr : Nat) : Nat :=
  Nat.max 1 (Nat.min 32 ((Nat.max 1 kFr + 2047) / 2048))

/-- Per-split chunk length `cdiv(kFr, S)`. -/
def topkSplitKChunkLen (kFr : Nat) : Nat :=
  let s := topkSplitKCount kFr
  (kFr + s - 1) / s

/-- With `256` threads/threadgroup and `16` register slots (`rv0..rv15`),
    each threadgroup covers `16 * 256 = 4096` logits, guaranteeing ZERO
    unscanned logit holes for EVERY `kFr <= 131072` (fixing the `8`-reg
    `65536` truncation bug at `kFr = 98304` and `131072`). -/
theorem topk_splitk_16reg_covers_all_chunks_up_to_131k
    (kFr : Nat) (hLe : kFr <= 131072) :
    topkSplitKChunkLen kFr <= 16 * 256 := by
  unfold topkSplitKChunkLen topkSplitKCount
  dsimp only
  have hDiv : ∀ (a s : Nat), s > 0 → a <= 4096 * s → a / s <= 4096 := by
    intro a s hs hle
    exact Nat.div_le_of_le_mul (by omega)
  by_cases h0 : kFr = 0
  · subst h0; decide
  · have hMax : Nat.max 1 kFr = kFr := by unfold Nat.max; rw [Nat.max_def]; split <;> omega
    rw [hMax]
    by_cases hBig : (kFr + 2047) / 2048 >= 32
    · have hS : Nat.max 1 (Nat.min 32 ((kFr + 2047) / 2048)) = 32 := by
        unfold Nat.max Nat.min
        simp only [Nat.max_def, Nat.min_def]
        split <;> try split <;> omega
      rw [hS]; omega
    · have hS : Nat.max 1 (Nat.min 32 ((kFr + 2047) / 2048)) = (kFr + 2047) / 2048 := by
        unfold Nat.max Nat.min
        simp only [Nat.max_def, Nat.min_def]
        split <;> try split <;> omega
      rw [hS]
      have hsPos : (kFr + 2047) / 2048 > 0 := by omega
      have hMul : kFr + (kFr + 2047) / 2048 - 1 <= 4096 * ((kFr + 2047) / 2048) := by omega
      exact hDiv _ _ hsPos hMul

-- ============================================================================
-- Section 6: Zero-ULP Bitplane LM-Head Pruner Tightness & UMA Memory-Wall Law
-- ============================================================================

/-- Admission law for exact `0-ULP` coarse-to-fine bitplane LM-Head pruners:
    1. Residual tightness: `residualRatioBps > 0 ∧ residualRatioBps <= 2200`
       (empirically refutes naive L2 Cauchy-Schwarz `10000 bps` which yields 100%
       survivors on high-dimensional embeddings, and loose 2-bit `3400 bps` which
       overflows at low cosine, while admitting 3-bit MSB `~1650 bps`).
    2. Strict UMA swap-wall protection: `workingSetMib + extraPlaneMib <= safeRamBudgetMib`
       so enabling extra bitplane weights NEVER pushes a constrained UMA host over
       its swap cliff to chase a small LM-Head bandwidth saving. -/
def exactBitplanePrunerUmaAdmissible
    (residualRatioBps extraPlaneMib workingSetMib safeRamBudgetMib : Nat)
    (zeroUlpExact : Bool) : Bool :=
  zeroUlpExact &&
  (residualRatioBps > 0) &&
  (residualRatioBps <= 2200) &&
  (workingSetMib + extraPlaneMib <= safeRamBudgetMib)

theorem exact_pruner_rejects_loose_cauchy_schwarz_and_2bit
    (extraPlaneMib workingSetMib safeRamBudgetMib : Nat) (zeroUlpExact : Bool) :
    exactBitplanePrunerUmaAdmissible 10000 extraPlaneMib workingSetMib safeRamBudgetMib zeroUlpExact = false ∧
    exactBitplanePrunerUmaAdmissible 3400 extraPlaneMib workingSetMib safeRamBudgetMib zeroUlpExact = false := by
  unfold exactBitplanePrunerUmaAdmissible
  constructor <;> simp

theorem exact_pruner_rejects_uma_swap_cliff
    (residualRatioBps extraPlaneMib workingSetMib safeRamBudgetMib : Nat) (zeroUlpExact : Bool)
    (hOver : workingSetMib + extraPlaneMib > safeRamBudgetMib) :
    exactBitplanePrunerUmaAdmissible residualRatioBps extraPlaneMib workingSetMib safeRamBudgetMib zeroUlpExact = false := by
  unfold exactBitplanePrunerUmaAdmissible
  have : ¬ (workingSetMib + extraPlaneMib <= safeRamBudgetMib) := by omega
  simp [this]

theorem exact_pruner_admits_tight_3bit_with_uma_headroom
    (residualRatioBps extraPlaneMib workingSetMib safeRamBudgetMib : Nat)
    (hPos : residualRatioBps > 0)
    (hTight : residualRatioBps <= 2200)
    (hFits : workingSetMib + extraPlaneMib <= safeRamBudgetMib) :
    exactBitplanePrunerUmaAdmissible residualRatioBps extraPlaneMib workingSetMib safeRamBudgetMib true = true := by
  unfold exactBitplanePrunerUmaAdmissible
  simp [hPos, hTight, hFits]

end ShannonEntropyBpat.CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw
