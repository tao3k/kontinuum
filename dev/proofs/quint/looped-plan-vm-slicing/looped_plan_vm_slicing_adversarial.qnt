// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XV-3 Adversarial Mutant Suite (5/5 MUST be caught by `invAll`).

module looped_plan_vm_slicing_adversarial {
  import looped_plan_vm_slicing.* from "./looped_plan_vm_slicing"

  // Mutant 1: Evicting Hot Core [24..40) violates invHotCorePinned.
  run mutant1EvictHotCoreTest = {
    init
    .then(all {
      phase' = 1, mode' = 0, corePinned' = false, coreEverEvicted' = true,
      preludeCore0MutatedInSkip' = false, activeCodaWindows' = 1,
      execLayersThisStep' = 72, require0Ulp' = true, non0UlpDispatched' = false,
      peakUnifiedMb' = peakUnifiedMb,
    })
    .expect(not(invHotCorePinned))
  }

  // Mutant 2: Mutating Prelude/Core0 KV/SSM slot during RESUME_CORE1 skip violates invSkipStateIsolated.
  run mutant2SkipMutatesPreludeTest = {
    init
    .then(all {
      phase' = 1, mode' = 2, corePinned' = true, coreEverEvicted' = false,
      preludeCore0MutatedInSkip' = true, activeCodaWindows' = 1,
      execLayersThisStep' = 32, require0Ulp' = true, non0UlpDispatched' = false,
      peakUnifiedMb' = peakUnifiedMb,
    })
    .expect(not(invSkipStateIsolated))
  }

  // Mutant 3: Dropping a Coda window in sliced T=3 (88 != 96) violates invExactLayerConservation.
  run mutant3DropCodaWindowTest = {
    init
    .then(runPreludeAndHotCore)
    .then(runCodaW0)
    .then(all {
      phase' = 4, mode' = 0, corePinned' = true, coreEverEvicted' = false,
      preludeCore0MutatedInSkip' = false, activeCodaWindows' = 0,
      execLayersThisStep' = 88, require0Ulp' = true, non0UlpDispatched' = false,
      peakUnifiedMb' = peakUnifiedMb,
    })
    .expect(not(invExactLayerConservation))
  }

  // Mutant 4: Dispatching a non-0ULP op under Audit0ULP violates invAudit0UlpCustody.
  run mutant4Non0UlpDispatchTest = {
    init
    .then(all {
      phase' = 1, mode' = 0, corePinned' = true, coreEverEvicted' = false,
      preludeCore0MutatedInSkip' = false, activeCodaWindows' = 1,
      execLayersThisStep' = 72, require0Ulp' = true, non0UlpDispatched' = true,
      peakUnifiedMb' = peakUnifiedMb,
    })
    .expect(not(invAudit0UlpCustody))
  }

  // Mutant 5: Holding 2 Coda windows simultaneously (+1,392 MiB) breaches 4.5 GB budget!
  run mutant5DoubleCodaWindowBreaches45GbTest = {
    init
    .then(all {
      phase' = 2, mode' = 0, corePinned' = true, coreEverEvicted' = false,
      preludeCore0MutatedInSkip' = false, activeCodaWindows' = 2,
      execLayersThisStep' = 80, require0Ulp' = true, non0UlpDispatched' = false,
      peakUnifiedMb' = PHYS_MB + HOT_MB + 2 * WIN_MB,
    })
    .expect(not(invWithin45GbBudget))
  }
}
