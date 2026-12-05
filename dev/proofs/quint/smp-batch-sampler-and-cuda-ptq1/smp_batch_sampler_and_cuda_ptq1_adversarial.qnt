// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Verification Suite (6 Mutants) for
// `smp_batch_sampler_and_cuda_ptq1`:
//   1. mutant1MaskedTokenSampled     -> violates `invNoBannedTokenSampled`
//   2. mutant2UnsatNotFailClosed     -> violates `invUnsatFailClosed`
//   3. mutant3SmpScratchAliasing     -> violates `invSmpScratchDisjoint`
//   4. mutant4Ptq1UnalignedDispatch  -> violates `invPtq1AlignedAndInvariant`
//   5. mutant5LoopedSlotCollision    -> violates `invLoopedSlotsDisjoint`
//   6. mutant6LoopedDowngradeStale   -> violates `invLoopedDowngradeClean`

module smp_batch_sampler_and_cuda_ptq1_adversarial {
  import smp_batch_sampler_and_cuda_ptq1.* from "./smp_batch_sampler_and_cuda_ptq1"

  action mutant1SampleBannedToken = all {
    bannedTokenSampled' = true,
    unsatFailClosedOk' = unsatFailClosedOk,
    smpScratchDisjoint' = smpScratchDisjoint,
    smpSampleWaves' = smpSampleWaves,
    ptq1DagFlagOn' = ptq1DagFlagOn,
    ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
    ptq1BatchInvariant' = ptq1BatchInvariant,
    activePasses' = activePasses,
    foldEpoch' = foldEpoch,
    extraGatesActive' = extraGatesActive,
    codaLoraActive' = codaLoraActive,
    loopedSlotCollision' = loopedSlotCollision,
  }

  action mutant2UnsatReturnsZero = all {
    bannedTokenSampled' = bannedTokenSampled,
    unsatFailClosedOk' = false,
    smpScratchDisjoint' = smpScratchDisjoint,
    smpSampleWaves' = smpSampleWaves,
    ptq1DagFlagOn' = ptq1DagFlagOn,
    ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
    ptq1BatchInvariant' = ptq1BatchInvariant,
    activePasses' = activePasses,
    foldEpoch' = foldEpoch,
    extraGatesActive' = extraGatesActive,
    codaLoraActive' = codaLoraActive,
    loopedSlotCollision' = loopedSlotCollision,
  }

  action mutant3AliasLaneScratch = all {
    bannedTokenSampled' = bannedTokenSampled,
    unsatFailClosedOk' = unsatFailClosedOk,
    smpScratchDisjoint' = false,
    smpSampleWaves' = smpSampleWaves + 1,
    ptq1DagFlagOn' = ptq1DagFlagOn,
    ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
    ptq1BatchInvariant' = ptq1BatchInvariant,
    activePasses' = activePasses,
    foldEpoch' = foldEpoch,
    extraGatesActive' = extraGatesActive,
    codaLoraActive' = codaLoraActive,
    loopedSlotCollision' = loopedSlotCollision,
  }

  action mutant4UnalignedPtq1 = all {
    bannedTokenSampled' = bannedTokenSampled,
    unsatFailClosedOk' = unsatFailClosedOk,
    smpScratchDisjoint' = smpScratchDisjoint,
    smpSampleWaves' = smpSampleWaves,
    ptq1DagFlagOn' = true,
    ptq1UnalignedDispatched' = true,
    ptq1BatchInvariant' = ptq1BatchInvariant,
    activePasses' = activePasses,
    foldEpoch' = foldEpoch,
    extraGatesActive' = extraGatesActive,
    codaLoraActive' = codaLoraActive,
    loopedSlotCollision' = loopedSlotCollision,
  }

  action mutant5SlotCollision = all {
    bannedTokenSampled' = bannedTokenSampled,
    unsatFailClosedOk' = unsatFailClosedOk,
    smpScratchDisjoint' = smpScratchDisjoint,
    smpSampleWaves' = smpSampleWaves,
    ptq1DagFlagOn' = ptq1DagFlagOn,
    ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
    ptq1BatchInvariant' = ptq1BatchInvariant,
    activePasses' = 3,
    foldEpoch' = foldEpoch + 1,
    extraGatesActive' = 2,
    codaLoraActive' = true,
    loopedSlotCollision' = true,
  }

  action mutant6DowngradeLeavesStaleGate = all {
    bannedTokenSampled' = bannedTokenSampled,
    unsatFailClosedOk' = unsatFailClosedOk,
    smpScratchDisjoint' = smpScratchDisjoint,
    smpSampleWaves' = smpSampleWaves,
    ptq1DagFlagOn' = ptq1DagFlagOn,
    ptq1UnalignedDispatched' = ptq1UnalignedDispatched,
    ptq1BatchInvariant' = ptq1BatchInvariant,
    activePasses' = 1,
    foldEpoch' = foldEpoch + 1,
    extraGatesActive' = 2,
    codaLoraActive' = true,
    loopedSlotCollision' = loopedSlotCollision,
  }

  run cleanLifecycleTest =
    init
      .then(smpSampleBatchWave(8, false, true, 4))
      .then(smpSampleBatchWave(4, true, false, 4))
      .then(dispatchCudaLinearPtq1(true, 11, 256))
      .then(dispatchCudaLinearPtq1(true, 11, 64))
      .then(setLoopedPasses(3))
      .then(setLoopedPasses(1))
      .expect(safetyInvariant and smpSampleWaves == 2 and activePasses == 1 and extraGatesActive == 0)

  run mutant1MaskedTokenSampledCaughtTest =
    init.then(mutant1SampleBannedToken).expect(not(invNoBannedTokenSampled) and not(safetyInvariant))

  run mutant2UnsatNotFailClosedCaughtTest =
    init.then(mutant2UnsatReturnsZero).expect(not(invUnsatFailClosed) and not(safetyInvariant))

  run mutant3SmpScratchAliasingCaughtTest =
    init.then(mutant3AliasLaneScratch).expect(not(invSmpScratchDisjoint) and not(safetyInvariant))

  run mutant4Ptq1UnalignedDispatchCaughtTest =
    init.then(mutant4UnalignedPtq1).expect(not(invPtq1AlignedAndInvariant) and not(safetyInvariant))

  run mutant5LoopedSlotCollisionCaughtTest =
    init.then(mutant5SlotCollision).expect(not(invLoopedSlotsDisjoint) and not(safetyInvariant))

  run mutant6LoopedDowngradeStaleCaughtTest =
    init.then(setLoopedPasses(3)).then(mutant6DowngradeLeavesStaleGate)
      .expect(not(invLoopedDowngradeClean) and not(safetyInvariant))
}
