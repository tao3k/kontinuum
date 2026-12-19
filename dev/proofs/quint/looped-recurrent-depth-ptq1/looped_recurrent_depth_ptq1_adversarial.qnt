// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Suite for Quint Spec #43 (`looped_recurrent_depth_ptq1`):
// Proves that EVERY safety invariant catches concrete protocol bugs:
//   M1: Warm-reusing T=3 atop a T=1 cached prefix violates `invWarmReuseWatermarkSound`
//   M2: Shifting `codaSlotBase` dynamically when `activePasses` changes violates `invPassBoundsAndCodaInvariant`
//   M3: Dispatching Metal without syncing `foldEpoch` violates `invMetalEpochSynchronized`
//   M4: Non-power-of-2 Hadamard block size violates `invHadamardPow2Aligned`

module looped_recurrent_depth_ptq1_adversarial {
  import looped_recurrent_depth_ptq1.* from "./looped_recurrent_depth_ptq1"

  action buggyWarmReuseWithoutHydration: bool = all {
    activePasses' = 3,
    cachedWatermark' = 1,
    foldEpoch' = foldEpoch + 1,
    syncedMetalEpoch' = foldEpoch + 1,
    codaSlotBase' = codaSlotBase,
    liveCowSlabs' = liveCowSlabs + 2,
    livePrefixSegs' = livePrefixSegs + 1,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    hadamardBlock' = hadamardBlock,
    warmReused' = true,
    lastEscalationAdmitted' = true
  }

  action buggyDynamicCodaOffsetShift: bool = all {
    activePasses' = 2,
    cachedWatermark' = 2,
    foldEpoch' = foldEpoch + 1,
    syncedMetalEpoch' = foldEpoch + 1,
    codaSlotBase' = CORE_START + 2 * N_CORE, // BUG: shifted from maxPasses to activePasses!
    liveCowSlabs' = liveCowSlabs,
    livePrefixSegs' = livePrefixSegs,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    hadamardBlock' = hadamardBlock,
    warmReused' = false,
    lastEscalationAdmitted' = true
  }

  action buggyStaleMetalFoldEpoch: bool = all {
    activePasses' = 3,
    cachedWatermark' = 3,
    foldEpoch' = foldEpoch + 1,
    syncedMetalEpoch' = syncedMetalEpoch, // BUG: forgot to sync Metal GPU fold buffers!
    codaSlotBase' = codaSlotBase,
    liveCowSlabs' = liveCowSlabs,
    livePrefixSegs' = livePrefixSegs,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    hadamardBlock' = hadamardBlock,
    warmReused' = false,
    lastEscalationAdmitted' = true
  }

  action buggyInvalidHadamardBlock: bool = all {
    hadamardBlock' = 96, // BUG: not a power of 2!
    activePasses' = activePasses,
    cachedWatermark' = cachedWatermark,
    foldEpoch' = foldEpoch,
    syncedMetalEpoch' = syncedMetalEpoch,
    codaSlotBase' = codaSlotBase,
    liveCowSlabs' = liveCowSlabs,
    livePrefixSegs' = livePrefixSegs,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    warmReused' = warmReused,
    lastEscalationAdmitted' = lastEscalationAdmitted
  }

  run m1WarmReuseWatermarkViolationTest =
    init.then(buggyWarmReuseWithoutHydration).expect(not(invWarmReuseWatermarkSound))

  run m2DynamicCodaOffsetShiftTest =
    init.then(buggyDynamicCodaOffsetShift).expect(not(invPassBoundsAndCodaInvariant))

  run m3StaleMetalFoldEpochTest =
    init.then(buggyStaleMetalFoldEpoch).expect(not(invMetalEpochSynchronized))

  run m4InvalidHadamardBlockTest =
    init.then(buggyInvalidHadamardBlock).expect(not(invHadamardPow2Aligned))

  run validEscalationAndReclamationTest =
    init
      .then(runClauseWithEscalation(1, 2))
      .then(runClauseWithEscalation(3, 4))
      .then(runClauseWithEscalation(2, 2))
      .then(releaseAllBranches)
      .expect(invAll and liveCowSlabs == 0 and livePrefixSegs == 0)
}
