-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 2/3 of `DFlashDynamicalStabilityAndAtomicitySafety`:
--   - `ADS-DF-4b` & `ADS-SPEC-1..2`: Tap Freshness, Healthy Non-Interference & Sustained Periodic Span
--   - `DF-6..8`: Vocab-Ratio Roofline, Multi-Dtype `Q4_0_GPU` MMA Packing & Live-Governor Binding
--   - `DF-9..11`: Target Tap Alignment, Byte-Complete Ranked `FR-Spec` & Multi-Row Prefill Grounding

import Wavefront.DFlashDynamicalStability.CoreStabilityRebaseAndBreakerAtomicity

namespace Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety

/-- `ADS-DF-4b`: Tap Freshness Guard (`[EMP-REF-1]`):
    Reading a shared 1-CB residual tap buffer is admissible ONLY when the GPU tap hook
    actually wrote a new slice on the current wave (`tapWriteEpoch > lastSampledEpoch`).
    Reading a stale unchanged tap buffer produces a counterfeit `d_obs = 0`! -/
def tapSampleFresh (tapWriteEpoch lastSampledEpoch : Nat) : Bool :=
  tapWriteEpoch > lastSampledEpoch

/-- `ADS-SPEC-1`: Healthy Non-Periodic Non-Interference (`[EMP-REF-1]`):
    A wave whose rolling token window is non-periodic (`periodicSurface = false`) and
    lexically diverse (`uniqueWindowTokens >= minUniqueForHealthy`) MUST NOT be classified
    as a limit cycle or consume `escapesUsed` solely from a 1-step residual closeness. -/
def stabilityLoopEvidenceSound
    (periodicSurface tapFresh infoExhausted : Bool)
    (tapDist maxTapRecDist uniqueWindowTokens minUniqueForHealthy : Nat) : Bool :=
  periodicSurface ||
  (tapFresh && (tapDist ≤ maxTapRecDist) && infoExhausted &&
   (uniqueWindowTokens < minUniqueForHealthy))

theorem ads_df4b_stale_tap_never_triggers_recurrence
    (epoch tapDist maxDist uniq minUniq : Nat)
    (infoExh : Bool) :
    tapSampleFresh epoch epoch = false ∧
    stabilityLoopEvidenceSound false (tapSampleFresh epoch epoch) infoExh tapDist maxDist uniq minUniq = false := by
  simp [tapSampleFresh, stabilityLoopEvidenceSound]

theorem ads_spec1_healthy_diverse_code_never_false_stopped
    (tapFresh infoExh : Bool)
    (tapDist maxDist uniq minUniq : Nat)
    (hDiverse : uniq ≥ minUniq) :
    stabilityLoopEvidenceSound false tapFresh infoExh tapDist maxDist uniq minUniq = false := by
  unfold stabilityLoopEvidenceSound
  have hNotLt : ¬ (uniq < minUniq) := Nat.not_lt.mpr hDiverse
  simp [hNotLt]

/-- `DF-6`: Vocab-Ratio Roofline Selection Law (`[EMP-REF-2]`):
    When `hasFrspecBlk = true` and `vocabSize > 2 * kFr` (e.g. Gemma-4 `262144 > 32768`,
    a 16x LM-head weight ratio), DFlash MUST select coalesced `FR-Spec` (`p-frspec-blk`)
    instead of full-vocab `mg_lmhead_amx` so draft latency stays inside `AR-7` budget. -/
def dflashPreferFrspecOverFullAmx
    (vocabSize kFr : Nat) (hasFrspecBlk : Bool) : Bool :=
  hasFrspecBlk && (vocabSize > 2 * kFr)

theorem df6_large_vocab_selects_frspec
    (vocabSize kFr : Nat)
    (hLarge : vocabSize > 2 * kFr) :
    dflashPreferFrspecOverFullAmx vocabSize kFr true = true := by
  unfold dflashPreferFrspecOverFullAmx
  simp [hLarge]

/-- `[RED-NEG-DF-ADS-4b]`: Reading a stale unchanged tap (`tapWriteEpoch = 5, lastSampledEpoch = 5`)
    with `tapDist = 0` MUST NOT fire false recurrence. -/
theorem red_neg_df_ads4b_stale_tap_false_stop_refuted :
    tapSampleFresh 5 5 = false ∧
    stabilityLoopEvidenceSound false (tapSampleFresh 5 5) true 0 6 4 6 = false := by
  decide

/-- `[RED-NEG-SPEC-1]`: Healthy C bitfield struct generation (`periodicSurface = false`,
    `uniqueWindowTokens = 11 >= 6`) MUST NEVER trigger false rollback/stop even if `tapDist = 0`. -/
theorem red_neg_spec1_healthy_c_struct_false_stop_refuted :
    stabilityLoopEvidenceSound false true true 0 6 11 6 = false := by
  decide

/-- `[RED-NEG-DF-6]`: On Gemma-4 (`vocabSize = 262144, kFr = 16384`), full-vocab AMX sweeps 16x
    more bytes (`~140 ms`); `DF-6` strictly selects coalesced `FR-Spec` (`true`). -/
theorem red_neg_df6_gemma4_full_amx_hijack_refuted :
    dflashPreferFrspecOverFullAmx 262144 16384 true = true ∧
    dflashPreferFrspecOverFullAmx 16384 16384 true = false := by
  decide

/-- `ADS-SPEC-2`: Minimum Sustained Periodic Span Law (`[EMP-REF-5]`):
    A periodic suffix detector MUST require `period * effRepeats >= minSpanTokens`
    (with `effRepeats = max minRepeats (ceil(minSpanTokens / period))`), so doubled
    tokens (`p = 1, reps = 2`, e.g. C struct alignment spaces `"  "`, `"0x00"`, `"\n\n"`, `"**"`)
    NEVER false-trigger `detect-periodic-token-tail?`. -/
def periodicSpanAdmissible (period actualRepeats minRepeats minSpanTokens : Nat) : Bool :=
  (period > 0) &&
  (actualRepeats >= minRepeats) &&
  (period * actualRepeats >= minSpanTokens)

theorem ads_spec2_doubled_token_never_triggers_loop
    (minSpan : Nat) (hSpan : minSpan >= 8) :
    periodicSpanAdmissible 1 2 2 minSpan = false ∧
    periodicSpanAdmissible 1 6 2 minSpan = false := by
  unfold periodicSpanAdmissible
  have h1 : ¬ (1 * 2 >= minSpan) := by omega
  have h2 : ¬ (1 * 6 >= minSpan) := by omega
  simp [h1, h2]

/-- `[RED-NEG-SPEC-2]`: C bitfield struct alignment spaces (`p = 1, reps = 2..6`) are strictly
    refuted under `minSpan = 12`, while real 4-token limit cycle (`p = 4, reps = 3`, Probe 2A)
    is caught immediately (`4 * 3 = 12 >= 12`). -/
theorem red_neg_spec2_c_alignment_spaces_refuted :
    periodicSpanAdmissible 1 2 2 12 = false ∧
    periodicSpanAdmissible 1 6 2 12 = false ∧
    periodicSpanAdmissible 4 3 3 12 = true := by
  decide

/-- `DF-7`: Multi-Dtype `FR-Spec -> Q4_0_GPU` MMA Packing & Exact Softcap Preservation (`[EMP-REF-2]`):
    Admits `Q4_0 (2)` AND `Q6_K (14)` LM-heads into K-major `Q4_0_GPU` MMA tiles
    regardless of `lmSoftcap` (`softcap` is applied losslessly inside `mg_dflash_block_topk_entropy_b`),
    cutting Gemma-4 `B_d=16` LM-head draft time from `~90-140 ms` to `< 1 ms` within `DF-1` RAM budget. -/
def dflashFrSpecQ4GpuPackAdmissible
    (lmDtype hiddenDim kFr : Nat) (hasPacker hasMma : Bool) : Bool :=
  ((lmDtype == 2) || (lmDtype == 14)) &&
  (hiddenDim > 0) && (hiddenDim % 64 == 0) &&
  (kFr > 0) && hasPacker && hasMma

def dflashLegacyQ40OnlyPackAdmissible (lmDtype softcapBits : Nat) : Bool :=
  (lmDtype == 2) && (softcapBits == 0)

def dflashFrSpecQ4GpuBytes (kFr hiddenDim : Nat) : Nat :=
  ((kFr + 31) / 32) * (hiddenDim / 64) * 1152

/-- `DF-7`: Gemma-4-26B (`Q6_K = 14`, `H = 2816`, `K_fr = 16384`, `softcap = 30.0`) is admitted
    into `Q4_0_GPU` MMA packing with exact tile footprint `25,952,256 B` (`~25 MiB`),
    keeping total DFlash RAM (`290 + 25 = 315 MiB <= 512 MiB`) strictly within `DF-1`. -/
theorem df7_gemma4_q6k_admitted_and_within_budget :
    dflashFrSpecQ4GpuPackAdmissible 14 2816 16384 true true = true ∧
    dflashFrSpecQ4GpuBytes 16384 2816 = 25952256 ∧
    290 + (dflashFrSpecQ4GpuBytes 16384 2816 + 1048575) / 1048576 ≤ 512 := by
  decide

/-- `[RED-NEG-DF-7]`: Legacy `lm-dtype == 2 && softcap == 0` guard falsely rejected
    Gemma-4-26B (`lmDtype = 14, softcap = 30.0`), forcing scalar `~90-140 ms` draft latency. -/
theorem red_neg_df7_legacy_q40_only_excludes_gemma4_refuted :
    dflashLegacyQ40OnlyPackAdmissible 14 1106247680 = false ∧
    dflashFrSpecQ4GpuPackAdmissible 14 2816 16384 true true = true := by
  decide

/-- `DF-8`: Live-Governor Binding & Anti-Swap-Thrash Cooldown (`[EMP-REF-6]`):
    1. Attaching DFlash to an active `EpistemicWaveSession` MUST rebind `df.governor`
       to `ws.entropyGov` (`governorBound = true`) instead of leaving an orphan frozen
       `16.7 ms` dense governor (where `5.8 ms / 16.7 ms = 35%` falsely blocks a `5.6 ms`
       Q4_0_GPU draft on a `40 ms` MoE target!).
    2. Bounded cooldown (`cooldownWaves <= 12`) prevents 64-wave (~2.5s) idle exile from
       evicting DFlash's `315 MiB` shared buffers into macOS swap (`126 ms` re-fault loop). -/
def dflashLiveGovernorAndCooldownSound
    (governorBound : Bool) (obsMsX10 liveT1MsX10 maxObsBps cooldownWaves maxCooldownWaves : Nat) : Bool :=
  governorBound &&
  (liveT1MsX10 > 0) &&
  (cooldownWaves <= maxCooldownWaves) &&
  (obsMsX10 * 10000 <= maxObsBps * liveT1MsX10)

/-- `[RED-NEG-DF-8]`: Orphan frozen `16.7 ms` governor (`t1=167`) rejects a `6.1 ms` draft (`61`)
    under `maxObs = 35%`, and `cooldown = 64 > 12` triggers SSD swap eviction; binding to live
    `40.0 ms` MoE governor (`t1=400`) with `cooldown = 8 <= 12` strictly admits the `5.8 ms` draft. -/
theorem red_neg_df8_orphan_governor_and_64wave_exile_refuted :
    dflashLiveGovernorAndCooldownSound false 61 167 3500 64 12 = false ∧
    dflashLiveGovernorAndCooldownSound true  61 167 3500 8  12 = false ∧
    dflashLiveGovernorAndCooldownSound true  58 400 3500 8  12 = true := by
  decide

/-! ## `DF-9..11`: Silicon-Proven Tap Alignment, Byte-Complete Ranked `FR-Spec`, & Multi-Row Prefill Grounding -/

/-- `DF-9`: Target Layer Tap Offset Coherence (`[EMP-REF-7]`):
    HuggingFace `DFlashDraftModel.extract_context_feature` reads `hidden_states[tid + 1]`,
    which is the output of 0-indexed transformer block `tid`. In `discover-dflash-layer-taps`,
    `layerIdx = tid - 1 + idOffset` matches `tid` iff `idOffset = 1` (bounded by `tid < numLayers`). -/
def dflashTapLayerIndex (tid idOffset : Nat) : Nat :=
  (tid - 1) + idOffset

def dflashTapLayerIndexAligned (tid idOffset numLayers : Nat) : Bool :=
  (tid > 0) && (tid < numLayers) && (dflashTapLayerIndex tid idOffset == tid)

theorem df9_hf_hidden_states_offset1_aligns_target_layer
    (tid numLayers : Nat) (hPos : tid > 0) (hBound : tid < numLayers) :
    dflashTapLayerIndexAligned tid 1 numLayers = true := by
  unfold dflashTapLayerIndexAligned dflashTapLayerIndex
  have hEq : tid - 1 + 1 = tid := by omega
  simp [hPos, hBound, hEq]

/-- `[RED-NEG-DF-9]`: `idOffset = 0` taps layer `tid - 1` (`[0,5,10,16,21,26]` instead of
    `[1,6,11,17,22,27]`), collapsing Wave-3 acceptance from `10/15` down to `1/15`. -/
theorem red_neg_df9_off_by_one_tap_offset0_refuted :
    dflashTapLayerIndexAligned 1 0 30 = false ∧
    dflashTapLayerIndexAligned 6 0 30 = false ∧
    dflashTapLayerIndexAligned 1 1 30 = true ∧
    dflashTapLayerIndexAligned 27 1 30 = true := by
  decide

/-- `DF-10`: Byte-Complete Ranked Bilingual `FR-Spec` Shortlist Admission (`[EMP-REF-8]`):
    Large SentencePiece vocabularies (`V = 262144` on Gemma-4) store single-byte ASCII
    punctuation/digits/letters (`,`, `.`, `:`, `(`, `)`, `[`, `]`, `0-9`, `a-z`) at high token
    IDs (`236700+ > K_fr = 16384`). A static `Q4_0_GPU` shortlist is complete only when:
    1. All 256 single-byte tokens are included (`byteSlots >= 256`),
    2. Balanced code/ASCII + CJK + byte + pinned quotas fit inside `kFr`,
    3. Packing happens BEFORE `DF-8b` load-time warmup (`packedBeforeWarmup = true`). -/
def dflashFrSpecShortlistComplete
    (kFr byteSlots asciiSlots cjkSlots pinnedSlots : Nat)
    (packedBeforeWarmup : Bool) : Bool :=
  (byteSlots >= 256) &&
  (asciiSlots > 0) &&
  (cjkSlots > 0) &&
  (byteSlots + asciiSlots + cjkSlots + pinnedSlots <= kFr) &&
  packedBeforeWarmup

def dflashLegacyPrefixShortlistCoversHighByte (kFr maxSingleByteTokenId : Nat) : Bool :=
  maxSingleByteTokenId < kFr

theorem df10_ranked_byte_complete_shortlist_admitted :
    dflashFrSpecShortlistComplete 16384 256 11790 4096 4 true = true ∧
    dflashLegacyPrefixShortlistCoversHighByte 16384 236764 = false := by
  decide

/-- `[RED-NEG-DF-10]`: Naive prefix `[0..16383]` misses Gemma-4 comma `236764`, period `236761`,
    right-paren `236768`, and post-warmup repacking re-introduces a `103 ms` Wave-0 spike. -/
theorem red_neg_df10_naive_prefix_misses_gemma4_ascii_punct_refuted :
    dflashLegacyPrefixShortlistCoversHighByte 16384 236764 = false ∧
    dflashFrSpecShortlistComplete 16384 0 16384 0 0 true = false ∧
    dflashFrSpecShortlistComplete 16384 256 11790 4096 4 false = false ∧
    dflashFrSpecShortlistComplete 16384 256 11790 4096 4 true = true := by
  decide

/-- `DF-11`: Prefill Multi-Row Tail Grounding & Grid-Kernel Parity (`[EMP-REF-9]`):
    1. Tap capture grid MUST launch `tapGridRows(B, tapMaxRows) = min B tapMaxRows`, matching
       `mg_eagle_tap_copy_b`'s `copy_rows = min(B, max_rows)` (eliminating the legacy
       `B > 16 => 1 row` grid/kernel mismatch that wrote stale row `B - 16` into `dst[0]`!).
    2. After prefill advances `kvPos` ahead of `dflashBase + dflashCtx`, `dflashPrefillGroundPlan`
       grounds the exact missing tail `gap = kvPos - (dflashBase + dflashCtx)` when `gap <= lastTapRows`
       (appending seamlessly on both Turn 1 and Turn 2+), or executes a RoPE-coherent tail rebase
       when `gap > lastTapRows`, strictly preserving `newBase + newCtx = kvPos` and `newCtx <= maxCtx - blockSize`. -/
def dflashTapGridRows (B tapMaxRows : Nat) : Nat :=
  min B tapMaxRows

def legacyDflashTapGridRows (B tapMaxRows : Nat) : Nat :=
  if B <= tapMaxRows then B else 1

structure PrefillGroundOutcome where
  newBase   : Nat
  newCtx    : Nat
  rowStart  : Nat
  groundN   : Nat
  rebased   : Bool
  deriving DecidableEq, Repr

def dflashPrefillGroundPlan
    (basePos ctxLen kvPos lastTapRows blockSize maxCtx : Nat) : PrefillGroundOutcome :=
  let absEnd := basePos + ctxLen
  if kvPos <= absEnd || lastTapRows == 0 || maxCtx <= blockSize then
    { newBase := basePos, newCtx := ctxLen, rowStart := 0, groundN := 0, rebased := false }
  else
    let gap := kvPos - absEnd
    let maxSpan := maxCtx - blockSize
    if gap <= lastTapRows && ctxLen + gap <= maxSpan then
      { newBase  := if ctxLen == 0 then kvPos - gap else basePos
        newCtx   := ctxLen + gap
        rowStart := lastTapRows - gap
        groundN  := gap
        rebased  := false }
    else
      let g := min lastTapRows (min kvPos maxSpan)
      { newBase  := kvPos - g
        newCtx   := g
        rowStart := lastTapRows - g
        groundN  := g
        rebased  := true }

/-- `DF-11a`: Grid-kernel row parity holds for EVERY batch size `B` and `tapMaxRows`. -/
theorem df11a_tap_grid_matches_kernel_copy_rows (B tapMaxRows : Nat) :
    dflashTapGridRows B tapMaxRows = min B tapMaxRows := rfl

/-- `DF-11b`: Whenever `kvPos > basePos + ctxLen`, `lastTapRows > 0`, and `maxCtx > blockSize`,
    `dflashPrefillGroundPlan` strictly restores exact coordinate parity `newBase + newCtx = kvPos`
    and preserves `newCtx + blockSize <= maxCtx` AND valid slice bounds `rowStart + groundN <= lastTapRows`. -/
theorem df11b_prefill_ground_plan_exact_parity
    (basePos ctxLen kvPos lastTapRows blockSize maxCtx : Nat)
    (hGap : kvPos > basePos + ctxLen)
    (hTap : lastTapRows > 0)
    (hCap : maxCtx > blockSize)
    (hBase : ctxLen = 0 → basePos = 0) :
    let r := dflashPrefillGroundPlan basePos ctxLen kvPos lastTapRows blockSize maxCtx
    r.newBase + r.newCtx = kvPos ∧
    r.newCtx + blockSize ≤ maxCtx ∧
    r.rowStart + r.groundN ≤ lastTapRows ∧
    r.groundN > 0 := by
  dsimp only [dflashPrefillGroundPlan]
  have hCond : (kvPos ≤ basePos + ctxLen || lastTapRows == 0 || maxCtx ≤ blockSize) = false := by
    have h1 : ¬ (kvPos ≤ basePos + ctxLen) := by omega
    have h2 : ¬ (lastTapRows = 0) := by omega
    have h3 : ¬ (maxCtx ≤ blockSize) := by omega
    simp [h1, h2, h3]
  rw [hCond]
  simp only [Bool.false_eq_true, ↓reduceIte]
  split
  · next hFit =>
    have hGapLe : kvPos - (basePos + ctxLen) ≤ lastTapRows := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hFit; exact hFit.1
    have hCtxLe : ctxLen + (kvPos - (basePos + ctxLen)) ≤ maxCtx - blockSize := by
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hFit; exact hFit.2
    dsimp only
    refine ⟨?_, by omega, by omega, by omega⟩
    by_cases hZero : ctxLen = 0
    · have hb := hBase hZero
      simp [hZero, hb]
    · simp [hZero]
      omega
  · dsimp only
    refine ⟨by omega, by omega, by omega, by omega⟩

/-- `[RED-NEG-DF-11]`: Legacy `B > 16 => 1 row` grid launched 1 row for `B = 26` while
    `mg_eagle_tap_copy_b` copied from `B - 16 = 10`, starving Turn 1 of prompt context;
    `DF-11` launches all `26` rows (`<= 128`) and grounds all `26` tokens (`newBase=0, newCtx=26`),
    and seamlessly appends a 35-token Turn 2 follow-up (`newBase=0, newCtx=235`). -/
theorem red_neg_df11_b_gt_16_grid_mismatch_and_1row_starvation_refuted :
    legacyDflashTapGridRows 26 16 ≠ min 26 16 ∧
    dflashTapGridRows 26 128 = 26 ∧
    dflashTapGridRows 128 128 = 128 ∧
    (let r1 := dflashPrefillGroundPlan 0 0 26 26 16 1024
     r1.newBase = 0 ∧ r1.newCtx = 26 ∧ r1.groundN = 26 ∧ r1.rebased = false) ∧
    (let r2 := dflashPrefillGroundPlan 0 200 235 35 16 1024
     r2.newBase = 0 ∧ r2.newCtx = 235 ∧ r2.groundN = 35 ∧ r2.rebased = false) ∧
    (let r3 := dflashPrefillGroundPlan 0 0 300 128 16 1024
     r3.newBase = 172 ∧ r3.newCtx = 128 ∧ r3.groundN = 128 ∧ r3.rebased = true) := by
  decide

/-- Refutation of double-penalized observer cost gate (`obs <= maxObs * (E[L]-1)/E[L]`):
    On a fast In-RAM 1-CB target (`t1 = 27.14 ms`), a `7.85 ms` DFlash draft (`obs = 2890 bps`)
    with `E[L] = 5.0` (`50000 bps`) and `tau(8) = 2.74` (`27400 bps`) delivers a `+65%`
    net wall-clock speedup (`50000 / 30290 = 1.65x > 1.03x`), yet was rejected by shrinking
    `maxObs = 3500` by `4/5` to `2800 < 2890`. Pure `DF-4` net-gain admission strictly admits it
    under `maxObs = 5000` while still rejecting any negative-ROI wave (`netGain <= 1.03x`). -/
def legacyDoublePenalizedObsGate (elBps obsBps maxObsBps : Nat) : Bool :=
  (elBps > 10000) && (obsBps * elBps <= maxObsBps * (elBps - 10000))

theorem red_neg_double_penalized_obs_gate_refuted :
    legacyDoublePenalizedObsGate 50000 2890 3500 = false ∧
    noveltyFilteredDflashNetGain 50000 50000 27400 2890 10300 5000 false = true ∧
    noveltyFilteredDflashNetGain 20000 20000 27400 2890 10300 5000 false = false := by
  decide

end Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety
