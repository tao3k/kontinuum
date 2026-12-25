// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection & Negative-Control Mutant Suite for Quint Spec #29
// (ADR-0021 Parametric 0-ULP Multi-Quant Tiled Compute & Zero-Hardcoding).

module parametric_quant_tile_dispatch_adversarial {
  import parametric_quant_tile_dispatch.* from "./parametric_quant_tile_dispatch"

  // --- Positive Lifecycle Tests ---

  run positiveAllFiveDtypesAcrossAllTilesTest = {
    init
      .then(dispatchGemm("bf16", 1, 896, 896))
      .then(dispatchGemm("bf16", 64, 4864, 896))
      .then(dispatchGemm("fp8_e4m3", 1, 151936, 896))
      .then(dispatchGemm("fp8_e4m3", 32, 896, 896))
      .then(dispatchGemm("q8_0", 1, 896, 896))
      .then(dispatchGemm("q8_0", 16, 4864, 896))
      .then(dispatchGemm("q4_k_m", 1, 896, 1024))
      .then(dispatchGemm("q4_k_m", 64, 4864, 1024))
      .then(dispatchGemm("q6_k", 8, 896, 512))
      .then(dispatchGemm("q6_k", 256, 4864, 1024))
      .expect(invAll and dispatchedCount == 10 and rejectedCount == 0)
  }

  run positiveFailClosedUnalignedAndRenameInvariantTest = {
    init
      .then(dispatchGemm("q4_k_m", 8, 896, 128))   // 128 % 256 != 0 -> fail-closed reject
      .then(dispatchGemm("q6_k", 64, 896, 64))     // 64 % 256 != 0 -> fail-closed reject
      .then(dispatchGemm("q8_0", 4, 896, 48))      // 48 % 32 != 0 -> fail-closed reject
      .then(resolveMetadataUnderRename("Qwen/Qwen2.5-0.5B-Instruct", "qwen2", "/a/3B-fake", "/b/Llama-3-fake"))
      .then(resolveMetadataUnderRename("meta-llama/Llama-3.2-1B-Instruct", "llama", "/x/qwen-fake", "/y/foo"))
      .expect(invAll and dispatchedCount == 0 and rejectedCount == 3)
  }

  // --- 7 Adversarial Negative-Control Mutants (each MUST violate its target invariant) ---

  // Mutant 1: Mixing legacy scalar simd_shuffle_down at B=1 with AMX float8x8 at B=64 -> 1-2 ULP drift!
  action mutantMixScalarAndAmxTrees(dt: str): bool = all {
    accumTreesByDtype' = accumTreesByDtype.set(dt, Set("scalar_shuffle32", "amx_f32_k8")),
    dispatchedCount' = dispatchedCount + 2,
    rejectedCount' = rejectedCount,
    maxObservedSram' = maxObservedSram,
    alignmentViolations' = alignmentViolations,
    oobLeakViolations' = oobLeakViolations,
    sliceBijectionViolations' = sliceBijectionViolations,
    pathRenameDriftViolations' = pathRenameDriftViolations,
    hardcodedDialectViolations' = hardcodedDialectViolations,
  }

  run mutant1MixedAccumTreeBreaks0UlpTest = {
    init
      .then(mutantMixScalarAndAmxTrees("bf16"))
      .expect(not(invSameAccumulationTreeAcrossBatch) and not(invAll))
  }

  // Mutant 2: Dispatching unaligned Q4_K_M (K=128) instead of rejecting fail-closed.
  action mutantAdmitUnalignedKQuant: bool = all {
    alignmentViolations' = alignmentViolations + 1,
    dispatchedCount' = dispatchedCount + 1,
    rejectedCount' = rejectedCount,
    accumTreesByDtype' = accumTreesByDtype,
    maxObservedSram' = maxObservedSram,
    oobLeakViolations' = oobLeakViolations,
    sliceBijectionViolations' = sliceBijectionViolations,
    pathRenameDriftViolations' = pathRenameDriftViolations,
    hardcodedDialectViolations' = hardcodedDialectViolations,
  }

  run mutant2UnalignedKQuantAdmittedTest = {
    init
      .then(mutantAdmitUnalignedKQuant)
      .expect(not(invBlockAlignmentFailClosed) and not(invAll))
  }

  // Mutant 3: Wrong Q6_K/Q4_K superblock sub-index drops high-nibble slice.
  action mutantCorruptSuperblockSlice: bool = all {
    sliceBijectionViolations' = sliceBijectionViolations + 1,
    dispatchedCount' = dispatchedCount + 1,
    rejectedCount' = rejectedCount,
    accumTreesByDtype' = accumTreesByDtype,
    maxObservedSram' = maxObservedSram,
    alignmentViolations' = alignmentViolations,
    oobLeakViolations' = oobLeakViolations,
    pathRenameDriftViolations' = pathRenameDriftViolations,
    hardcodedDialectViolations' = hardcodedDialectViolations,
  }

  run mutant3SuperblockSliceDriftTest = {
    init
      .then(mutantCorruptSuperblockSlice)
      .expect(not(invSuperblockSliceBijection) and not(invAll))
  }

  // Mutant 4: Naive BK=256 superblock staging blows Apple Silicon 32 KB TG SRAM ceiling (131 KB!).
  action mutantOversizedBk256Tile: bool = all {
    maxObservedSram' = (64 + 64) * (256 + 4) * 4,
    dispatchedCount' = dispatchedCount + 1,
    rejectedCount' = rejectedCount,
    accumTreesByDtype' = accumTreesByDtype,
    alignmentViolations' = alignmentViolations,
    oobLeakViolations' = oobLeakViolations,
    sliceBijectionViolations' = sliceBijectionViolations,
    pathRenameDriftViolations' = pathRenameDriftViolations,
    hardcodedDialectViolations' = hardcodedDialectViolations,
  }

  run mutant4SramOverflowBk256Test = {
    init
      .then(mutantOversizedBk256Tile)
      .expect(not(invThreadgroupSramBounded) and not(invAll))
  }

  // Mutant 5: Missing ng < N / k < K zero-padding contaminates boundary tile output.
  action mutantOobTileLeak: bool = all {
    oobLeakViolations' = oobLeakViolations + 1,
    dispatchedCount' = dispatchedCount + 1,
    rejectedCount' = rejectedCount,
    accumTreesByDtype' = accumTreesByDtype,
    maxObservedSram' = maxObservedSram,
    alignmentViolations' = alignmentViolations,
    sliceBijectionViolations' = sliceBijectionViolations,
    pathRenameDriftViolations' = pathRenameDriftViolations,
    hardcodedDialectViolations' = hardcodedDialectViolations,
  }

  run mutant5OobBoundaryLeakTest = {
    init
      .then(mutantOobTileLeak)
      .expect(not(invZeroOutOfBoundsLeak) and not(invAll))
  }

  // Mutant 6: Legacy filename substring heuristic flips model ID when directory is renamed to ".../3B-test".
  action mutantPathSubstringIdentityDrift: bool = all {
    pathRenameDriftViolations' = pathRenameDriftViolations + 1,
    dispatchedCount' = dispatchedCount,
    rejectedCount' = rejectedCount,
    accumTreesByDtype' = accumTreesByDtype,
    maxObservedSram' = maxObservedSram,
    alignmentViolations' = alignmentViolations,
    oobLeakViolations' = oobLeakViolations,
    sliceBijectionViolations' = sliceBijectionViolations,
    hardcodedDialectViolations' = hardcodedDialectViolations,
  }

  run mutant6PathRenameIdentityDriftTest = {
    init
      .then(mutantPathSubstringIdentityDrift)
      .expect(not(invPathRenameInvariantIdentity) and not(invAll))
  }

  // Mutant 7: Hardcoded model-name dialect branch instead of metadata-driven chat-dialect table.
  action mutantHardcodedDialectSwitch: bool = all {
    hardcodedDialectViolations' = hardcodedDialectViolations + 1,
    dispatchedCount' = dispatchedCount,
    rejectedCount' = rejectedCount,
    accumTreesByDtype' = accumTreesByDtype,
    maxObservedSram' = maxObservedSram,
    alignmentViolations' = alignmentViolations,
    oobLeakViolations' = oobLeakViolations,
    sliceBijectionViolations' = sliceBijectionViolations,
    pathRenameDriftViolations' = pathRenameDriftViolations,
  }

  run mutant7HardcodedDialectBranchTest = {
    init
      .then(mutantHardcodedDialectSwitch)
      .expect(not(invZeroHardcodedDialectBranch) and not(invAll))
  }
}
