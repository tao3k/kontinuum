/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Component-Scoped In-RAM Zero-Copy 1-CB Strided MoE (`IR-1..IR-4`, aligned with
`AR-2/3/4/6/8/9`) & Real Multi-Tap DFlash Speculative Roofline (`DF-1..DF-4`,
aligned with `AR-1/AR-7`) Safety Proof.

Bound 1-to-1 with:
  - JSON Prototypes:
      `runtime/wavefront/features/elastic-wavefront-moe/specs/inram-strided-roofline-default.json`
      `runtime/epistemic-collapse/features/jacobi-lookahead/specs/dflash-drafter-default.json`
  - Scheme Policies:
      `runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy.ss`
      `runtime/epistemic-collapse/dflash-config-and-taps.ss`
  - Quint Spec:
      `dev/proofs/quint/wavefront_inram_strided_and_dflash_roofline_spec.qnt`
  - Attack Catalog:
      `dev/proofs/attacks/wavefront-inram-strided-and-dflash-roofline-attack.json`

Strictly pure Lean 4 (`0 sorry`, `0 axiom`, `-DwarningAsError=true`).
-/

namespace Kontinuum.Wavefront.InRamStridedAndDflashRooflineSafety

/-- Parameterized L1 JSON-Prototype configuration mirrored 1-to-1 from
    `inram-strided-roofline-default.json`. -/
structure InRamStridedConfig where
  inramMaxFileRamPct        : Nat
  minPrefill1cbBatch        : Nat
  minVerifyGroupedGemmBatch : Nat
  prefillChunkTarget        : Nat
  maxMoeTmpMib              : Nat
  skipWarmCalib             : Bool
  skipQuiescentPromote      : Bool
  deriving DecidableEq, Repr

def defaultInRamStridedConfig : InRamStridedConfig :=
  { inramMaxFileRamPct        := 70
    minPrefill1cbBatch        := 16
    minVerifyGroupedGemmBatch := 8
    prefillChunkTarget        := 512
    maxMoeTmpMib              := 64
    skipWarmCalib             := true
    skipQuiescentPromote      := true }

/-- Parameterized L1 JSON-Prototype configuration mirrored 1-to-1 from
    `dflash-drafter-default.json`. -/
structure DFlashDrafterConfig where
  maxRamMbHighMem   : Nat
  maxRamMbLowMem    : Nat
  highMemHostRamMib : Nat
  defaultBlockSize  : Nat
  defaultMaxCtx     : Nat
  defaultFrspecK    : Nat
  maxDraftLayers    : Nat
  maxTapCount       : Nat
  minNetGainBps     : Nat
  maxObsFracBps     : Nat
  deriving DecidableEq, Repr

def defaultDFlashDrafterConfig : DFlashDrafterConfig :=
  { maxRamMbHighMem   := 512
    maxRamMbLowMem    := 128
    highMemHostRamMib := 24576
    defaultBlockSize  := 16
    defaultMaxCtx     := 1024
    defaultFrspecK    := 16384
    maxDraftLayers    := 12
    maxTapCount       := 12
    minNetGainBps     := 10300
    maxObsFracBps     := 3500 }

inductive InRamDispatchMode
  | groupedGemm1cb
  | indirect1cb
  | twoTierFallback
  deriving DecidableEq, Repr

/-- Pure admission predicate (`AR-2`, `AR-8`): mirrors `wavefront-inram-strided-admissible?`. -/
def inramStridedAdmissible
    (fileMib ramMib nLayers nExperts : Nat)
    (hasRecurrent groupedGemmOk indOk : Bool)
    (maxFileRamPct : Nat) : Bool :=
  (fileMib > 0) && (ramMib > 0) && (nLayers > 0) && (nExperts > 0) &&
  (!hasRecurrent) && groupedGemmOk && indOk &&
  (fileMib * 100 <= ramMib * maxFileRamPct)

/-- Pure-Scheme 64-bit strided address formula (`AR-6`): mirrors `wavefront-strided-expert-addr`. -/
def stridedExpertAddr (base64 expertIdx strideBytes : Nat) : Nat :=
  base64 + expertIdx * strideBytes

/-- Pure dispatch mode selector (`AR-3`, `AR-4`, `AR-9`): mirrors `wavefront-inram-strided-dispatch-mode`. -/
def inramStridedDispatchMode
    (inramActive : Bool) (batch : Nat) (moeTmpOk : Bool) (minGgBatch : Nat) : InRamDispatchMode :=
  if !inramActive then .twoTierFallback
  else if batch >= minGgBatch && moeTmpOk then .groupedGemm1cb
  else .indirect1cb

/-- Pure zero-deficit authority flags (`AR-8`, `AR-9`): mirrors `wavefront-inram-zero-deficit-authorities`. -/
def inramZeroDeficitActive (inramActive : Bool) (ooppHookInstalled : Bool) : Bool :=
  inramActive && ooppHookInstalled

/-- `moe-tmp` byte requirement for `B * K * H * 4` (`AR-3`, `AR-9`). -/
def moeTmpBytesSufficient (allocMib batch topK hiddenDim : Nat) : Bool :=
  batch * topK * hiddenDim * 4 <= allocMib * 1048576

/-- Host-RAM-aware DFlash budget cap (`DF-1`): mirrors `dflash-ram-budget-admissible?`. -/
def dflashRamBudgetAdmissible
    (ramMb hostRamMib highMemMib capHi capLo : Nat) : Bool :=
  let cap := if hostRamMib >= highMemMib then capHi else capLo
  (ramMb > 0) && (ramMb <= cap)

/-- Exact linearity check for column-sliced `fc.weight` (`DF-2`). -/
def dflashFcLinearityExact (fcCols kTaps hiddenDim : Nat) : Bool :=
  (kTaps > 0) && (hiddenDim > 0) && (fcCols == kTaps * hiddenDim)

/-- Staging buffer storage-mode soundness for host-written `Q4_0_GPU` tile packing (`DF-3`).
    `storageMode = 0` (`MTLResourceStorageModeShared`) is strictly required;
    `storageMode = 1` (`MTLResourceStorageModePrivate`) silently drops CPU writes. -/
def dflashQ4GpuStagingSound (storageMode : Nat) : Bool :=
  storageMode == 0

/-- Pure AR-7 / DF-4 net-gain guard (bps arithmetic): mirrors `dflash-net-gain-admissible?`. -/
def dflashNetGainAdmissible
    (elBps tauBps obsBps minGainBps maxObsBps : Nat) : Bool :=
  (tauBps > 0) && (obsBps <= maxObsBps) &&
  (elBps * 10000 > minGainBps * (tauBps + obsBps))

/-! ## Core Positive Theorems (`IR-1..IR-4` & `DF-1..DF-4`) -/

/-- `IR-1`: Any model exceeding `maxFileRamPct`% of host RAM is excluded from In-RAM strided binding. -/
theorem ir1_overram_strictly_excluded
    (fileMib ramMib nLayers nExperts maxPct : Nat)
    (hasRec ggOk indOk : Bool)
    (hOver : fileMib * 100 > ramMib * maxPct) :
    inramStridedAdmissible fileMib ramMib nLayers nExperts hasRec ggOk indOk maxPct = false := by
  unfold inramStridedAdmissible
  have hLe : decide (fileMib * 100 <= ramMib * maxPct) = false := by
    simp [Nat.not_le.mpr hOver]
  simp [hLe]

/-- `IR-2`: Pure-Scheme strided 64-bit `e2addr` hydration is strictly injective (`0` aliasing, `0` C/FFI). -/
theorem ir2_strided_addr_strictly_injective
    (base64 e1 e2 stride : Nat)
    (hStride : stride > 0)
    (hLt : e1 < e2) :
    stridedExpertAddr base64 e1 stride < stridedExpertAddr base64 e2 stride := by
  unfold stridedExpertAddr
  exact Nat.add_lt_add_left (Nat.mul_lt_mul_of_pos_right hLt hStride) base64

/-- `IR-3`: Active In-RAM strided mode NEVER falls back to per-layer two-tier staging for any `B >= 1`. -/
theorem ir3_active_inram_never_two_tier
    (batch minGg : Nat) (moeTmpOk : Bool) :
    inramStridedDispatchMode true batch moeTmpOk minGg ≠ .twoTierFallback := by
  unfold inramStridedDispatchMode
  by_cases h : (batch >= minGg && moeTmpOk) = true
  · simp [h]
  · simp [h]

/-- `IR-4`: Default `64 MiB` `moe-tmp` buffer strictly satisfies `B = 512, K = 8, H = 2816` (`44.0 MiB <= 64 MiB`). -/
theorem ir4_default_moe_tmp_satisfies_gemma4_512 :
    moeTmpBytesSufficient defaultInRamStridedConfig.maxMoeTmpMib 512 8 2816 = true := by
  decide

/-- `DF-1`: Default high-RAM host (`32 GiB`) admits real `290 MiB` `dflash-gemma4-26b`, while low-RAM (`16 GiB`) fails closed. -/
theorem df1_host_ram_budget_sound :
    dflashRamBudgetAdmissible 290 32768
      defaultDFlashDrafterConfig.highMemHostRamMib
      defaultDFlashDrafterConfig.maxRamMbHighMem
      defaultDFlashDrafterConfig.maxRamMbLowMem = true ∧
    dflashRamBudgetAdmissible 290 16384
      defaultDFlashDrafterConfig.highMemHostRamMib
      defaultDFlashDrafterConfig.maxRamMbHighMem
      defaultDFlashDrafterConfig.maxRamMbLowMem = false := by
  decide

/-- `DF-2`: Column-sliced `fc.weight` preserves exact linear width for Gemma-4 (`6 * 2816 = 16896`) & Qwen3.5 (`8 * 2560 = 20480`). -/
theorem df2_fc_linearity_gemma4_and_qwen35 :
    dflashFcLinearityExact 16896 6 2816 = true ∧
    dflashFcLinearityExact 20480 8 2560 = true := by
  decide

/-- `DF-3`: Host-written `Q4_0_GPU` pack staging is sound ONLY in Shared mode (`0`), NEVER Private (`1`). -/
theorem df3_shared_staging_required (mode : Nat) :
    dflashQ4GpuStagingSound mode = true ↔ mode = 0 := by
  simp [dflashQ4GpuStagingSound]

/-- `DF-4`: Any admitted DFlash wave with `minGainBps >= 10300` strictly beats `1.03x` effective speedup. -/
theorem df4_net_gain_strictly_positive
    (elBps tauBps obsBps minGainBps maxObsBps : Nat)
    (hAdm : dflashNetGainAdmissible elBps tauBps obsBps minGainBps maxObsBps = true)
    (hFloor : minGainBps >= 10300) :
    elBps * 10000 > 10300 * (tauBps + obsBps) ∧ obsBps <= maxObsBps := by
  unfold dflashNetGainAdmissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨_, hObs⟩, hGain⟩
  have hMono : 10300 * (tauBps + obsBps) <= minGainBps * (tauBps + obsBps) :=
    Nat.mul_le_mul_right (tauBps + obsBps) hFloor
  exact ⟨Nat.lt_of_le_of_lt hMono hGain, hObs⟩

/-! ## Backward-Search Counterexample Refutations (`[RED-NEG-IR-1..4]` & `[RED-NEG-DF-1..4]`) -/

/-- `[RED-NEG-IR-1]`: 34 GiB Over-RAM Qwen4-35B on 32 GiB host MUST be refuted from In-RAM strided mode. -/
theorem red_neg_ir1_overram_34gb_refuted :
    inramStridedAdmissible 34816 32768 40 256 false true true
      defaultInRamStridedConfig.inramMaxFileRamPct = false := by
  decide

/-- `[RED-NEG-IR-2]`: Legacy 24 MiB `moe-tmp` silently broke `B = 512` Grouped GEMM on Gemma-4-26B (`44 MiB > 24 MiB`). -/
theorem red_neg_ir2_legacy_24mib_moe_tmp_refuted :
    moeTmpBytesSufficient 24 512 8 2816 = false := by
  decide

/-- `[RED-NEG-IR-3]`: In-RAM Gemma-4-26B (`16.4 GiB` on `32 GiB`) MUST admit 1-CB Grouped-GEMM at `B = 16` & `B = 512`. -/
theorem red_neg_ir3_inram_gemma4_admitted_1cb :
    inramStridedAdmissible 16800 32768 30 128 false true true
      defaultInRamStridedConfig.inramMaxFileRamPct = true ∧
    inramStridedDispatchMode true 16 true defaultInRamStridedConfig.minVerifyGroupedGemmBatch = .groupedGemm1cb ∧
    inramStridedDispatchMode true 512 true defaultInRamStridedConfig.minVerifyGroupedGemmBatch = .groupedGemm1cb := by
  decide

/-- `[RED-NEG-IR-4]`: Without OOPP inline MoE hook, single-CB zero-sync OOPP prefill is NOT certified. -/
theorem red_neg_ir4_missing_oopp_hook_refuted :
    inramZeroDeficitActive true false = false := by
  decide

/-- `[RED-NEG-DF-1]`: Legacy 128 MiB cap falsely rejected 290 MiB `dflash-gemma4-26b` on 32 GiB Mac; 512 MiB cap admits it. -/
theorem red_neg_df1_legacy_128mib_cap_refuted :
    dflashRamBudgetAdmissible 290 32768 24576 128 128 = false ∧
    dflashRamBudgetAdmissible 290 32768 24576 512 128 = true := by
  decide

/-- `[RED-NEG-DF-2]`: Hardcoded `fc_in_mult = 3` mismatches Gemma-4 `6`-tap `fc.weight` (`16896 != 3 * 2816`). -/
theorem red_neg_df2_hardcoded_3tap_mismatch_refuted :
    dflashFcLinearityExact 16896 3 2816 = false := by
  decide

/-- `[RED-NEG-DF-3]`: Private staging buffer (`storageMode = 1`) for `Q4_0_GPU` packing silently zeroes all weights and MUST be refuted. -/
theorem red_neg_df3_private_q4gpu_staging_refuted :
    dflashQ4GpuStagingSound 1 = false := by
  decide

/-- `[RED-NEG-DF-4]`: Low-acceptance or high-overhead DFlash wave (`E[L]=1.10, tau=1.30, obs=0.20`) is strictly blocked by AR-7. -/
theorem red_neg_df4_unprofitable_dflash_wave_refuted :
    dflashNetGainAdmissible 11000 13000 2000
      defaultDFlashDrafterConfig.minNetGainBps
      defaultDFlashDrafterConfig.maxObsFracBps = false ∧
    dflashNetGainAdmissible 55000 13500 2800
      defaultDFlashDrafterConfig.minNetGainBps
      defaultDFlashDrafterConfig.maxObsFracBps = true := by
  decide

end Kontinuum.Wavefront.InRamStridedAndDflashRooflineSafety
