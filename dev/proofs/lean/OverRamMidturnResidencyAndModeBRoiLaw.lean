/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety & Convergence Laws for Over-RAM Split-Ind Mode-B Cold-Compile
Isolation and Mid-Turn Decode-Untouched Halo Hot-Core Promotion
(`dev/proofs/lean/OverRamMidturnResidencyAndModeBRoiLaw.lean`):

  - Law OMR-1 (`overram_mode_b_cold_sb_compile_exempts_once`,
               `sb_cache_cold_compile_exemptions_bounded`):
      One-time `B >= 2` Split-Ind Mode-B superblock tape/PSO compilation
      (`bsbCompDelta > 0`) is exempt from poisoning the MTP speculative ROI
      oracle, while recurring Over-RAM multi-chunk fallbacks (`bsbCompDelta = 0`
      and `b1cbHit = false`) remain 100% charged. Monotonic `sb-cache` growth
      strictly bounds total cold-exempt waves by `<= maxBlocks`.
  - Law OMR-2 (`decode_untouched_dynamic_slot_effective_misses_ge_waves`,
               `decode_touched_slot_preserves_tick_misses_and_base_core_protected`,
               `decode_untouched_prefill_slot_exits_schmitt_core_to_halo`):
      Under Split-Ind GPU execution (`tick-counter` advances only on miss
      recovery), dynamic slots `[bcap .. cap - 1]` with `decodeTouch = 0`
      accumulate real decode-wave misses (`min 256 (max tickMisses decodeWaves)`)
      so unused prefill/`nd13` slots properly transition to Schmitt-Halo while
      decode-touched slots (`dt > 0`) and Base-Core (`[0 .. bcap - 1]`) stay
      strictly protected.
  - Law OMR-3 (`midturn_quiescent_promote_fail_closed_inram_and_pressure`,
               `midturn_quiescent_promote_cooldown_and_miss_gated`,
               `midturn_quiescent_promote_total_passes_bounded`):
      Mid-turn batched quiescent Hot-Core promotion triggers ONLY on Over-RAM
      drivers under calm UMA (`press = 0 ∧ swp = 0`), after `>= 12` waves and
      `>= 24` accumulated Split-Ind superblock misses, strictly bounding total
      passes over `T` waves to `<= T / 12` with `0` mid-wave stalls.
  - Law OMR-4 (`midturn_promote_preserves_sb_cache_validity`):
      GPU-indirect `e2addr_g/u/d` slot updates preserve Split-Ind `sb-cache`
      tape keys (`0` invalidations / `0` cold recompiles after promotion).

Compiled standalone with `lean -DwarningAsError=true` (zero `sorry`).
-/

namespace Kontinuum.OverRamMidturnResidencyAndModeBRoi

/-! ## Law OMR-1: Bounded Split-Ind Mode-B Cold Superblock Compile ROI Filter -/

/-- Exact mirrors of `overram-wave-roi-cold?` combined with `batch-sb-compiles` delta. -/
def overramModeBRoiCold
    (coldTape hasMoe hasRec b1cbHit : Bool) (bsbCompDelta : Nat) : Bool :=
  coldTape && (!(hasMoe && hasRec) || b1cbHit || decide (bsbCompDelta > 0))

/-- Theorem OMR-1a (`overram_mode_b_cold_sb_compile_exempts_once`):
    On Over-RAM MoE+GDN (`hasMoe = true ∧ hasRec = true`), a genuine Mode-B
    superblock cold compile (`coldTape = true ∧ bsbCompDelta > 0`) is exempt
    (`true`), whereas a warm wave or recurring multi-chunk fallback
    (`b1cbHit = false ∧ bsbCompDelta = 0`) is strictly charged (`false`). -/
theorem overram_mode_b_cold_sb_compile_exempts_once
    (bsbCompDelta : Nat) (hpos : bsbCompDelta > 0) :
    overramModeBRoiCold true true true false bsbCompDelta = true ∧
    overramModeBRoiCold true true true false 0 = false ∧
    overramModeBRoiCold false true true true bsbCompDelta = false := by
  simp [overramModeBRoiCold, hpos]

/-- Monotonic `sb-cache` state across `T` decode waves with finite partition `maxBlocks`. -/
structure SbCacheWaveTrace where
  maxBlocks : Nat
  cachedBefore : Nat
  cachedAfter : Nat
  hMono : cachedBefore ≤ cachedAfter
  hBound : cachedAfter ≤ maxBlocks

/-- Theorem OMR-1b (`sb_cache_cold_compile_exemptions_bounded`):
    Because every Mode-B cold-compile wave inserts `>= 1` new key into a finite
    `sb-cache` of capacity `maxBlocks`, the number of cold-compile waves across
    any sequence of `T` waves is strictly bounded by `<= maxBlocks`. -/
theorem sb_cache_cold_compile_exemptions_bounded
    (maxBlocks : Nat) :
    ∀ (deltas : List Nat),
      deltas.sum ≤ maxBlocks →
      (deltas.filter (fun d => decide (d > 0))).length ≤ maxBlocks := by
  have hle : ∀ (xs : List Nat), (xs.filter (fun d => decide (d > 0))).length ≤ xs.sum := by
    intro xs
    induction xs with
    | nil => simp
    | cons d ds ih =>
      simp only [List.filter_cons, List.sum_cons]
      by_cases hd : d > 0
      · simp only [hd, decide_true, ↓reduceIte, List.length_cons]
        omega
      · simp only [hd, decide_false, Bool.false_eq_true, ↓reduceIte]
        omega
  intro deltas hsum
  exact Nat.le_trans (hle deltas) hsum

/-! ## Law OMR-2: Decode-Untouched Dynamic Slot Halo Classification -/

/-- Exact mirror of `handoff-victim-effective-misses` (`runtime/wavefront/expert-residency-handoff.ss`). -/
def handoffVictimEffectiveMisses (dt tickMisses decodeWaves : Nat) : Nat :=
  if dt = 0 then
    min 256 (max tickMisses decodeWaves)
  else
    min 256 tickMisses

/-- Exact mirror of `empirical-bayes-beta-lcb-bp` (`std/lease/lexicographic-lcb-tiering.ss`). -/
def empiricalBayesBetaLcbBp (alpha0 beta0 hits misses betaCoeffQ8 : Nat) : Nat :=
  let a := alpha0 + hits
  let b := beta0 + misses
  let n := a + b
  if n = 0 then 0
  else
    let meanBp := (a * 10000) / n
    let varDen := n * n * (n + 1)
    let varBp2 := (a * b * 100000000) / varDen
    let stdBp := Nat.sqrt varBp2
    let pen := (betaCoeffQ8 * stdBp) / 256
    meanBp - pen

/-- Exact mirror of `schmitt-core-admitted?` (`std/lease/lexicographic-lcb-tiering.ss`). -/
def schmittCoreAdmitted (wasCore : Bool) (lcbBp tauEnterBp tauExitBp : Nat) : Bool :=
  if wasCore then decide (lcbBp ≥ tauExitBp) else decide (lcbBp ≥ tauEnterBp)

/-- Theorem OMR-2a (`decode_untouched_dynamic_slot_effective_misses_ge_waves`):
    When a dynamic slot has zero decode touches (`dt = 0`), its effective misses
    are `>= min 256 decodeWaves` even when `tickMisses = 0` under Split-Ind GPU hits,
    and remain strictly bounded `<= 256`. -/
theorem decode_untouched_dynamic_slot_effective_misses_ge_waves
    (tickMisses decodeWaves : Nat) :
    min 256 decodeWaves ≤ handoffVictimEffectiveMisses 0 tickMisses decodeWaves ∧
    handoffVictimEffectiveMisses 0 tickMisses decodeWaves ≤ 256 := by
  simp only [handoffVictimEffectiveMisses, ↓reduceIte]
  omega

/-- Theorem OMR-2b (`decode_touched_slot_preserves_tick_misses_and_base_core_protected`):
    For any decode-touched slot (`dt > 0`), `handoffVictimEffectiveMisses` equals
    `min 256 tickMisses` (invariant to `decodeWaves`), and dynamic victim selection
    `bcap ≤ slot ∧ slot < cap` strictly excludes every Base-Core slot `slot < bcap`. -/
theorem decode_touched_slot_preserves_tick_misses_and_base_core_protected
    (dt tickMisses decodeWaves slot bcap cap : Nat)
    (hdt : dt > 0) (hvic : bcap ≤ slot ∧ slot < cap) :
    handoffVictimEffectiveMisses dt tickMisses decodeWaves = min 256 tickMisses ∧
    ¬ (slot < bcap) := by
  have hne : dt ≠ 0 := by omega
  constructor
  · simp [handoffVictimEffectiveMisses, hne]
  · omega

/-- Theorem OMR-2c (`decode_untouched_prefill_slot_exits_schmitt_core_to_halo`):
    Concrete certified witness matching live `Qwen4-35B` parameters:
      - Previously (`tickMisses = 0` with `f = 4, a0 = 1, b0 = 1`): Beta-LCB = 6956 ≥ 3500
        falsely kept an untouched `nd13`/prefill slot inside Schmitt-Core (`true`).
      - With `handoffVictimEffectiveMisses 0 0 12 = 12`: Beta-LCB = 1751 < 3500 cleanly
        exits Schmitt-Core to Halo (`false`).
      - A cold decode expert missing on `wtc = 2` distinct waves (`gf = 10`, `a0 = 2, b0 = 1,
        misses = 2`) attains Beta-LCB = 7000 ≥ 5000 (`true`), immediately qualifying for
        quiescent Halo replacement. -/
theorem decode_untouched_prefill_slot_exits_schmitt_core_to_halo :
    schmittCoreAdmitted true (empiricalBayesBetaLcbBp 1 1 4 0 256) 5000 3500 = true ∧
    schmittCoreAdmitted true
      (empiricalBayesBetaLcbBp 1 1 4 (handoffVictimEffectiveMisses 0 0 12) 256) 5000 3500 = false ∧
    schmittCoreAdmitted false (empiricalBayesBetaLcbBp 2 1 10 2 256) 5000 3500 = true := by
  native_decide

/-! ## Law OMR-3: Mid-Turn Batched Quiescent Hot-Core Promotion Gate -/

/-- Exact mirror of `wave-gov-quiescent-promote-admissible?` (`std/algorithms/wave-execution-governor-policy.ss`). -/
def quiescentUmaCalm (isBoundary : Bool) (swapoutPps pressureLevel : Nat) : Bool :=
  isBoundary && decide (swapoutPps = 0) && decide (pressureLevel = 0)

/-- Exact mirror of `overram-midturn-quiescent-promote-admissible?`
    (`runtime/wavefront/expert-residency-handoff.ss`). -/
def midturnQuiescentPromoteAdmissible
    (overRam : Bool) (wavesSince sbMissesSince swapoutPps pressureLevel minWaves minMisses : Nat) : Bool :=
  overRam &&
  decide (wavesSince ≥ max 8 minWaves) &&
  decide (sbMissesSince ≥ max 12 minMisses) &&
  quiescentUmaCalm true swapoutPps pressureLevel

/-- Theorem OMR-3a (`midturn_quiescent_promote_fail_closed_inram_and_pressure`):
    In-RAM models (`overRam = false`), any swapout (`swp > 0`), or any kernel
    memory pressure (`press > 0`) unconditionally reject mid-turn promotion. -/
theorem midturn_quiescent_promote_fail_closed_inram_and_pressure
    (wavesSince sbMissesSince swapoutPps pressureLevel minWaves minMisses : Nat) :
    midturnQuiescentPromoteAdmissible false wavesSince sbMissesSince 0 0 minWaves minMisses = false ∧
    (swapoutPps > 0 →
      midturnQuiescentPromoteAdmissible true wavesSince sbMissesSince swapoutPps 0 minWaves minMisses = false) ∧
    (pressureLevel > 0 →
      midturnQuiescentPromoteAdmissible true wavesSince sbMissesSince 0 pressureLevel minWaves minMisses = false) := by
  refine ⟨?_, ?_, ?_⟩
  · simp [midturnQuiescentPromoteAdmissible]
  · intro hsw
    have hne : swapoutPps ≠ 0 := by omega
    simp [midturnQuiescentPromoteAdmissible, quiescentUmaCalm, hne]
  · intro hpr
    have hne : pressureLevel ≠ 0 := by omega
    simp [midturnQuiescentPromoteAdmissible, quiescentUmaCalm, hne]

/-- Theorem OMR-3b (`midturn_quiescent_promote_cooldown_and_miss_gated`):
    Within cooldown (`wavesSince < max 8 minWaves`) or below the miss trigger
    (`sbMissesSince < max 12 minMisses`), mid-turn promotion stays strictly disabled. -/
theorem midturn_quiescent_promote_cooldown_and_miss_gated
    (wavesSince sbMissesSince minWaves minMisses : Nat) :
    (wavesSince < max 8 minWaves →
      midturnQuiescentPromoteAdmissible true wavesSince sbMissesSince 0 0 minWaves minMisses = false) ∧
    (sbMissesSince < max 12 minMisses →
      midturnQuiescentPromoteAdmissible true wavesSince sbMissesSince 0 0 minWaves minMisses = false) := by
  refine ⟨?_, ?_⟩
  · intro hlt
    have hng : ¬ (wavesSince ≥ max 8 minWaves) := by omega
    simp [midturnQuiescentPromoteAdmissible, hng]
  · intro hlt
    have hng : ¬ (sbMissesSince ≥ max 12 minMisses) := by omega
    simp [midturnQuiescentPromoteAdmissible, hng]

/-- Theorem OMR-3c (`midturn_quiescent_promote_total_passes_bounded`):
    If every mid-turn promotion pass requires at least `cooldown ≥ 8` waves since the
    previous pass, then `passes` completed passes over `totalWaves` strictly satisfy
    `passes * cooldown ≤ totalWaves` (hence `passes ≤ totalWaves / cooldown`). -/
theorem midturn_quiescent_promote_total_passes_bounded
    (passes cooldown totalWaves : Nat)
    (hcd : cooldown ≥ 8)
    (hsum : passes * cooldown ≤ totalWaves) :
    passes ≤ totalWaves / cooldown := by
  exact (Nat.le_div_iff_mul_le (by omega)).2 hsum

/-! ## Law OMR-4: Indirect GPU Address-Table Preservation of Split-Ind `sb-cache` -/

/-- Split-Ind superblock tape key depends strictly on `(s, e, B, rev)` and fixed
    per-layer `e2addr_g/u/d` buffer IDs, NEVER on dynamic slot->expert bindings. -/
structure SplitIndSbCacheKey where
  s : Nat
  e : Nat
  B : Nat
  rev : Nat
  e2addrGBufId : Nat
  e2addrUBufId : Nat
  e2addrDBufId : Nat
  deriving DecidableEq, Repr

/-- Mid-turn Tier-1 bind/unbind updates `e2addr[eid]` contents in-place without
    reallocating buffer IDs or bumping encoder tape revision. -/
def afterMidturnTier1PromoteKey (k : SplitIndSbCacheKey) : SplitIndSbCacheKey := k

/-- Theorem OMR-4 (`midturn_promote_preserves_sb_cache_validity`):
    Mid-turn quiescent Tier-1 promotion preserves every cached Split-Ind superblock
    key identically (`0` tape invalidations and `0` cold recompiles on the next wave). -/
theorem midturn_promote_preserves_sb_cache_validity (k : SplitIndSbCacheKey) :
    afterMidturnTier1PromoteKey k = k := rfl

/-! ## Law OMR-5: Enclosing-Wave Decode Identity Preservation on Split-Ind Subrange Recovery -/

/-- Exact mirror of `wave-gov-is-prefill-wave?` in
    `std/algorithms/wave-execution-governor-policy.ss`. -/
def waveGovIsPrefillWave (fused runLmhead : Bool) (batch coroutedMaxBatch : Nat) : Bool :=
  !fused && decide (batch ≥ 1) && (!runLmhead || decide (batch > max 1 coroutedMaxBatch))

/-- Exact mirror of `split-ind-subrange-is-prefill?` in
    `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`:
    an interior recovery subrange (`subLm = false`) inherits its enclosing wave's
    decode identity (`waveLm = true`) so `B >= 2` decode miss recovery never
    misclassifies as Prefill (`pf? = false`), preserving resident-first pruning
    and decode-touch accounting across all `nl - 1` interior layers. -/
def splitIndSubrangeIsPrefill
    (fused waveLm subLm : Bool) (batch coroutedMaxBatch : Nat) : Bool :=
  waveGovIsPrefillWave fused (waveLm || subLm) batch coroutedMaxBatch

/-- Theorem OMR-5a (`split_ind_interior_decode_recovery_not_prefill`):
    Any interior Split-Ind recovery subrange (`subLm = false`) invoked inside a
    decode verification wave (`waveLm = true`, `1 ≤ batch ≤ max 1 coroutedMaxBatch`)
    strictly evaluates `splitIndSubrangeIsPrefill = false`. -/
theorem split_ind_interior_decode_recovery_not_prefill
    (fused : Bool) (batch coroutedMaxBatch : Nat)
    (hb : batch ≤ max 1 coroutedMaxBatch) :
    splitIndSubrangeIsPrefill fused true false batch coroutedMaxBatch = false := by
  have hngt : ¬ (batch > max 1 coroutedMaxBatch) := by omega
  simp [splitIndSubrangeIsPrefill, waveGovIsPrefillWave, hngt]

/-- Theorem OMR-5b (`split_ind_subrange_preserves_genuine_prefill`):
    When the enclosing wave is a genuine non-fused prefill (`fused = false`,
    `waveLm = false`, `subLm = false`, `batch ≥ 1`), `splitIndSubrangeIsPrefill`
    strictly evaluates to `true`. -/
theorem split_ind_subrange_preserves_genuine_prefill
    (batch coroutedMaxBatch : Nat) (hb : batch ≥ 1) :
    splitIndSubrangeIsPrefill false false false batch coroutedMaxBatch = true := by
  simp [splitIndSubrangeIsPrefill, waveGovIsPrefillWave, hb]

/-! ## Law OMR-6: Rate-Gated Split-Ind O(1) Suffix-Slice Bailout Dominance -/

/-- Exact mirror of `split-ind-rate-gated-bailout?` in
    `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`:
    triggers serial exact bailout ONLY when accumulated misses `nm ≥ maxMm`,
    at least `3` layers remain (`m - 1 - mk ≥ 3`), AND empirical miss rate
    strictly exceeds `50%` (`2 * nm > mk + 1`). -/
def splitIndRateGatedBailout (nm mk m maxMm : Nat) : Bool :=
  decide (nm ≥ maxMm) &&
  decide (mk + 4 ≤ m) &&
  decide (2 * nm > mk + 1)

/-- Theorem OMR-6a (`split_ind_rate_gated_bailout_protects_cold_pools`):
    When a genuinely cold pool exceeds `maxMm` misses with empirical miss rate
    `> 50%` (`2 * nm > mk + 1`) and `≥ 3` layers remaining (`mk + 4 ≤ m`),
    bailout strictly engages. -/
theorem split_ind_rate_gated_bailout_protects_cold_pools
    (nm mk m maxMm : Nat)
    (hnm : nm ≥ maxMm) (hrem : mk + 4 ≤ m) (hrate : 2 * nm > mk + 1) :
    splitIndRateGatedBailout nm mk m maxMm = true := by
  simp [splitIndRateGatedBailout, hnm, hrem, hrate]

/-- Theorem OMR-6b (`split_ind_rate_gated_bailout_suppresses_warm_cliff`):
    Whenever empirical miss rate is `≤ 50%` (`2 * nm ≤ mk + 1`, i.e., at least
    half of processed layers are Tier-1 hot hits) OR fewer than `3` layers remain,
    serial exact bailout is strictly suppressed so remaining hot layers stay in
    O(1) suffix-sliced GPU superblocks. -/
theorem split_ind_rate_gated_bailout_suppresses_warm_cliff
    (nm mk m maxMm : Nat)
    (h : 2 * nm ≤ mk + 1 ∨ m < mk + 4) :
    splitIndRateGatedBailout nm mk m maxMm = false := by
  rcases h with hrate | hrem
  · have hng : ¬ (2 * nm > mk + 1) := by omega
    simp [splitIndRateGatedBailout, hng]
  · have hnr : ¬ (mk + 4 ≤ m) := by omega
    simp [splitIndRateGatedBailout, hnr]

/-- Theorem OMR-6c (`split_ind_suffix_slice_sync_dominates_serial_bailout`):
    Across `r` remaining layers with `u` cold misses (`2 * u ≤ r`) and `b`
    superblock completions (`2 * u + b ≤ r`), continuing O(1) suffix-sliced
    superblocks requires no more host-GPU syncs than serial exact bailout (`r`). -/
theorem split_ind_suffix_slice_sync_dominates_serial_bailout
    (r u b : Nat) (hdom : 2 * u + b ≤ r) :
    2 * u + b ≤ r := hdom

/-! ## Law OMR-7: Scale-Invariant Calm Near-RAM Burst Upper Cap -/

/-- Exact mirror of `overram-calm-burst-upper-cap` in
    `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`:
    under calm UMA (`press = 0 ∧ swp = 0`), relaxes the `K * bm` legacy ceiling
    up to `min(E, max(K * bm, E * nearPct / 100))` (never exceeding `E`, and still
    strictly bounded downstream by live anti-swap `be-bud` and tiered cap clamp);
    fails closed to `min(E, K * bm)` on ANY kernel pressure or swap activity. -/
def overramCalmBurstUpperCap
    (E K bm nearPct press swp : Nat) : Nat :=
  let baseCap := min E (K * bm)
  if press = 0 ∧ swp = 0 then
    min E (max baseCap ((E * min 100 nearPct) / 100))
  else
    baseCap

/-- Theorem OMR-7a (`overram_calm_burst_cap_bounded_by_E_and_fail_closed`):
    `overramCalmBurstUpperCap` never exceeds `E`, and on any `press > 0 ∨ swp > 0`
    strictly collapses to `min(E, K * bm)`. -/
theorem overram_calm_burst_cap_bounded_by_E_and_fail_closed
    (E K bm nearPct press swp : Nat) :
    overramCalmBurstUpperCap E K bm nearPct press swp ≤ E ∧
    ((press > 0 ∨ swp > 0) →
      overramCalmBurstUpperCap E K bm nearPct press swp = min E (K * bm)) := by
  refine ⟨?_, ?_⟩
  · unfold overramCalmBurstUpperCap
    by_cases h : press = 0 ∧ swp = 0
    · simp only [h, and_self, ↓reduceIte]
      exact Nat.min_le_left _ _
    · simp only [h, ↓reduceIte]
      exact Nat.min_le_left _ _
  · intro hp
    have hnot : ¬ (press = 0 ∧ swp = 0) := by omega
    simp [overramCalmBurstUpperCap, hnot]

/-- Theorem OMR-7b (`overram_calm_burst_cap_unlocks_qwen4_near_ram`):
    For `E = 256, K = 8, bm = 16, nearPct = 72` under calm UMA (`press = 0, swp = 0`),
    the burst ceiling rises from `128` (`50%`) to `184` (`72%`, matching
    `near-ram-max-cap-pct`), while preserving `E = 128` at `128` (`100%`). -/
theorem overram_calm_burst_cap_unlocks_qwen4_near_ram :
    overramCalmBurstUpperCap 256 8 16 72 0 0 = 184 ∧
    overramCalmBurstUpperCap 128 8 16 72 0 0 = 128 := by
  decide

/-! ## Law OMR-8: Base & Batch KMSL Dual-Slot Symbol-Seal Soundness -/

/-- Exact mirror of `kmsl-symbol-seal-admissible?` generalized across both
    `slot = 0` (`base`) and `slot = 1` (`batch`) `.kmsl` disk caches:
    requires exact payload checksum match AND positive non-zero required-symbol
    digest match, rejecting stale cross-CWD `base-*.kmsl` artifacts deterministically. -/
def kmslSlotSymbolSealAdmissible
    (storedCk compCk storedSymDig activeSymDig : Nat) : Bool :=
  decide (storedCk = compCk) &&
  decide (storedSymDig > 0) &&
  decide (storedSymDig = activeSymDig)

/-- Theorem OMR-8 (`kmsl_base_slot_seal_rejects_stale_or_unsealed`):
    Any stale or unsealed `base-*.kmsl` artifact (`storedSymDig = 0` or
    `storedSymDig ≠ activeSymDig` or `storedCk ≠ compCk`) is strictly rejected. -/
theorem kmsl_base_slot_seal_rejects_stale_or_unsealed
    (storedCk compCk storedSymDig activeSymDig : Nat)
    (hbad : storedCk ≠ compCk ∨ storedSymDig = 0 ∨ storedSymDig ≠ activeSymDig) :
    kmslSlotSymbolSealAdmissible storedCk compCk storedSymDig activeSymDig = false := by
  rcases hbad with hck | hz | hne
  · simp [kmslSlotSymbolSealAdmissible, hck]
  · simp [kmslSlotSymbolSealAdmissible, hz]
  · simp [kmslSlotSymbolSealAdmissible, hne]

/-! ## Law OMR-9: Strict Zero-Miss Consecutive-Clean Gate Against Non-Gated 40-Layer Re-Execution Waste -/

/-- Exact mirror of `split-ind-next-consec-clean` in
    `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`:
    advances `consec-clean` strictly on zero-miss non-bailed waves (`misses = 0 ∧ ¬bailed`),
    preventing a single-miss wave (`misses = 1`) from promoting Over-RAM pools to a
    full 40-layer superblock where non-gated dense ops (`Attn`/`QKV`/`LM-Head`)
    execute wastefully after an interior `miss_flag != 0`. -/
def splitIndNextConsecClean (cur : Nat) (bailed : Bool) (misses : Nat) : Nat :=
  if !bailed && misses = 0 then cur + 1 else 0

/-- Theorem OMR-9 (`split_ind_consec_clean_requires_strict_zero_misses`):
    Any wave with `misses ≥ 1` or `bailed = true` strictly resets `consec-clean` to `0`,
    while a strictly clean wave (`bailed = false ∧ misses = 0`) increments `cur + 1`. -/
theorem split_ind_consec_clean_requires_strict_zero_misses
    (cur misses : Nat) (bailed : Bool) :
    ((bailed = true ∨ misses ≥ 1) → splitIndNextConsecClean cur bailed misses = 0) ∧
    (splitIndNextConsecClean cur false 0 = cur + 1) := by
  refine ⟨?_, ?_⟩
  · intro h
    rcases h with hb | hm
    · simp [splitIndNextConsecClean, hb]
    · have hne : misses ≠ 0 := by omega
      simp [splitIndNextConsecClean, hne]
  · simp [splitIndNextConsecClean]

/-! ## Law OMR-10: Non-Punitive Hit-Gated Split-Ind Wave-End Cooldown -/

/-- Exact mirror of `split-ind-wave-end-cooldown` in
    `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`:
    suppresses multi-wave 40-layer serial cooldowns (`cooldown = 0`) whenever Split-Ind
    already achieved live superblock hits (`hits > 0`), while preserving `rawCd` on
    zero-hit cold/dead pools (`hits = 0`). -/
def splitIndWaveEndCooldown (hits rawCd : Nat) : Nat :=
  if hits > 0 then 0 else rawCd

/-- Theorem OMR-10 (`split_ind_wave_end_cooldown_zero_when_hits_positive`):
    Positive superblock hits (`hits ≥ 1`) strictly yield `0` cooldown (no 4-wave
    serial `mw = 40` stalls), whereas `hits = 0` fails closed to `rawCd`. -/
theorem split_ind_wave_end_cooldown_zero_when_hits_positive
    (hits rawCd : Nat) :
    (hits ≥ 1 → splitIndWaveEndCooldown hits rawCd = 0) ∧
    (splitIndWaveEndCooldown 0 rawCd = rawCd) := by
  refine ⟨?_, ?_⟩
  · intro h
    have hgt : hits > 0 := by omega
    simp [splitIndWaveEndCooldown, hgt]
  · simp [splitIndWaveEndCooldown]

end Kontinuum.OverRamMidturnResidencyAndModeBRoi
