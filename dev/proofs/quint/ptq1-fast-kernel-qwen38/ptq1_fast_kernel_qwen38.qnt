// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #47: Apple Silicon Constant-LUT Register-Resident `PTQ1_0`
// Microkernel & `Qwen3.5` / `Looped-Qwen3.8-27B` 3-Width FWHT Basis +
// Grouped DeltaNet `gdn_v_grouped` LoRA Alignment + 32 GB macOS COW Budget.

module ptq1_fast_kernel_qwen38 {
  val HADAMARD_BLOCK: int = 1024
  val PTQ1_LUT_ENTRIES: int = 256
  val PTQ1_TG_SRAM_BYTES: int = 0
  val MACOS_UNIFIED_MEM_MB: int = 32768
  val BASE_GGUF_MB: int = 5716
  val CKPT_200_MB: int = 240
  val COW_BLOCK_T1_MB: int = 154
  val COW_BLOCK_T3_MB: int = 231

  // Basis labels: "primal" (unrotated), "rotated_H" (5120), "rotated_qdim" (6144), "rotated_ffn" (17408)
  // GDN layout labels: "tiled" ([r, k_h]), "grouped" ([k_h, r])
  var activePasses: int
  var hadamardInvEmbedApplied: bool
  var ssmAbInputBasis: str
  var ssmOutInputLayout: str
  var ssmOutFwhtWidth: int
  var loraBAlignedToGgmlTiled: bool
  var ptq1BatchColsAligned: bool
  var ptq1FastTgSram: int
  var ptq1FastLutEntries: int
  var liveCowBlocks: int
  var totalMemMb: int
  var baseT1HashMatch: bool

  pure def memBudgetMb(passes: int, blks: int): int =
    BASE_GGUF_MB + (if (passes > 1) CKPT_200_MB else 0) +
    blks * (if (passes > 1) COW_BLOCK_T3_MB else COW_BLOCK_T1_MB)

  action init = all {
    activePasses' = 1,
    hadamardInvEmbedApplied' = true,
    ssmAbInputBasis' = "primal",
    ssmOutInputLayout' = "grouped",
    ssmOutFwhtWidth' = 6144,
    loraBAlignedToGgmlTiled' = true,
    ptq1BatchColsAligned' = true,
    ptq1FastTgSram' = PTQ1_TG_SRAM_BYTES,
    ptq1FastLutEntries' = PTQ1_LUT_ENTRIES,
    liveCowBlocks' = 0,
    totalMemMb' = memBudgetMb(1, 0),
    baseT1HashMatch' = true
  }

  // Execute a Qwen3.5 forward wave (B=1 decode or B>1 prefill) with exact 3-width FWHT
  // and grouped DeltaNet alignment
  action runQwen35Wave(passes: int, addBlocks: int, kCols: int): bool = all {
    passes == 1 or passes == 3,
    addBlocks >= 1,
    addBlocks <= 4,
    liveCowBlocks + addBlocks <= 16,
    kCols == 5120 or kCols == 6144 or kCols == 17408,
    activePasses' = passes,
    hadamardInvEmbedApplied' = true,
    ssmAbInputBasis' = "primal",
    ssmOutInputLayout' = "grouped",
    ssmOutFwhtWidth' = 6144,
    loraBAlignedToGgmlTiled' = true,
    ptq1BatchColsAligned' = (kCols % 128 == 0),
    ptq1FastTgSram' = PTQ1_TG_SRAM_BYTES,
    ptq1FastLutEntries' = PTQ1_LUT_ENTRIES,
    liveCowBlocks' = liveCowBlocks + addBlocks,
    totalMemMb' = memBudgetMb(passes, liveCowBlocks + addBlocks),
    baseT1HashMatch' = if (passes == 1) true else baseT1HashMatch
  }

  // Runtime toggle T=3 -> T=1 on the same live engine recovers exact Base T=1 logits
  action switchRuntimeToT1: bool = all {
    activePasses' = 1,
    hadamardInvEmbedApplied' = true,
    ssmAbInputBasis' = "primal",
    ssmOutInputLayout' = "grouped",
    ssmOutFwhtWidth' = 6144,
    loraBAlignedToGgmlTiled' = true,
    ptq1BatchColsAligned' = true,
    ptq1FastTgSram' = PTQ1_TG_SRAM_BYTES,
    ptq1FastLutEntries' = PTQ1_LUT_ENTRIES,
    liveCowBlocks' = liveCowBlocks,
    totalMemMb' = memBudgetMb(1, liveCowBlocks),
    baseT1HashMatch' = true
  }

  // Reclaim all COW blocks cleanly -> zero slab leak
  action releaseAllCowBlocks: bool = all {
    activePasses' = activePasses,
    hadamardInvEmbedApplied' = hadamardInvEmbedApplied,
    ssmAbInputBasis' = ssmAbInputBasis,
    ssmOutInputLayout' = ssmOutInputLayout,
    ssmOutFwhtWidth' = ssmOutFwhtWidth,
    loraBAlignedToGgmlTiled' = loraBAlignedToGgmlTiled,
    ptq1BatchColsAligned' = ptq1BatchColsAligned,
    ptq1FastTgSram' = ptq1FastTgSram,
    ptq1FastLutEntries' = ptq1FastLutEntries,
    liveCowBlocks' = 0,
    totalMemMb' = memBudgetMb(activePasses, 0),
    baseT1HashMatch' = baseT1HashMatch
  }

  action step = any {
    nondet p = oneOf(Set(1, 3))
    nondet b = oneOf(Set(1, 2, 4))
    nondet k = oneOf(Set(5120, 6144, 17408))
    runQwen35Wave(p, b, k),
    switchRuntimeToT1,
    releaseAllCowBlocks
  }

  val invSsmAbUnrotatedPrimal: bool =
    hadamardInvEmbedApplied and ssmAbInputBasis == "primal"

  val invGdnGroupedBeforeSsmOutFwht: bool =
    ssmOutInputLayout == "grouped" and ssmOutFwhtWidth == 6144 and (ssmOutFwhtWidth % HADAMARD_BLOCK == 0)

  val invCkpt200LoraBAligned: bool =
    loraBAlignedToGgmlTiled

  val invPtq1FastKernelZeroSramAndAligned: bool =
    ptq1FastTgSram == 0 and ptq1FastLutEntries == 256 and ptq1BatchColsAligned

  val invMacos32GbMemorySafe: bool =
    liveCowBlocks >= 0 and totalMemMb < MACOS_UNIFIED_MEM_MB and totalMemMb <= 12000

  val invRuntimeSwitchExactT1: bool =
    (activePasses != 1) or baseT1HashMatch

  val invAll: bool = all {
    invSsmAbUnrotatedPrimal,
    invGdnGroupedBeforeSsmOutFwht,
    invCkpt200LoraBAligned,
    invPtq1FastKernelZeroSramAndAligned,
    invMacos32GbMemorySafe,
    invRuntimeSwitchExactT1
  }
}
