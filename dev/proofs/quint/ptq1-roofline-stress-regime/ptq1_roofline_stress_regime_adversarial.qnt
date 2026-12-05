// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Negative-Control Mutant Suite for Quint Spec #48
// (`ptq1_roofline_stress_regime_adversarial.qnt`):
//   M1: Reintroducing constant-LUT replay (2560 B) violates `invZeroLutAndUniformWork`
//   M2: Idle-lane warp divergence (`lane < 24`, min=1 != max=5) violates `invZeroLutAndUniformWork`
//   M3: 5x byte-reload regression violates `invSingleReadAndSramRoofline`
//   M4: Routing FastCommodity AMX prefill under `Audit0ULP` violates `invAuditNonDowngrade`
//   M5: Dispatching d128 DeltaNet with 512 > 384 maxTG threads violates `invDeltaNetThreadgroupAndZeroSpill`
//   M6: Bypassing 24 GiB unified-memory stress admission violates `invConcurrentStressMemoryCeiling`

module ptq1_roofline_stress_regime_adversarial {
  import ptq1_roofline_stress_regime.* from "./ptq1_roofline_stress_regime"

  action m1ConstantLutReplay: bool = all {
    lutBytes' = 2560, // BUG: constant-cache LUT serialization replay storm!
    deterministicGemm' = deterministicGemm, batchSize' = batchSize, activeKernel' = activeKernel,
    minLaneTrits' = minLaneTrits, maxLaneTrits' = maxLaneTrits, byteReloadFactor' = byteReloadFactor,
    tgSramBytes' = tgSramBytes, dnTgThreads' = dnTgThreads, dnSpillBytes' = dnSpillBytes,
    activePasses' = activePasses, sharedPrefixSlabs' = sharedPrefixSlabs, activeBranches' = activeBranches,
    privateTailSlabs' = privateTailSlabs, liveSlabs' = liveSlabs, livePrefixSegs' = livePrefixSegs,
    rejectedForPressure' = rejectedForPressure
  }

  action m2WarpDivergenceLane24: bool = all {
    minLaneTrits' = 1, maxLaneTrits' = 5, // BUG: lane < 24 leaves lanes 24..31 80% idle!
    lutBytes' = lutBytes, deterministicGemm' = deterministicGemm, batchSize' = batchSize,
    activeKernel' = activeKernel, byteReloadFactor' = byteReloadFactor, tgSramBytes' = tgSramBytes,
    dnTgThreads' = dnTgThreads, dnSpillBytes' = dnSpillBytes, activePasses' = activePasses,
    sharedPrefixSlabs' = sharedPrefixSlabs, activeBranches' = activeBranches,
    privateTailSlabs' = privateTailSlabs, liveSlabs' = liveSlabs, livePrefixSegs' = livePrefixSegs,
    rejectedForPressure' = rejectedForPressure
  }

  action m3FiveXByteReload: bool = all {
    byteReloadFactor' = 5, // BUG: re-reading every packed PTQ1_0 byte 5 times!
    lutBytes' = lutBytes, deterministicGemm' = deterministicGemm, batchSize' = batchSize,
    activeKernel' = activeKernel, minLaneTrits' = minLaneTrits, maxLaneTrits' = maxLaneTrits,
    tgSramBytes' = tgSramBytes, dnTgThreads' = dnTgThreads, dnSpillBytes' = dnSpillBytes,
    activePasses' = activePasses, sharedPrefixSlabs' = sharedPrefixSlabs, activeBranches' = activeBranches,
    privateTailSlabs' = privateTailSlabs, liveSlabs' = liveSlabs, livePrefixSegs' = livePrefixSegs,
    rejectedForPressure' = rejectedForPressure
  }

  action m4AuditDowngradeToAmxHalf: bool = all {
    deterministicGemm' = true,
    batchSize' = 64,
    activeKernel' = 4, // BUG: FastCommodity AMX half leaked into Audit0ULP!
    tgSramBytes' = 16384,
    lutBytes' = 0, minLaneTrits' = 16, maxLaneTrits' = 16, byteReloadFactor' = 1,
    dnTgThreads' = 256, dnSpillBytes' = 0, activePasses' = activePasses,
    sharedPrefixSlabs' = sharedPrefixSlabs, activeBranches' = activeBranches,
    privateTailSlabs' = privateTailSlabs, liveSlabs' = liveSlabs, livePrefixSegs' = livePrefixSegs,
    rejectedForPressure' = rejectedForPressure
  }

  action m5DeltaNetExceedsMaxTg: bool = all {
    dnTgThreads' = 512, // BUG: exceeds Apple Silicon compiled maxTotalThreadsPerThreadgroup=384!
    deterministicGemm' = deterministicGemm, batchSize' = batchSize, activeKernel' = activeKernel,
    lutBytes' = lutBytes, minLaneTrits' = minLaneTrits, maxLaneTrits' = maxLaneTrits,
    byteReloadFactor' = byteReloadFactor, tgSramBytes' = tgSramBytes, dnSpillBytes' = dnSpillBytes,
    activePasses' = activePasses, sharedPrefixSlabs' = sharedPrefixSlabs, activeBranches' = activeBranches,
    privateTailSlabs' = privateTailSlabs, liveSlabs' = liveSlabs, livePrefixSegs' = livePrefixSegs,
    rejectedForPressure' = rejectedForPressure
  }

  action m6UnboundedCowStressOom: bool = all {
    activePasses' = 3,
    sharedPrefixSlabs' = 16,
    activeBranches' = 32,
    privateTailSlabs' = 96,
    liveSlabs' = 112, // BUG: 6400 + 112 * 231 = 32272 MiB > 24576 MiB host ceiling!
    livePrefixSegs' = 8,
    rejectedForPressure' = 0,
    deterministicGemm' = deterministicGemm, batchSize' = batchSize, activeKernel' = activeKernel,
    lutBytes' = lutBytes, minLaneTrits' = minLaneTrits, maxLaneTrits' = maxLaneTrits,
    byteReloadFactor' = byteReloadFactor, tgSramBytes' = tgSramBytes, dnTgThreads' = dnTgThreads,
    dnSpillBytes' = dnSpillBytes
  }

  run m1ConstantLutReplayTest =
    init.then(m1ConstantLutReplay).expect(not(invZeroLutAndUniformWork))

  run m2WarpDivergenceLane24Test =
    init.then(m2WarpDivergenceLane24).expect(not(invZeroLutAndUniformWork))

  run m3FiveXByteReloadTest =
    init.then(m3FiveXByteReload).expect(not(invSingleReadAndSramRoofline))

  run m4AuditDowngradeToAmxHalfTest =
    init.then(m4AuditDowngradeToAmxHalf).expect(not(invAuditNonDowngrade))

  run m5DeltaNetExceedsMaxTgTest =
    init.then(m5DeltaNetExceedsMaxTg).expect(not(invDeltaNetThreadgroupAndZeroSpill))

  run m6UnboundedCowStressOomTest =
    init.then(m6UnboundedCowStressOom).expect(not(invConcurrentStressMemoryCeiling))

  run validDualRegimeAndStressDrainTest =
    init
      .then(dispatchWave(true, 1))
      .then(dispatchWave(true, 16))
      .then(dispatchWave(false, 16))
      .then(dispatchWave(false, 64))
      .then(startConcurrentCowBurst(1, 2, 8, 1))
      .then(startConcurrentCowBurst(3, 1, 4, 1))
      .then(drainAllBranches)
      .expect(invAll and liveSlabs == 0 and livePrefixSegs == 0)
}
