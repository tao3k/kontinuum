/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Vectorized 4-Wide BF16 Context Grounding, Symmetric B=1
  Baseline ROI Accounting, Async Stash-Cap FIFO Flush Safety, and Adaptive Bounded
  Exponential In-RAM Entropy-Block Backoff.

  Constructive total kernel-checked Lean 4 proofs over exact integer arithmetic.
-/

namespace ShannonEntropyBpat.VectorizedBf16GroundSymmetricRoiAndAdaptiveEblk

-- =============================================================================
-- 1. Vectorized 4-Wide BF16 Context Grounding Width-Bucket & Exact Partition Law
-- =============================================================================

/-- Hardware-aligned width bucket for vectorized BF16 linear projections:
    maps chunk row count `g` strictly to `{1, 2, 4, 8}` so `g <= 4` never pays
    the `m8` 8-row unrolled `X`-load overhead. -/
def bf16GroundWidthBucket (g : Nat) : Nat :=
  if g ≤ 1 then 1
  else if g ≤ 2 then 2
  else if g ≤ 4 then 4
  else 8

/-- Rows-per-threadgroup (`rtg = 4 * NR`) for each BF16 width bucket (`128` threads = 4 warps):
    `m1/m2/m4` use `NR = 2` (`8` rows/TG for 2x `X` register reuse);
    `m8` uses `NR = 1` (`4` rows/TG to avoid register spills). -/
def bf16GroundRowsPerTg (bucket : Nat) : Nat :=
  if bucket ≤ 4 then 8 else 4

/-- Vectorized 4-wide (`ushort4` + `float4`) BF16 kernel admissibility:
    requires a compiled `v4` PSO and `K > 0` divisible by `4`. -/
def bf16V4Admissible (hasV4Pso : Bool) (K : Nat) : Bool :=
  hasV4Pso && (K > 0) && (K % 4 == 0)

/-- 4-wide BF16 lane-strided element index: thread `lane ∈ [0, 32)` on iteration `t`
    loads `[4 * (lane + 32 * t) .. 4 * (lane + 32 * t) + 3]`. -/
def bf16V4QuadIdx (lane t : Nat) : Nat :=
  lane + 32 * t

-- =============================================================================
-- 2. Symmetric Direct-B=1 Baseline ROI Accounting Law
-- =============================================================================

/-- Symmetric `direct-b1` baseline latency for `SpeculativeRoiGate`:
    - Over-RAM (`inramStrided = false`): strict identity `rawB1Us` (zero Over-RAM drift).
    - In-RAM (`inramStrided = true`): adds bounded amortized `B=1` grounding cost
      `min(groundUnitUs, rawB1Us / 4)` so `direct-b1` and speculative waves are compared
      on symmetric end-to-end work without masking genuine regressions (`<= 1.25 * rawB1Us`). -/
def symmetricRoiBaseB1Us (inramStrided : Bool) (rawB1Us groundUnitUs : Nat) : Nat :=
  if inramStrided then
    rawB1Us + min groundUnitUs (rawB1Us / 4)
  else
    rawB1Us

/-- ROI gate eviction predicate (`marginBp = 11200` for In-RAM `1.12x`):
    evicts strictly when `specCostUs * 10000 > baseUs * marginBp`. -/
def roiWouldEvict (specCostUs baseUs marginBp : Nat) : Bool :=
  decide (specCostUs * 10000 > baseUs * marginBp)

-- =============================================================================
-- 3. Async Stash-Cap Serial FIFO Flush Safety Law
-- =============================================================================

/-- Admits asynchronous (`wait? = #f`) stash-cap flush on a single serial FIFO GPU
    command queue strictly when `realMtap`, `sameFifoQueue`, `stashCap > 0`,
    `pendingStash >= stashCap`, and subsequent `acc-idx` host writes drain first. -/
def asyncStashCapFlushAdmissible
    (realMtap sameFifoQueue drainedBeforeAccIdx : Bool)
    (pendingStash stashCap : Nat) : Bool :=
  realMtap && sameFifoQueue && drainedBeforeAccIdx && (stashCap > 0) && (pendingStash ≥ stashCap)

/-- Host blocking waits incurred at stash-cap flush trigger: `0` when async-admissible,
    `1` otherwise. -/
def stashCapFlushHostWaits
    (realMtap sameFifoQueue drainedBeforeAccIdx : Bool)
    (pendingStash stashCap : Nat) : Nat :=
  if asyncStashCapFlushAdmissible realMtap sameFifoQueue drainedBeforeAccIdx pendingStash stashCap then
    0
  else
    1

-- =============================================================================
-- 4. Adaptive Bounded Exponential In-RAM Eblk Backoff & Calm Wakeup Law
-- =============================================================================

/-- In-RAM `eblk` trigger count (`2` consecutive blocked waves). -/
def inramEblkTriggerCount : Nat := 2

/-- Minimum In-RAM `eblk` pause (`3` waves). -/
def inramEblkMinPause : Nat := 3

/-- Maximum In-RAM `eblk` pause ceiling (`12` waves: `3 -> 6 -> 12`). -/
def inramEblkMaxPause : Nat := 12

/-- Tier-1 calm wakeup threshold (`900 mbits = 0.90 bits`). -/
def inramEblkWakeHMbits : Nat := 900

/-- Adaptive bounded exponential In-RAM `eblk` state transition.
    Returns `(nextConsec, emitPause, nextCurPause)`:
    - Verified wave (`isEblk = false`): resets `(0, 0, 0)` immediately.
    - Blocked wave (`isEblk = true`): increments `consec`; at `>= 2` triggers pause
      `min(12, max(3, curPause * 2))` (`3 -> 6 -> 12`) and resets `consec = 0`. -/
def inramEblkBackoffNext (isEblk : Bool) (consec curPause : Nat) : Nat × Nat × Nat :=
  if !isEblk then
    (0, 0, 0)
  else
    let nc := consec + 1
    if nc ≥ inramEblkTriggerCount then
      let np := min inramEblkMaxPause (max inramEblkMinPause (curPause * 2))
      (0, np, np)
    else
      (nc, 0, curPause)

/-- Tier-1 calm wakeup predicate for an active In-RAM `eblk` pause:
    wakes in 0 waves when live silicon entropy drops to `<= 900 mbits`. -/
def inramEblkCalmWakeup (pauseRem : Nat) (liveHValid : Bool) (liveHMbits : Nat) : Bool :=
  (pauseRem > 0) && liveHValid && (liveHMbits ≤ inramEblkWakeHMbits)

/-- Post-wakeup state `(nextPauseRem, nextCurPause)` resets both counters to `0`. -/
def inramEblkApplyWakeup (pauseRem curPause : Nat) (liveHValid : Bool) (liveHMbits : Nat) :
    Nat × Nat :=
  if inramEblkCalmWakeup pauseRem liveHValid liveHMbits then
    (0, 0)
  else
    (pauseRem, curPause)

-- =============================================================================
-- Constructive Theorems (20 Total Theorems)
-- =============================================================================

/-- Theorem 1: `bf16GroundWidthBucket` always covers `1 <= g <= 8` (`g <= bucket <= 8`). -/
theorem bf16_bucket_covers_chunk (g : Nat) (hLo : 1 ≤ g) (hHi : g ≤ 8) :
    g ≤ bf16GroundWidthBucket g ∧ bf16GroundWidthBucket g ≤ 8 := by
  unfold bf16GroundWidthBucket
  split
  · omega
  · split
    · omega
    · split <;> omega

/-- Theorem 2: `bf16GroundWidthBucket` is monotone non-decreasing in `g`. -/
theorem bf16_bucket_monotone (g1 g2 : Nat) (hLe : g1 ≤ g2) :
    bf16GroundWidthBucket g1 ≤ bf16GroundWidthBucket g2 := by
  unfold bf16GroundWidthBucket
  by_cases h1 : g1 ≤ 1 <;> by_cases h2 : g2 ≤ 1 <;>
    by_cases h3 : g1 ≤ 2 <;> by_cases h4 : g2 ≤ 2 <;>
    by_cases h5 : g1 ≤ 4 <;> by_cases h6 : g2 ≤ 4 <;>
    simp only [h1, h2, h3, h4, h5, h6, ↓reduceIte] <;> omega

/-- Theorem 3: `bf16GroundWidthBucket` maps `g <= 4` strictly into `{1, 2, 4}` (`<= 4`),
    avoiding the `m8` 8-row unrolled `X`-load overhead on every `g <= 4` decode wave. -/
theorem bf16_bucket_small_g_avoids_m8 (g : Nat) (hSmall : g ≤ 4) :
    bf16GroundWidthBucket g ≤ 4 ∧ bf16GroundRowsPerTg (bf16GroundWidthBucket g) = 8 := by
  unfold bf16GroundWidthBucket bf16GroundRowsPerTg
  split
  · simp
  · split
    · simp
    · split
      · simp
      · omega

/-- Theorem 4: `bf16V4QuadIdx` is strictly injective over `(lane < 32, t)` — zero duplicate writes. -/
theorem bf16_v4_partition_injective
    (lane1 lane2 t1 t2 : Nat)
    (hl1 : lane1 < 32) (hl2 : lane2 < 32)
    (hEq : bf16V4QuadIdx lane1 t1 = bf16V4QuadIdx lane2 t2) :
    lane1 = lane2 ∧ t1 = t2 := by
  unfold bf16V4QuadIdx at hEq
  omega

/-- Theorem 5: `bf16V4QuadIdx` is surjective onto every quad `idx < K / 4` with strict in-bounds
    element access `4 * idx + 3 < K` whenever `bf16V4Admissible true K = true`. -/
theorem bf16_v4_partition_surjective_inbounds
    (K idx : Nat) (hAdm : bf16V4Admissible true K = true) (hIdx : idx < K / 4) :
    ∃ lane t, lane < 32 ∧ bf16V4QuadIdx lane t = idx ∧ 4 * idx + 3 < K := by
  unfold bf16V4Admissible at hAdm
  simp only [Bool.true_and, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  refine ⟨idx % 32, idx / 32, ?_, ?_, ?_⟩
  · omega
  · unfold bf16V4QuadIdx; omega
  · omega

/-- Theorem 6: `bf16V4Admissible` fails closed whenever PSO is missing or `K % 4 ≠ 0`. -/
theorem bf16_v4_fallback_when_unaligned (K : Nat) (hUnaligned : K % 4 ≠ 0) :
    bf16V4Admissible true K = false := by
  unfold bf16V4Admissible
  simp only [Bool.true_and, Bool.and_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]
  right
  exact hUnaligned

/-- Theorem 7: Over-RAM (`inramStrided = false`) `symmetricRoiBaseB1Us` is strict identity `rawB1Us`. -/
theorem symmetric_roi_base_overram_identity (rawB1Us groundUnitUs : Nat) :
    symmetricRoiBaseB1Us false rawB1Us groundUnitUs = rawB1Us := by
  rfl

/-- Theorem 8: In-RAM `symmetricRoiBaseB1Us` is strictly bounded in `[rawB1Us, (5 * rawB1Us) / 4]`. -/
theorem symmetric_roi_base_inram_bounds (rawB1Us groundUnitUs : Nat) :
    rawB1Us ≤ symmetricRoiBaseB1Us true rawB1Us groundUnitUs ∧
    symmetricRoiBaseB1Us true rawB1Us groundUnitUs ≤ (5 * rawB1Us) / 4 := by
  unfold symmetricRoiBaseB1Us
  simp only [↓reduceIte]
  omega

/-- Theorem 9: In-RAM `symmetricRoiBaseB1Us` is monotone non-decreasing in `groundUnitUs`. -/
theorem symmetric_roi_base_monotone_ground (rawB1Us g1 g2 : Nat) (hLe : g1 ≤ g2) :
    symmetricRoiBaseB1Us true rawB1Us g1 ≤ symmetricRoiBaseB1Us true rawB1Us g2 := by
  unfold symmetricRoiBaseB1Us
  simp only [↓reduceIte]
  omega

/-- Theorem 10: Eliminates false ROI eviction when `specCostUs` beats or matches symmetric
    `direct-b1` cost `rawB1Us + min(groundUnitUs, rawB1Us / 4)` under any `marginBp >= 10000`. -/
theorem symmetric_roi_eliminates_false_eviction
    (rawB1Us groundUnitUs specCostUs marginBp : Nat)
    (hMargin : marginBp ≥ 10000)
    (hFaster : specCostUs ≤ symmetricRoiBaseB1Us true rawB1Us groundUnitUs) :
    roiWouldEvict specCostUs (symmetricRoiBaseB1Us true rawB1Us groundUnitUs) marginBp = false := by
  unfold roiWouldEvict
  simp only [decide_eq_false_iff_not, Nat.not_lt]
  have h1 : specCostUs * 10000 ≤ symmetricRoiBaseB1Us true rawB1Us groundUnitUs * 10000 :=
    Nat.mul_le_mul_right 10000 hFaster
  have h2 : symmetricRoiBaseB1Us true rawB1Us groundUnitUs * 10000 ≤
      symmetricRoiBaseB1Us true rawB1Us groundUnitUs * marginBp :=
    Nat.mul_le_mul_left _ hMargin
  exact Nat.le_trans h1 h2

/-- Theorem 11: Genuine slow drafters (`specCostUs * 10000 > (5 * rawB1Us / 4) * marginBp`)
    are STILL evicted under In-RAM `symmetricRoiBaseB1Us` — zero masking of real regressions. -/
theorem symmetric_roi_still_evicts_slow_drafter
    (rawB1Us groundUnitUs specCostUs marginBp : Nat)
    (hSlow : specCostUs * 10000 > ((5 * rawB1Us) / 4) * marginBp) :
    roiWouldEvict specCostUs (symmetricRoiBaseB1Us true rawB1Us groundUnitUs) marginBp = true := by
  unfold roiWouldEvict
  simp only [decide_eq_true_eq]
  have hCap := (symmetric_roi_base_inram_bounds rawB1Us groundUnitUs).2
  have hMul : symmetricRoiBaseB1Us true rawB1Us groundUnitUs * marginBp ≤
      ((5 * rawB1Us) / 4) * marginBp := Nat.mul_le_mul_right marginBp hCap
  exact Nat.lt_of_le_of_lt hMul hSlow

/-- Theorem 12: Async stash-cap flush incurs `0` host blocking waits when admissible. -/
theorem async_stash_cap_zero_host_wait
    (pendingStash stashCap : Nat) (hCap : stashCap > 0) (hFull : pendingStash ≥ stashCap) :
    stashCapFlushHostWaits true true true pendingStash stashCap = 0 := by
  unfold stashCapFlushHostWaits asyncStashCapFlushAdmissible
  have h1 : decide (stashCap > 0) = true := by simp [hCap]
  have h2 : decide (pendingStash ≥ stashCap) = true := by simp [hFull]
  simp [h1, h2]

/-- Theorem 13: Async stash-cap flush fails closed (`hostWaits = 1`) whenever `acc-idx` drain
    safety or serial FIFO queue ownership is absent. -/
theorem async_stash_cap_requires_fifo_and_drain
    (realMtap : Bool) (pendingStash stashCap : Nat) :
    asyncStashCapFlushAdmissible realMtap false true pendingStash stashCap = false ∧
    asyncStashCapFlushAdmissible realMtap true false pendingStash stashCap = false := by
  unfold asyncStashCapFlushAdmissible
  simp

/-- Theorem 14: Verified speculative wave (`isEblk = false`) immediately resets all adaptive
    `eblk` backoff state `(consec, emitPause, nextCurPause) = (0, 0, 0)`. -/
theorem eblk_verified_resets_all (consec curPause : Nat) :
    inramEblkBackoffNext false consec curPause = (0, 0, 0) := by
  rfl

/-- Theorem 15: First blocked wave (`consec = 0`) advances `consec -> 1` with `emitPause = 0`
    and leaves `curPause` unchanged. -/
theorem eblk_first_block_increments (curPause : Nat) :
    inramEblkBackoffNext true 0 curPause = (1, 0, curPause) := by
  rfl

/-- Theorem 16: Second consecutive blocked wave (`consec = 1`) strictly triggers pause and
    resets `consec = 0`, guaranteeing `nextConsec < 2` across all reachable transitions. -/
theorem eblk_second_block_triggers_and_bounds_consec (consec curPause : Nat) :
    (inramEblkBackoffNext true consec curPause).1 < inramEblkTriggerCount := by
  unfold inramEblkBackoffNext inramEblkTriggerCount
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split <;> omega

/-- Theorem 17: Exact bounded exponential pause schedule `0 -> 3 -> 6 -> 12 -> 12`. -/
theorem eblk_exponential_ramp_exact :
    (inramEblkBackoffNext true 1 0)  = (0, 3, 3) ∧
    (inramEblkBackoffNext true 1 3)  = (0, 6, 6) ∧
    (inramEblkBackoffNext true 1 6)  = (0, 12, 12) ∧
    (inramEblkBackoffNext true 1 12) = (0, 12, 12) := by
  refine ⟨rfl, rfl, rfl, rfl⟩

/-- Theorem 18: Universal pause liveness ceiling: emitted pause NEVER exceeds `12` waves
    (and whenever triggered, lies strictly in `[3, 12]`). -/
theorem eblk_pause_bounded_liveness (isEblk : Bool) (consec curPause : Nat) :
    let res := inramEblkBackoffNext isEblk consec curPause
    res.2.1 ≤ inramEblkMaxPause ∧ (res.2.1 = 0 ∨ inramEblkMinPause ≤ res.2.1) := by
  unfold inramEblkBackoffNext inramEblkMinPause inramEblkMaxPause inramEblkTriggerCount
  cases isEblk
  · simp
  · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    split <;> dsimp only <;> omega

/-- Theorem 19: Tier-1 calm wakeup (`liveHMbits <= 900`, valid sensor, active pause)
    immediately resets BOTH `pauseRem` and `curPause` to `0` in `0` waves. -/
theorem eblk_calm_wakeup_resets_pause_and_backoff
    (pauseRem curPause liveHMbits : Nat)
    (hAct : pauseRem > 0) (hCalm : liveHMbits ≤ 900) :
    inramEblkApplyWakeup pauseRem curPause true liveHMbits = (0, 0) := by
  unfold inramEblkApplyWakeup inramEblkCalmWakeup inramEblkWakeHMbits
  have h1 : decide (pauseRem > 0) = true := by simp [hAct]
  have h2 : decide (liveHMbits ≤ 900) = true := by simp [hCalm]
  simp [h1, h2]

/-- Theorem 20: Invalid sensor or elevated entropy (`liveHMbits > 900`) never falsely wakes
    an active `eblk` backoff pause. -/
theorem eblk_high_entropy_preserves_pause
    (pauseRem curPause liveHMbits : Nat) (hHi : liveHMbits > 900) :
    inramEblkApplyWakeup pauseRem curPause true liveHMbits = (pauseRem, curPause) ∧
    inramEblkApplyWakeup pauseRem curPause false 0 = (pauseRem, curPause) := by
  unfold inramEblkApplyWakeup inramEblkCalmWakeup inramEblkWakeHMbits
  have hNot : decide (liveHMbits ≤ 900) = false := by simp; omega
  simp [hNot]

-- =============================================================================
-- 5. Vectorized 4-Wide BF16 Hyper-Connection & Narrow-N Occupancy Law
-- =============================================================================

/-- High-occupancy `64t NR=1` (`2` rows/TG) TG count for `mg_hc_down_bf16_v4`
    and `mg_qmm_narrow_bf16_v4`. -/
def bf16HighOccTgs (N : Nat) : Nat := (N + 1) / 2

/-- Legacy scalar `mg_hc_down_sb_tt` (`16` rows/TG) TG count. -/
def hcDownLegacySbTgs (N : Nat) : Nat := (N + 15) / 16

/-- Legacy `mg_qmm_spec_bf16_m1` (`8` rows/TG) TG count. -/
def qmmSpecBf16Tgs (N : Nat) : Nat := (N + 7) / 8

/-- Register-resident `act` hoisting admissibility for `mg_hc_up_bf16_v4`:
    requires `LR > 0`, `LR % 4 = 0`, and `LR ≤ 256` (`<= 2 x float4` per lane across 32 lanes). -/
def hcUpBf16RegActAdmissible (LR : Nat) : Bool :=
  (LR > 0) && (LR % 4 == 0) && (LR ≤ 256)

/-- Number of DRAM passes over `act[0..LR)` across `ns` hyper-connection streams. -/
def hcUpBf16ActPasses (ns : Nat) (regHoisted : Bool) : Nat :=
  if regHoisted then 1 else ns

/-- Counterexample: legacy `mg_hc_down_sb_tt` (`16` rows/TG) launches only `17 < 19` TGs
    on `N = 260`, starving a 19-core GPU, while `mg_hc_down_bf16_v4` launches `130 >= 19` TGs. -/
theorem scalar_hc_down_sb_tt_underoccupies_gpu_counterexample :
    hcDownLegacySbTgs 260 < 19 ∧ bf16HighOccTgs 260 = 130 ∧ 19 ≤ bf16HighOccTgs 260 := by
  decide

/-- Counterexample: `mg_qmm_spec_bf16_m1` (`8` rows/TG) launches only `8 < 19` TGs on
    `ssm_beta_alpha` (`N = 64`), whereas `mg_qmm_narrow_bf16_v4` launches `32 >= 19` TGs. -/
theorem spec_bf16_narrow_beta_alpha_starves_gpu_counterexample :
    qmmSpecBf16Tgs 64 < 19 ∧ bf16HighOccTgs 64 = 32 ∧ 19 ≤ bf16HighOccTgs 64 := by
  decide

/-- Theorem 21: Register-resident `act` hoisting on `LR = 256, ns = 4` is admissible and
    strictly reduces `act` DRAM passes from `4` to `1`. -/
theorem hc_up_bf16_reg_hoist_eliminates_stream_reloads :
    hcUpBf16RegActAdmissible 256 = true ∧
    hcUpBf16ActPasses 4 true = 1 ∧
    hcUpBf16ActPasses 4 true < hcUpBf16ActPasses 4 false := by
  decide

/-- Theorem 22: Two `float4` register loads per lane across 32 lanes (`lane*4` and `128+lane*4`)
    form an exact disjoint bijection onto `[0, 256)`. -/
theorem hc_up_bf16_reg_two_float4_covers_256 (idx : Nat) (hIdx : idx < 256) :
    let pass := idx / 128
    let rem  := idx % 128
    let lane := rem / 4
    let sub  := rem % 4
    pass < 2 ∧ lane < 32 ∧ sub < 4 ∧ pass * 128 + lane * 4 + sub = idx := by
  omega

end ShannonEntropyBpat.VectorizedBf16GroundSymmetricRoiAndAdaptiveEblk
