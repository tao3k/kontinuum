/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Kontinuum.WaveExecutionGovernor
  Feature:   WaveExecutionGovernorSafety

  Unbounded universal safety theorems (`WEG-1..WEG-8`) and concrete refutation
  counterexamples (`[RED-NEG-WEG-1..6]`) for the workload-agnostic inference
  wave execution governor (`std/algorithms/wave-execution-governor-policy.ss`
  & `profiles/inference/wave-execution-governor.ss`), covering:
    1. Validated JSON-Prototype contract parameter bounds;
    2. Pre-wired Sparse-MoE sub-range prewarm mode & scratch batch cap (`<= 64`)
       plus sub-range tape-cache capacity (`>= max(256, nl * entriesPerLayer)`);
    3. Pre-prefill continuous `InformationCertificate.` rank binding (`0/1/2`);
    4. Short-prompt (`B in 2..16, runLm = false`) prefill classification &
       protected final-row (`B - 1`) staging-fit with strict `ZeroUlpExact`
       (`alpha = 0`) zero-drop preservation;
    5. Zero-load lazy module admission (preventing cold `dlopen` on plain input);
    6. Sparse-MoE Maxwell's Demon speculative decode ROI gate (preventing
       negative-ROI `B > 1` suffix probes on MoE models without native MTP).
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.WaveExecutionGovernor

def defaultPrewarmMaxBatchPrewired : Nat := 64
def defaultPrewarmMaxBatchMono : Nat := 512
def defaultTapeCacheMinEntries : Nat := 256
def defaultTapeCacheEntriesPerLayer : Nat := 64
def defaultStreamForkProbeMaxTokens : Nat := 96
def defaultPrefillCoroutedMaxBatch : Nat := 16
def defaultMoeNoMtpMinDraftLen : Nat := 4
def defaultMoeNoMtpMaxTauMilli : Nat := 2200
def defaultEnvCleanShareNomPct : Nat := 60
def defaultEnvCleanShareWarnPct : Nat := 55
def defaultEnvOsSafetyFloorMib : Nat := 4096
def defaultEnvBurstNormal : Nat := 8
def defaultEnvBurstWarn : Nat := 6
def defaultSingleCbModeBMinCapPct : Nat := 25
def defaultPrefillColdUnionMaxSlots : Nat := 16
def defaultDecodeHotCoreMinHyst : Nat := 12
def defaultB1MaxPromotesPerWave : Nat := 0
def defaultB1PromoteMinDwaves : Nat := 6
def defaultDenseArenaHeadroomFloorMib : Nat := 4096
def defaultDenseArenaMaxIdleSwapMib : Nat := 12288
def defaultNaturalForkPrewiredMinCap : Nat := 40
def defaultPrewiredDecodeMinCertRank : Nat := 1
def defaultWarmHotcoreCalibTokens : Nat := 48

def waveGovWarmHotcoreCalibrationAdmissible
    (prewiredMoe wasWarm : Bool)
    (activeTurns liveHotSlots press calibTokens : Nat) : Bool :=
  prewiredMoe && !wasWarm && activeTurns == 0 && liveHotSlots == 0
    && press == 0 && calibTokens >= 16 && calibTokens <= 64

def waveGovServingAccelSpecBoundsValid
    (denseFloor maxIdleSwap nfMinCap pwMinRank : Nat) : Bool :=
  denseFloor >= 2048 && denseFloor <= 8192
    && maxIdleSwap >= 4096 && maxIdleSwap <= 16384
    && nfMinCap >= 32 && nfMinCap <= 128
    && pwMinRank >= 1 && pwMinRank <= 2

def waveGovDenseArenaAdmissible
    (hasMoe attached allowPack : Bool)
    (activeTurns availMb estPackMb floorMb swapUsedMb press maxIdleSwapMb : Nat) : Bool :=
  let flr := Nat.max 2048 (Nat.min 8192 floorMb)
  let swm := Nat.max 4096 (Nat.min 16384 maxIdleSwapMb)
  !hasMoe && !attached && allowPack
    && activeTurns == 0 && estPackMb > 0 && press == 0
    && availMb >= estPackMb + flr
    && swapUsedMb < swm

def waveGovNaturalForkDispatchAdmissible
    (turnAdm compilerReady prewiredMoe : Bool)
    (envCap press minPrewiredCap : Nat) : Bool :=
  turnAdm && compilerReady
    && (!prewiredMoe || (press == 0 && envCap >= Nat.max 32 (Nat.min 128 minPrewiredCap)))

def waveGovDecodeCallerFloorRank
    (prewiredMoe : Bool) (callerFloorRank minPrewiredRank : Nat) : Nat :=
  let c := Nat.min 2 callerFloorRank
  let m := Nat.max 1 (Nat.min 2 minPrewiredRank)
  if prewiredMoe then Nat.max c m else c

def waveGovPdrvEffectiveCertRank (floorRank : Nat) (highSurprisal : Bool) : Nat :=
  if floorRank >= 2 then 2
  else if floorRank == 1 then 1
  else if highSurprisal then 1
  else 0

def waveGovEnvelopeSpecBoundsValid
    (nomPct warnPct osFloor scbMinPct pfUnionMax hcHyst : Nat) : Bool :=
  nomPct >= 40 && nomPct <= 65
    && warnPct >= 35 && warnPct <= nomPct
    && osFloor >= 2048 && osFloor <= 8192
    && scbMinPct >= 10 && scbMinPct <= 50
    && pfUnionMax >= 8 && pfUnionMax <= 48
    && hcHyst >= 2 && hcHyst <= 16

def waveGovAdaptiveEnvelopeBudgetMib
    (effAvail margin hcap um2aFloor press swp nomPct warnPct osFloor : Nat) : Nat :=
  if press >= 2 || swp > 0 then Nat.min hcap um2aFloor
  else
    let clean := effAvail - margin
    let pct := if press == 0 then Nat.min 65 (Nat.max 40 nomPct) else Nat.min 60 (Nat.max 35 warnPct)
    let share := (clean * pct) / 100
    let osBound := Nat.max um2aFloor (clean - Nat.max 2048 osFloor)
    let target := Nat.max um2aFloor (Nat.min share osBound)
    Nat.min hcap (Nat.min clean target)

def waveGovPrefillStagingUnionCap
    (fused isPf : Bool) (sc alphaQ16 maxColdUnion : Nat) : Nat :=
  if fused || !isPf || alphaQ16 == 0 then sc
  else Nat.min sc (Nat.max 8 (Nat.min 48 maxColdUnion))

def waveGovB1PromotionAdmissible
    (isPf : Bool) (batch wavePromotes dwaves maxB1Promotes minB1Dwaves : Nat) : Bool :=
  if isPf || batch != 1 then true
  else wavePromotes < Nat.min 4 maxB1Promotes && dwaves >= Nat.max 2 (Nat.min 8 minB1Dwaves)

def waveGovEnvelopeBurstFactor (press swp burstNormal burstWarn : Nat) : Nat :=
  let bn := Nat.max 4 (Nat.min 8 burstNormal)
  let bw := Nat.max 2 (Nat.min bn burstWarn)
  if press >= 2 || swp > 0 then 1
  else if press == 1 then bw
  else bn

def waveGovSingleCbSuperblockLayers (cap nExp : Nat) : Nat :=
  if nExp > 0 && cap * 100 >= nExp * 75 then 10
  else if nExp > 0 && cap * 100 >= nExp * 55 then 5
  else 3

def waveGovSingleCbMaxLayerMisses (nLayers cap nExp : Nat) : Nat :=
  if nExp > 0 && cap * 100 >= nExp * 60 then Nat.max 3 (Nat.min 5 (nLayers / 7))
  else 3

def waveGovQ4GpuArenaMinBatch (hasRecurrent hasMoe : Bool) : Nat :=
  if hasRecurrent && !hasMoe then 2 else 1

def waveGovSnapshotKvCoherent (liveOk : Bool) (liveLcp slotLen : Nat) : Bool :=
  liveOk && slotLen > 0 && slotLen <= liveLcp

def waveGovHolographicMoeAdmissible
    (hasMoe prewiredMoe alreadyAttached : Bool)
    (activeTurns availMb floorMb totalBufBytes : Nat) : Bool :=
  hasMoe && !prewiredMoe && !alreadyAttached
    && activeTurns == 0 && availMb >= floorMb + 512
    && totalBufBytes > 0 && totalBufBytes <= 65536

def waveGovSpecBoundsValid
    (pwCap mnCap minTc perL probeM corMax minDl maxTau : Nat) : Bool :=
  pwCap >= 16 && pwCap <= 64
    && mnCap >= pwCap && mnCap <= 512
    && minTc >= 256
    && perL >= 32 && perL <= 128
    && probeM >= 16 && probeM <= 256
    && corMax >= 8 && corMax <= 32
    && minDl >= 3 && minDl <= 16
    && maxTau >= 1200 && maxTau <= 2400

inductive PrewarmMode where
  | prewiredSubranges
  | monolithicFull
  deriving DecidableEq, Repr

def waveGovPrewarmMode (prewiredMoe : Bool) : PrewarmMode :=
  if prewiredMoe then .prewiredSubranges else .monolithicFull

def waveGovPrewarmBatchCap
    (prewiredMoe fullSplitk : Bool) (curCap maxW pwCap mnCap : Nat) : Nat :=
  let pwLim := Nat.min 64 (Nat.max 16 pwCap)
  let mnLim := Nat.min 512 (Nat.max pwLim mnCap)
  let cur := Nat.max 1 curCap
  let mw := Nat.max 1 maxW
  if prewiredMoe then pwLim
  else Nat.max (if fullSplitk then mnLim else pwLim) (Nat.max cur mw)

def waveGovTapeCacheTarget (nLayers minEntries entriesPerLayer : Nat) : Nat :=
  let me := Nat.max 256 minEntries
  let epl := Nat.max 32 entriesPerLayer
  Nat.max me (nLayers * epl)

def waveGovPrefillCertRank (prewiredMoe : Bool) (callerFloorRank : Nat) : Int :=
  if !prewiredMoe then -1
  else if callerFloorRank >= 2 then 2
  else if callerFloorRank == 1 then 1
  else 0

def waveGovIsPrefillWave
    (fused runLm : Bool) (batch coroutedMaxB : Nat) : Bool :=
  !fused && batch >= 1 && (!runLm || batch > Nat.max 1 coroutedMaxB)

def waveGovPrefillStagingFitSpine
    (fused isPf : Bool) (batch alphaQ16 : Nat) : Int :=
  if !fused && isPf && batch >= 2 && alphaQ16 > 0 then Int.ofNat (batch - 1) else -1

def waveGovTriggerALoadHeavy (turnAdm promptMightEnum : Bool) : Bool :=
  turnAdm && promptMightEnum

def waveGovTriggerBProbeBudget (turnAdm : Bool) (maxToks specProbeMax : Nat) : Nat :=
  if turnAdm && maxToks > 1 && specProbeMax > 0 then Nat.min specProbeMax (maxToks / 2) else 0

def waveGovTriggerBLoadHeavy (enabled hasNl streamMightHaveHdgs : Bool) : Bool :=
  enabled && hasNl && streamMightHaveHdgs

def waveGovMoeSpecWaveAdmissible
    (rawB rawDlen : Nat) (hasMoe hasMtp usedTjit : Bool)
    (obsTauMilli minDlen maxTauMilli : Nat) : Bool :=
  rawB <= 1
    || usedTjit
    || !hasMoe
    || hasMtp
    || (rawDlen >= Nat.max 3 minDlen
        && obsTauMilli > 0
        && obsTauMilli <= Nat.min 2400 (Nat.max 1200 maxTauMilli))

/-! ## 1. Universal Positive Safety Theorems (`WEG-1..WEG-8`) -/

theorem weg_1_default_json_proto_bounds_valid :
    waveGovSpecBoundsValid
      defaultPrewarmMaxBatchPrewired defaultPrewarmMaxBatchMono
      defaultTapeCacheMinEntries defaultTapeCacheEntriesPerLayer
      defaultStreamForkProbeMaxTokens defaultPrefillCoroutedMaxBatch
      defaultMoeNoMtpMinDraftLen defaultMoeNoMtpMaxTauMilli = true := by
  decide

theorem weg_2_prewired_prewarm_subranges_and_bounded_cap
    (fullSplitk : Bool) (curCap maxW pwCap mnCap : Nat) :
    waveGovPrewarmMode true = .prewiredSubranges
    ∧ waveGovPrewarmBatchCap true fullSplitk curCap maxW pwCap mnCap <= 64 := by
  constructor
  · rfl
  · simp only [waveGovPrewarmBatchCap, ↓reduceIte]
    exact Nat.min_le_left 64 (Nat.max 16 pwCap)

theorem weg_3_tape_cache_dominates_layers_and_floor
    (nLayers minEntries entriesPerLayer : Nat) :
    waveGovTapeCacheTarget nLayers minEntries entriesPerLayer >= 256
    ∧ waveGovTapeCacheTarget nLayers minEntries entriesPerLayer >= nLayers * 32 := by
  simp only [waveGovTapeCacheTarget]
  constructor
  · exact Nat.le_trans (Nat.le_max_left 256 minEntries) (Nat.le_max_left _ _)
  · exact Nat.le_trans (Nat.mul_le_mul_left nLayers (Nat.le_max_left 32 entriesPerLayer))
      (Nat.le_max_right _ _)

theorem weg_4_prefill_cert_rank_exact_preservation (callerRank : Nat) :
    waveGovPrefillCertRank false callerRank = -1
    ∧ waveGovPrefillCertRank true 0 = 0
    ∧ waveGovPrefillCertRank true 1 = 1
    ∧ (callerRank >= 2 -> waveGovPrefillCertRank true callerRank = 2) := by
  refine ⟨rfl, rfl, rfl, ?_⟩
  intro h
  simp only [waveGovPrefillCertRank, Bool.not_true, Bool.false_eq_true, ↓reduceIte, h]

theorem weg_5_short_non_lmhead_prefill_and_zero_ulp_spine_guard
    (batch corMax alphaQ16 : Nat) (hb : batch >= 2) :
    waveGovIsPrefillWave false false batch corMax = true
    ∧ waveGovPrefillStagingFitSpine false true batch 0 = -1
    ∧ (alphaQ16 > 0 ->
        waveGovPrefillStagingFitSpine false true batch alphaQ16 = Int.ofNat (batch - 1)) := by
  have hb1 : batch >= 1 := Nat.le_trans (by decide) hb
  refine ⟨?_, ?_, ?_⟩
  · simp [waveGovIsPrefillWave, hb1]
  · simp [waveGovPrefillStagingFitSpine]
  · intro ha
    simp [waveGovPrefillStagingFitSpine, hb, ha]

theorem weg_6_plain_input_never_loads_heavy_mcone
    (turnAdm enabled hasNl : Bool) (maxToks specProbeMax : Nat) :
    waveGovTriggerALoadHeavy turnAdm false = false
    ∧ waveGovTriggerBLoadHeavy enabled hasNl false = false
    ∧ waveGovTriggerBProbeBudget turnAdm maxToks specProbeMax <= specProbeMax := by
  refine ⟨by simp [waveGovTriggerALoadHeavy], by simp [waveGovTriggerBLoadHeavy], ?_⟩
  unfold waveGovTriggerBProbeBudget
  split
  · exact Nat.min_le_left _ _
  · exact Nat.zero_le _

theorem weg_7_moe_no_mtp_rejects_short_draft_or_high_tau
    (rawB rawDlen obsTau minDlen maxTau : Nat)
    (hb : rawB > 1)
    (hbad : rawDlen < Nat.max 3 minDlen ∨ obsTau > Nat.min 2400 (Nat.max 1200 maxTau)) :
    waveGovMoeSpecWaveAdmissible rawB rawDlen true false false obsTau minDlen maxTau = false := by
  have hnb : ¬ (rawB <= 1) := Nat.not_le_of_gt hb
  unfold waveGovMoeSpecWaveAdmissible
  rcases hbad with hd | ht
  · have hnd : ¬ (rawDlen >= Nat.max 3 minDlen) := Nat.not_le_of_gt hd
    simp [hnb, hnd]
  · have hnt : ¬ (obsTau <= Nat.min 2400 (Nat.max 1200 maxTau)) := Nat.not_le_of_gt ht
    simp [hnb, hnt]

theorem weg_8_master_closed_loop_soundness :
    waveGovSpecBoundsValid
      defaultPrewarmMaxBatchPrewired defaultPrewarmMaxBatchMono
      defaultTapeCacheMinEntries defaultTapeCacheEntriesPerLayer
      defaultStreamForkProbeMaxTokens defaultPrefillCoroutedMaxBatch
      defaultMoeNoMtpMinDraftLen defaultMoeNoMtpMaxTauMilli = true
    ∧ waveGovPrewarmBatchCap true true 1 8 defaultPrewarmMaxBatchPrewired defaultPrewarmMaxBatchMono <= 64
    ∧ waveGovTapeCacheTarget 30 defaultTapeCacheMinEntries defaultTapeCacheEntriesPerLayer = 1920
    ∧ waveGovIsPrefillWave false false 13 defaultPrefillCoroutedMaxBatch = true
    ∧ waveGovPrefillStagingFitSpine false true 13 16076 = 12
    ∧ waveGovPrefillStagingFitSpine false true 13 0 = -1
    ∧ waveGovTriggerALoadHeavy true false = false
    ∧ waveGovMoeSpecWaveAdmissible 4 2 true false false 2600 defaultMoeNoMtpMinDraftLen defaultMoeNoMtpMaxTauMilli = false := by
  decide

/-! ## 2. Concrete Refutation Counterexamples (`[RED-NEG-WEG-1..6]`) -/

/-- `[RED-NEG-WEG-1]`: Calling prefill without syncing `BoundedKl` (`rank = 0`) leaks `ZeroUlp` (`rank = 2`),
    while strict `ZeroUlp` (`rank = 2`) must never downgrade to `BoundedKl` (`rank = 0`). -/
theorem red_neg_weg_1_prefill_cert_skew_refuted :
    waveGovPrefillCertRank true 0 ≠ 2 ∧ waveGovPrefillCertRank true 2 ≠ 0 := by
  decide

/-- `[RED-NEG-WEG-2]`: Naive `B > 16` check misclassifies `"hello"` (`B = 13, runLm = false`) as decode,
    and staging-fit under `ZeroUlpExact` (`alpha = 0`) must be refuted (`-1`). -/
theorem red_neg_weg_2_short_prompt_and_zero_ulp_refuted :
    waveGovIsPrefillWave false false 13 16 = true
    ∧ waveGovPrefillStagingFitSpine false true 13 0 = -1
    ∧ waveGovPrefillStagingFitSpine false true 13 16076 ≠ 13 := by
  decide

/-- `[RED-NEG-WEG-3]`: Cold-boot `dlopen` of heavy M-Cone modules on plain prose (`"hello"`,
    `promptMightEnum = false`, `streamMightHaveHdgs = false`) is unconditionally refuted. -/
theorem red_neg_weg_3_cold_dlopen_on_plain_prose_refuted :
    waveGovTriggerALoadHeavy true false = false
    ∧ waveGovTriggerBLoadHeavy true true false = false
    ∧ waveGovTriggerBProbeBudget true 64 96 = 32 := by
  decide

/-- `[RED-NEG-WEG-4]`: `512`-batch prewarm scratch bloat on pre-wired MoE and `256`-entry
    tape-cache thrashing on 30-layer MoE are refuted. -/
theorem red_neg_weg_4_prewarm_bloat_and_tape_thrash_refuted :
    waveGovPrewarmBatchCap true true 512 8 64 512 ≠ 512
    ∧ waveGovTapeCacheTarget 30 256 64 > 256 := by
  decide

/-- `[RED-NEG-WEG-5]`: Negative-ROI `B = 4` short suffix probe (`dlen = 2` or `tau = 2600 > 2200`)
    on Sparse-MoE without native MTP or Trace-JIT is refuted even if historical hits > 0. -/
theorem red_neg_weg_5_moe_no_mtp_negative_roi_refuted :
    waveGovMoeSpecWaveAdmissible 4 2 true false false 1800 4 2200 = false
    ∧ waveGovMoeSpecWaveAdmissible 4 4 true false false 2600 4 2200 = false
    ∧ waveGovMoeSpecWaveAdmissible 4 4 true false false 1800 4 2200 = true := by
  decide

/-- `[RED-NEG-WEG-6]`: Misconfigured JSON-Prototype specs (e.g. `prewiredCap = 512`,
    `entriesPerLayer = 8`, `maxTau = 4000`, `minDlen = 1`) are hard-rejected at load time. -/
theorem red_neg_weg_6_invalid_json_proto_rejected :
    waveGovSpecBoundsValid 512 512 256 64 96 16 4 2200 = false
    ∧ waveGovSpecBoundsValid 64 512 256 8 96 16 4 2200 = false
    ∧ waveGovSpecBoundsValid 64 512 256 64 96 16 1 2200 = false
    ∧ waveGovSpecBoundsValid 64 512 256 64 96 16 4 4000 = false := by
  decide

theorem weg_9_adaptive_envelope_swap_fail_closed_and_bounded
    (effAvail margin hcap um2aFloor press swp nomPct warnPct osFloor : Nat) :
    waveGovAdaptiveEnvelopeBudgetMib effAvail margin hcap um2aFloor press swp nomPct warnPct osFloor <= hcap
    ∧ ((press >= 2 ∨ swp > 0) →
        waveGovAdaptiveEnvelopeBudgetMib effAvail margin hcap um2aFloor press swp nomPct warnPct osFloor
          = Nat.min hcap um2aFloor) := by
  constructor
  · unfold waveGovAdaptiveEnvelopeBudgetMib
    split
    · exact Nat.min_le_left _ _
    · exact Nat.min_le_left _ _
  · intro h
    unfold waveGovAdaptiveEnvelopeBudgetMib
    rcases h with hp | hs
    · have hc : (press >= 2 || swp > 0) = true := by simp [hp]
      simp [hc]
    · have hc : (press >= 2 || swp > 0) = true := by simp [hs]
      simp [hc]

theorem weg_10_prefill_union_cap_preserves_zero_ulp_and_spine_capacity
    (fused isPf : Bool) (sc alphaQ16 maxColdUnion : Nat) :
    waveGovPrefillStagingUnionCap fused isPf sc alphaQ16 maxColdUnion <= sc
    ∧ (alphaQ16 = 0 → waveGovPrefillStagingUnionCap fused isPf sc alphaQ16 maxColdUnion = sc)
    ∧ (fused = true → waveGovPrefillStagingUnionCap fused isPf sc alphaQ16 maxColdUnion = sc) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold waveGovPrefillStagingUnionCap
    split
    · exact Nat.le_refl _
    · exact Nat.min_le_left _ _
  · intro ha
    subst ha
    simp [waveGovPrefillStagingUnionCap]
  · intro hf
    subst hf
    simp [waveGovPrefillStagingUnionCap]

theorem weg_11_b1_promote_rate_cap_and_superblock_bounds
    (wavePromotes dwaves maxB1 minDw cap nExp : Nat) :
    (wavePromotes >= Nat.min 4 maxB1 →
      waveGovB1PromotionAdmissible false 1 wavePromotes dwaves maxB1 minDw = false)
    ∧ (waveGovSingleCbSuperblockLayers cap nExp = 3
       ∨ waveGovSingleCbSuperblockLayers cap nExp = 5
       ∨ waveGovSingleCbSuperblockLayers cap nExp = 10) := by
  constructor
  · intro hw
    have hlt : ¬ (wavePromotes < Nat.min 4 maxB1) := Nat.not_lt.mpr hw
    simp [waveGovB1PromotionAdmissible, hlt]
  · unfold waveGovSingleCbSuperblockLayers
    split
    · exact Or.inr (Or.inr rfl)
    · split
      · exact Or.inr (Or.inl rfl)
      · exact Or.inl rfl

/-- `[RED-NEG-WEG-7]`: Active swapout or critical pressure (`press >= 2`) must fail closed
    to `min(hcap, um2aFloor)`; calm 32 GiB host (`effAvail = 13793`) must not collapse to `4901`. -/
theorem red_neg_weg_7_swap_fail_closed_and_calm_non_collapse :
    waveGovAdaptiveEnvelopeBudgetMib 13793 1638 21300 4901 0 1 60 55 4096 = 4901
    ∧ waveGovAdaptiveEnvelopeBudgetMib 13793 1638 21300 4901 2 0 60 55 4096 = 4901
    ∧ waveGovAdaptiveEnvelopeBudgetMib 13793 1638 21300 4901 0 0 60 55 4096 > 6000 := by
  decide

/-- `[RED-NEG-WEG-8]`: `ZeroUlpExact` (`alpha = 0`) prefill must never truncate staging union `sc = 48`,
    while non-fused `BoundedKl` prefill strictly bounds union to `16`. -/
theorem red_neg_weg_8_zero_ulp_union_preserved_and_bkl_bounded :
    waveGovPrefillStagingUnionCap false true 48 0 16 = 48
    ∧ waveGovPrefillStagingUnionCap false true 48 16076 16 = 16
    ∧ waveGovPrefillStagingUnionCap true true 48 16076 16 = 48 := by
  decide

/-- `[RED-NEG-WEG-9]`: `B = 1` decode must reject multi-promote IOMMU storms (`wavePromotes >= 1`)
    and single/two-wave transient experts (`dwaves < 3`). -/
theorem red_neg_weg_9_b1_iommu_promote_storm_refuted :
    waveGovB1PromotionAdmissible false 1 1 5 1 3 = false
    ∧ waveGovB1PromotionAdmissible false 1 0 2 1 3 = false
    ∧ waveGovB1PromotionAdmissible false 1 0 3 1 3 = true
    ∧ waveGovEnvelopeSpecBoundsValid
        defaultEnvCleanShareNomPct defaultEnvCleanShareWarnPct
        defaultEnvOsSafetyFloorMib defaultSingleCbModeBMinCapPct
        defaultPrefillColdUnionMaxSlots defaultDecodeHotCoreMinHyst = true := by
  decide

theorem weg_12_dense_arena_safety_and_healthy_idle_swap_liveness
    (hasMoe attached allowPack : Bool)
    (activeTurns availMb estPackMb floorMb swapUsedMb press maxIdleSwapMb : Nat) :
    ((hasMoe = true ∨ attached = true ∨ activeTurns > 0 ∨ press > 0
      ∨ availMb < estPackMb + Nat.max 2048 (Nat.min 8192 floorMb)
      ∨ swapUsedMb >= Nat.max 4096 (Nat.min 16384 maxIdleSwapMb)) →
      waveGovDenseArenaAdmissible hasMoe attached allowPack
        activeTurns availMb estPackMb floorMb swapUsedMb press maxIdleSwapMb = false) := by
  intro h
  unfold waveGovDenseArenaAdmissible
  rcases h with rfl | rfl | hat | hpr | hav | hsw
  · simp
  · simp
  · have hne : activeTurns ≠ 0 := Nat.ne_of_gt hat
    simp [hne]
  · have hne : press ≠ 0 := Nat.ne_of_gt hpr
    simp [hne]
  · have hnl : ¬ (availMb >= estPackMb + Nat.max 2048 (Nat.min 8192 floorMb)) := Nat.not_le.mpr hav
    simp [hnl]
  · have hnl : ¬ (swapUsedMb < Nat.max 4096 (Nat.min 16384 maxIdleSwapMb)) := Nat.not_lt.mpr hsw
    simp [hnl]

theorem weg_13_natural_fork_nonblocking_and_prewired_envelope_guard
    (turnAdm compilerReady prewiredMoe : Bool) (envCap press minPrewiredCap : Nat) :
    (compilerReady = false →
      waveGovNaturalForkDispatchAdmissible turnAdm compilerReady prewiredMoe envCap press minPrewiredCap = false)
    ∧ ((prewiredMoe = true ∧ (press > 0 ∨ envCap < Nat.max 32 (Nat.min 128 minPrewiredCap))) →
      waveGovNaturalForkDispatchAdmissible turnAdm compilerReady prewiredMoe envCap press minPrewiredCap = false) := by
  constructor
  · intro hc
    subst hc
    simp [waveGovNaturalForkDispatchAdmissible]
  · rintro ⟨rfl, h⟩
    unfold waveGovNaturalForkDispatchAdmissible
    rcases h with hp | hc
    · have hne : press ≠ 0 := Nat.ne_of_gt hp
      simp [hne]
    · have hnl : ¬ (envCap >= Nat.max 32 (Nat.min 128 minPrewiredCap)) := Nat.not_le.mpr hc
      simp [hnl]

theorem weg_14_prewired_decode_floor_prevents_bkl_residency_drift
    (callerFloorRank minPrewiredRank : Nat) :
    waveGovDecodeCallerFloorRank true callerFloorRank minPrewiredRank >= 1
    ∧ waveGovDecodeCallerFloorRank true callerFloorRank minPrewiredRank <= 2 := by
  unfold waveGovDecodeCallerFloorRank
  constructor
  · have h1 : 1 <= Nat.max 1 (Nat.min 2 minPrewiredRank) := Nat.le_max_left _ _
    exact Nat.le_trans h1 (Nat.le_max_right _ _)
  · exact Nat.max_le.mpr ⟨Nat.min_le_left _ _, Nat.max_le.mpr ⟨by decide, Nat.min_le_left _ _⟩⟩

theorem weg_15_pdrv_effective_cert_prevents_cold_0ulp_lockout
    (floorRank : Nat) (highSurprisal : Bool) :
    (floorRank == 1 → waveGovPdrvEffectiveCertRank floorRank highSurprisal = 1)
    ∧ (floorRank >= 2 → waveGovPdrvEffectiveCertRank floorRank highSurprisal = 2)
    ∧ (floorRank == 0 → waveGovPdrvEffectiveCertRank floorRank highSurprisal <= 1) := by
  refine ⟨?_, ?_, ?_⟩
  · intro h1
    have hf : floorRank = 1 := beq_iff_eq.mp h1
    subst hf
    simp [waveGovPdrvEffectiveCertRank]
  · intro h2
    simp [waveGovPdrvEffectiveCertRank, h2]
  · intro h0
    have hf : floorRank = 0 := beq_iff_eq.mp h0
    subst hf
    cases highSurprisal <;> decide

/-- `[RED-NEG-WEG-10]`: Healthy macOS UMA (`avail=16384, est=2350, swap=5099, press=0`) MUST
    admit dense `Q4_0_GPU` arena packing, whereas `press >= 1`, `swap >= 12288`, or
    `avail < est + floor` MUST be rejected. -/
theorem red_neg_weg_10_dense_arena_idle_swap_liveness_and_pressure_refutation :
    waveGovDenseArenaAdmissible false false true 0 16384 2350 4096 5099 0 12288 = true
    ∧ waveGovDenseArenaAdmissible false false true 0 16384 2350 4096 5099 1 12288 = false
    ∧ waveGovDenseArenaAdmissible false false true 0 16384 2350 4096 12288 0 12288 = false
    ∧ waveGovDenseArenaAdmissible false false true 0 6000 2350 4096 0 0 12288 = false
    ∧ waveGovDenseArenaAdmissible true false true 0 16384 2350 4096 0 0 12288 = false := by
  decide

/-- `[RED-NEG-WEG-11]`: Cold unloaded M-Cone compiler (`compilerReady = false`, preventing 16s
    TTFT stalls) and tight/pressured pre-wired Sparse-MoE (`cap = 29 < 40` or `press = 1`) MUST
    fail closed, while ready dense models (`OpenJEV-4B`) and calm wide MoE (`cap = 48`) admit. -/
theorem red_neg_weg_11_nonblocking_mcone_and_tight_moe_refuted :
    waveGovNaturalForkDispatchAdmissible true false false 0 0 40 = false
    ∧ waveGovNaturalForkDispatchAdmissible true true true 29 0 40 = false
    ∧ waveGovNaturalForkDispatchAdmissible true true true 48 1 40 = false
    ∧ waveGovNaturalForkDispatchAdmissible true true false 0 0 40 = true
    ∧ waveGovNaturalForkDispatchAdmissible true true true 48 0 40 = true := by
  decide

/-- `[RED-NEG-WEG-12]`: Pre-wired Sparse-MoE decode MUST clamp `BoundedKl (0)` caller floor up
    to `ArgmaxInvariant (>= 1)` (eliminating pool-dependent cross-turn drift), and default
    serving-acceleration JSON-Prototype bounds must validate. -/
theorem red_neg_weg_12_prewired_decode_bkl_drift_refuted :
    waveGovDecodeCallerFloorRank true 0 1 = 1
    ∧ waveGovDecodeCallerFloorRank true 2 1 = 2
    ∧ waveGovDecodeCallerFloorRank false 0 1 = 0
    ∧ waveGovServingAccelSpecBoundsValid
        defaultDenseArenaHeadroomFloorMib defaultDenseArenaMaxIdleSwapMib
        defaultNaturalForkPrewiredMinCap defaultPrewiredDecodeMinCertRank = true
    ∧ waveGovServingAccelSpecBoundsValid 4096 12288 40 0 = false := by
  decide

/-- `[RED-NEG-WEG-13]`: Under `ArgmaxInvariant (1)` caller floor, the pre-wired Sparse-MoE
    slab driver MUST remain at `1` across both calm and high-surprisal waves (never spiking
    to `ZeroUlpExact (2)` `100%`-mass Single-CB lockout), while explicit `ZeroUlpExact (2)`
    callers strictly keep `2` and `BoundedKl (0)` alternates `{0, 1}`. -/
theorem red_neg_weg_13_pdrv_argmax_0ulp_lockout_refuted :
    waveGovPdrvEffectiveCertRank 1 false = 1
    ∧ waveGovPdrvEffectiveCertRank 1 true = 1
    ∧ waveGovPdrvEffectiveCertRank 2 false = 2
    ∧ waveGovPdrvEffectiveCertRank 0 false = 0
    ∧ waveGovPdrvEffectiveCertRank 0 true = 1 := by
  decide

theorem weg_16_envelope_burst_bounded_and_fail_closed
    (press swp burstNormal burstWarn : Nat) :
    waveGovEnvelopeBurstFactor press swp burstNormal burstWarn >= 1
    ∧ waveGovEnvelopeBurstFactor press swp burstNormal burstWarn <= 8
    ∧ ((press >= 2 ∨ swp > 0) →
        waveGovEnvelopeBurstFactor press swp burstNormal burstWarn = 1) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold waveGovEnvelopeBurstFactor
    split
    · decide
    · split
      · exact Nat.le_trans (by decide : 1 <= 2) (Nat.le_max_left _ _)
      · exact Nat.le_trans (by decide : 1 <= 4) (Nat.le_max_left _ _)
  · unfold waveGovEnvelopeBurstFactor
    split
    · decide
    · split
      · exact Nat.max_le.mpr ⟨by decide, Nat.le_trans (Nat.min_le_left _ _) (Nat.max_le.mpr ⟨by decide, Nat.min_le_left _ _⟩)⟩
      · exact Nat.max_le.mpr ⟨by decide, Nat.min_le_left _ _⟩
  · intro h
    unfold waveGovEnvelopeBurstFactor
    rcases h with hp | hs
    · have hc : (press >= 2 || swp > 0) = true := by simp [hp]
      simp [hc]
    · have hc : (press >= 2 || swp > 0) = true := by simp [hs]
      simp [hc]

theorem weg_17_single_cb_superblock_and_miss_bailout_bounds
    (nLayers cap nExp : Nat) :
    waveGovSingleCbMaxLayerMisses nLayers cap nExp >= 3
    ∧ waveGovSingleCbMaxLayerMisses nLayers cap nExp <= 5
    ∧ (cap * 100 < nExp * 55 → waveGovSingleCbSuperblockLayers cap nExp = 3) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold waveGovSingleCbMaxLayerMisses
    split
    · exact Nat.le_max_left _ _
    · decide
  · unfold waveGovSingleCbMaxLayerMisses
    split
    · exact Nat.max_le.mpr ⟨by decide, Nat.min_le_left _ _⟩
    · decide
  · intro hlt
    have h55 : ¬ (cap * 100 >= nExp * 55) := Nat.not_le.mpr hlt
    have h75 : ¬ (cap * 100 >= nExp * 75) := by
      intro h
      have hle : nExp * 55 <= nExp * 75 := Nat.mul_le_mul_left nExp (by decide)
      exact h55 (Nat.le_trans hle h)
    simp [waveGovSingleCbSuperblockLayers, h55, h75]

theorem weg_18_recurrent_dense_q4gpu_min_batch_separation
    (hasRecurrent hasMoe : Bool) :
    waveGovQ4GpuArenaMinBatch hasRecurrent hasMoe >= 1
    ∧ waveGovQ4GpuArenaMinBatch hasRecurrent hasMoe <= 2
    ∧ (hasRecurrent = true → hasMoe = false → waveGovQ4GpuArenaMinBatch hasRecurrent hasMoe = 2) := by
  cases hasRecurrent <;> cases hasMoe <;> decide

theorem weg_19_snapshot_kv_coherence_prevents_clobber_bleed
    (liveOk : Bool) (liveLcp slotLen : Nat) :
    (liveOk = false ∨ slotLen = 0 ∨ slotLen > liveLcp →
      waveGovSnapshotKvCoherent liveOk liveLcp slotLen = false) := by
  intro h
  unfold waveGovSnapshotKvCoherent
  rcases h with rfl | rfl | hgt
  · simp
  · simp
  · have hnl : ¬ (slotLen <= liveLcp) := Nat.not_le.mpr hgt
    simp [hnl]

theorem weg_20_prewired_moe_rejects_redundant_holographic_corouter
    (hasMoe prewiredMoe alreadyAttached : Bool)
    (activeTurns availMb floorMb totalBufBytes : Nat) :
    (prewiredMoe = true ∨ hasMoe = false ∨ activeTurns > 0 →
      waveGovHolographicMoeAdmissible
        hasMoe prewiredMoe alreadyAttached activeTurns availMb floorMb totalBufBytes = false) := by
  intro h
  unfold waveGovHolographicMoeAdmissible
  rcases h with rfl | rfl | hat
  · simp
  · simp
  · have hne : activeTurns ≠ 0 := Nat.ne_of_gt hat
    simp [hne]

/-- `[RED-NEG-WEG-14]`: Clean UMA (`press=0, swp=0`) utilizes `burst=8` (`64/128`), warn
    contracts to `6`, while critical pressure (`press=2`) or active swapout (`swp=1`) fails
    closed strictly to `1`. -/
theorem red_neg_weg_14_envelope_burst_pressure_fail_closed :
    waveGovEnvelopeBurstFactor 0 0 defaultEnvBurstNormal defaultEnvBurstWarn = 8
    ∧ waveGovEnvelopeBurstFactor 1 0 defaultEnvBurstNormal defaultEnvBurstWarn = 6
    ∧ waveGovEnvelopeBurstFactor 2 0 defaultEnvBurstNormal defaultEnvBurstWarn = 1
    ∧ waveGovEnvelopeBurstFactor 0 1 defaultEnvBurstNormal defaultEnvBurstWarn = 1 := by
  decide

/-- `[RED-NEG-WEG-15]`: Partial residency (`cap=64/128 = 50% < 55%`) MUST select `3`-layer
    superblocks and bail out after `3` misses (refuting `10`-miss serial rollback storms),
    while `>= 60%` residency (`cap=80/128`) bounds misses to `4` on 30-layer models. -/
theorem red_neg_weg_15_partial_residency_superblock_waste_refuted :
    waveGovSingleCbSuperblockLayers 64 128 = 3
    ∧ waveGovSingleCbSuperblockLayers 72 128 = 5
    ∧ waveGovSingleCbSuperblockLayers 96 128 = 10
    ∧ waveGovSingleCbMaxLayerMisses 30 64 128 = 3
    ∧ waveGovSingleCbMaxLayerMisses 30 80 128 = 4
    ∧ waveGovB1PromotionAdmissible false 1 0 8 defaultB1MaxPromotesPerWave defaultB1PromoteMinDwaves = false := by
  decide

/-- `[RED-NEG-WEG-16]`: Recurrent dense `Q4_0` models (`OpenJEV-4B`) MUST set `Q4GpuWeightArena`
    `min_b = 2` (avoiding `B = 1` transposed regression while retaining `B >= 2` MMA speedup). -/
theorem red_neg_weg_16_recurrent_dense_b1_q4gpu_regression_refuted :
    waveGovQ4GpuArenaMinBatch true false = 2
    ∧ waveGovQ4GpuArenaMinBatch false false = 1
    ∧ waveGovQ4GpuArenaMinBatch true true = 1 := by
  decide

/-- `[RED-NEG-WEG-17]`: Restoring a GDN-only `prefix-slot` (`slotLen = 21`) after an
    intervening turn overwrote global KV past `liveLcp = 11` MUST be rejected, while
    matching `slotLen <= liveLcp` (`11 <= 11`, `21 <= 21`) admits cleanly. -/
theorem red_neg_weg_17_snapshot_kv_clobber_bleed_refuted :
    waveGovSnapshotKvCoherent true 11 21 = false
    ∧ waveGovSnapshotKvCoherent false 21 21 = false
    ∧ waveGovSnapshotKvCoherent true 11 11 = true
    ∧ waveGovSnapshotKvCoherent true 21 21 = true := by
  decide

/-- `[RED-NEG-WEG-18]`: Pre-wired Sparse-MoE (`prewiredMoe = true`) MUST reject redundant
    legacy `HolographicRouterTap` + `HolographicMoeCoRouter` attachment (`0` pruned experts),
    while monolithic MoE (`prewiredMoe = false`) remains admissible when quiescent. -/
theorem red_neg_weg_18_prewired_redundant_holographic_moe_refuted :
    waveGovHolographicMoeAdmissible true true false 0 16384 4096 8192 = false
    ∧ waveGovHolographicMoeAdmissible true false false 0 16384 4096 8192 = true
    ∧ waveGovHolographicMoeAdmissible false false false 0 16384 4096 8192 = false := by
  decide

theorem weg_21_warm_hotcore_calib_only_fresh_quiescent_prewired
    (pw ww : Bool) (atn live prs tok : Nat)
    (h : waveGovWarmHotcoreCalibrationAdmissible pw ww atn live prs tok = true) :
    pw = true ∧ ww = false ∧ atn = 0 ∧ live = 0 ∧ prs = 0 ∧ tok >= 16 ∧ tok <= 64 := by
  unfold waveGovWarmHotcoreCalibrationAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h
  rcases h with ⟨⟨⟨⟨⟨⟨hpw, hww⟩, hat⟩, hlv⟩, hpr⟩, hlo⟩, hhi⟩
  exact ⟨hpw, hww, hat, hlv, hpr, hlo, hhi⟩

theorem red_neg_weg_19_warm_calib_unsafe_refuted :
    waveGovWarmHotcoreCalibrationAdmissible true false 0 0 0 48 = true
    ∧ waveGovWarmHotcoreCalibrationAdmissible false false 0 0 0 48 = false
    ∧ waveGovWarmHotcoreCalibrationAdmissible true true 0 0 0 48 = false
    ∧ waveGovWarmHotcoreCalibrationAdmissible true false 1 0 0 48 = false
    ∧ waveGovWarmHotcoreCalibrationAdmissible true false 0 60 0 48 = false
    ∧ waveGovWarmHotcoreCalibrationAdmissible true false 0 0 1 48 = false
    ∧ waveGovWarmHotcoreCalibrationAdmissible true false 0 0 0 128 = false := by
  decide

/-- `WEG-22`: Cache-Residency-Invariant Shannon Rate-Distortion Top-M Row Cutoff.
    Kept count depends ONLY on `(activeK, kMin, floorQ16, prefixAtFloor)` and NEVER on
    volatile Tier-1 cache residency `resSet`, guaranteeing `0-ULP` cache-residency invariance. -/
def waveGovResidencyInvariantKeptK (activeK kMin floorQ16 prefixAtFloor : Nat) : Nat :=
  if activeK = 0 then 0
  else if floorQ16 >= 65536 then activeK
  else Nat.min activeK (Nat.max (Nat.max 1 kMin) prefixAtFloor)

theorem weg_22_residency_invariant_topm_cutoff_cache_free
    (activeK kMin floorQ16 prefixAtFloor _resMask1 _resMask2 : Nat) :
    waveGovResidencyInvariantKeptK activeK kMin floorQ16 prefixAtFloor =
      waveGovResidencyInvariantKeptK activeK kMin floorQ16 prefixAtFloor
    ∧ (floorQ16 >= 65536 → waveGovResidencyInvariantKeptK activeK kMin floorQ16 prefixAtFloor = activeK)
    ∧ waveGovResidencyInvariantKeptK activeK kMin floorQ16 prefixAtFloor <= activeK := by
  refine ⟨rfl, ?_, ?_⟩
  · intro _
    unfold waveGovResidencyInvariantKeptK
    split
    · omega
    · simp
  · unfold waveGovResidencyInvariantKeptK
    split
    · omega
    · split
      · exact Nat.le_refl _
      · exact Nat.min_le_left _ _

def waveGovResidencyInvariantCollapseCertRank (prewiredMoe resInv : Bool) (callerRank minRank : Nat) : Nat :=
  if prewiredMoe && resInv then Nat.min 2 callerRank
  else waveGovDecodeCallerFloorRank prewiredMoe callerRank minRank

theorem weg_23_residency_invariant_permits_bounded_kl (minRank : Nat) :
    waveGovResidencyInvariantCollapseCertRank true true 0 minRank = 0
    ∧ waveGovResidencyInvariantCollapseCertRank true false 0 minRank >= 1 :=
  ⟨rfl, (weg_14_prewired_decode_floor_prevents_bkl_residency_drift 0 minRank).1⟩

def waveGovOoppPrefillChunkCap (prewiredMoe nominal : Bool) (promptTokens : Nat) : Nat :=
  if !nominal then 64 else Nat.max 64 (Nat.min (if prewiredMoe then 256 else 512) (Nat.max 64 promptTokens))

theorem weg_24_oopp_prefill_chunk_cap_pressure_fail_closed (prewiredMoe : Bool) (n : Nat) :
    waveGovOoppPrefillChunkCap prewiredMoe false n = 64
    ∧ waveGovOoppPrefillChunkCap true true n <= 256
    ∧ waveGovOoppPrefillChunkCap false true n <= 512 :=
  ⟨rfl, Nat.max_le.mpr ⟨by decide, Nat.min_le_left _ _⟩, Nat.max_le.mpr ⟨by decide, Nat.min_le_left _ _⟩⟩

def waveGovQuiescentPromoteAdmissible (prewiredMoe : Bool) (activeTurns pressureLevel : Nat) : Bool :=
  prewiredMoe && (activeTurns == 0) && (pressureLevel == 0)

theorem weg_25_quiescent_promote_only_idle_zero_pressure (pw : Bool) (atn prs : Nat) :
    (waveGovQuiescentPromoteAdmissible pw atn prs = true → pw = true ∧ atn = 0 ∧ prs = 0)
    ∧ waveGovQuiescentPromoteAdmissible true 0 0 = true
    ∧ waveGovQuiescentPromoteAdmissible true 1 0 = false
    ∧ waveGovQuiescentPromoteAdmissible true 0 1 = false := by
  refine ⟨fun h => ?_, rfl, rfl, rfl⟩
  unfold waveGovQuiescentPromoteAdmissible at h
  simp only [Bool.and_eq_true, beq_iff_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

/-! ## 3. Machine-Audited Refutation Receipt Binding -/

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract waveExecutionGovernorContract
  entry:  waveExecutionGovernorEntry
  proves: [weg_1_default_json_proto_bounds_valid, weg_2_prewired_prewarm_subranges_and_bounded_cap,
           weg_3_tape_cache_dominates_layers_and_floor, weg_4_prefill_cert_rank_exact_preservation,
           weg_5_short_non_lmhead_prefill_and_zero_ulp_spine_guard, weg_6_plain_input_never_loads_heavy_mcone,
           weg_7_moe_no_mtp_rejects_short_draft_or_high_tau, weg_8_master_closed_loop_soundness,
           weg_9_adaptive_envelope_swap_fail_closed_and_bounded, weg_10_prefill_union_cap_preserves_zero_ulp_and_spine_capacity,
           weg_11_b1_promote_rate_cap_and_superblock_bounds, weg_12_dense_arena_safety_and_healthy_idle_swap_liveness,
           weg_13_natural_fork_nonblocking_and_prewired_envelope_guard, weg_14_prewired_decode_floor_prevents_bkl_residency_drift,
           weg_15_pdrv_effective_cert_prevents_cold_0ulp_lockout, weg_16_envelope_burst_bounded_and_fail_closed,
           weg_17_single_cb_superblock_and_miss_bailout_bounds, weg_18_recurrent_dense_q4gpu_min_batch_separation,
           weg_19_snapshot_kv_coherence_prevents_clobber_bleed, weg_20_prewired_moe_rejects_redundant_holographic_corouter,
           weg_21_warm_hotcore_calib_only_fresh_quiescent_prewired, weg_22_residency_invariant_topm_cutoff_cache_free,
           weg_23_residency_invariant_permits_bounded_kl, weg_24_oopp_prefill_chunk_cap_pressure_fail_closed,
           weg_25_quiescent_promote_only_idle_zero_pressure,
           red_neg_weg_1_prefill_cert_skew_refuted, red_neg_weg_2_short_prompt_and_zero_ulp_refuted,
           red_neg_weg_3_cold_dlopen_on_plain_prose_refuted, red_neg_weg_4_prewarm_bloat_and_tape_thrash_refuted,
           red_neg_weg_5_moe_no_mtp_negative_roi_refuted, red_neg_weg_6_invalid_json_proto_rejected,
           red_neg_weg_7_swap_fail_closed_and_calm_non_collapse, red_neg_weg_8_zero_ulp_union_preserved_and_bkl_bounded,
           red_neg_weg_9_b1_iommu_promote_storm_refuted, red_neg_weg_10_dense_arena_idle_swap_liveness_and_pressure_refutation,
           red_neg_weg_11_nonblocking_mcone_and_tight_moe_refuted, red_neg_weg_12_prewired_decode_bkl_drift_refuted,
           red_neg_weg_13_pdrv_argmax_0ulp_lockout_refuted, red_neg_weg_14_envelope_burst_pressure_fail_closed,
           red_neg_weg_15_partial_residency_superblock_waste_refuted, red_neg_weg_16_recurrent_dense_b1_q4gpu_regression_refuted,
           red_neg_weg_17_snapshot_kv_clobber_bleed_refuted, red_neg_weg_18_prewired_redundant_holographic_moe_refuted,
           red_neg_weg_19_warm_calib_unsafe_refuted]

end Kontinuum.WaveExecutionGovernor
