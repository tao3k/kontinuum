// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Suite for Quint Spec #45 (`mmap_decoupled_ssm_pool`):
//   M1: Copying 5.8 GB weights anonymously violates `invZeroAnonWeightRam` & `invTotalUnifiedRamBounded`
//   M2: Admitting shrunk Q8_0 SSM under `audit0Ulp == true` violates `invAuditCustodyNoShrunkSsm`
//   M3: Calling `ensure_writable_ssm_slot` AFTER GPU pin triggers spurious solo COW copies
//   M4: Inheriting terminal SSM slot on partial prefix fork violates `invPartialForkNoStaleSsm`
//   M5: Calling `madvise` AFTER CAS `1 -> 0` creates a concurrent allocator race (`invRaceFreeMadvise`)

module mmap_decoupled_ssm_pool_adversarial {
  import mmap_decoupled_ssm_pool.* from "./mmap_decoupled_ssm_pool"

  action buggyAnonymousWeightCopy: bool = all {
    mmapEnabled' = true,
    anonWeightMb' = 5800,
    audit0Ulp' = audit0Ulp,
    ssmStateMode' = ssmStateMode,
    gdnQ8DagFlag' = gdnQ8DagFlag,
    liveKvBlocks' = liveKvBlocks,
    liveSsmSlots' = liveSsmSlots,
    boundSsmPrefix' = boundSsmPrefix,
    soloStepCowCopies' = soloStepCowCopies,
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = false,
    genCounter' = genCounter
  }

  action buggyAuditQ8SsmDowngrade: bool = all {
    mmapEnabled' = true,
    anonWeightMb' = 0,
    audit0Ulp' = true,
    ssmStateMode' = 2,
    gdnQ8DagFlag' = true,
    liveKvBlocks' = liveKvBlocks,
    liveSsmSlots' = liveSsmSlots,
    boundSsmPrefix' = boundSsmPrefix,
    soloStepCowCopies' = soloStepCowCopies,
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = false,
    genCounter' = genCounter
  }

  action buggyPostPinSoloCowCopy: bool = all {
    mmapEnabled' = true,
    anonWeightMb' = 0,
    audit0Ulp' = audit0Ulp,
    ssmStateMode' = ssmStateMode,
    gdnQ8DagFlag' = gdnQ8DagFlag,
    liveKvBlocks' = liveKvBlocks,
    liveSsmSlots' = 1,
    boundSsmPrefix' = MAX_SSM_SLOTS,
    soloStepCowCopies' = 1, // BUG: ran ensure_writable_ssm_slot after Pass-1b GPU pin!
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = false,
    genCounter' = genCounter
  }

  action buggyPartialForkInheritsSsm: bool = all {
    mmapEnabled' = true,
    anonWeightMb' = 0,
    audit0Ulp' = audit0Ulp,
    ssmStateMode' = ssmStateMode,
    gdnQ8DagFlag' = gdnQ8DagFlag,
    liveKvBlocks' = 2,
    liveSsmSlots' = 1,
    boundSsmPrefix' = 1,
    soloStepCowCopies' = 0,
    partialForkSsmSlot' = 0, // BUG: inherited stale terminal SSM slot on partial prefix!
    madviseRaceDetected' = false,
    genCounter' = genCounter
  }

  action buggyMadviseAfterCasZero: bool = all {
    mmapEnabled' = true,
    anonWeightMb' = 0,
    audit0Ulp' = audit0Ulp,
    ssmStateMode' = ssmStateMode,
    gdnQ8DagFlag' = gdnQ8DagFlag,
    liveKvBlocks' = 0,
    liveSsmSlots' = 0,
    boundSsmPrefix' = 0,
    soloStepCowCopies' = 0,
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = true, // BUG: madvise raced with concurrent kont_slab_alloc!
    genCounter' = genCounter
  }

  run m1AnonymousWeightCopyTest =
    init.then(buggyAnonymousWeightCopy).expect(not(invZeroAnonWeightRam) and not(invTotalUnifiedRamBounded))

  run m2AuditQ8SsmDowngradeTest =
    init.then(buggyAuditQ8SsmDowngrade).expect(not(invAuditCustodyNoShrunkSsm))

  run m3PostPinSoloCowCopyTest =
    init.then(buggyPostPinSoloCowCopy).expect(not(invZeroSpuriousSoloCow))

  run m4PartialForkInheritsSsmTest =
    init.then(buggyPartialForkInheritsSsm).expect(not(invPartialForkNoStaleSsm))

  run m5MadviseAfterCasZeroTest =
    init.then(buggyMadviseAfterCasZero).expect(not(invRaceFreeMadvise))

  run validMmapDecoupledLifecycleTest =
    init
      .then(soloDecodeStep(1))
      .then(soloDecodeStep(1))
      .then(divergingCowFork)
      .then(partialPrefixFork)
      .then(switchRegime(true, 2, true))  // fail-closed rejected
      .then(switchRegime(true, 0, false)) // Audit0ULP F32 admitted
      .then(drainAndReclaimIdleGpu)
      .expect(invAll and liveKvBlocks == 0 and liveSsmSlots == 0 and boundSsmPrefix == 0)
}
