// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for ADR-0044 Quint Spec #50 (5 negative mutants).

module kv_tier_dram_hbm_aba_adversarial {
  import kv_tier_dram_hbm_aba.* from "./kv_tier_dram_hbm_aba"

  // Mutant 1: Skip generation bump before HBM release + ABA reuse -> observes NEW=2!
  action mutantSkipGenBumpAba = all {
    observedPayload' = 2,
    hbmRef' = hbmRef,
    hbmGen' = hbmGen,
    hbmPayload' = 2,
    hbmDramSlot' = hbmDramSlot,
    dramRef' = dramRef,
    dramHbmBid' = dramHbmBid,
    dramHbmGen' = dramHbmGen,
    dramPayload' = dramPayload,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    muOwner' = 0,
    restorePhase' = "RESTORED_HBM",
    snapBid' = 0,
    snapGen' = 1,
    selfDeadlock' = false,
  }

  // Mutant 2: Hold non-recursive `dram_pool_mu` across `retain_if_live_gen -> release -> clear_link`.
  action mutantHoldMuSelfDeadlock = all {
    muOwner' = 2,
    selfDeadlock' = true,
    hbmRef' = hbmRef,
    hbmGen' = hbmGen,
    hbmPayload' = hbmPayload,
    hbmDramSlot' = hbmDramSlot,
    dramRef' = dramRef,
    dramHbmBid' = dramHbmBid,
    dramHbmGen' = dramHbmGen,
    dramPayload' = dramPayload,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    restorePhase' = "RETAINING",
    snapBid' = 0,
    snapGen' = 1,
    observedPayload' = 0,
  }

  // Mutant 3: Drop `dram_live_blocks--` when destroying offload handle -> conservation leak.
  action mutantLeakDramLiveOnDestroy = all {
    restorePhase' = "DONE",
    hbmRef' = 0,
    hbmLive' = 0,
    dramRef' = 0,
    dramLive' = 1, // Bug: leaked DRAM live counter!
    dramHbmBid' = -1,
    dramHbmGen' = 0,
    hbmDramSlot' = -1,
    hbmGen' = hbmGen + 1,
    hbmPayload' = hbmPayload,
    dramPayload' = dramPayload,
    muOwner' = 0,
    snapBid' = snapBid,
    snapGen' = snapGen,
    observedPayload' = 1,
    selfDeadlock' = false,
  }

  // Mutant 4: Leave dangling `dramHbmBid = 0` mirror pointer after teardown.
  action mutantDanglingMirrorLink = all {
    restorePhase' = "DONE",
    hbmRef' = 0,
    hbmLive' = 0,
    dramRef' = 0,
    dramLive' = 0,
    dramHbmBid' = 0, // Bug: dangling mirror link!
    dramHbmGen' = 1,
    hbmDramSlot' = 0,
    hbmGen' = hbmGen + 1,
    hbmPayload' = hbmPayload,
    dramPayload' = dramPayload,
    muOwner' = 0,
    snapBid' = snapBid,
    snapGen' = snapGen,
    observedPayload' = 1,
    selfDeadlock' = false,
  }

  // Mutant 5: Underflow `hbmLive` via double slab release.
  action mutantDoubleHbmRelease = all {
    hbmLive' = -1,
    hbmRef' = 0,
    hbmGen' = hbmGen + 1,
    hbmPayload' = hbmPayload,
    hbmDramSlot' = -1,
    dramRef' = dramRef,
    dramHbmBid' = -1,
    dramHbmGen' = 0,
    dramPayload' = dramPayload,
    dramLive' = dramLive,
    muOwner' = 0,
    restorePhase' = restorePhase,
    snapBid' = snapBid,
    snapGen' = snapGen,
    observedPayload' = observedPayload,
    selfDeadlock' = false,
  }

  run testMutant1SkipGenBumpCaught =
    init.then(mutantSkipGenBumpAba).expect(not(invNoAbaPayloadCorruption))

  run testMutant2SelfDeadlockCaught =
    init.then(mutantHoldMuSelfDeadlock).expect(not(invNoSelfDeadlock))

  run testMutant3DramLeakCaught =
    init.then(mutantLeakDramLiveOnDestroy).expect(not(invTwoTierConservation))

  run testMutant4DanglingMirrorCaught =
    init.then(mutantDanglingMirrorLink).expect(not(invTwoTierConservation))

  run testMutant5DoubleReleaseCaught =
    init.then(mutantDoubleHbmRelease).expect(not(invLinkAndGenConsistent))
}
