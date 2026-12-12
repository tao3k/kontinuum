// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `fiber_actor_spec_slice.qnt` (Stage XVI-1):
// Verifies every safety invariant catches its targeted protocol violation.

module fiber_actor_spec_slice_adversarial {
  import fiber_actor_spec_slice.* from "./fiber_actor_spec_slice"

  // Mutant 1: Two Actor-Fanout actors share the same global mutable scratch vector
  action mutantScratchAliasing = all {
    actor1ScratchId' = 1,
    actor2ScratchId' = 1,
    scratchAliasObserved' = true,
    specPhase' = specPhase,
    hotPending' = hotPending,
    hotWaitSlices' = hotWaitSlices,
    hotCompletedCount' = hotCompletedCount,
    gpuXResident' = gpuXResident,
    gpuXOwner' = gpuXOwner,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs,
  }

  // Mutant 2: Hot fiber overwrites buf_X without invalidating gpuXResident
  action mutantStaleGpuXSkip = all {
    specPhase == 1,
    gpuXResident' = true,
    gpuXOwner' = 2,
    staleGpuXUsed' = true,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    specPhase' = specPhase,
    hotPending' = hotPending,
    hotWaitSlices' = hotWaitSlices,
    hotCompletedCount' = hotCompletedCount,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs,
  }

  // Mutant 3: Spec fiber refuses to yield -> hot priority=1 request starves (>1 slice)
  action mutantHotFiberStarvation = all {
    hotPending,
    hotWaitSlices' = hotWaitSlices + 2,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    specPhase' = specPhase,
    hotPending' = hotPending,
    hotCompletedCount' = hotCompletedCount,
    gpuXResident' = gpuXResident,
    gpuXOwner' = gpuXOwner,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs,
  }

  // Mutant 4: FP16 8x32 AMX dispatched while Audit0ULP custody is active
  action mutantAudit0UlpAmxLeak = all {
    require0Ulp,
    amxDispatchedInAudit' = true,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    specPhase' = specPhase,
    hotPending' = hotPending,
    hotWaitSlices' = hotWaitSlices,
    hotCompletedCount' = hotCompletedCount,
    gpuXResident' = gpuXResident,
    gpuXOwner' = gpuXOwner,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    liveCowSlabs' = liveCowSlabs,
  }

  // Mutant 5: COW draft fork slab leaked after returning to idle phase
  action mutantCowSlabLeak = all {
    specPhase == 2,
    specPhase' = 0,
    liveCowSlabs' = liveCowSlabs, // Forgot to decrement!
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    hotPending' = hotPending,
    hotWaitSlices' = hotWaitSlices,
    hotCompletedCount' = hotCompletedCount,
    gpuXResident' = false,
    gpuXOwner' = 0,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
  }

  run catchMutantScratchAliasingTest =
    init.then(mutantScratchAliasing).expect(not(invActorScratchIsolated))

  run catchMutantStaleGpuXSkipTest =
    init.then(specPrepareAndYield).then(mutantStaleGpuXSkip).expect(not(invGpuXContinuitySound))

  run catchMutantHotFiberStarvationTest =
    init.then(arriveHotRequest).then(mutantHotFiberStarvation).expect(not(invHotFiberNonStarvation))

  run catchMutantAudit0UlpAmxLeakTest =
    init.then(mutantAudit0UlpAmxLeak).expect(not(invAudit0UlpCustody))

  run catchMutantCowSlabLeakTest =
    init.then(specPrepareAndYield).then(specResumeAndVerify).then(mutantCowSlabLeak).expect(not(invZeroSlabLeak))
}
