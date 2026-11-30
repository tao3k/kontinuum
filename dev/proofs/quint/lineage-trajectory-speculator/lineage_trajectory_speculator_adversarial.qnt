// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Negative Controls for Quint Spec #12
// (`lineage_trajectory_speculator.qnt`): 7 distinct mutants + 1 clean trace.

module lineage_trajectory_speculator_adversarial {
  import lineage_trajectory_speculator.* from "./lineage_trajectory_speculator"

  // Mutant 1: Cross-tenant draft leak (Tenant 2 req 3 reads Tenant 1's trajectory pool!)
  action buggyCrossTenantDraft(r: int, wrongLin: int): bool = all {
    reqDraftSource' = reqDraftSource.set(r, wrongLin),
    reqActive' = reqActive, reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs, reqCommittedOk' = reqCommittedOk, poolSize' = poolSize,
    poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
    activeTile' = activeTile, tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Mutant 2: Disabled-sharing request (`req 4`) illegally reads shared lineage pool!
  action buggyDisableSharingBypass(r: int, lin: int): bool = all {
    reqDraftSource' = reqDraftSource.set(r, lin),
    reqActive' = reqActive, reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs, reqCommittedOk' = reqCommittedOk, poolSize' = poolSize,
    poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
    activeTile' = activeTile, tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Mutant 3: Accepting poisoned draft without 0-ULP target verification!
  action buggyCommitUnverifiedPoison(r: int): bool = all {
    reqCommittedOk' = reqCommittedOk.set(r, false),
    reqActive' = reqActive, reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs, reqDraftSource' = reqDraftSource, poolSize' = poolSize,
    poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
    activeTile' = activeTile, tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Mutant 4: Unbounded trajectory pool growth exceeding ring buffer capacity!
  action buggyUnboundedPoolAppend(lin: int): bool = all {
    poolSize' = poolSize.set(lin, MAX_POOL_TOKS + 1),
    reqActive' = reqActive, reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs, reqCommittedOk' = reqCommittedOk, reqDraftSource' = reqDraftSource,
    poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
    activeTile' = activeTile, tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Mutant 5: Dispatching non-0-ULP MPS/split-K tile breaking step-8 MMA invariance!
  action buggyNon0UlpTileDispatch = all {
    activeTile' = "mps_non_0ulp",
    tilePreservesStep8Mma' = false,
    reqActive' = reqActive, reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs, reqCommittedOk' = reqCommittedOk, reqDraftSource' = reqDraftSource,
    poolSize' = poolSize, poolPoisoned' = poolPoisoned, slabRefcount' = slabRefcount,
  }

  // Mutant 6: Finishing request leaks its COW slab refcount!
  action buggyFinishLeaksSlab(r: int): bool = all {
    reqActive' = reqActive.set(r, false),
    reqSlabs' = reqSlabs.set(r, Set()),
    reqDraftSource' = reqDraftSource.set(r, 0),
    // BUG: forgets to decrement slabRefcount!
    slabRefcount' = slabRefcount,
    reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqCommittedOk' = reqCommittedOk, poolSize' = poolSize, poolPoisoned' = poolPoisoned,
    activeTile' = activeTile, tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Mutant 7: Unchecked refcount underflow on double-release!
  action buggyDoubleReleaseSlab(s: int): bool = all {
    slabRefcount' = slabRefcount.set(s, slabRefcount.get(s) - 1),
    reqActive' = reqActive, reqLineage' = reqLineage, reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs, reqCommittedOk' = reqCommittedOk, reqDraftSource' = reqDraftSource,
    poolSize' = poolSize, poolPoisoned' = poolPoisoned,
    activeTile' = activeTile, tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  run cleanLineagePoisonAndDrainTest =
    init
      .then(admitReq(1, 1))
      .then(admitReq(2, 1))
      .then(admitReq(3, 2))
      .then(admitReq(4, 3))
      .then(specVerifyStep(1, 16, 2048, false))
      .then(poisonPool(1))
      .then(specVerifyStep(2, 16, 896, true))
      .then(specVerifyStep(3, 24, 151936, true))
      .then(specVerifyStep(4, 32, 11008, true))
      .then(invalidateLineagePool(1))
      .then(finishReq(1))
      .then(finishReq(2))
      .then(finishReq(3))
      .then(finishReq(4))
      .then(clearAllSessions)
      .expect(invAll)

  run mutant1CrossTenantLeakCaughtTest =
    init.then(admitReq(1, 1)).then(admitReq(3, 2))
      .then(specVerifyStep(1, 8, 2048, false))
      .then(buggyCrossTenantDraft(3, 1))
      .expect(not(invZeroCrossTenantLeak))

  run mutant2DisableShareBypassCaughtTest =
    init.then(admitReq(1, 1)).then(admitReq(4, 3))
      .then(specVerifyStep(1, 8, 2048, false))
      .then(buggyDisableSharingBypass(4, 1))
      .expect(not(invZeroCrossTenantLeak))

  run mutant3UnverifiedPoisonCaughtTest =
    init.then(admitReq(2, 1)).then(poisonPool(1))
      .then(buggyCommitUnverifiedPoison(2))
      .expect(not(invPoisonCannotAlterOutput))

  run mutant4UnboundedPoolCaughtTest =
    init.then(admitReq(1, 1))
      .then(buggyUnboundedPoolAppend(1))
      .expect(not(invBoundedPoolMemory))

  run mutant5Non0UlpTileCaughtTest =
    init.then(admitReq(1, 1))
      .then(buggyNon0UlpTileDispatch)
      .expect(not(invOccupancyTile0Ulp))

  run mutant6FinishSlabLeakCaughtTest =
    init.then(admitReq(1, 1))
      .then(buggyFinishLeaksSlab(1))
      .expect(not(invExactSlabConservation) and not(invZeroLeakWhenDrained))

  run mutant7DoubleReleaseCaughtTest =
    init.then(admitReq(1, 1)).then(finishReq(1))
      .then(buggyDoubleReleaseSlab(1))
      .expect(not(invExactSlabConservation))
}
