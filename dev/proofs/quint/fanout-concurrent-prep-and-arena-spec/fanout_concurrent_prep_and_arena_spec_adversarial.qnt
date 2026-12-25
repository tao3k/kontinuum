// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for ADR-0040 Quint Spec #48 (5 negative mutants).

module fanout_concurrent_prep_and_arena_spec_adversarial {
  import fanout_concurrent_prep_and_arena_spec.* from "./fanout_concurrent_prep_and_arena_spec"

  // Mutant 1: Multi-worker prep drops deterministic index ordering (p4 != p1).
  action mutantNonDeterministicFanoutOrder = all {
    workerCount' = 4,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumP1 + 1,
    slabRef' = slabRef,
    slabGen' = slabGen,
    slabTag' = slabTag,
    liveSlabs' = liveSlabs,
    abaViolation' = abaViolation,
    cowViolation' = cowViolation,
    lastAccepted' = lastAccepted,
    lastDraftLen' = lastDraftLen,
    lastKeepBlks' = lastKeepBlks,
    lastTotalBlks' = lastTotalBlks,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
  }

  // Mutant 2: Arena skips generation bump on release -> ABA stale retain succeeds!
  action mutantSkipGenBumpAba = all {
    abaViolation' = true,
    workerCount' = workerCount,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumPW,
    slabRef' = slabRef,
    slabGen' = slabGen,
    slabTag' = slabTag,
    liveSlabs' = liveSlabs,
    cowViolation' = cowViolation,
    lastAccepted' = lastAccepted,
    lastDraftLen' = lastDraftLen,
    lastKeepBlks' = lastKeepBlks,
    lastTotalBlks' = lastTotalBlks,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
  }

  // Mutant 3: Arena leaks liveSlabs counter when releasing a slab.
  action mutantLeakLiveSlabCount = all {
    slabRef.get(0) == 1,
    slabRef' = slabRef.set(0, 0),
    slabGen' = slabGen.set(0, slabGen.get(0) + 1),
    slabTag' = slabTag,
    liveSlabs' = liveSlabs, // Bug: forgot to decrement liveSlabs!
    abaViolation' = abaViolation,
    cowViolation' = cowViolation,
    workerCount' = workerCount,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumPW,
    lastAccepted' = lastAccepted,
    lastDraftLen' = lastDraftLen,
    lastKeepBlks' = lastKeepBlks,
    lastTotalBlks' = lastTotalBlks,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
  }

  // Mutant 4: Speculative verifier accepts 0 tokens on first-draft mismatch.
  action mutantAcceptZeroTokens = all {
    lastAccepted' = 0,
    lastDraftLen' = 3,
    lastKeepBlks' = 1,
    lastTotalBlks' = 2,
    ssmCommittedTag' = ssmCommittedTag,
    ssmExpectedTag' = ssmExpectedTag,
    oracleDriftCount' = oracleDriftCount,
    workerCount' = workerCount,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumPW,
    slabRef' = slabRef,
    slabGen' = slabGen,
    slabTag' = slabTag,
    liveSlabs' = liveSlabs,
    abaViolation' = abaViolation,
    cowViolation' = cowViolation,
  }

  // Mutant 5: Hybrid SSM skips step-ring rollback after partial reject.
  action mutantSkipSsmRollback = all {
    lastAccepted' = 2,
    lastDraftLen' = 4,
    lastKeepBlks' = 1,
    lastTotalBlks' = 2,
    ssmCommittedTag' = 104, // Stale rejected draft step 4 instead of step 1!
    ssmExpectedTag' = 101,
    oracleDriftCount' = oracleDriftCount,
    workerCount' = workerCount,
    prepChecksumP1' = prepChecksumP1,
    prepChecksumPW' = prepChecksumPW,
    slabRef' = slabRef,
    slabGen' = slabGen,
    slabTag' = slabTag,
    liveSlabs' = liveSlabs,
    abaViolation' = abaViolation,
    cowViolation' = cowViolation,
  }

  run testMutant1NonDetFanoutCaught =
    init.then(mutantNonDeterministicFanoutOrder).expect(not(invFanoutPrepBitExact))

  run testMutant2AbaCaught =
    init.then(mutantSkipGenBumpAba).expect(not(invNoAbaStaleRetain))

  run testMutant3LeakSlabCaught =
    init.then(mutantLeakLiveSlabCount).expect(not(invSlabLiveConservation))

  run testMutant4ZeroAcceptCaught =
    init.then(mutantAcceptZeroTokens).expect(not(invSpecProgressAndBlocks))

  run testMutant5SsmDriftCaught =
    init.then(mutantSkipSsmRollback).expect(not(invSsmStepRingExact))
}
