/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proofs for Workload-Agnostic Epistemic Collapse, Phase-Stratified
Certificates, Live-Hot-Gated Short-FPV Single-CB Admission, Non-Slab Query
Prefill OOPP Admission, Hybrid GDN+MoE Hook Splitting, Zero-Waste Delta Drafter
Seeding, Boilerplate Overlay Suppression, and Headroom-Safe Pre-Mount Caps.

All policy thresholds are universally quantified over a validated Dynamic Config
record `EctPolicyConfig` (zero hardcoded magic thresholds in core laws).

Pure Lean 4 (`0 sorry`, `0 axiom`, `-DwarningAsError=true`).
-/

namespace Kontinuum.InferenceContextSystem.EpistemicCollapseThinkOoppSafety

/-- Certificate rank encoding:
    `0 = BoundedKl`, `1 = ArgmaxInvariant`, `2 = ZeroUlpExact`. -/
def certRankBoundedKl : Nat := 0
def certRankArgmax    : Nat := 1
def certRankZeroUlp   : Nat := 2

/-- Declarative Dynamic Config record mirrored by L1 `json-proto`
    `profiles/inference/specs/epistemic-collapse-think-oopp-default.json`. -/
structure EctPolicyConfig where
  thinkBklMinCapPct      : Nat
  thinkExactMinCapPct    : Nat
  shortFpvMinBatch       : Nat
  shortFpvMaxBatch       : Nat
  shortFpvMinCapPct      : Nat
  shortFpvMinLiveHotPct  : Nat
  shortFpvBklFloorQ16    : Nat
  queryOoppMinGqaTokens  : Nat
  queryOoppMinRecTokens  : Nat
  thinkMinFloorTokens    : Nat
  thinkMinPostGroundToks : Nat
  thinkMaxBudgetTokens   : Nat
  premountHeadroomFloorMib : Nat
  premountSlackDivisor   : Nat
  premountTightRoundBytes : Nat
  premountTightMaxCap    : Nat
  prefillUnionMinCapPct  : Nat
  prefillUnionMinLivePct : Nat
  fpvTightMaxCapPct      : Nat
  fpvColdUnionCap        : Nat
  fpvPrefixFloorQ16      : Nat
  b1Top1ProtectBelowPct  : Nat
  b1LowResBklFloorQ16    : Nat
  b1SingleCbMinLivePct   : Nat
  quiescentFreeFillMax   : Nat
  largeModelMmapResMib   : Nat

/-- Contract validity bounds matching `ect-spec-bounds-valid?` in Tier-1 Std. -/
def ectPolicyConfigValid (cfg : EctPolicyConfig) : Prop :=
  25 ≤ cfg.thinkBklMinCapPct ∧ cfg.thinkBklMinCapPct ≤ cfg.thinkExactMinCapPct ∧
  cfg.thinkExactMinCapPct ≤ 100 ∧
  2 ≤ cfg.shortFpvMinBatch ∧ cfg.shortFpvMinBatch ≤ cfg.shortFpvMaxBatch ∧
  cfg.shortFpvMaxBatch ≤ 16 ∧
  20 ≤ cfg.shortFpvMinCapPct ∧ cfg.shortFpvMinCapPct ≤ 100 ∧
  20 ≤ cfg.shortFpvMinLiveHotPct ∧ cfg.shortFpvMinLiveHotPct ≤ 100 ∧
  32768 ≤ cfg.shortFpvBklFloorQ16 ∧ cfg.shortFpvBklFloorQ16 < 52429 ∧
  32 ≤ cfg.queryOoppMinGqaTokens ∧ cfg.queryOoppMinGqaTokens ≤ cfg.queryOoppMinRecTokens ∧
  4 ≤ cfg.thinkMinFloorTokens ∧ cfg.thinkMinFloorTokens ≤ cfg.thinkMaxBudgetTokens ∧
  1 ≤ cfg.thinkMinPostGroundToks ∧
  1024 ≤ cfg.premountHeadroomFloorMib ∧
  2 ≤ cfg.premountSlackDivisor ∧ cfg.premountSlackDivisor ≤ 16 ∧
  1 ≤ cfg.premountTightMaxCap ∧
  35 ≤ cfg.prefillUnionMinCapPct ∧ cfg.prefillUnionMinCapPct ≤ 100 ∧
  25 ≤ cfg.prefillUnionMinLivePct ∧ cfg.prefillUnionMinLivePct ≤ cfg.prefillUnionMinCapPct ∧
  40 ≤ cfg.fpvTightMaxCapPct ∧ cfg.fpvTightMaxCapPct ≤ 100 ∧
  4 ≤ cfg.fpvColdUnionCap ∧ cfg.fpvColdUnionCap ≤ 32 ∧
  39322 ≤ cfg.fpvPrefixFloorQ16 ∧ cfg.fpvPrefixFloorQ16 ≤ 65536 ∧
  40 ≤ cfg.b1Top1ProtectBelowPct ∧ cfg.thinkBklMinCapPct ≤ cfg.b1Top1ProtectBelowPct ∧
  cfg.b1Top1ProtectBelowPct ≤ 100 ∧
  39322 ≤ cfg.b1LowResBklFloorQ16 ∧ cfg.b1LowResBklFloorQ16 ≤ 52429 ∧
  30 ≤ cfg.b1SingleCbMinLivePct ∧ cfg.b1SingleCbMinLivePct ≤ 100 ∧
  4 ≤ cfg.quiescentFreeFillMax ∧ cfg.quiescentFreeFillMax ≤ 64 ∧
  cfg.largeModelMmapResMib ≤ 4096

/-- Pure parameterized phase-stratified certificate law:
    - `ZeroUlpExact` (`>= 2`) NEVER relaxes under any Dynamic Config.
    - `BoundedKl` (`0`) stays at `0`.
    - `ArgmaxInvariant` (`1`) relaxes to `BoundedKl` ONLY during ephemeral
      think scratch when `cap/E` lies in `[thinkBklMinCapPct%, thinkExactMinCapPct%)`
      and `allowThinkBkl = true`, snapping back atomically to `1` in answer phase. -/
def ectPhaseEffectiveCertRank
    (cfg : EctPolicyConfig)
    (callerRank : Nat)
    (inThinkPhase allowThinkBkl : Bool)
    (capPerLayer nExperts : Nat) : Nat :=
  if callerRank ≥ certRankZeroUlp then certRankZeroUlp
  else if callerRank = certRankBoundedKl then certRankBoundedKl
  else if inThinkPhase && allowThinkBkl &&
          nExperts > 0 &&
          capPerLayer * 100 ≥ nExperts * cfg.thinkBklMinCapPct &&
          capPerLayer * 100 < nExperts * cfg.thinkExactMinCapPct then
    certRankBoundedKl
  else
    certRankArgmax

/-- Pure parameterized live-hot-gated short-FPV Single-CB indirect admission:
    requires BOTH allocated `cap/E >= shortFpvMinCapPct%` AND actually bound
    `liveHot/E >= shortFpvMinLiveHotPct%`, and allows `fpl > 0` ONLY under
    `floorQ16 <= shortFpvBklFloorQ16`. -/
def ectShortFpvSingleCbAdmissible
    (cfg : EctPolicyConfig)
    (B fpl runLmhead floorQ16 liveHot capPerLayer nExperts : Nat) : Bool :=
  decide (cfg.shortFpvMinBatch ≤ B ∧ B ≤ cfg.shortFpvMaxBatch ∧
          runLmhead > 0 ∧ nExperts > 0 ∧
          capPerLayer * 100 ≥ nExperts * cfg.shortFpvMinCapPct ∧
          liveHot * 100 ≥ nExperts * cfg.shortFpvMinLiveHotPct ∧
          (fpl = 0 ∨ floorQ16 ≤ cfg.shortFpvBklFloorQ16))

/-- Pure parameterized non-slab query-prefill OOPP admission gate. -/
def ectQueryPrefillOoppAdmissible
    (cfg : EctPolicyConfig)
    (certRank : Nat) (capturingSlab : Bool)
    (qPfLen : Nat) (hasRec : Bool) : Bool :=
  if capturingSlab || decide (certRank ≥ certRankZeroUlp) then
    false
  else if hasRec then
    decide (qPfLen ≥ cfg.queryOoppMinRecTokens)
  else
    decide (qPfLen ≥ cfg.queryOoppMinGqaTokens)

/-- Peak active Metal tickets for hybrid `GDN + MoE` OOPP per-layer hook split. -/
def ectOoppGdnMoePeakTickets (hasHook hasRouterOp : Bool) : Nat :=
  if hasHook && hasRouterOp then 3 else 1

/-- Pure parameterized think convergence collapse action:
    `0` = continue, `1` = `R1` force-close + cert snap-back + drafter lift,
    `2` = answer phase (absorbing). -/
def ectThinkCollapseAction
    (cfg : EctPolicyConfig)
    (enableThink alreadyClosed groundedHit atBoundary : Bool)
    (thinkToks postGroundToks closeLen : Nat) : Nat :=
  if !enableThink || alreadyClosed then 2
  else if closeLen = 0 then 0
  else if thinkToks ≥ cfg.thinkMaxBudgetTokens && cfg.thinkMaxBudgetTokens > 0 then 1
  else if groundedHit && decide (thinkToks ≥ cfg.thinkMinFloorTokens) &&
          (atBoundary || decide (postGroundToks ≥ cfg.thinkMinPostGroundToks)) then 1
  else 0

/-- Pure delta drafter seeding admissibility gate. -/
def ectDrafterDeltaSeedAdmissible
    (sameCut drafterSeeded : Bool) (cutLen queryLen : Nat) : Bool :=
  sameCut && drafterSeeded && decide (cutLen > 0 ∧ queryLen > 0)

/-- Pure boilerplate-only `:PROPERTIES:` detail overlay suppression gate. -/
def ectDetailOverlaySuppressible
    (subm queryHitsInDelta : Nat) (hasNonPropContent : Bool) : Bool :=
  decide (subm = 0 ∧ queryHitsInDelta = 0) && !hasNonPropContent

/-- Pure parameterized UMA-headroom-aware pre-mount dynamic fill cap per layer. -/
def ectHeadroomSafePremountFillCap
    (cfg : EctPolicyConfig)
    (availMib pressureLevel swapoutRate
     nLayers sliceBytes defaultCap : Nat) : Nat :=
  if pressureLevel > 0 || swapoutRate > 0 ||
     availMib ≤ cfg.premountHeadroomFloorMib ||
     nLayers = 0 || sliceBytes = 0 || defaultCap = 0 ||
     cfg.premountSlackDivisor = 0 then
    0
  else
    let slackMib := availMib - cfg.premountHeadroomFloorMib
    let budgetBytes := (slackMib / cfg.premountSlackDivisor) * 1048576
    let roundBytes := nLayers * sliceBytes
    let maxRounds := budgetBytes / roundBytes
    let tightCap := if roundBytes > cfg.premountTightRoundBytes then
                      min defaultCap cfg.premountTightMaxCap
                    else defaultCap
    min tightCap maxRounds

/-- Residency-ratio gate preventing low-residency non-fused context-mount union
    compaction from dropping dominant experts and corrupting KV states. -/
def ectPrefillUnionCompactAdmissible
    (cfg : EctPolicyConfig)
    (isPrefill : Bool) (batch floorQ16 cap liveHot nExperts : Nat) : Bool :=
  isPrefill &&
  decide (batch ≥ 2 ∧ floorQ16 < 65536 ∧ nExperts > 0 ∧
          cap * 100 ≥ nExperts * cfg.prefillUnionMinCapPct ∧
          liveHot * 100 ≥ nExperts * cfg.prefillUnionMinLivePct)

/-- Scale-invariant residency-ratio admission for Resident-Aware Top-1-Protected
    FPV query-prefix compaction (`cap/E < fpvTightMaxCapPct%`, `alpha > 0`). -/
def ectFpvTightCompactAdmissible
    (cfg : EctPolicyConfig)
    (fused : Bool) (alphaQ16 batch cap nExperts stageCap : Nat) : Bool :=
  fused &&
  decide (alphaQ16 > 0 ∧ batch ≥ 2 ∧ nExperts > 0 ∧ cap > 0 ∧ stageCap > 0 ∧
          cap * 100 < nExperts * cfg.fpvTightMaxCapPct ∧ cfg.fpvColdUnionCap > 0)

/-- Single-micro-wave (`nw = 1`) bounded cold expert budget for FPV compaction:
    strictly `<= min(fpvColdUnionCap, max(1, stageCap / 2)) <= stageCap`. -/
def ectFpvEffectiveColdCap (cfg : EctPolicyConfig) (stageCap : Nat) : Nat :=
  if stageCap = 0 then 0 else min cfg.fpvColdUnionCap (max 1 (stageCap / 2))

/-- Top-1-protected `B = 1` effective floor & Top-1 protection flag:
    - `ZeroUlpExact` (`>= 2`): `(65536, true)`
    - `Argmax` (`1`): `(max(52429, min(65536, rawFloor)), cap/E < b1Top1ProtectBelowPct%)`
    - `BoundedKl` (`0`): below `thinkBklMinCapPct%` residency uses
      `(b1LowResBklFloorQ16, true)` (Top-1 strictly invariant!), else `(39322, cap/E < b1Top1ProtectBelowPct%)`. -/
def ectB1EffectiveFloorAndTop1
    (cfg : EctPolicyConfig)
    (certRank rawFloorQ16 cap nExperts : Nat) : Nat × Bool :=
  let lowTop1 := decide (nExperts > 0 ∧ cap * 100 < nExperts * cfg.b1Top1ProtectBelowPct)
  if certRank ≥ certRankZeroUlp then (65536, true)
  else if certRank = certRankArgmax then
    (max 52429 (min 65536 rawFloorQ16), lowTop1)
  else if nExperts > 0 ∧ cap * 100 < nExperts * cfg.thinkBklMinCapPct then
    (cfg.b1LowResBklFloorQ16, true)
  else
    (39322, lowTop1)

/-- Live-populated `e2addr_gu` admission gate for `B = 1` Single-CB / Mode-B:
    forbids Mode-B miss-storms when allocated `cap` is only partially populated. -/
def ectB1SingleCbLiveHotAdmissible
    (cfg : EctPolicyConfig)
    (batch liveHot cap nExperts floorQ16 : Nat) : Bool :=
  if batch ≠ 1 then true
  else
    let reqPct := if floorQ16 ≤ cfg.shortFpvBklFloorQ16 then cfg.b1SingleCbMinLivePct
                  else cfg.thinkExactMinCapPct
    decide (nExperts > 0 ∧ cap > 0 ∧ liveHot * 100 ≥ nExperts * reqPct)

/-- Token-level Mode-B Net-Sync-Savings ROI update:
    a token with `totalSyncs = sbHits + 2 * layerMisses + exactTailLayers < nLayers`
    strictly saves GPU-CPU round trips and increments ROI (`cooldown = 0`). -/
def ectModeBTokenRoiNext
    (curRoi nLayers sbHits layerMisses exactTailLayers roiMax : Nat) : Nat × Nat :=
  let totalSyncs := sbHits + 2 * layerMisses + exactTailLayers
  if totalSyncs < nLayers then
    (min roiMax (curRoi + 1), 0)
  else
    let nr := curRoi - 2
    (nr, if nr = 0 then 4 else 0)

/-- Large-GGUF (`totalModelBytes * 2 > totalRamBytes`) anti-swap mmap page-cache
    headroom reserve preserving Law 29 `dSwapouts = 0` on 35B `Q4_0` models. -/
def ectLargeModelMmapReserveMib
    (cfg : EctPolicyConfig) (totalModelBytes totalRamMib : Nat) : Nat :=
  if totalRamMib > 0 ∧ totalModelBytes * 2 > totalRamMib * 1048576 then
    cfg.largeModelMmapResMib
  else 0

/-! ## Universal Safety Theorems (Over ALL Valid Dynamic Configs `cfg`) -/

theorem zero_ulp_never_relaxes_in_think
    (cfg : EctPolicyConfig) (inThink allowBkl : Bool) (cap E : Nat) :
    ectPhaseEffectiveCertRank cfg certRankZeroUlp inThink allowBkl cap E = certRankZeroUlp := by
  simp [ectPhaseEffectiveCertRank, certRankZeroUlp]

theorem answer_phase_always_preserves_caller_cert
    (cfg : EctPolicyConfig) (callerRank : Nat) (allowBkl : Bool) (cap E : Nat)
    (hBound : callerRank ≤ certRankZeroUlp) :
    ectPhaseEffectiveCertRank cfg callerRank false allowBkl cap E = callerRank := by
  unfold ectPhaseEffectiveCertRank certRankZeroUlp certRankBoundedKl certRankArgmax at *
  by_cases h2 : callerRank ≥ 2
  · have : callerRank = 2 := by omega
    simp [this]
  · by_cases h0 : callerRank = 0
    · simp [h0]
    · have : callerRank = 1 := by omega
      simp [this]

theorem tight_uma_argmax_think_relaxes_to_bkl
    (cfg : EctPolicyConfig) (cap E : Nat) (hE : E > 0)
    (hLo : cap * 100 ≥ E * cfg.thinkBklMinCapPct)
    (hHi : cap * 100 < E * cfg.thinkExactMinCapPct) :
    ectPhaseEffectiveCertRank cfg certRankArgmax true true cap E = certRankBoundedKl := by
  simp [ectPhaseEffectiveCertRank, certRankArgmax, certRankZeroUlp, certRankBoundedKl,
        hE, hLo, hHi]

theorem cold_live_hot_rejects_short_fpv_single_cb
    (cfg : EctPolicyConfig) (hVal : ectPolicyConfigValid cfg)
    (B fpl runLm floorQ liveHot cap E : Nat)
    (hCold : liveHot * 100 < E * cfg.shortFpvMinLiveHotPct) :
    ectShortFpvSingleCbAdmissible cfg B fpl runLm floorQ liveHot cap E = false := by
  unfold ectShortFpvSingleCbAdmissible
  have hNot : ¬(liveHot * 100 ≥ E * cfg.shortFpvMinLiveHotPct) := by omega
  have _ := hVal
  simp [hNot]

theorem strict_fpv_rejected_for_all_valid_configs
    (cfg : EctPolicyConfig) (hVal : ectPolicyConfigValid cfg)
    (B fpl runLm liveHot cap E : Nat) (hFpl : fpl > 0) :
    ectShortFpvSingleCbAdmissible cfg B fpl runLm 52429 liveHot cap E = false := by
  unfold ectShortFpvSingleCbAdmissible
  have hBklLt : cfg.shortFpvBklFloorQ16 < 52429 := hVal.2.2.2.2.2.2.2.2.2.2.2.1
  have hF : ¬(fpl = 0 ∨ 52429 ≤ cfg.shortFpvBklFloorQ16) := by omega
  simp [hF]

theorem slab_or_zero_ulp_forbids_oopp_for_all_configs
    (cfg : EctPolicyConfig) (certRank qPfLen : Nat) (hasRec : Bool) :
    ectQueryPrefillOoppAdmissible cfg certRank true qPfLen hasRec = false ∧
    ectQueryPrefillOoppAdmissible cfg certRankZeroUlp false qPfLen hasRec = false := by
  constructor <;> simp [ectQueryPrefillOoppAdmissible, certRankZeroUlp]

theorem oopp_gdn_moe_tickets_bounded (hasHook hasRouter : Bool) :
    ectOoppGdnMoePeakTickets hasHook hasRouter ≤ 3 := by
  cases hasHook <;> cases hasRouter <;> decide

theorem think_collapse_absorbing_after_close
    (cfg : EctPolicyConfig) (en gr bnd : Bool) (t pg cl : Nat) :
    ectThinkCollapseAction cfg en true gr bnd t pg cl = 2 := by
  simp [ectThinkCollapseAction]

theorem no_delimiter_never_force_closes_for_all_configs
    (cfg : EctPolicyConfig) (gr bnd : Bool) (t pg : Nat) :
    ectThinkCollapseAction cfg true false gr bnd t pg 0 = 0 := by
  simp [ectThinkCollapseAction]

theorem premount_fill_cap_bounded_by_slack_for_all_configs
    (cfg : EctPolicyConfig)
    (avail prs swp nl sb dcap : Nat) :
    ectHeadroomSafePremountFillCap cfg avail prs swp nl sb dcap * (nl * sb) ≤
    ((avail - cfg.premountHeadroomFloorMib) / cfg.premountSlackDivisor) * 1048576 := by
  unfold ectHeadroomSafePremountFillCap
  by_cases hZero : prs > 0 ∨ swp > 0 ∨ avail ≤ cfg.premountHeadroomFloorMib ∨
                   nl = 0 ∨ sb = 0 ∨ dcap = 0 ∨ cfg.premountSlackDivisor = 0
  · have hCond : (prs > 0 || swp > 0 || avail ≤ cfg.premountHeadroomFloorMib ||
                  nl = 0 || sb = 0 || dcap = 0 || cfg.premountSlackDivisor = 0) = true := by
      rcases hZero with h | h | h | h | h | h | h <;> simp [h]
    simp [hCond]
  · have h1 : ¬(prs > 0) := fun h => hZero (Or.inl h)
    have h2 : ¬(swp > 0) := fun h => hZero (Or.inr (Or.inl h))
    have h3 : ¬(avail ≤ cfg.premountHeadroomFloorMib) := fun h => hZero (Or.inr (Or.inr (Or.inl h)))
    have h4 : nl ≠ 0 := fun h => hZero (Or.inr (Or.inr (Or.inr (Or.inl h))))
    have h5 : sb ≠ 0 := fun h => hZero (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl h)))))
    have h6 : dcap ≠ 0 := fun h => hZero (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl h))))))
    have h7 : cfg.premountSlackDivisor ≠ 0 := fun h => hZero (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr h))))))
    have hCond : (prs > 0 || swp > 0 || avail ≤ cfg.premountHeadroomFloorMib ||
                  nl = 0 || sb = 0 || dcap = 0 || cfg.premountSlackDivisor = 0) = false := by
      simp [h1, h2, h3, h4, h5, h6, h7]
    simp only [hCond, Bool.false_eq_true, ↓reduceIte]
    have hMin : min (if nl * sb > cfg.premountTightRoundBytes then min dcap cfg.premountTightMaxCap else dcap)
                    (((avail - cfg.premountHeadroomFloorMib) / cfg.premountSlackDivisor) * 1048576 / (nl * sb))
                ≤ (((avail - cfg.premountHeadroomFloorMib) / cfg.premountSlackDivisor) * 1048576) / (nl * sb) :=
      Nat.min_le_right _ _
    have hMul := Nat.mul_le_mul_right (nl * sb) hMin
    have hDiv : ((((avail - cfg.premountHeadroomFloorMib) / cfg.premountSlackDivisor) * 1048576) / (nl * sb)) * (nl * sb)
                ≤ ((avail - cfg.premountHeadroomFloorMib) / cfg.premountSlackDivisor) * 1048576 := by
      rw [Nat.mul_comm]
      exact Nat.mul_div_le _ (nl * sb)
    exact Nat.le_trans hMul hDiv

theorem prefill_union_low_residency_fail_closed
    (cfg : EctPolicyConfig) (B floorQ cap liveHot E : Nat)
    (hLow : cap * 100 < E * cfg.prefillUnionMinCapPct ∨
            liveHot * 100 < E * cfg.prefillUnionMinLivePct) :
    ectPrefillUnionCompactAdmissible cfg true B floorQ cap liveHot E = false := by
  unfold ectPrefillUnionCompactAdmissible
  have hNot : ¬(B ≥ 2 ∧ floorQ < 65536 ∧ E > 0 ∧
                cap * 100 ≥ E * cfg.prefillUnionMinCapPct ∧
                liveHot * 100 ≥ E * cfg.prefillUnionMinLivePct) := by
    omega
  simp [hNot]

theorem fpv_cold_cap_fits_single_microwave
    (cfg : EctPolicyConfig) (stageCap : Nat) :
    ectFpvEffectiveColdCap cfg stageCap ≤ stageCap := by
  unfold ectFpvEffectiveColdCap
  by_cases h0 : stageCap = 0
  · simp [h0]
  · simp only [h0, ↓reduceIte]
    have h1 : max 1 (stageCap / 2) ≤ stageCap := by omega
    exact Nat.le_trans (Nat.min_le_right _ _) h1

theorem fpv_tight_compact_zero_ulp_immutable
    (cfg : EctPolicyConfig) (B cap E stageCap : Nat) :
    ectFpvTightCompactAdmissible cfg true 0 B cap E stageCap = false := by
  simp [ectFpvTightCompactAdmissible]

theorem low_residency_b1_always_protects_top1
    (cfg : EctPolicyConfig) (certRank rawFloor cap E : Nat)
    (hE : E > 0) (hLow : cap * 100 < E * cfg.thinkBklMinCapPct)
    (hVal : ectPolicyConfigValid cfg) :
    (ectB1EffectiveFloorAndTop1 cfg certRank rawFloor cap E).2 = true := by
  unfold ectB1EffectiveFloorAndTop1
  have hLe : cfg.thinkBklMinCapPct ≤ cfg.b1Top1ProtectBelowPct :=
    hVal.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.1
  have hMul : E * cfg.thinkBklMinCapPct ≤ E * cfg.b1Top1ProtectBelowPct :=
    Nat.mul_le_mul_left E hLe
  have hLowTop1 : cap * 100 < E * cfg.b1Top1ProtectBelowPct := Nat.lt_of_lt_of_le hLow hMul
  by_cases hZ : certRank ≥ certRankZeroUlp
  · simp [hZ]
  · by_cases hA : certRank = certRankArgmax
    · subst hA
      simp [certRankZeroUlp, certRankArgmax, hE, hLowTop1]
    · simp [hZ, hA, hE, hLow]

theorem b1_single_cb_rejects_cold_e2addr
    (cfg : EctPolicyConfig) (liveHot cap E floorQ : Nat)
    (hFloor : floorQ ≤ cfg.shortFpvBklFloorQ16)
    (hCold : liveHot * 100 < E * cfg.b1SingleCbMinLivePct) :
    ectB1SingleCbLiveHotAdmissible cfg 1 liveHot cap E floorQ = false := by
  unfold ectB1SingleCbLiveHotAdmissible
  simp only [ne_eq, not_true_eq_false, ↓reduceIte, hFloor]
  have hNot : ¬(E > 0 ∧ cap > 0 ∧ liveHot * 100 ≥ E * cfg.b1SingleCbMinLivePct) := by omega
  simp [hNot]

theorem mode_b_net_sync_win_never_cools_down
    (curRoi nLayers sbHits layerMisses exactTail roiMax : Nat)
    (hWin : sbHits + 2 * layerMisses + exactTail < nLayers) :
    (ectModeBTokenRoiNext curRoi nLayers sbHits layerMisses exactTail roiMax).2 = 0 := by
  unfold ectModeBTokenRoiNext
  simp [hWin]

theorem large_model_reserve_bounded
    (cfg : EctPolicyConfig) (hVal : ectPolicyConfigValid cfg)
    (modelBytes ramMib : Nat) :
    ectLargeModelMmapReserveMib cfg modelBytes ramMib ≤ 4096 := by
  unfold ectLargeModelMmapReserveMib
  have hR : cfg.largeModelMmapResMib ≤ 4096 := hVal.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2
  by_cases h : ramMib > 0 ∧ modelBytes * 2 > ramMib * 1048576
  · simp [h, hR]
  · simp [h]

/-! ## Constructive Adversarial Refutations (`RED-NEG-ECT-1..9`) -/

def defaultEctConfig : EctPolicyConfig where
  thinkBklMinCapPct        := 40
  thinkExactMinCapPct      := 75
  shortFpvMinBatch         := 2
  shortFpvMaxBatch         := 16
  shortFpvMinCapPct        := 75
  shortFpvMinLiveHotPct    := 75
  shortFpvBklFloorQ16      := 39322
  queryOoppMinGqaTokens    := 64
  queryOoppMinRecTokens    := 128
  thinkMinFloorTokens      := 16
  thinkMinPostGroundToks   := 6
  thinkMaxBudgetTokens     := 64
  premountHeadroomFloorMib := 4096
  premountSlackDivisor     := 4
  premountTightRoundBytes  := 134217728
  premountTightMaxCap      := 4
  prefillUnionMinCapPct    := 40
  prefillUnionMinLivePct   := 35
  fpvTightMaxCapPct        := 75
  fpvColdUnionCap          := 16
  fpvPrefixFloorQ16        := 49152
  b1Top1ProtectBelowPct    := 75
  b1LowResBklFloorQ16      := 42598
  b1SingleCbMinLivePct     := 42
  quiescentFreeFillMax     := 16
  largeModelMmapResMib     := 1536

theorem defaultEctConfig_valid : ectPolicyConfigValid defaultEctConfig := by
  simp [ectPolicyConfigValid, defaultEctConfig]

theorem red_neg_ect1_strict_fpv_and_cold_live_hot_rejected :
    ectShortFpvSingleCbAdmissible defaultEctConfig 8 4 1 52429 100 100 128 = false ∧
    ectShortFpvSingleCbAdmissible defaultEctConfig 8 4 1 39322 64 100 128 = false := by
  decide

theorem red_neg_ect2_slab_or_zero_ulp_forbids_oopp :
    ectQueryPrefillOoppAdmissible defaultEctConfig certRankBoundedKl true 256 false = false ∧
    ectQueryPrefillOoppAdmissible defaultEctConfig certRankZeroUlp false 256 false = false := by
  decide

theorem red_neg_ect3_no_delimiter_never_force_closes :
    ectThinkCollapseAction defaultEctConfig true false true true 64 16 0 = 0 := by
  decide

theorem red_neg_ect4_premature_ground_hit_rejected :
    ectThinkCollapseAction defaultEctConfig true false true true 4 4 2 = 0 := by
  decide

theorem red_neg_ect5_cut_change_forbids_delta_seed :
    ectDrafterDeltaSeedAdmissible false true 512 32 = false := by
  decide

theorem red_neg_ect6_pressure_clamps_premount_to_zero :
    ectHeadroomSafePremountFillCap defaultEctConfig 8192 1 0 40 3145728 10 = 0 ∧
    ectHeadroomSafePremountFillCap defaultEctConfig 8192 0 12 40 3145728 10 = 0 := by
  decide

theorem detail_overlay_never_drops_substantive_or_matched :
    ectDetailOverlaySuppressible 0 1 false = false ∧
    ectDetailOverlaySuppressible 0 0 true = false ∧
    ectDetailOverlaySuppressible 1 0 false = false := by
  decide

theorem red_neg_ect7_low_res_256e_prefill_union_rejected :
    ectPrefillUnionCompactAdmissible defaultEctConfig true 373 39322 64 64 256 = false := by
  decide

theorem red_neg_ect8_cold_e2addr_mode_b_rejected :
    ectB1SingleCbLiveHotAdmissible defaultEctConfig 1 36 64 128 39322 = false := by
  decide

theorem red_neg_ect9_256e_low_res_b1_protects_top1_and_fpv_tight_admits :
    (ectB1EffectiveFloorAndTop1 defaultEctConfig certRankBoundedKl 39322 64 256) = (42598, true) ∧
    ectFpvTightCompactAdmissible defaultEctConfig true 16076 29 64 128 40 = true ∧
    ectFpvEffectiveColdCap defaultEctConfig 40 = 16 := by
  decide

end Kontinuum.InferenceContextSystem.EpistemicCollapseThinkOoppSafety
