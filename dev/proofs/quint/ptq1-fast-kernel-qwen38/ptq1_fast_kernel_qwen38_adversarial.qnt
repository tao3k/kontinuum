// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Suite for Quint Spec #47 (`ptq1_fast_kernel_qwen38`):
// Proves every invariant catches concrete production bugs from real 27B bringing-up:
//   M1: Rotating `ssm_alpha/beta` input when `hadamard_skip_ssm_ab=1` violates `invSsmAbUnrotatedPrimal`
//   M2: Skipping `gdn_v_perm` before `ssm_out` FWHT violates `invGdnGroupedBeforeSsmOutFwht`
//   M3: Loading unpermuted HF grouped `ckpt_200` `lora_b` onto GGML tiled base violates `invCkpt200LoraBAligned`
//   M4: Unaligned `K % 128 != 0` dispatch into `PTQ1_0` violates `invPtq1FastKernelZeroSramAndAligned`
//   M5: Unbounded COW block allocation exceeds 32 GB macOS budget (`invMacos32GbMemorySafe`)

module ptq1_fast_kernel_qwen38_adversarial {
  import ptq1_fast_kernel_qwen38.* from "./ptq1_fast_kernel_qwen38"

  action buggyRotatedSsmAbInput: bool = all {
    activePasses' = activePasses,
    hadamardInvEmbedApplied' = true,
    ssmAbInputBasis' = "rotated_H", // BUG: ssm_alpha/beta are unrotated in GGUF!
    ssmOutInputLayout' = ssmOutInputLayout,
    ssmOutFwhtWidth' = ssmOutFwhtWidth,
    loraBAlignedToGgmlTiled' = loraBAlignedToGgmlTiled,
    ptq1BatchColsAligned' = ptq1BatchColsAligned,
    ptq1FastTgSram' = ptq1FastTgSram,
    ptq1FastLutEntries' = ptq1FastLutEntries,
    liveCowBlocks' = liveCowBlocks,
    totalMemMb' = totalMemMb,
    baseT1HashMatch' = baseT1HashMatch
  }

  action buggySkippedGdnVPerm: bool = all {
    activePasses' = activePasses,
    hadamardInvEmbedApplied' = hadamardInvEmbedApplied,
    ssmAbInputBasis' = ssmAbInputBasis,
    ssmOutInputLayout' = "tiled", // BUG: forgot tiled -> grouped perm before signs_6144 FWHT!
    ssmOutFwhtWidth' = ssmOutFwhtWidth,
    loraBAlignedToGgmlTiled' = loraBAlignedToGgmlTiled,
    ptq1BatchColsAligned' = ptq1BatchColsAligned,
    ptq1FastTgSram' = ptq1FastTgSram,
    ptq1FastLutEntries' = ptq1FastLutEntries,
    liveCowBlocks' = liveCowBlocks,
    totalMemMb' = totalMemMb,
    baseT1HashMatch' = baseT1HashMatch
  }

  action buggyUnpermutedCkpt200LoraB: bool = all {
    activePasses' = 3,
    hadamardInvEmbedApplied' = hadamardInvEmbedApplied,
    ssmAbInputBasis' = ssmAbInputBasis,
    ssmOutInputLayout' = ssmOutInputLayout,
    ssmOutFwhtWidth' = ssmOutFwhtWidth,
    loraBAlignedToGgmlTiled' = false, // BUG: HF grouped lora_b applied directly to GGML tiled V/a/b!
    ptq1BatchColsAligned' = ptq1BatchColsAligned,
    ptq1FastTgSram' = ptq1FastTgSram,
    ptq1FastLutEntries' = ptq1FastLutEntries,
    liveCowBlocks' = liveCowBlocks,
    totalMemMb' = totalMemMb,
    baseT1HashMatch' = baseT1HashMatch
  }

  action buggyUnalignedPtq1Dispatch: bool = all {
    activePasses' = activePasses,
    hadamardInvEmbedApplied' = hadamardInvEmbedApplied,
    ssmAbInputBasis' = ssmAbInputBasis,
    ssmOutInputLayout' = ssmOutInputLayout,
    ssmOutFwhtWidth' = ssmOutFwhtWidth,
    loraBAlignedToGgmlTiled' = loraBAlignedToGgmlTiled,
    ptq1BatchColsAligned' = false, // BUG: K % 128 != 0 passed to PTQ1_0 fast kernel!
    ptq1FastTgSram' = ptq1FastTgSram,
    ptq1FastLutEntries' = ptq1FastLutEntries,
    liveCowBlocks' = liveCowBlocks,
    totalMemMb' = totalMemMb,
    baseT1HashMatch' = baseT1HashMatch
  }

  action buggyUnboundedCowBlocks: bool = all {
    activePasses' = 3,
    hadamardInvEmbedApplied' = hadamardInvEmbedApplied,
    ssmAbInputBasis' = ssmAbInputBasis,
    ssmOutInputLayout' = ssmOutInputLayout,
    ssmOutFwhtWidth' = ssmOutFwhtWidth,
    loraBAlignedToGgmlTiled' = loraBAlignedToGgmlTiled,
    ptq1BatchColsAligned' = ptq1BatchColsAligned,
    ptq1FastTgSram' = ptq1FastTgSram,
    ptq1FastLutEntries' = ptq1FastLutEntries,
    liveCowBlocks' = 128,
    totalMemMb' = memBudgetMb(3, 128), // BUG: 128 * 231 MB + base > 35 GB > 32 GB macOS!
    baseT1HashMatch' = baseT1HashMatch
  }

  run m1RotatedSsmAbViolationTest =
    init.then(buggyRotatedSsmAbInput).expect(not(invSsmAbUnrotatedPrimal))

  run m2SkippedGdnVPermViolationTest =
    init.then(buggySkippedGdnVPerm).expect(not(invGdnGroupedBeforeSsmOutFwht))

  run m3UnpermutedCkpt200LoraBViolationTest =
    init.then(buggyUnpermutedCkpt200LoraB).expect(not(invCkpt200LoraBAligned))

  run m4UnalignedPtq1ViolationTest =
    init.then(buggyUnalignedPtq1Dispatch).expect(not(invPtq1FastKernelZeroSramAndAligned))

  run m5UnboundedCowBudgetViolationTest =
    init.then(buggyUnboundedCowBlocks).expect(not(invMacos32GbMemorySafe))

  run valid27BLiveLifecycleTest =
    init
      .then(runQwen35Wave(1, 4, 5120))
      .then(runQwen35Wave(3, 4, 6144))
      .then(runQwen35Wave(3, 4, 17408))
      .then(switchRuntimeToT1)
      .then(releaseAllCowBlocks)
      .expect(invAll and liveCowBlocks == 0 and activePasses == 1 and baseT1HashMatch)
}
