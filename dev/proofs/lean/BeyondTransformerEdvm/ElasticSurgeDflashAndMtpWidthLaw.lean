import BeyondTransformerEdvm.SurgeRefreshAndMtpWaveLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Machine-Adaptive DFlash Elastic Admission, Fused-MoE K-Scaled Shannon
Working-Set Single-CB, Surge-Backed DFlash Speculative Fastpath, and
Partial-Surge Split-Ind MTP Width Cap (`ESD-1..ESD-4`).

Eliminates:
  1. The hardcoded `6144 MiB` Base-Floor DFlash kill-switch that disabled
     `~360 MiB` block-diffusion drafters under adaptive `3.6 GiB` Base Floor.
  2. The `E`-percentage `25%` Fused-MoE Single-CB cliff (e.g., `30/128 = 23.4%`
     missing `32/128` by 2 experts and forcing 30-layer sync fallback).
  3. Cold-SSD Over-RAM DFlash penalties while Ontology-Intent Elastic Surge +
     Tier-2 direct GPU ring + Coalesced indirect kernels are resident.
  4. Partial-Surge Split-Ind `B = 3` over-probing (`127 ms` multi-layer misses
     vs `44 ms` `B = 2` 1-CB) and per-turn silicon EWMA wipes.
-/

namespace BeyondTransformerEdvm.ElasticSurgeDflashAndMtpWidthLaw

/-! ## ESD-1: Machine-Adaptive DFlash Elastic Admission -/

/-- Machine-adaptive admission for mounting a lightweight block-diffusion
    drafter alongside a LUMI bounded Base Floor (`0` hardcoded RAM ceilings). -/
def esdDflashLoadAdmissible
    (hasCkpt : Bool) (totalRamMib availMib baseFloorMib dflashRamMib
     pressureLevel swapoutPps : Nat) : Bool :=
  let hwSafe := (totalRamMib * 65) / 100
  let osReserve := (totalRamMib * 10) / 100
  hasCkpt &&
  (pressureLevel == 0) &&
  (swapoutPps == 0) &&
  (0 < totalRamMib) &&
  (0 < dflashRamMib) &&
  (baseFloorMib + dflashRamMib <= hwSafe) &&
  (dflashRamMib + osReserve <= availMib)

theorem esd_dflash_zero_on_pressure_or_swap
    (hasCkpt : Bool) (tr av bf df prs swp : Nat)
    (h : 0 < prs ∨ 0 < swp) :
    esdDflashLoadAdmissible hasCkpt tr av bf df prs swp = false := by
  unfold esdDflashLoadAdmissible
  rcases h with hp | hs
  · have hne : (prs == 0) = false := by simp [Nat.ne_of_gt hp]
    simp [hne]
  · have hne : (swp == 0) = false := by simp [Nat.ne_of_gt hs]
    simp [hne]

theorem esd_dflash_hw_ceiling_conserved
    (hasCkpt : Bool) (tr av bf df prs swp : Nat)
    (hOk : esdDflashLoadAdmissible hasCkpt tr av bf df prs swp = true) :
    bf + df <= (tr * 65) / 100 := by
  unfold esdDflashLoadAdmissible at hOk
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hOk
  exact hOk.1.2

theorem esd_dflash_os_headroom_preserved
    (hasCkpt : Bool) (tr av bf df prs swp : Nat)
    (hOk : esdDflashLoadAdmissible hasCkpt tr av bf df prs swp = true) :
    df + (tr * 10) / 100 <= av := by
  unfold esdDflashLoadAdmissible at hOk
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hOk
  exact hOk.2

theorem esd_dflash_monotone_in_avail
    (hasCkpt : Bool) (tr av1 av2 bf df prs swp : Nat)
    (hLe : av1 <= av2)
    (hOk : esdDflashLoadAdmissible hasCkpt tr av1 bf df prs swp = true) :
    esdDflashLoadAdmissible hasCkpt tr av2 bf df prs swp = true := by
  unfold esdDflashLoadAdmissible at hOk ⊢
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hOk ⊢
  exact ⟨hOk.1, Nat.le_trans hOk.2 hLe⟩

/-- Concrete witness: a `384 MiB` drafter is strictly admitted alongside a
    `3686 MiB` adaptive Base Floor on a calm `32 GiB` host (`10 GiB` avail),
    refuting the legacy hardcoded `6144 MiB` Base-Floor cliff. -/
theorem esd_dflash_adaptive_3686_admitted :
    esdDflashLoadAdmissible true 32768 10240 3686 384 0 0 = true := by
  native_decide

/-! ## ESD-2: Fused-MoE K-Scaled Shannon Working-Set Single-CB Admission -/

/-- Unified `B in 1..16` Fused-MoE Single-CB admission under active Ontology-Intent
    Elastic Surge + Tier-2 direct GPU ring. Scale-invariant in `topK` (`surge >= K`
    and `eff >= 2*K`), subsuming the legacy `25% * E` threshold. -/
def esdFusedSurgeSingleCbAdmissible
    (closed hasRecurrent t2Ready : Bool)
    (batch maxBatch cooldown surgeLive effLive nExperts topK : Nat) : Bool :=
  (!closed) &&
  (!hasRecurrent) &&
  t2Ready &&
  (1 <= batch) &&
  (batch <= Nat.min 16 maxBatch) &&
  (cooldown == 0) &&
  (0 < surgeLive) &&
  (0 < nExperts) &&
  (0 < topK) &&
  (topK <= effLive) &&
  ((nExperts * 25 <= effLive * 100) ||
   ((topK <= surgeLive) && (topK * 2 <= effLive)))

theorem esd_fused_surge_rejects_prefill
    (closed hasRec t2 : Bool) (b mb cd sl ef ne tk : Nat)
    (hBig : 16 < b) :
    esdFusedSurgeSingleCbAdmissible closed hasRec t2 b mb cd sl ef ne tk = false := by
  unfold esdFusedSurgeSingleCbAdmissible
  have hMin : Nat.min 16 mb <= 16 := Nat.min_le_left 16 mb
  have hGt : ¬ (b <= Nat.min 16 mb) := by omega
  simp [hGt]

theorem esd_fused_surge_rejects_closed_or_recurrent
    (closed hasRec t2 : Bool) (b mb cd sl ef ne tk : Nat)
    (hBad : closed = true ∨ hasRec = true) :
    esdFusedSurgeSingleCbAdmissible closed hasRec t2 b mb cd sl ef ne tk = false := by
  unfold esdFusedSurgeSingleCbAdmissible
  rcases hBad with hc | hr
  · simp [hc]
  · simp [hr]

theorem esd_fused_surge_requires_active_surge
    (closed hasRec t2 : Bool) (b mb cd ef ne tk : Nat) :
    esdFusedSurgeSingleCbAdmissible closed hasRec t2 b mb cd 0 ef ne tk = false := by
  unfold esdFusedSurgeSingleCbAdmissible
  simp

theorem esd_fused_surge_monotone_in_residency
    (closed hasRec t2 : Bool) (b mb cd sl1 sl2 ef1 ef2 ne tk : Nat)
    (hSl : sl1 <= sl2) (hEf : ef1 <= ef2)
    (hOk : esdFusedSurgeSingleCbAdmissible closed hasRec t2 b mb cd sl1 ef1 ne tk = true) :
    esdFusedSurgeSingleCbAdmissible closed hasRec t2 b mb cd sl2 ef2 ne tk = true := by
  unfold esdFusedSurgeSingleCbAdmissible at hOk ⊢
  simp only [Bool.and_eq_true, Bool.or_eq_true, Bool.not_eq_true',
             beq_iff_eq, decide_eq_true_eq] at hOk ⊢
  refine ⟨⟨⟨⟨⟨⟨⟨⟨⟨⟨hOk.1.1.1.1.1.1.1.1.1.1, hOk.1.1.1.1.1.1.1.1.1.2⟩,
                 hOk.1.1.1.1.1.1.1.1.2⟩,
                hOk.1.1.1.1.1.1.1.2⟩,
               hOk.1.1.1.1.1.1.2⟩,
              hOk.1.1.1.1.1.2⟩,
             Nat.lt_of_lt_of_le hOk.1.1.1.1.2 hSl⟩,
            hOk.1.1.1.2⟩,
           hOk.1.1.2⟩,
          Nat.le_trans hOk.1.2 hEf⟩, ?_⟩
  rcases hOk.2 with hPct | ⟨hS, hE⟩
  · left
    exact Nat.le_trans hPct (Nat.mul_le_mul_right 100 hEf)
  · right
    exact ⟨Nat.le_trans hS hSl, Nat.le_trans hE hEf⟩

/-- Concrete witness: `8 + 22 = 30 / 128` (`23.4% < 25%`) is strictly admitted
    for BOTH `B = 1` and `B = 8` coalesced Single-CB, closing the 2-expert cliff. -/
theorem esd_fused_surge_30_of_128_admitted :
    esdFusedSurgeSingleCbAdmissible false false true 8 16 0 22 30 128 8 = true := by
  native_decide

/-! ## ESD-3: Surge-Backed DFlash Speculative Fastpath Admission -/

/-- Admits full coalesced DFlash speculative tree width (lifting cold-SSD `50x`
    penalties and `75%` cliffs) whenever either full In-RAM strided residency is
    active OR calm Ontology-Intent Elastic Surge + Tier-2 + Coalesced Indirect
    kernels cover `surge >= K` and `eff >= 2*K`. Fails closed instantaneously
    when Surge contracts or OS memory pressure/swapout appears. -/
def esdSurgeDflashFastpathAdmissible
    (inramStrided t2Ready coalReady : Bool)
    (pressureLevel swapoutPps surgeLive effLive nExperts topK : Nat) : Bool :=
  inramStrided ||
  (t2Ready &&
   coalReady &&
   (pressureLevel == 0) &&
   (swapoutPps == 0) &&
   (0 < nExperts) &&
   (0 < topK) &&
   (topK <= surgeLive) &&
   (topK * 2 <= effLive))

theorem esd_surge_dflash_inram_always_admitted
    (t2 coal : Bool) (prs swp sl ef ne tk : Nat) :
    esdSurgeDflashFastpathAdmissible true t2 coal prs swp sl ef ne tk = true := by
  simp [esdSurgeDflashFastpathAdmissible]

theorem esd_surge_dflash_fails_closed_on_pressure_or_swap
    (t2 coal : Bool) (prs swp sl ef ne tk : Nat)
    (h : 0 < prs ∨ 0 < swp) :
    esdSurgeDflashFastpathAdmissible false t2 coal prs swp sl ef ne tk = false := by
  unfold esdSurgeDflashFastpathAdmissible
  rcases h with hp | hs
  · have hne : (prs == 0) = false := by simp [Nat.ne_of_gt hp]
    simp [hne]
  · have hne : (swp == 0) = false := by simp [Nat.ne_of_gt hs]
    simp [hne]

theorem esd_surge_dflash_fails_closed_when_contracted
    (t2 coal : Bool) (prs swp ef ne tk : Nat) :
    esdSurgeDflashFastpathAdmissible false t2 coal prs swp 0 ef ne tk = false := by
  unfold esdSurgeDflashFastpathAdmissible
  by_cases htk : 0 < tk
  · have hle : ¬ (tk <= 0) := by omega
    simp [htk, hle]
  · simp [htk]

theorem esd_surge_dflash_monotone_in_working_set
    (ir t2 coal : Bool) (prs swp sl1 sl2 ef1 ef2 ne tk : Nat)
    (hSl : sl1 <= sl2) (hEf : ef1 <= ef2)
    (hOk : esdSurgeDflashFastpathAdmissible ir t2 coal prs swp sl1 ef1 ne tk = true) :
    esdSurgeDflashFastpathAdmissible ir t2 coal prs swp sl2 ef2 ne tk = true := by
  unfold esdSurgeDflashFastpathAdmissible at hOk ⊢
  cases ir
  · simp only [Bool.false_or, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hOk ⊢
    exact ⟨⟨⟨⟨⟨⟨⟨hOk.1.1.1.1.1.1.1, hOk.1.1.1.1.1.1.2⟩,
                 hOk.1.1.1.1.1.2⟩,
                hOk.1.1.1.1.2⟩,
               hOk.1.1.1.2⟩,
              hOk.1.1.2⟩,
             Nat.le_trans hOk.1.2 hSl⟩,
           Nat.le_trans hOk.2 hEf⟩
  · simp

/-! ## ESD-4: Partial-Surge MTP Rollout Cap & Cross-Turn Calibration Retention -/

/-- Bounds Over-RAM Split-Ind MTP rollout to `1` (`B = 2` 1-CB wave) whenever
    active Elastic Surge covers `< 25%` of total experts (`effLive * 100 < 25 * E`),
    preventing `B = 3` wave-union cold-miss explosions while preserving In-RAM and
    high-residency (`>= 25%`) multi-step rollouts unchanged. -/
def esdSurgeMtpRolloutCap
    (overRam splitIndReady : Bool)
    (cfgRoll entRoll surgeLive effLive nExperts : Nat) : Nat :=
  if !overRam then
    entRoll
  else if !splitIndReady then
    Nat.min entRoll 1
  else if (0 < surgeLive) && (0 < nExperts) && (effLive * 100 < nExperts * 25) then
    Nat.min (Nat.max 1 entRoll) 1
  else
    Nat.max entRoll (Nat.min cfgRoll 2)

/-- Cross-turn silicon MTP latency EWMA retention predicate: keeps measured
    `B = 2 / B = 3` latency EWMAs across same-regime turns and resets cleanly
    on KV-regime recalibration, OS pressure, or swapout. -/
def esdMtpPreserveEwma
    (residencyImproved recalPending : Bool)
    (pressureLevel swapoutPps : Nat) : Bool :=
  residencyImproved && (!recalPending) && (pressureLevel == 0) && (swapoutPps == 0)

theorem esd_surge_mtp_inram_unchanged
    (spl : Bool) (cfg ent sl ef ne : Nat) :
    esdSurgeMtpRolloutCap false spl cfg ent sl ef ne = ent := by
  simp [esdSurgeMtpRolloutCap]

theorem esd_surge_mtp_partial_surge_bounds_to_b2
    (cfg ent sl ef ne : Nat)
    (hSl : 0 < sl) (hNe : 0 < ne) (hPart : ef * 100 < ne * 25) :
    esdSurgeMtpRolloutCap true true cfg ent sl ef ne <= 1 := by
  unfold esdSurgeMtpRolloutCap
  have hCond : ((0 < sl) && (0 < ne) && (ef * 100 < ne * 25)) = true := by
    simp [hSl, hNe, hPart]
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, hCond]
  exact Nat.min_le_right _ _

theorem esd_surge_mtp_partial_surge_exact_one
    (cfg ent sl ef ne : Nat)
    (hSl : 0 < sl) (hNe : 0 < ne) (hPart : ef * 100 < ne * 25) :
    esdSurgeMtpRolloutCap true true cfg ent sl ef ne = 1 := by
  unfold esdSurgeMtpRolloutCap
  have hCond : ((0 < sl) && (0 < ne) && (ef * 100 < ne * 25)) = true := by
    simp [hSl, hNe, hPart]
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, hCond]
  exact Nat.min_eq_right (Nat.le_max_left 1 ent)

theorem esd_mtp_ewma_resets_on_recal_or_pressure
    (imp recal : Bool) (prs swp : Nat)
    (h : recal = true ∨ 0 < prs ∨ 0 < swp) :
    esdMtpPreserveEwma imp recal prs swp = false := by
  unfold esdMtpPreserveEwma
  rcases h with hr | hp | hs
  · simp [hr]
  · have hne : (prs == 0) = false := by simp [Nat.ne_of_gt hp]
    simp [hne]
  · have hne : (swp == 0) = false := by simp [Nat.ne_of_gt hs]
    simp [hne]

/-- Concrete witness: `35.6 GiB` Split-MoE under partial Surge (`34/256 = 13.3%`)
    locks rollout to `1` (`B = 2` 1-CB) even when `cfgRoll = 2`, while `>= 25%`
    residency (`64/256`) preserves `B = 3` capability. -/
theorem esd_surge_mtp_qwen35b_partial_vs_warm :
    esdSurgeMtpRolloutCap true true 2 2 26 34 256 = 1 ∧
    esdSurgeMtpRolloutCap true true 2 1 56 64 256 = 2 := by
  native_decide

/-! ## ESD-5: K-Scaled Shannon Working-Set Surge Slot Target -/

/-- Computes the initial Elastic Surge slot allocation target bounded strictly
    by the `OEH-1` hardware-adaptive safe ceiling `scap`. Allocates `0` slots
    under OS pressure (`scap = 0`) or cold unobserved concepts (`observedMaxC = 0`),
    and otherwise targets `max(observedMaxC + max(1, topK), 3 * max(1, topK),
    ceil(25% * nExperts) - baseCap)` clamped by `scap`, preventing short Turn-1
    prompts from starving Surge below the `25%` Shannon Single-CB inflection. -/
def esdSurgeWorkingSetSlotTarget
    (scap baseCap nExperts topK observedMaxC : Nat) : Nat :=
  if scap = 0 ∨ observedMaxC = 0 then
    0
  else
    let kMin := if topK = 0 then 1 else topK
    let obsNeed := observedMaxC + kMin
    let kWorkingSet := kMin * 3
    let quarterFloor := (nExperts * 25 + 99) / 100
    let quarterExtra := if baseCap < quarterFloor then quarterFloor - baseCap else 0
    let target := Nat.max obsNeed (Nat.max kWorkingSet quarterExtra)
    Nat.min scap target

theorem esd5_zero_when_pressure_or_unobserved
    (scap baseCap nExperts topK observedMaxC : Nat)
    (h : scap = 0 ∨ observedMaxC = 0) :
    esdSurgeWorkingSetSlotTarget scap baseCap nExperts topK observedMaxC = 0 := by
  unfold esdSurgeWorkingSetSlotTarget
  simp [h]

theorem esd5_bounded_by_scap
    (scap baseCap nExperts topK observedMaxC : Nat) :
    esdSurgeWorkingSetSlotTarget scap baseCap nExperts topK observedMaxC <= scap := by
  unfold esdSurgeWorkingSetSlotTarget
  by_cases h : scap = 0 ∨ observedMaxC = 0
  · simp [h]
  · simp only [h, ↓reduceIte]
    exact Nat.min_le_left _ _

theorem esd5_covers_observed_plus_k
    (scap baseCap nExperts topK observedMaxC : Nat)
    (hScap : 0 < scap) (hObs : 0 < observedMaxC) :
    Nat.min scap (observedMaxC + (if topK = 0 then 1 else topK)) <=
      esdSurgeWorkingSetSlotTarget scap baseCap nExperts topK observedMaxC := by
  unfold esdSurgeWorkingSetSlotTarget
  have hNot : ¬ (scap = 0 ∨ observedMaxC = 0) := by omega
  simp only [hNot, ↓reduceIte]
  exact Nat.le_min.mpr
    ⟨Nat.min_le_left _ _,
     Nat.le_trans (Nat.min_le_right _ _) (Nat.le_max_left _ _)⟩

theorem esd5_reaches_quarter_when_scap_allows
    (scap baseCap nExperts topK observedMaxC : Nat)
    (hObs : 0 < observedMaxC)
    (hHeadroom : (nExperts * 25 + 99) / 100 <= baseCap + scap) :
    (nExperts * 25 + 99) / 100 <=
      baseCap + esdSurgeWorkingSetSlotTarget scap baseCap nExperts topK observedMaxC := by
  unfold esdSurgeWorkingSetSlotTarget
  by_cases hScap : scap = 0
  · subst hScap
    simp at hHeadroom ⊢
    exact hHeadroom
  · have hNot : ¬ (scap = 0 ∨ observedMaxC = 0) := by omega
    simp only [hNot, ↓reduceIte]
    have hGe : (if baseCap < (nExperts * 25 + 99) / 100
                then (nExperts * 25 + 99) / 100 - baseCap else 0) <=
        Nat.max (observedMaxC + (if topK = 0 then 1 else topK))
          (Nat.max ((if topK = 0 then 1 else topK) * 3)
            (if baseCap < (nExperts * 25 + 99) / 100
             then (nExperts * 25 + 99) / 100 - baseCap else 0)) :=
      Nat.le_trans (Nat.le_max_right _ _) (Nat.le_max_right _ _)
    have hQle : (if baseCap < (nExperts * 25 + 99) / 100
                 then (nExperts * 25 + 99) / 100 - baseCap else 0) <= scap := by
      by_cases hlt : baseCap < (nExperts * 25 + 99) / 100
      · simp only [hlt, ↓reduceIte]; omega
      · simp only [hlt, ↓reduceIte]; exact Nat.zero_le scap
    have hMinGe : (if baseCap < (nExperts * 25 + 99) / 100
                   then (nExperts * 25 + 99) / 100 - baseCap else 0) <=
        Nat.min scap
          (Nat.max (observedMaxC + (if topK = 0 then 1 else topK))
            (Nat.max ((if topK = 0 then 1 else topK) * 3)
              (if baseCap < (nExperts * 25 + 99) / 100
               then (nExperts * 25 + 99) / 100 - baseCap else 0))) :=
      Nat.le_min.mpr ⟨hQle, hGe⟩
    by_cases hlt : baseCap < (nExperts * 25 + 99) / 100
    · simp only [hlt, ↓reduceIte] at hMinGe ⊢
      omega
    · omega

theorem esd5_monotone_in_scap
    (scap1 scap2 baseCap nExperts topK observedMaxC : Nat)
    (hLe : scap1 <= scap2) :
    esdSurgeWorkingSetSlotTarget scap1 baseCap nExperts topK observedMaxC <=
      esdSurgeWorkingSetSlotTarget scap2 baseCap nExperts topK observedMaxC := by
  unfold esdSurgeWorkingSetSlotTarget
  by_cases h1 : scap1 = 0 ∨ observedMaxC = 0
  · simp [h1]
  · have h2 : ¬ (scap2 = 0 ∨ observedMaxC = 0) := by omega
    simp only [h1, h2, ↓reduceIte]
    exact Nat.le_min.mpr
      ⟨Nat.le_trans (Nat.min_le_left _ _) hLe, Nat.min_le_right _ _⟩

/-- Concrete witnesses: short 16-token Turn-1 observation (`observedMaxC = 7`) on
    128-expert `K = 8` (`baseCap = 8, scap = 30`) mounts `24` Surge slots (`eff = 32 = 25%`)
    instead of starving at `15`, while `256`-expert (`scap = 32`) stays bounded by `32`. -/
theorem esd5_working_set_witnesses :
    esdSurgeWorkingSetSlotTarget 30 8 128 8 7 = 24 ∧
    esdSurgeWorkingSetSlotTarget 32 8 256 8 10 = 32 ∧
    esdSurgeWorkingSetSlotTarget 30 8 128 8 0 = 0 ∧
    esdSurgeWorkingSetSlotTarget 0 8 128 8 7 = 0 := by
  native_decide

end BeyondTransformerEdvm.ElasticSurgeDflashAndMtpWidthLaw
