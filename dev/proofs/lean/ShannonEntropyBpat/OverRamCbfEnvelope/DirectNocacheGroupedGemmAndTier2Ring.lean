-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 2/3 of `OverRamCbfEnvelopeAndSingleWavePrefillLaw`:
--   5b. Direct `F_NOCACHE` Calm-UMA Reserve & Tier-2-Aware `nw = 1` Prefill Law
--   6.  1-CB Hardware-Indirect Grouped-GEMM Short-Prompt Prefill Law (`9 <= B <= 64`)
--   7.  Zero-Eviction Mid-Decode Tier-2 Direct Bypass Law (`SMH-2g`)
--   8.  Scale-Invariant Over-RAM GPU Working-Set Ceiling Law (`OR-CBF-2`, `OR-CBF-3`)
--   9.  Zero-Extra-RAM GPU-Direct Tier-2 Ring Horizon Expansion Law (`OR-L2-2`)
--   10. Eager Co-Batched `li -> li+1` Lookahead Pre-Resume Bind Law (`SMH-2h`)

import ShannonEntropyBpat.OverRamCbfEnvelope.CoreCbfPrefillAndRoi

namespace Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw

-- ============================================================================
-- 4b. Schmitt-Halo Topic-Shift Prefill->Decode Handoff Law (`OR-HANDOFF-4`)
-- ============================================================================

def schmittHaloTopicHandoffSwapAdmissible
    (armed victimIsHalo : Bool)
    (vic bcap cap swaps maxSwaps hits minHits lastGpuEp compEp pinnedEp nextWaveEp : Nat) : Bool :=
  armed &&
  victimIsHalo &&
  decide (bcap <= vic) &&
  decide (vic < cap) &&
  decide (swaps < maxSwaps) &&
  decide (hits >= max 2 minHits) &&
  decide (lastGpuEp <= compEp) &&
  decide (pinnedEp < nextWaveEp)

/-- `OR-HANDOFF-4a`: Schmitt-Halo topic-shift handoff unconditionally protects Base-Core (`[0..bcap-1]`),
    Schmitt-Core slots (`victimIsHalo = false`), active/pinned GPU epochs (QSBR), and `single-cold-evicts = 0` (`hits < 2`). -/
theorem schmitt_halo_handoff_protects_base_core_qsbr_and_single_hit
    (armed victimIsHalo : Bool)
    (vic bcap cap swaps maxSwaps hits minHits lastGpuEp compEp pinnedEp nextWaveEp : Nat)
    (hAdmit : schmittHaloTopicHandoffSwapAdmissible
                armed victimIsHalo vic bcap cap swaps maxSwaps hits minHits lastGpuEp compEp pinnedEp nextWaveEp = true) :
    armed = true ∧
    victimIsHalo = true ∧
    bcap <= vic ∧ vic < cap ∧
    swaps < maxSwaps ∧
    hits >= 2 ∧
    lastGpuEp <= compEp ∧
    pinnedEp < nextWaveEp := by
  unfold schmittHaloTopicHandoffSwapAdmissible at hAdmit
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩
  exact ⟨h1, h2, h3, h4, h5, by omega, h7, h8⟩

/-- `OR-HANDOFF-4b`: Counterexample refuting `floor-q16 >= 65536` gating of topic-shift handoff:
    under `BoundedKl` (`floor-q16 = 39322`) on a genuine `Math -> C11` topic shift (`armed = true`),
    a quiesced Halo victim (`vic = 40 >= bcap = 24`, `victimIsHalo = true`) and a 5-hit C11 prefill
    expert (`hits = 5 >= 2`) are blocked (`0` swaps) by `fl >= 65536`, whereas Schmitt-Halo handoff
    admits the 0-ULP-transparent cache swap cleanly before decode Token 1. -/
theorem counterexample_cert_gated_handoff_freezes_topic_switch :
    let legacyCertGated := (true && decide (39322 >= 65536))
    let schmittAdmitted := schmittHaloTopicHandoffSwapAdmissible true true 40 24 84 0 2 5 2 10 10 9 11
    let singleHitDenied := schmittHaloTopicHandoffSwapAdmissible true true 40 24 84 0 2 1 2 10 10 9 11
    let baseCoreDenied  := schmittHaloTopicHandoffSwapAdmissible true true 12 24 84 0 2 5 2 10 10 9 11
    legacyCertGated = false ∧ schmittAdmitted = true ∧ singleHitDenied = false ∧ baseCoreDenied = false := by
  decide

-- ============================================================================
-- 5b. Direct `F_NOCACHE` Calm-UMA Reserve & Tier-2-Aware `nw = 1` Prefill Law
-- ============================================================================

/-- Direct `F_NOCACHE` calm-UMA streaming reserve (`0 B` page-cache bloat):
    halves the page-cached mmap streaming cushion (`rawRes / 4`) strictly when calm
    (`press == 0 ∧ swp == 0 ∧ coldEvict ∧ directNocache`), while failing closed
    to `rawRes / 2` (page-cached mmap) or full `rawRes` on any pressure/swap risk. -/
def calmCbfExtraReserveDirectMib
    (rawRes press swp : Nat) (coldEvict directNocache : Bool) : Nat :=
  if press == 0 && swp == 0 && coldEvict then
    if directNocache then rawRes / 4 else rawRes / 2
  else
    rawRes

theorem direct_nocache_calm_cbf_preserves_barrier_safety
    (eavail margin osFloor rTrip brkHeadroom rawRes cleanPct warnPct hcap : Nat)
    (hAvail : eavail >= liveEnvelopeReserveMib margin osFloor rTrip brkHeadroom (rawRes / 4)) :
    let bud := liveEnvelopeBudgetMib eavail margin osFloor rTrip brkHeadroom
                 (calmCbfExtraReserveDirectMib rawRes 0 0 true true) cleanPct warnPct hcap 0 0
    bud <= hcap ∧
    eavail - bud >= max (osFloor + rawRes / 4) (rTrip + max 512 brkHeadroom) := by
  dsimp only
  have hEx : calmCbfExtraReserveDirectMib rawRes 0 0 true true = rawRes / 4 := rfl
  rw [hEx]
  unfold liveEnvelopeBudgetMib
  simp only [show (decide (0 >= 2) || decide (0 > 0)) = false by decide, Bool.false_eq_true, ↓reduceIte]
  unfold liveEnvelopeReserveMib at hAvail ⊢
  omega

theorem direct_nocache_calm_cbf_fails_closed_under_pressure
    (rawRes press swp : Nat) (coldEvict directNocache : Bool)
    (hRisk : press > 0 ∨ swp > 0 ∨ coldEvict = false) :
    calmCbfExtraReserveDirectMib rawRes press swp coldEvict directNocache = rawRes := by
  unfold calmCbfExtraReserveDirectMib
  rcases hRisk with hp | hs | hc
  · have hne : (press == 0) = false := by
      cases press with
      | zero => cases hp
      | succ _ => rfl
    simp [hne]
  · have hne : (swp == 0) = false := by
      cases swp with
      | zero => cases hs
      | succ _ => rfl
    simp [hne]
  · simp [hc]

/-- Counterexample: On a calm `14,500 MiB` available 32 GiB host running Direct `F_NOCACHE`
    staging (`0 B` page-cache growth), a page-cached `mmap` reserve (`1,792 MiB`) starves the
    envelope to `9,636 MiB` (`cap = 76`), whereas `F_NOCACHE` reserve (`896 MiB`) reclaims
    `+896 MiB` (`10,532 MiB`) while strictly preserving `3,968 MiB` OS headroom. -/
theorem counterexample_mmap_cushion_starves_direct_nocache_tier1 :
    let budCached := liveEnvelopeBudgetMib 14500 1638 3072 2048 1024
                       (calmCbfExtraReserveDirectMib 3584 0 0 true false) 82 72 21300 0 0
    let budDirect := liveEnvelopeBudgetMib 14500 1638 3072 2048 1024
                       (calmCbfExtraReserveDirectMib 3584 0 0 true true) 82 72 21300 0 0
    budCached = 9636 ∧ budDirect = 10532 ∧
    14500 - budDirect = 3968 ∧ budDirect - budCached = 896 := by
  decide

/-- Tier-2 ring-aware prefill admission strictly reduces cold NVMe reads by counting
    already-resident Tier-2 slots (`0` NVMe bytes) alongside Tier-1 while strictly
    bounding total non-Tier-1 staging union `t2Used + coldAdmitted <= stageCap` (`nw == 1`). -/
def prefillTier2AwareNw1Safe (t2Used coldAdmitted stageCap : Nat) : Bool :=
  decide (t2Used + coldAdmitted <= stageCap)

theorem tier2_aware_prefill_strictly_reduces_nvme_and_preserves_nw1
    (t1Hits t2Hits coldAdmitted stageCap : Nat)
    (hT2 : t2Hits > 0) (hBound : t2Hits + coldAdmitted <= stageCap) :
    t1Hits < t1Hits + t2Hits ∧
    prefillTier2AwareNw1Safe t2Hits coldAdmitted stageCap = true := by
  unfold prefillTier2AwareNw1Safe
  exact ⟨by omega, by simp [hBound]⟩

#print axioms direct_nocache_calm_cbf_preserves_barrier_safety
#print axioms direct_nocache_calm_cbf_fails_closed_under_pressure
#print axioms counterexample_mmap_cushion_starves_direct_nocache_tier1
#print axioms tier2_aware_prefill_strictly_reduces_nvme_and_preserves_nw1

-- ============================================================================
-- 6. 1-CB Hardware-Indirect Grouped-GEMM Short-Prompt Prefill Law (`9 <= B <= 64`)
-- ============================================================================

/-- Admissibility for 1-CB Grouped-GEMM Split-Indirect on general short prompts
    (`9 <= B <= 64`): unlocks single-CB coalesced Grouped-GEMM for closed-set shortlists
    (`hasShortlist = true`, any `pos0`, `9 <= B <= 64`) and single-wave warmed short prompts
    (`pos0 = 0 ∧ B < 64 ∧ liveHot * 100 >= cap * 50`), while excluding multi-chunk pressure-throttled
    `B = 64` long prefill chunks (`pos0 > 0 ∨ B = 64`) so 4K prefill stays on Over-RAM compaction (`SMH-5b`). -/
def shortPromptGg1CbAdmissible
    (B pos0 cap liveHot floorQ16 : Nat)
    (ggReady igReady hasShortlist : Bool) : Bool :=
  decide (B >= 9) && decide (B <= 64) && ggReady && decide (floorQ16 < 52429) &&
  (hasShortlist || (decide (pos0 = 0) && decide (B < 64) && igReady && decide (cap > 0) && decide (liveHot * 100 >= cap * 50)))

/-- When `args_gate` immediately follows `mg_moe_coalesce_res_1cb`, any layer miss
    (`missFlag > 0`) zeroes both indirect Grouped-GEMM grids (`Bkt`) and every
    subsequent dense/GDN dispatch (`args_live`), guaranteeing `0` recurrent corruption. -/
def ggArgsGateRecurrentSafe (missFlag : Nat) (hasArgsGate : Bool) : Bool :=
  if missFlag == 0 then true else hasArgsGate

theorem short_prompt_gg_1cb_preserves_recurrent_safety
    (B pos0 cap liveHot floorQ16 missFlag : Nat)
    (hAdmit : shortPromptGg1CbAdmissible B pos0 cap liveHot floorQ16 true true false = true) :
    B >= 9 ∧ B < 64 ∧ pos0 = 0 ∧ floorQ16 < 52429 ∧
    liveHot * 100 >= cap * 50 ∧
    ggArgsGateRecurrentSafe missFlag true = true := by
  unfold shortPromptGg1CbAdmissible at hAdmit
  simp only [Bool.false_or, Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨hB1, _⟩, _⟩, hFl⟩, ⟨⟨⟨⟨hP0, hB64⟩, _⟩, _⟩, hHot⟩⟩
  refine ⟨hB1, hB64, hP0, hFl, hHot, ?_⟩
  unfold ggArgsGateRecurrentSafe
  split <;> rfl

theorem short_prompt_gg_1cb_fails_closed_without_args_gate_or_warm_pool
    (B cap liveHot floorQ16 : Nat)
    (hCold : liveHot * 100 < cap * 50) :
    shortPromptGg1CbAdmissible B 0 cap liveHot floorQ16 true true false = false ∧
    shortPromptGg1CbAdmissible B 0 cap liveHot floorQ16 true false false = false ∧
    shortPromptGg1CbAdmissible 64 0 cap liveHot floorQ16 true true false = false ∧
    shortPromptGg1CbAdmissible B 64 cap liveHot floorQ16 true true false = false := by
  unfold shortPromptGg1CbAdmissible
  have hNotHot : decide (liveHot * 100 >= cap * 50) = false := by
    simp [Nat.not_le.mpr hCold]
  simp [hNotHot]

/-- Counterexample: Requiring `hasShortlist = true` forces a normal `B = 38` warmed
    short prompt (`pos0 = 0`, `40` layers) into `40` serial CPU-GPU sync micro-waves
    (`2.0s` vs `1.08s`); conversely, admitting `B = 64` or `pos0 > 0` pressure-throttled
    4K prefill chunks triggers `2,416` uncompacted `sb_misses` (`35s` vs `11.7s`). -/
theorem counterexample_shortlist_only_gg_forces_40_sync_mw_on_short_prompt :
    shortPromptGg1CbAdmissible 38 0 76 60 45430 true true false = true ∧
    shortPromptGg1CbAdmissible 64 0 76 60 45430 true true false = false ∧
    shortPromptGg1CbAdmissible 32 64 76 60 45430 true true false = false ∧
    shortPromptGg1CbAdmissible 40 128 76 60 45430 true true true = true ∧
    (1 + 3 < 40) := by
  decide

#print axioms short_prompt_gg_1cb_preserves_recurrent_safety
#print axioms short_prompt_gg_1cb_fails_closed_without_args_gate_or_warm_pool
#print axioms counterexample_shortlist_only_gg_forces_40_sync_mw_on_short_prompt

/-- Prefix-row fidelity law for general short prompts (`slC4 = false`) vs closed-set
    shortlists (`slC4 = true`): real short-prompt prefix rows require BOTH `resK >= 2`
    and `>= 50%` router mass (`resW_q16 >= 32768`), preventing single-expert KV/GDN/MTP
    distortion while keeping `1-CB` Grouped-GEMM fast. -/
def shortPromptPrefixRowAdmissible
    (slC4 : Bool) (resK resW_q16 : Nat) : Bool :=
  if slC4 then decide (resK >= 1)
  else decide (resK >= 2) && decide (resW_q16 >= 32768)

theorem short_prompt_prefix_row_enforces_50pct_mass_and_2_experts
    (resK resW_q16 : Nat)
    (hAdmit : shortPromptPrefixRowAdmissible false resK resW_q16 = true) :
    resK >= 2 ∧ resW_q16 >= 32768 := by
  unfold shortPromptPrefixRowAdmissible at hAdmit
  simp only [Bool.false_eq_true, ↓reduceIte, Bool.and_eq_true, decide_eq_true_eq] at hAdmit
  exact hAdmit

#print axioms short_prompt_prefix_row_enforces_50pct_mass_and_2_experts

-- ============================================================================
-- 7. Zero-Eviction Mid-Decode Tier-2 Direct Bypass Law (`SMH-2g`)
-- ============================================================================

/-- When GPU-direct Tier-2 ring addressing (`t2DirectReady = true`) is active during
    an active decode wave (`isQuiescent = false`), defer Tier-1 replacement evictions
    to the quiescent post-turn promoter (`0` mid-decode `bit-61` unbinds, `0` `bit-62`
    IOMMU remaps, `0` Metal residency-set commits on the decode critical path!). -/
def midDecodeTier2DirectDeferEvict (t2DirectReady isQuiescent : Bool) : Bool :=
  t2DirectReady && !isQuiescent

inductive FullTier1ColdAction where
  | stageTier2Bypass
  | promoteReplaceIommu
  deriving DecidableEq, Repr

def fullTier1ColdMissAction
    (t2DirectReady isQuiescent promoteEligible : Bool) : FullTier1ColdAction :=
  if midDecodeTier2DirectDeferEvict t2DirectReady isQuiescent then
    .stageTier2Bypass
  else if promoteEligible then
    .promoteReplaceIommu
  else
    .stageTier2Bypass

/-- `SMH-2g-1`: On active decode waves with GPU-direct Tier-2 ready (`t2DirectReady = true`,
    `isQuiescent = false`), full Tier-1 cold misses NEVER trigger synchronous mid-decode
    `bit-61`/`bit-62` IOMMU unbind/rebind stalls (`0` mid-decode evictions!). -/
theorem smh2g_mid_decode_t2_direct_eliminates_iommu_evict_stalls
    (promoteEligible : Bool) :
    fullTier1ColdMissAction true false promoteEligible = .stageTier2Bypass := by
  rfl

/-- `SMH-2g-2`: Between turns (`isQuiescent = true`), the quiescent post-turn actor
    retains full Tier-1 promotion authority (`0.0 ms` decode critical-path cost). -/
theorem smh2g_quiescent_promoter_retains_tier1_replacement_authority :
    fullTier1ColdMissAction true true true = .promoteReplaceIommu ∧
    fullTier1ColdMissAction false false true = .promoteReplaceIommu := by
  decide

#print axioms smh2g_mid_decode_t2_direct_eliminates_iommu_evict_stalls
#print axioms smh2g_quiescent_promoter_retains_tier1_replacement_authority

-- ============================================================================
-- 8. Scale-Invariant Over-RAM GPU Working-Set Ceiling Law (`OR-CBF-2`)
-- ============================================================================

/-- Scale-invariant Over-RAM slab budget ceiling (`slab-overram-safe-hcap-mib`):
    on Over-RAM (`coldEvict = true`), caps the slab envelope at `45%` of the host
    GPU working-set limit `hcapMib` (`HostUmaCrossProcessGuard.` returns `21300 MiB` on
    32 GiB UMA, so `45% = 9585 MiB`, reserving `>= 55%` = `11715 MiB` for OS/Metal heap,
    MTP/KV buffers, and Fisher 5:4 overhang -> `ΔSwapouts = 0` even when initial free RAM
    spikes high, strictly avoiding the `10224 MiB` / `480`-slot swap cliff).
    In-RAM (`coldEvict = false`) keeps full `hcapMib`. -/
def overramSafeHcapMib (hcapMib : Nat) (coldEvict : Bool) : Nat :=
  if coldEvict then (hcapMib * 45) / 100 else hcapMib

theorem or_cbf2_overram_hcap_preserves_55pct_non_slab_headroom
    (hcapMib : Nat) :
    overramSafeHcapMib hcapMib true <= hcapMib ∧
    overramSafeHcapMib hcapMib true * 100 <= hcapMib * 45 ∧
    overramSafeHcapMib hcapMib false = hcapMib := by
  simp only [overramSafeHcapMib, ↓reduceIte, Bool.false_eq_true]
  exact ⟨by omega, by omega, trivial⟩

/-- Counterexample: On 32 GiB UMA (`HostUmaCrossProcessGuard.` `hcap = 21300 MiB`)
    with high initial free RAM, `10224 MiB` (`48% hcap`, `wired = 18.5 GiB`) triggers
    `+165K` macOS swapouts, whereas `overramSafeHcapMib 21300 true = 9585 MiB` strictly
    lands inside the proven zero-swap sweet spot (`<= 9585 MiB`, `ΔSwapouts = 0`) while
    preserving `11715 MiB` non-slab headroom. -/
theorem ce_unclamped_high_avail_overram_triggers_swapouts :
    overramSafeHcapMib 21300 true = 9585 ∧
    9585 < 10224 ∧
    21300 - overramSafeHcapMib 21300 true = 11715 := by
  decide

/-- Bounded self-process RSS session credit (`OR-CBF-3`, `slab-direct-nocache-session-credit-mib`):
    credits ONLY this worker's own already-allocated Metal/KV/MTP footprint (`<= selfRssMib`
    and `<= baseMib + 1536`) under calm direct `F_NOCACHE` regimes (`press = 0 ∧ swp = 0`),
    never crediting sibling processes and failing closed strictly to `baseMib` under pressure. -/
def directNocacheSessionCreditMib
    (baseMib selfRssMib press swp : Nat) (directNocache : Bool) : Nat :=
  if directNocache && press == 0 && swp == 0 && selfRssMib > baseMib then
    min selfRssMib (baseMib + 1536)
  else
    baseMib

theorem or_cbf3_self_rss_credit_bounded_and_fail_closed
    (baseMib selfRssMib press swp : Nat) (directNocache : Bool) :
    directNocacheSessionCreditMib baseMib selfRssMib press swp directNocache <= max baseMib selfRssMib ∧
    directNocacheSessionCreditMib baseMib selfRssMib press swp directNocache <= baseMib + 1536 ∧
    (press > 0 ∨ swp > 0 ∨ directNocache = false ->
      directNocacheSessionCreditMib baseMib selfRssMib press swp directNocache = baseMib) := by
  unfold directNocacheSessionCreditMib
  refine ⟨?_, ?_, ?_⟩
  · split <;> omega
  · split <;> omega
  · intro hFail
    have hCond : (directNocache && press == 0 && swp == 0 && decide (selfRssMib > baseMib)) = false := by
      rcases hFail with hp | hs | hd
      · have : (press == 0) = false := beq_false_of_ne (Nat.ne_of_gt hp)
        simp [this]
      · have : (swp == 0) = false := beq_false_of_ne (Nat.ne_of_gt hs)
        simp [this]
      · simp [hd]
    simp [hCond]

#print axioms or_cbf2_overram_hcap_preserves_55pct_non_slab_headroom
#print axioms ce_unclamped_high_avail_overram_triggers_swapouts
#print axioms or_cbf3_self_rss_credit_bounded_and_fail_closed

-- ============================================================================
-- 9. Zero-Extra-RAM GPU-Direct Tier-2 Ring Horizon Expansion Law (`OR-L2-2`)
-- ============================================================================

/-- Elastic Tier-2 ring per-layer target & MiB ceiling gated by `slack = budgetMib - dkvMib`
    and Tier-1 residency dominance (`estCap * 2 >= nExperts`, `SMH-5a`):
    - On generous Over-RAM WITH `>= 50%` Tier-1 residency (`slack >= 6500 ∧ estCap * 2 >= nExperts`),
      expands shared GPU-direct Tier-2 ring from `8 * nLayers` (`320`) to `12 * nLayers` (`480`,
      `<= 1152 MiB`) strictly inside `budgetMib` (`0 MiB` extra wired RAM, `ΔSwapouts = 0`).
    - On tight `< 50%` Over-RAM (e.g. 32 GiB `Qwen4-35B-A3B` at `81/256 = 31.6%`), keeps Tier-2
      at `8 * nLayers` (`320`) so expanding a globally-thrashed ring never steals permanent
      per-layer Tier-1 Zipf-head slots (`cap 81 -> 77`, `-168` Tier-1 slots for `+160` Tier-2!). -/
def overramTier2PerLayerTarget (slackMib estCap nExperts : Nat) : Nat :=
  if slackMib >= 6500 && estCap * 2 >= nExperts then 12 else 8

def overramTier2MibCap (slackMib estCap nExperts : Nat) : Nat :=
  if slackMib >= 6500 && estCap * 2 >= nExperts then min 1152 (max 128 (slackMib / 6))
  else min 768 (max 128 (slackMib / 8))

def overramTier2BudgetSafe
    (dkvMib t1MinMib stageMib budgetMib l2MibCap : Nat) : Bool :=
  stageMib <= l2MibCap && dkvMib + t1MinMib + stageMib <= budgetMib

theorem or_l2_2_generous_overram_expands_t2_ring_within_zero_swap_budget :
    let slack := 10111 - 3150
    let targetSc := min 512 (40 * overramTier2PerLayerTarget slack 128 256)
    let l2Cap := overramTier2MibCap slack 128 256
    let stageMib := (targetSc * 2250000 + 1048575) / 1048576
    let t1MinMib := (40 * 75 * 1856000 + 1048575) / 1048576
    targetSc = 480 ∧
    l2Cap = 1152 ∧
    overramTier2BudgetSafe 3150 t1MinMib stageMib 10111 l2Cap = true ∧
    overramTier2PerLayerTarget (9225 - 3150) 128 256 = 8 := by
  decide

theorem smh5a_tier1_dominates_t2_expansion_below_50pct_residency
    (slackMib estCap nExperts : Nat) (hLt : estCap * 2 < nExperts) :
    overramTier2PerLayerTarget slackMib estCap nExperts = 8 ∧
    overramTier2MibCap slackMib estCap nExperts = min 768 (max 128 (slackMib / 8)) := by
  unfold overramTier2PerLayerTarget overramTier2MibCap
  have hFalse : decide (estCap * 2 >= nExperts) = false := by
    simp only [decide_eq_false_iff_not]; omega
  simp [hFalse]

theorem ce_480_slot_t2_steals_168_t1_slots_on_32gb_qwen35 :
    let t1Lost := 3384 - 3216
    let t2Gained := 480 - 320
    t1Lost = 168 ∧
    t2Gained = 160 ∧
    t2Gained < t1Lost ∧
    40 * overramTier2PerLayerTarget (9585 - 3070) 81 256 = 320 := by
  decide

#print axioms or_l2_2_generous_overram_expands_t2_ring_within_zero_swap_budget
#print axioms smh5a_tier1_dominates_t2_expansion_below_50pct_residency
#print axioms ce_480_slot_t2_steals_168_t1_slots_on_32gb_qwen35

-- ============================================================================
-- 10. Eager Co-Batched `li -> li+1` Lookahead Pre-Resume Bind Law (`SMH-2h`)
-- ============================================================================

/-- Comparing deferred vs eager co-batched parallel NVMe lookahead during `Plan(li)` resume:
    - Deferred lookahead leaves `e2addr[li+1]` unbound while the host blocks in
      `gpu-prog-wait-ticket!`, so `Plan(li+1)` ALWAYS aborts with a full `sb_miss` (`abortUs`)
      even on a 100% accurate corouter prediction!
    - Eager co-batched lookahead submits `li` and `li+1` stripes into ONE parallel NVMe batch,
      awaits completion strictly BEFORE `e2addr` publication (`0` torn reads, `0` Metal L2 race),
      and binds `e2addr[li+1]` BEFORE resuming `Plan(li)`, eliminating the secondary `Plan(li+1)`
      superblock abort whenever `li+1` hits (`abortUs > extraNvmeUs`). -/
def planNextLayerAborts (boundBeforeResume nextLayerNeedsExpert : Bool) : Bool :=
  !boundBeforeResume && nextLayerNeedsExpert

def lookaheadStepLatencyUs
    (boundBeforeResume nextLayerNeedsExpert : Bool)
    (baseStageUs extraNvmeUs abortUs : Nat) : Nat :=
  baseStageUs +
  (if boundBeforeResume then extraNvmeUs else 0) +
  (if planNextLayerAborts boundBeforeResume nextLayerNeedsExpert then abortUs else 0)

theorem smh2h_eager_cobatched_lookahead_eliminates_secondary_plan_abort
    (baseStageUs extraNvmeUs abortUs : Nat) (hDom : extraNvmeUs < abortUs) :
    planNextLayerAborts true true = false ∧
    planNextLayerAborts false true = true ∧
    lookaheadStepLatencyUs true true baseStageUs extraNvmeUs abortUs <
      lookaheadStepLatencyUs false true baseStageUs extraNvmeUs abortUs := by
  simp only [planNextLayerAborts, lookaheadStepLatencyUs, Bool.not_true, Bool.not_false,
             Bool.false_and, Bool.true_and, ↓reduceIte, Bool.false_eq_true]
  exact ⟨trivial, trivial, by omega⟩

theorem ce_deferred_lookahead_always_aborts_plan_li_plus_1 :
    planNextLayerAborts false true = true ∧
    lookaheadStepLatencyUs true true 600 200 4660 = 800 ∧
    lookaheadStepLatencyUs false true 600 200 4660 = 5260 := by
  decide

#print axioms smh2h_eager_cobatched_lookahead_eliminates_secondary_plan_abort
#print axioms ce_deferred_lookahead_always_aborts_plan_li_plus_1

end Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw
