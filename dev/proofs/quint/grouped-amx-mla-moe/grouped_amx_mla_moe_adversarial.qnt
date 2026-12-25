// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection & Negative-Control Mutant Suite for Quint Spec #30
// (ADR-0022 Zero-Sync GPU-Indirect Grouped AMX Sparse MoE & Split-8 Flash-MLA).

module grouped_amx_mla_moe_adversarial {
  import grouped_amx_mla_moe.* from "./grouped_amx_mla_moe"

  // --- Positive Lifecycle Tests ---

  run positiveAllEightDtypesGroupedMoeAndSplit8MlaTest = {
    init
      .then(execGroupedAmxMoe("f32", 1, 4, 32, 4, 1024))
      .then(execGroupedAmxMoe("f16", 8, 4, 32, 16, 1024))
      .then(execGroupedAmxMoe("q4_0", 32, 4, 32, 32, 1024))
      .then(execGroupedAmxMoe("bf16", 64, 8, 256, 64, 2048))
      .then(execGroupedAmxMoe("fp8_e4m3", 16, 4, 128, 32, 1024))
      .then(execGroupedAmxMoe("q8_0", 32, 4, 32, 24, 1024))
      .then(execGroupedAmxMoe("q4_k_m", 1, 4, 32, 4, 1024))
      .then(execGroupedAmxMoe("q4_k_m", 64, 4, 32, 32, 1024))
      .then(execGroupedAmxMoe("q6_k", 1, 4, 32, 4, 1024))
      .then(execGroupedAmxMoe("q6_k", 32, 4, 32, 32, 1024))
      .then(execSplit8FlashMla("q4_k_m", 128, 256))
      .then(execSplit8FlashMla("q6_k", 1024, 512))
      .expect(invAll and dispatchedSteps == 12)
  }

  run positiveHighRankSpillAndDeepSeek256ExpertsTest = {
    init
      .then(execSplit8FlashMla("q8_0", 1, 768))
      .then(execSplit8FlashMla("bf16", 4096, 1024))
      .then(execGroupedAmxMoe("q6_k", 64, 8, 256, 128, 2048))
      .expect(invAll and dispatchedSteps == 3 and maxObservedMlaSram <= MAX_TG_SRAM_BYTES)
  }

  // --- 7 Adversarial Negative-Control Mutants (each MUST violate its target invariant) ---

  // Mutant 1: Off-by-one tile ceiling drops tail token slot in an active expert bucket.
  action mutantDropTailSlotInGroupedTile: bool = all {
    tileCoverageViolations' = tileCoverageViolations + 1,
    dispatchedSteps' = dispatchedSteps + 1,
    inactiveExpertTileViolations' = inactiveExpertTileViolations,
    canonicalRankOrderViolations' = canonicalRankOrderViolations,
    accumTreesByDtype' = accumTreesByDtype,
    silentZeroViolations' = silentZeroViolations,
    split8MlaViolations' = split8MlaViolations,
    maxObservedMlaSram' = maxObservedMlaSram,
    hostSyncInLayerCount' = hostSyncInLayerCount,
  }

  run mutant1DroppedGroupedTileSlotTest = {
    init
      .then(mutantDropTailSlotInGroupedTile)
      .expect(not(invGroupedTilesExactCoverage) and not(invAll))
  }

  // Mutant 2: Emitting dummy tiles for inactive experts (cnt[e] == 0) wastes memory bandwidth.
  action mutantEmitInactiveExpertTile: bool = all {
    inactiveExpertTileViolations' = inactiveExpertTileViolations + 1,
    dispatchedSteps' = dispatchedSteps + 1,
    tileCoverageViolations' = tileCoverageViolations,
    canonicalRankOrderViolations' = canonicalRankOrderViolations,
    accumTreesByDtype' = accumTreesByDtype,
    silentZeroViolations' = silentZeroViolations,
    split8MlaViolations' = split8MlaViolations,
    maxObservedMlaSram' = maxObservedMlaSram,
    hostSyncInLayerCount' = hostSyncInLayerCount,
  }

  run mutant2InactiveExpertTileWasteTest = {
    init
      .then(mutantEmitInactiveExpertTile)
      .expect(not(invInactiveExpertsZeroTiles) and not(invAll))
  }

  // Mutant 3: Atomic accumulation in tile completion order instead of canonical k=0..K-1 order -> ULP drift!
  action mutantNonCanonicalAtomicReduce: bool = all {
    canonicalRankOrderViolations' = canonicalRankOrderViolations + 1,
    dispatchedSteps' = dispatchedSteps + 1,
    tileCoverageViolations' = tileCoverageViolations,
    inactiveExpertTileViolations' = inactiveExpertTileViolations,
    accumTreesByDtype' = accumTreesByDtype,
    silentZeroViolations' = silentZeroViolations,
    split8MlaViolations' = split8MlaViolations,
    maxObservedMlaSram' = maxObservedMlaSram,
    hostSyncInLayerCount' = hostSyncInLayerCount,
  }

  run mutant3NonCanonicalAtomicReduceTest = {
    init
      .then(mutantNonCanonicalAtomicReduce)
      .expect(not(invCanonicalRankReduceOrder) and not(invAll))
  }

  // Mutant 4: Mixing scalar 1-thread GEMV at B=1 with grouped AMX at B>1 breaks 0-ULP batch invariance.
  action mutantMixScalarAndGroupedAmxTree(dt: str): bool = all {
    accumTreesByDtype' = accumTreesByDtype.set(dt, Set("scalar_1thread", "amx_f32_k8")),
    dispatchedSteps' = dispatchedSteps + 2,
    tileCoverageViolations' = tileCoverageViolations,
    inactiveExpertTileViolations' = inactiveExpertTileViolations,
    canonicalRankOrderViolations' = canonicalRankOrderViolations,
    silentZeroViolations' = silentZeroViolations,
    split8MlaViolations' = split8MlaViolations,
    maxObservedMlaSram' = maxObservedMlaSram,
    hostSyncInLayerCount' = hostSyncInLayerCount,
  }

  run mutant4MixedScalarGroupedAmxTreeTest = {
    init
      .then(mutantMixScalarAndGroupedAmxTree("q8_0"))
      .expect(not(invGroupedAmxSameTreeAsB1) and not(invAll))
  }

  // Mutant 5: Legacy ADR-0020 bug — Q4_K_M / Q6_K silently falls through to return 0.0f!
  action mutantSilentZeroKQuant: bool = all {
    silentZeroViolations' = silentZeroViolations + 1,
    accumTreesByDtype' = accumTreesByDtype.set("q4_k_m", Set("silent_zero")),
    dispatchedSteps' = dispatchedSteps + 1,
    tileCoverageViolations' = tileCoverageViolations,
    inactiveExpertTileViolations' = inactiveExpertTileViolations,
    canonicalRankOrderViolations' = canonicalRankOrderViolations,
    split8MlaViolations' = split8MlaViolations,
    maxObservedMlaSram' = maxObservedMlaSram,
    hostSyncInLayerCount' = hostSyncInLayerCount,
  }

  run mutant5SilentZeroKQuantTest = {
    init
      .then(mutantSilentZeroKQuant)
      .expect(not(invAllEightDtypesNoSilentZero) and not(invGroupedAmxSameTreeAsB1) and not(invAll))
  }

  // Mutant 6: Hardcoding r_kv=1024 into on-chip Split-8 TG SRAM overflows 32 KB ceiling (32,832 B).
  action mutantSplit8SramOverflow: bool = all {
    maxObservedMlaSram' = 8 * 1024 * 4 + 64,
    split8MlaViolations' = split8MlaViolations + 1,
    dispatchedSteps' = dispatchedSteps + 1,
    tileCoverageViolations' = tileCoverageViolations,
    inactiveExpertTileViolations' = inactiveExpertTileViolations,
    canonicalRankOrderViolations' = canonicalRankOrderViolations,
    accumTreesByDtype' = accumTreesByDtype,
    silentZeroViolations' = silentZeroViolations,
    hostSyncInLayerCount' = hostSyncInLayerCount,
  }

  run mutant6Split8SramOverflowTest = {
    init
      .then(mutantSplit8SramOverflow)
      .expect(not(invSplit8MlaCanonicalMerge) and not(invAll))
  }

  // Mutant 7: Synchronizing command buffer back to CPU inside MoE layer to read expert counts.
  action mutantHostSyncInsideLayerLoop: bool = all {
    hostSyncInLayerCount' = hostSyncInLayerCount + 1,
    dispatchedSteps' = dispatchedSteps + 1,
    tileCoverageViolations' = tileCoverageViolations,
    inactiveExpertTileViolations' = inactiveExpertTileViolations,
    canonicalRankOrderViolations' = canonicalRankOrderViolations,
    accumTreesByDtype' = accumTreesByDtype,
    silentZeroViolations' = silentZeroViolations,
    split8MlaViolations' = split8MlaViolations,
    maxObservedMlaSram' = maxObservedMlaSram,
  }

  run mutant7HostSyncInsideLayerLoopTest = {
    init
      .then(mutantHostSyncInsideLayerLoop)
      .expect(not(invNoHostSyncInLayerLoop) and not(invAll))
  }
}
