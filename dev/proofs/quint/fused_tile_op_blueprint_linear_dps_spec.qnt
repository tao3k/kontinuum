// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State-Machine Specification + Adversarial Mutant Controls for the
// Four-Layer Fused Tile-Op Blueprint Lattice and Linear DPS Execution:
//   1. Five-Axis Orthogonal POO Blueprint Synthesis (Prologue x Quant x Core x Epilogue x Schedule)
//   2. Explicit Port-Slot Residency Tier Verification (Zero Silent Cross-Tier Migration)
//   3. Linear DPS Exclusive Lease & Disjoint Aliasing (Zero RO/CoW Corruption)
//   4. Speculative CoW Branch Fork/Abort Exact Parent Preservation
//   5. Dual-Track Backend Routing (Vendor BLAS vs Portable Tile AST)
//   6. Additive Generic Slot-Walk Residency Byte Conservation

module fused_tile_op_blueprint_linear_dps_spec {
  pure val CORE_SRAM_CAP = 32768
  pure val MAX_LIVE_MMA  = 8

  // Residency tiers encoded as ints: 0=hotGpu, 1=warmUma, 2=coldBitplane, 3=packStore
  pure def validTier(t: int): bool = t >= 0 and t <= 3

  pure def rangesDisjoint(offA: int, lenA: int, offB: int, lenB: int): bool =
    lenA >= 0 and lenB >= 0 and ((offA + lenA <= offB) or (offB + lenB <= offA))

  pure def edgeAdmitted(prodTier: int, consTier: int, explicitMigration: bool): bool =
    validTier(prodTier) and validTier(consTier) and ((prodTier == consTier) or explicitMigration)

  pure def routeIsVendorBlas(identityPrologue: bool, denseUnquantized: bool,
                             linearStore: bool, epilogueTransforms: int): bool =
    identityPrologue and denseUnquantized and linearStore and (epilogueTransforms == 0)

  pure def blueprintAdmissible(baseSram: int, prologueSram: int, liveMma: int,
                               hasRuntimePoo: bool): bool =
    baseSram >= 0 and prologueSram >= 0 and
    (baseSram + prologueSram <= CORE_SRAM_CAP) and
    liveMma >= 0 and liveMma <= MAX_LIVE_MMA and
    not(hasRuntimePoo)

  var stepCount: int
  var admittedPlans: int
  var vendorRouted: int
  var tileAstRouted: int
  var activeDpsLease: bool
  var dpsOffset: int
  var dpsLength: int
  var roOffset: int
  var roLength: int
  var parentStateVersion: int
  var parentStateValue: int
  var speculativeActive: bool
  var speculativeValue: int
  var silentCrossTierMigrations: int
  var hotPathPooEscapes: int
  var roCorruptions: int
  var hotGpuBytes: int
  var warmUmaBytes: int
  var coldBitplaneBytes: int
  var packStoreBytes: int
  var totalFoldedBytes: int
  var gfGeneration: int
  var cacheGeneration: int
  var staleClosDispatches: int

  action init = all {
    stepCount' = 0,
    admittedPlans' = 0,
    vendorRouted' = 0,
    tileAstRouted' = 0,
    activeDpsLease' = false,
    dpsOffset' = 4096,
    dpsLength' = 1024,
    roOffset' = 0,
    roLength' = 2048,
    parentStateVersion' = 1,
    parentStateValue' = 77,
    speculativeActive' = false,
    speculativeValue' = 77,
    silentCrossTierMigrations' = 0,
    hotPathPooEscapes' = 0,
    roCorruptions' = 0,
    hotGpuBytes' = 0,
    warmUmaBytes' = 0,
    coldBitplaneBytes' = 0,
    packStoreBytes' = 0,
    totalFoldedBytes' = 0,
    gfGeneration' = 1,
    cacheGeneration' = 1,
    staleClosDispatches' = 0,
  }

  // Action 1: Synthesize and compile a five-axis blueprint into a zero-POO plan
  action stepSynthesizePlan = {
    nondet idPrologue = oneOf(Set(true, false))
    nondet denseUnq   = oneOf(Set(true, false))
    nondet linStore   = oneOf(Set(true, false))
    nondet xforms     = oneOf(Set(0, 1, 2))
    nondet baseSram   = oneOf(Set(8192, 16384, 24576))
    val proSram       = if (idPrologue) 0 else 4096
    nondet liveMma    = oneOf(Set(2, 4, 8))
    nondet prodTier   = oneOf(Set(0, 1, 2))
    nondet consTier   = oneOf(Set(0, 1))
    val needMig       = prodTier != consTier
    val explicitMig   = needMig
    val slotBytes     = 1024
    val canAdmit      = blueprintAdmissible(baseSram, proSram, liveMma, false) and
                        edgeAdmitted(prodTier, consTier, explicitMig)
    val isVendor      = routeIsVendorBlas(idPrologue, denseUnq, linStore, xforms)
    all {
      canAdmit,
      stepCount' = stepCount + 1,
      admittedPlans' = admittedPlans + 1,
      vendorRouted' = if (isVendor) vendorRouted + 1 else vendorRouted,
      tileAstRouted' = if (isVendor) tileAstRouted else tileAstRouted + 1,
      hotGpuBytes' = if (prodTier == 0) hotGpuBytes + slotBytes else hotGpuBytes,
      warmUmaBytes' = if (prodTier == 1) warmUmaBytes + slotBytes else warmUmaBytes,
      coldBitplaneBytes' = if (prodTier == 2) coldBitplaneBytes + slotBytes else coldBitplaneBytes,
      packStoreBytes' = if (prodTier == 3) packStoreBytes + slotBytes else packStoreBytes,
      totalFoldedBytes' = totalFoldedBytes + slotBytes,
      activeDpsLease' = activeDpsLease,
      dpsOffset' = dpsOffset,
      dpsLength' = dpsLength,
      roOffset' = roOffset,
      roLength' = roLength,
      parentStateVersion' = parentStateVersion,
      parentStateValue' = parentStateValue,
      speculativeActive' = speculativeActive,
      speculativeValue' = speculativeValue,
      silentCrossTierMigrations' = silentCrossTierMigrations,
      hotPathPooEscapes' = hotPathPooEscapes,
      roCorruptions' = roCorruptions,
      gfGeneration' = gfGeneration,
      cacheGeneration' = gfGeneration,
      staleClosDispatches' = staleClosDispatches,
    }
  }

  // Action 2: Acquire exclusive disjoint DPS output lease and execute in-place write
  action stepLinearDpsExecute = {
    nondet newOff = oneOf(Set(2048, 4096, 8192))
    nondet newLen = oneOf(Set(512, 1024))
    val aligned   = (newOff % 64) == 0
    val disjoint  = rangesDisjoint(newOff, newLen, roOffset, roLength)
    all {
      not(activeDpsLease),
      aligned,
      disjoint,
      stepCount' = stepCount + 1,
      activeDpsLease' = true,
      dpsOffset' = newOff,
      dpsLength' = newLen,
      roCorruptions' = if (disjoint) roCorruptions else roCorruptions + 1,
      admittedPlans' = admittedPlans,
      vendorRouted' = vendorRouted,
      tileAstRouted' = tileAstRouted,
      roOffset' = roOffset,
      roLength' = roLength,
      parentStateVersion' = parentStateVersion,
      parentStateValue' = parentStateValue,
      speculativeActive' = speculativeActive,
      speculativeValue' = speculativeValue,
      silentCrossTierMigrations' = silentCrossTierMigrations,
      hotPathPooEscapes' = hotPathPooEscapes,
      hotGpuBytes' = hotGpuBytes,
      warmUmaBytes' = warmUmaBytes,
      coldBitplaneBytes' = coldBitplaneBytes,
      packStoreBytes' = packStoreBytes,
      totalFoldedBytes' = totalFoldedBytes,
      gfGeneration' = gfGeneration,
      cacheGeneration' = cacheGeneration,
      staleClosDispatches' = staleClosDispatches,
    }
  }

  // Action 3: Release exclusive DPS lease cleanly upon kernel completion
  action stepReleaseDpsLease = all {
    activeDpsLease,
    stepCount' = stepCount + 1,
    activeDpsLease' = false,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    dpsOffset' = dpsOffset,
    dpsLength' = dpsLength,
    roOffset' = roOffset,
    roLength' = roLength,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    speculativeActive' = speculativeActive,
    speculativeValue' = speculativeValue,
    silentCrossTierMigrations' = silentCrossTierMigrations,
    hotPathPooEscapes' = hotPathPooEscapes,
    roCorruptions' = roCorruptions,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
    gfGeneration' = gfGeneration,
    cacheGeneration' = cacheGeneration,
    staleClosDispatches' = staleClosDispatches,
  }

  // Action 4: Fork speculative CoW state branch and mutate only the child copy
  action stepForkCowSpeculative = {
    nondet delta = oneOf(Set(1, 5, 13))
    all {
      not(speculativeActive),
      stepCount' = stepCount + 1,
      speculativeActive' = true,
      speculativeValue' = parentStateValue + delta,
      parentStateVersion' = parentStateVersion,
      parentStateValue' = parentStateValue,
      admittedPlans' = admittedPlans,
      vendorRouted' = vendorRouted,
      tileAstRouted' = tileAstRouted,
      activeDpsLease' = activeDpsLease,
      dpsOffset' = dpsOffset,
      dpsLength' = dpsLength,
      roOffset' = roOffset,
      roLength' = roLength,
      silentCrossTierMigrations' = silentCrossTierMigrations,
      hotPathPooEscapes' = hotPathPooEscapes,
      roCorruptions' = roCorruptions,
      hotGpuBytes' = hotGpuBytes,
      warmUmaBytes' = warmUmaBytes,
      coldBitplaneBytes' = coldBitplaneBytes,
      packStoreBytes' = packStoreBytes,
      totalFoldedBytes' = totalFoldedBytes,
      gfGeneration' = gfGeneration,
      cacheGeneration' = cacheGeneration,
      staleClosDispatches' = staleClosDispatches,
    }
  }

  // Action 5: Abort speculative CoW branch (exact parent preservation)
  action stepAbortCowSpeculative = all {
    speculativeActive,
    stepCount' = stepCount + 1,
    speculativeActive' = false,
    speculativeValue' = parentStateValue,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    activeDpsLease' = activeDpsLease,
    dpsOffset' = dpsOffset,
    dpsLength' = dpsLength,
    roOffset' = roOffset,
    roLength' = roLength,
    silentCrossTierMigrations' = silentCrossTierMigrations,
    hotPathPooEscapes' = hotPathPooEscapes,
    roCorruptions' = roCorruptions,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
    gfGeneration' = gfGeneration,
    cacheGeneration' = cacheGeneration,
    staleClosDispatches' = staleClosDispatches,
  }

  // Action 6: Downstream module registers a new CLOS `.defmethod` (bumps generic generation)
  action stepRegisterClosMethod = all {
    stepCount' = stepCount + 1,
    gfGeneration' = gfGeneration + 1,
    cacheGeneration' = cacheGeneration,
    staleClosDispatches' = staleClosDispatches,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    activeDpsLease' = activeDpsLease,
    dpsOffset' = dpsOffset,
    dpsLength' = dpsLength,
    roOffset' = roOffset,
    roLength' = roLength,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    speculativeActive' = speculativeActive,
    speculativeValue' = speculativeValue,
    silentCrossTierMigrations' = silentCrossTierMigrations,
    hotPathPooEscapes' = hotPathPooEscapes,
    roCorruptions' = roCorruptions,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
  }

  action step = any {
    stepSynthesizePlan,
    stepLinearDpsExecute,
    stepReleaseDpsLease,
    stepForkCowSpeculative,
    stepAbortCowSpeculative,
    stepRegisterClosMethod,
  }

  // Core Safety Invariant
  val safetyInv: bool = all {
    silentCrossTierMigrations == 0,
    hotPathPooEscapes == 0,
    roCorruptions == 0,
    staleClosDispatches == 0,
    cacheGeneration <= gfGeneration,
    vendorRouted + tileAstRouted == admittedPlans,
    hotGpuBytes + warmUmaBytes + coldBitplaneBytes + packStoreBytes == totalFoldedBytes,
    not(activeDpsLease) or rangesDisjoint(dpsOffset, dpsLength, roOffset, roLength),
    parentStateValue == 77,
    parentStateVersion == 1,
  }

  // Adversarial Mutant 1: Allows silent cross-tier fusion without explicit migration effect
  action mutantSilentCrossTier = all {
    stepCount' = stepCount + 1,
    silentCrossTierMigrations' = silentCrossTierMigrations + 1,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    activeDpsLease' = activeDpsLease,
    dpsOffset' = dpsOffset,
    dpsLength' = dpsLength,
    roOffset' = roOffset,
    roLength' = roLength,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    speculativeActive' = speculativeActive,
    speculativeValue' = speculativeValue,
    hotPathPooEscapes' = hotPathPooEscapes,
    roCorruptions' = roCorruptions,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
    gfGeneration' = gfGeneration,
    cacheGeneration' = cacheGeneration,
    staleClosDispatches' = staleClosDispatches,
  }

  // Adversarial Mutant 2: Allows overlapping DPS write into read-only weight buffer
  action mutantOverlappingDps = all {
    stepCount' = stepCount + 1,
    activeDpsLease' = true,
    dpsOffset' = 1024,
    dpsLength' = 1024,
    roCorruptions' = roCorruptions + 1,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    roOffset' = roOffset,
    roLength' = roLength,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    speculativeActive' = speculativeActive,
    speculativeValue' = speculativeValue,
    silentCrossTierMigrations' = silentCrossTierMigrations,
    hotPathPooEscapes' = hotPathPooEscapes,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
    gfGeneration' = gfGeneration,
    cacheGeneration' = cacheGeneration,
    staleClosDispatches' = staleClosDispatches,
  }

  // Adversarial Mutant 3: Leaks POO slot lookup onto hot execution path
  action mutantHotPathPooEscape = all {
    stepCount' = stepCount + 1,
    hotPathPooEscapes' = hotPathPooEscapes + 1,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    activeDpsLease' = activeDpsLease,
    dpsOffset' = dpsOffset,
    dpsLength' = dpsLength,
    roOffset' = roOffset,
    roLength' = roLength,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    speculativeActive' = speculativeActive,
    speculativeValue' = speculativeValue,
    silentCrossTierMigrations' = silentCrossTierMigrations,
    roCorruptions' = roCorruptions,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
    gfGeneration' = gfGeneration,
    cacheGeneration' = cacheGeneration,
    staleClosDispatches' = staleClosDispatches,
  }

  // Adversarial Mutant 4: Serves stale CLOS dispatch cache after generation bump
  action mutantStaleClosDispatch = all {
    cacheGeneration < gfGeneration,
    stepCount' = stepCount + 1,
    staleClosDispatches' = staleClosDispatches + 1,
    admittedPlans' = admittedPlans,
    vendorRouted' = vendorRouted,
    tileAstRouted' = tileAstRouted,
    activeDpsLease' = activeDpsLease,
    dpsOffset' = dpsOffset,
    dpsLength' = dpsLength,
    roOffset' = roOffset,
    roLength' = roLength,
    parentStateVersion' = parentStateVersion,
    parentStateValue' = parentStateValue,
    speculativeActive' = speculativeActive,
    speculativeValue' = speculativeValue,
    silentCrossTierMigrations' = silentCrossTierMigrations,
    hotPathPooEscapes' = hotPathPooEscapes,
    roCorruptions' = roCorruptions,
    hotGpuBytes' = hotGpuBytes,
    warmUmaBytes' = warmUmaBytes,
    coldBitplaneBytes' = coldBitplaneBytes,
    packStoreBytes' = packStoreBytes,
    totalFoldedBytes' = totalFoldedBytes,
    gfGeneration' = gfGeneration,
    cacheGeneration' = cacheGeneration,
  }

  action stepWithMutants = any {
    step,
    mutantSilentCrossTier,
    mutantOverlappingDps,
    mutantHotPathPooEscape,
    mutantStaleClosDispatch,
  }
}
