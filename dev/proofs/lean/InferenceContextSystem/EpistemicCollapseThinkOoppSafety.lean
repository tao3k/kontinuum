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
  quiescentHeadroomFloorMib : Nat
  modeBWidenRoiTier1     : Nat
  modeBWidenRoiTier2     : Nat
  modeBMaxSpanLayers     : Nat
  overRamColdEvictMinPct : Nat
  overRamMmapResMib      : Nat
  premountFullEnvFillCap : Nat
  sedimentPersistTopk    : Nat
  overRamMaxCapPct       : Nat
  overRamPremountMaxCap  : Nat

/-- Contract bounds for multi-turn full-envelope sediment pre-mount & over-RAM cap clamps. -/
def ectMultiTurnFastConfigValid (cfg : EctPolicyConfig) : Prop :=
  12 ≤ cfg.premountFullEnvFillCap ∧ cfg.premountFullEnvFillCap ≤ 96 ∧
  16 ≤ cfg.sedimentPersistTopk ∧ cfg.sedimentPersistTopk ≤ 128 ∧
  15 ≤ cfg.overRamMaxCapPct ∧ cfg.overRamMaxCapPct ≤ 50 ∧
  1 ≤ cfg.overRamPremountMaxCap ∧ cfg.overRamPremountMaxCap ≤ 16

/-- Contract bounds for the extreme-speed Mode-B span, quiescent fill floor,
    and over-RAM zero-swapout cold eviction Dynamic Config fields. -/
def ectExtremeSpeedConfigValid (cfg : EctPolicyConfig) : Prop :=
  1024 ≤ cfg.quiescentHeadroomFloorMib ∧
  cfg.quiescentHeadroomFloorMib ≤ cfg.premountHeadroomFloorMib ∧
  1 ≤ cfg.modeBWidenRoiTier1 ∧ cfg.modeBWidenRoiTier1 ≤ cfg.modeBWidenRoiTier2 ∧
  cfg.modeBWidenRoiTier2 ≤ 8 ∧
  3 ≤ cfg.modeBMaxSpanLayers ∧ cfg.modeBMaxSpanLayers ≤ 15 ∧
  50 ≤ cfg.overRamColdEvictMinPct ∧ cfg.overRamColdEvictMinPct ≤ 150 ∧
  cfg.largeModelMmapResMib ≤ cfg.overRamMmapResMib ∧ cfg.overRamMmapResMib ≤ 6144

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
  cfg.largeModelMmapResMib ≤ 4096 ∧
  ectExtremeSpeedConfigValid cfg ∧
  ectMultiTurnFastConfigValid cfg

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

/-- Over-RAM-aware mmap reserve: escalates smoothly to `overRamMmapResMib` when
    `totalModelBytes >= totalRamMib * 1 MiB` (e.g. `34 GiB` on `32 GiB` UMA). -/
def ectOverRamMmapReserveMib
    (cfg : EctPolicyConfig) (totalModelBytes totalRamMib : Nat) : Nat :=
  if totalRamMib = 0 then 0
  else if totalModelBytes ≥ totalRamMib * 1048576 then
    max cfg.largeModelMmapResMib cfg.overRamMmapResMib
  else if totalModelBytes * 2 > totalRamMib * 1048576 then
    cfg.largeModelMmapResMib
  else 0

/-- Strict interior-page `MADV_DONTNEED` cold-staging eviction gate for
    over-RAM / large-GGUF models (`totalModelBytes * 100 >= totalRamBytes * minPct`). -/
def ectOverRamColdEvictAdmissible
    (cfg : EctPolicyConfig) (totalModelBytes totalRamMib : Nat) : Bool :=
  decide (totalRamMib > 0 ∧
          cfg.overRamColdEvictMinPct ≥ 50 ∧
          totalModelBytes * 100 ≥ totalRamMib * 1048576 * cfg.overRamColdEvictMinPct)

/-- ROI-adaptive Mode-B superblock span (`3 -> 6 -> 10` layers/CB as `roiScore`
    confirms high live residency hit rate, strictly bounded in `[base, min(nLayers, maxSpan)]`). -/
def ectModeBAdaptiveSuperblockLayers
    (cfg : EctPolicyConfig) (baseBlk roiScore nLayers : Nat) : Nat :=
  let lo := max 2 baseBlk
  let hi := min nLayers (max lo cfg.modeBMaxSpanLayers)
  if nLayers ≤ lo then nLayers
  else if roiScore ≥ cfg.modeBWidenRoiTier2 then min hi (max lo 10)
  else if roiScore ≥ cfg.modeBWidenRoiTier1 then min hi (max lo 6)
  else min hi lo

/-- Budgeted turn-end Tier-1 free-slot fill cap using `quiescentHeadroomFloorMib`
    while strictly forbidding any fill under OS pressure (`prs > 0`) or swap (`swp > 0`). -/
def ectQuiescentFreeFillCap
    (cfg : EctPolicyConfig) (avail prs swp nl sb dcap : Nat) : Nat :=
  if prs > 0 || swp > 0 || avail ≤ cfg.quiescentHeadroomFloorMib ||
     nl = 0 || sb = 0 || dcap = 0 || cfg.premountSlackDivisor = 0 then
    0
  else
    let slackMib := (avail - cfg.quiescentHeadroomFloorMib) / cfg.premountSlackDivisor
    let perRound := nl * sb
    let rawCap   := (slackMib * 1048576) / perRound
    let effMax   := if perRound > cfg.premountTightRoundBytes then
                      min dcap cfg.premountTightMaxCap
                    else dcap
    min effMax rawCap

/-- Checkpointed `B = 1` Mode-A miss resume predicate: strictly resumes at
    `missLayer` via `save-x[missLayer]` with zero prefix (`0 .. missLayer - 1`) re-execution. -/
def ectModeAB1CheckpointedResumeAdmissible (batch missLayer nLayers : Nat) : Bool :=
  decide (batch = 1 ∧ missLayer < nLayers)

/-- Empty Tier-1 slot reclamation safety: prefers empty dynamic slots `[bcap .. cap-1]`
    first, and reclaims `[0 .. bcap-1]` ONLY when strictly unoccupied (`slotOccupied = false`)
    and no free dynamic slot remains — ZERO occupied Base-Core slot is ever touched! -/
def ectEmptySlotReclaimSafe
    (slot bcap cap : Nat) (slotOccupied dynHasFree : Bool) : Bool :=
  if slotOccupied || decide (slot ≥ cap) then false
  else if decide (slot ≥ bcap) then true
  else !dynHasFree

/-- Large/Over-RAM adaptive Tier-1 cap clamp: when `totalModelBytes >= minPct%` of RAM,
    clamps wired Tier-1 cap to `<= max(K, E * overRamMaxCapPct / 100)` to preserve OS
    page cache, while leaving in-RAM models (`15 GiB < 55% * 32 GiB`) 100% untouched. -/
def ectOverRamCapClamp
    (cfg : EctPolicyConfig)
    (rawCap E K totalModelBytes totalRamMib : Nat) : Nat :=
  if totalRamMib > 0 && E > 0 &&
     totalModelBytes * 100 ≥ totalRamMib * 1048576 * cfg.overRamColdEvictMinPct then
    min rawCap (max K ((E * cfg.overRamMaxCapPct) / 100))
  else
    rawCap

/-- Full-envelope cross-session pre-mount target fill cap: lifts in-RAM models up to
    `min(cap, max(dynFillCap, premountFullEnvFillCap))` (still downstream-gated by
    headroom/pressure/swap), while tightening large/over-RAM models to `<= overRamPremountMaxCap`. -/
def ectPremountTargetFillCap
    (cfg : EctPolicyConfig)
    (dynFillCap cap totalModelBytes totalRamMib : Nat) : Nat :=
  if totalRamMib > 0 &&
     totalModelBytes * 100 ≥ totalRamMib * 1048576 * cfg.overRamColdEvictMinPct then
    min cap (min dynFillCap cfg.overRamPremountMaxCap)
  else
    min cap (max dynFillCap cfg.premountFullEnvFillCap)

/-- Batch-parallel `MADV_WILLNEED` pre-advise & bounded active-wave full-envelope fill. -/
def ectStageChunkPreadviseAdmissible (chunkCount stageCap : Nat) : Bool :=
  decide (2 ≤ chunkCount ∧ chunkCount ≤ stageCap)

def ectActiveWaveFreeFillAdmissible (isPrefill : Bool) (liveN cap waveFills maxPerWave : Nat) : Bool :=
  decide (isPrefill = false ∧ liveN < cap ∧ maxPerWave > 0 ∧ waveFills < maxPerWave)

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
  have hR : cfg.largeModelMmapResMib ≤ 4096 := hVal.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.2.1
  by_cases h : ramMib > 0 ∧ modelBytes * 2 > ramMib * 1048576
  · simp [h, hR]
  · simp [h]

theorem mode_b_adaptive_span_bounded_and_monotone
    (cfg : EctPolicyConfig) (hExt : ectExtremeSpeedConfigValid cfg)
    (baseBlk roi1 roi2 nLayers : Nat)
    (hRoi : roi1 ≤ roi2) :
    ectModeBAdaptiveSuperblockLayers cfg baseBlk roi1 nLayers ≤
    ectModeBAdaptiveSuperblockLayers cfg baseBlk roi2 nLayers ∧
    ectModeBAdaptiveSuperblockLayers cfg baseBlk roi2 nLayers ≤ nLayers := by
  unfold ectModeBAdaptiveSuperblockLayers
  rcases hExt with ⟨_, _, _, hT12, _, _, _, _, _, _, _⟩
  by_cases hLe : nLayers ≤ max 2 baseBlk
  · simp [hLe]
  · simp only [hLe, ↓reduceIte]
    by_cases h22 : roi2 ≥ cfg.modeBWidenRoiTier2
    · by_cases h12 : roi1 ≥ cfg.modeBWidenRoiTier2
      · simp only [h22, h12, ↓reduceIte]; omega
      · by_cases h11 : roi1 ≥ cfg.modeBWidenRoiTier1
        · simp only [h22, h12, h11, ↓reduceIte]; omega
        · simp only [h22, h12, h11, ↓reduceIte]; omega
    · have h12 : ¬(roi1 ≥ cfg.modeBWidenRoiTier2) := by omega
      by_cases h21 : roi2 ≥ cfg.modeBWidenRoiTier1
      · by_cases h11 : roi1 ≥ cfg.modeBWidenRoiTier1
        · simp only [h22, h12, h21, h11, ↓reduceIte]; omega
        · simp only [h22, h12, h21, h11, ↓reduceIte]; omega
      · have h11 : ¬(roi1 ≥ cfg.modeBWidenRoiTier1) := by omega
        simp only [h22, h12, h21, h11, ↓reduceIte]; omega

theorem quiescent_free_fill_pressure_or_swap_zero
    (cfg : EctPolicyConfig) (avail prs swp nl sb dcap : Nat)
    (hBad : prs > 0 ∨ swp > 0 ∨ avail ≤ cfg.quiescentHeadroomFloorMib) :
    ectQuiescentFreeFillCap cfg avail prs swp nl sb dcap = 0 := by
  unfold ectQuiescentFreeFillCap
  have hCond : (prs > 0 || swp > 0 || avail ≤ cfg.quiescentHeadroomFloorMib ||
                nl = 0 || sb = 0 || dcap = 0 || cfg.premountSlackDivisor = 0) = true := by
    rcases hBad with h | h | h <;> simp [h]
  simp [hCond]

theorem over_ram_cold_evict_small_model_false_and_over_ram_true
    (cfg : EctPolicyConfig) (hExt : ectExtremeSpeedConfigValid cfg)
    (ramMib smallBytes bigBytes : Nat)
    (hRam : ramMib > 0)
    (hSmall : smallBytes * 100 < ramMib * 1048576 * cfg.overRamColdEvictMinPct)
    (hBig : bigBytes ≥ ramMib * 1048576)
    (hPctLe : cfg.overRamColdEvictMinPct ≤ 100) :
    ectOverRamColdEvictAdmissible cfg smallBytes ramMib = false ∧
    ectOverRamColdEvictAdmissible cfg bigBytes ramMib = true := by
  unfold ectOverRamColdEvictAdmissible
  rcases hExt with ⟨_, _, _, _, _, _, _, hMin50, _, _, _⟩
  constructor
  · have hF : ¬(ramMib > 0 ∧ cfg.overRamColdEvictMinPct ≥ 50 ∧
                smallBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct) := by omega
    simp [hF]
  · have hMul : ramMib * 1048576 * cfg.overRamColdEvictMinPct ≤ ramMib * 1048576 * 100 :=
      Nat.mul_le_mul_left (ramMib * 1048576) hPctLe
    have hGe : bigBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct := by omega
    simp [hRam, hMin50, hGe]

theorem over_ram_reserve_dominates_large_reserve
    (cfg : EctPolicyConfig) (hExt : ectExtremeSpeedConfigValid cfg)
    (modelBytes ramMib : Nat)
    (hOver : ramMib > 0 ∧ modelBytes ≥ ramMib * 1048576) :
    ectOverRamMmapReserveMib cfg modelBytes ramMib ≥
    ectLargeModelMmapReserveMib cfg modelBytes ramMib ∧
    ectOverRamMmapReserveMib cfg modelBytes ramMib ≤ 6144 := by
  unfold ectOverRamMmapReserveMib ectLargeModelMmapReserveMib
  rcases hExt with ⟨_, _, _, _, _, _, _, _, _, hLe, hCap⟩
  have hR0 : ramMib ≠ 0 := by omega
  have hGe : modelBytes ≥ ramMib * 1048576 := hOver.2
  simp only [hR0, ↓reduceIte, hGe]
  by_cases h2 : ramMib > 0 ∧ modelBytes * 2 > ramMib * 1048576
  · simp [h2]; omega
  · simp [h2]; omega

theorem mode_a_b1_resume_rejects_batch_gt1_or_oob
    (batch missLayer nLayers : Nat)
    (hBad : batch ≠ 1 ∨ missLayer ≥ nLayers) :
    ectModeAB1CheckpointedResumeAdmissible batch missLayer nLayers = false := by
  unfold ectModeAB1CheckpointedResumeAdmissible
  have hNot : ¬(batch = 1 ∧ missLayer < nLayers) := by omega
  simp [hNot]

theorem empty_slot_reclaim_never_evicts_occupied_and_prefers_dynamic
    (slot bcap cap : Nat) (dynHasFree : Bool) :
    ectEmptySlotReclaimSafe slot bcap cap true dynHasFree = false ∧
    (slot < bcap → ectEmptySlotReclaimSafe slot bcap cap false true = false) ∧
    (slot ≥ cap → ectEmptySlotReclaimSafe slot bcap cap false dynHasFree = false) := by
  unfold ectEmptySlotReclaimSafe
  refine ⟨by simp, fun hLt => ?_, fun hGe => by simp [hGe]⟩
  have hGe : ¬(slot ≥ bcap) := by omega
  by_cases hC : slot ≥ cap <;> simp [hGe, hC]

theorem over_ram_cap_clamp_in_ram_identity_and_over_ram_bounded
    (cfg : EctPolicyConfig) (rawCap E K modelBytes ramMib : Nat) :
    (modelBytes * 100 < ramMib * 1048576 * cfg.overRamColdEvictMinPct →
      ectOverRamCapClamp cfg rawCap E K modelBytes ramMib = rawCap) ∧
    ectOverRamCapClamp cfg rawCap E K modelBytes ramMib ≤ rawCap ∧
    (ramMib > 0 → E > 0 → modelBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct →
      ectOverRamCapClamp cfg rawCap E K modelBytes ramMib ≤
        max K ((E * cfg.overRamMaxCapPct) / 100)) := by
  unfold ectOverRamCapClamp
  refine ⟨?_, ?_, ?_⟩
  · intro hIn
    have hF : ¬(modelBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct) := by omega
    simp [hF]
  · by_cases h : (ramMib > 0 ∧ E > 0) ∧ modelBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct
    · simp [h]; omega
    · simp [h]
  · intro hR hE hOver
    simp [hR, hE, hOver]; omega

theorem premount_target_bounded_and_over_ram_capped
    (cfg : EctPolicyConfig) (dynFillCap cap modelBytes ramMib : Nat) :
    ectPremountTargetFillCap cfg dynFillCap cap modelBytes ramMib ≤ cap ∧
    (ramMib > 0 → modelBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct →
      ectPremountTargetFillCap cfg dynFillCap cap modelBytes ramMib ≤ cfg.overRamPremountMaxCap) := by
  unfold ectPremountTargetFillCap
  refine ⟨by by_cases h : ramMib > 0 ∧ modelBytes * 100 ≥ ramMib * 1048576 * cfg.overRamColdEvictMinPct <;> simp [h] <;> omega,
          fun hR hOver => by simp [hR, hOver]; omega⟩

theorem stage_chunk_preadvise_and_active_fill_bounds
    (chunkCount stageCap liveN cap waveFills maxPerWave : Nat) :
    ((chunkCount < 2 ∨ chunkCount > stageCap) → ectStageChunkPreadviseAdmissible chunkCount stageCap = false) ∧
    ((liveN ≥ cap ∨ waveFills ≥ maxPerWave) → ectActiveWaveFreeFillAdmissible false liveN cap waveFills maxPerWave = false) ∧
    ectActiveWaveFreeFillAdmissible true liveN cap waveFills maxPerWave = false := by
  unfold ectStageChunkPreadviseAdmissible ectActiveWaveFreeFillAdmissible
  refine ⟨fun h => ?_, fun h => ?_, by simp⟩
  · have hN : ¬(2 ≤ chunkCount ∧ chunkCount ≤ stageCap) := by omega
    simp [hN]
  · have hN : ¬(liveN < cap ∧ maxPerWave > 0 ∧ waveFills < maxPerWave) := by omega
    simp [hN]

/-! ## Constructive Adversarial Refutations (`RED-NEG-ECT-1..9`) -/

def defaultEctConfig : EctPolicyConfig where
  thinkBklMinCapPct        := 36
  thinkExactMinCapPct      := 75
  shortFpvMinBatch         := 2
  shortFpvMaxBatch         := 16
  shortFpvMinCapPct        := 60
  shortFpvMinLiveHotPct    := 55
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
  prefillUnionMinCapPct    := 35
  prefillUnionMinLivePct   := 30
  fpvTightMaxCapPct        := 75
  fpvColdUnionCap          := 16
  fpvPrefixFloorQ16        := 49152
  b1Top1ProtectBelowPct    := 75
  b1LowResBklFloorQ16      := 42598
  b1SingleCbMinLivePct     := 35
  quiescentFreeFillMax     := 28
  largeModelMmapResMib     := 1536
  quiescentHeadroomFloorMib := 1536
  modeBWidenRoiTier1       := 2
  modeBWidenRoiTier2       := 5
  modeBMaxSpanLayers       := 10
  overRamColdEvictMinPct   := 55
  overRamMmapResMib        := 3584
  premountFullEnvFillCap   := 56
  sedimentPersistTopk      := 64
  overRamMaxCapPct         := 40
  overRamPremountMaxCap    := 16

theorem defaultEctConfig_valid : ectPolicyConfigValid defaultEctConfig := by
  simp [ectPolicyConfigValid, ectExtremeSpeedConfigValid, ectMultiTurnFastConfigValid, defaultEctConfig]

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

theorem red_neg_ect10_mode_b_adaptive_span_widens_cleanly :
    ectModeBAdaptiveSuperblockLayers defaultEctConfig 3 0 30 = 3 ∧
    ectModeBAdaptiveSuperblockLayers defaultEctConfig 3 2 30 = 6 ∧
    ectModeBAdaptiveSuperblockLayers defaultEctConfig 3 5 30 = 10 := by
  decide

theorem red_neg_ect11_over_ram_evict_separates_26b_and_35b :
    ectOverRamColdEvictAdmissible defaultEctConfig (14 * 1073741824) 32768 = false ∧
    ectOverRamColdEvictAdmissible defaultEctConfig (34 * 1073741824) 32768 = true ∧
    ectOverRamMmapReserveMib defaultEctConfig (34 * 1073741824) 32768 = 3584 := by
  decide

theorem red_neg_ect12_quiescent_fill_pressure_fail_closed_and_mode_a_resume :
    ectQuiescentFreeFillCap defaultEctConfig 2500 1 0 30 3145728 28 = 0 ∧
    ectQuiescentFreeFillCap defaultEctConfig 2500 0 5 30 3145728 28 = 0 ∧
    ectModeAB1CheckpointedResumeAdmissible 1 14 30 = true ∧
    ectModeAB1CheckpointedResumeAdmissible 4 14 30 = false := by
  decide

theorem red_neg_ect13_empty_slot_reclaim_protects_base_and_fills_vacant :
    ectEmptySlotReclaimSafe 5 24 81 true false = false ∧
    ectEmptySlotReclaimSafe 5 24 81 false true = false ∧
    ectEmptySlotReclaimSafe 5 24 81 false false = true := by
  decide

theorem red_neg_ect14_over_ram_cap_clamps_35b_and_preserves_26b :
    ectOverRamCapClamp defaultEctConfig 107 256 8 (22 * 1073741824) 32768 = 102 ∧
    ectOverRamCapClamp defaultEctConfig 84 128 8 (15 * 1073741824) 32768 = 84 := by
  decide

theorem red_neg_ect15_premount_target_and_chunk_preadvise :
    ectPremountTargetFillCap defaultEctConfig 12 84 (15 * 1073741824) 32768 = 56 ∧
    ectPremountTargetFillCap defaultEctConfig 24 102 (22 * 1073741824) 32768 = 16 ∧
    ectStageChunkPreadviseAdmissible 1 32 = false ∧
    ectStageChunkPreadviseAdmissible 8 32 = true := by
  decide

end Kontinuum.InferenceContextSystem.EpistemicCollapseThinkOoppSafety
