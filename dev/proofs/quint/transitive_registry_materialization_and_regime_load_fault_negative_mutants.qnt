// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Model Check & 5-Mutant Adversarial Refutation Spec:
//   Transitive POO Prototype Materialization Before Registry Publication
//   & Observable Persisted Regime-Memory Load-Fault Isolation
//
// Positive model (`step`) verifies `InvSafe` across 3000 samples x 26 steps.
// Five adversarial mutants (`stepMut1..stepMut5`) each introduce one realistic
// defect and MUST be caught by `InvSafe`:
//   - Mut1: Publish a composite machine/family prototype after shallow root
//           materialization only, leaving a nested sub-object (`ops`/`models`/
//           `model-proto`) lazy -> concurrent readers hit a slot race.
//   - Mut2: Publish a dtype or graph-pipeline prototype without `force-object`
//           before CAS publication -> concurrent readers hit a root slot race.
//   - Mut3: Swallow an IO/JSON parse exception inside `.load-json!` without
//           incrementing `load_faults_total` -> silent fault erasure.
//   - Mut4: Return 0 on a non-hash JSON payload (e.g. truncated scalar/array)
//           without incrementing `load_faults_total` -> silent corruption erasure.
//   - Mut5: Let a corrupted checkpoint crash the caller/orchestrator instead of
//           isolating and accounting the fault -> liveness violation.

module transitive_registry_materialization_and_regime_load_fault_negative_mutants {
  var publishedTotal: int
  var publishedUnmatRoot: int
  var publishedUnmatNested: int
  var concurrentSlotRaces: int
  var loadAttempts: int
  var restoredTotal: int
  var loadFaultEvents: int
  var loadFaultsAccounted: int
  var callerCrashes: int

  val InvSafe: bool =
    and(
      publishedUnmatRoot == 0,
      publishedUnmatNested == 0,
      concurrentSlotRaces == 0,
      loadFaultsAccounted == loadFaultEvents,
      callerCrashes == 0
    )

  action init = all {
    publishedTotal' = 0,
    publishedUnmatRoot' = 0,
    publishedUnmatNested' = 0,
    concurrentSlotRaces' = 0,
    loadAttempts' = 0,
    restoredTotal' = 0,
    loadFaultEvents' = 0,
    loadFaultsAccounted' = 0,
    callerCrashes' = 0
  }

  // Publish composite POO prototype after transitive `force-object`
  action publishTransitive = all {
    publishedTotal' = publishedTotal + 1,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  // Concurrent multi-thread slot read across published registry entries
  action concurrentSlotRead = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' =
      if (or(publishedUnmatRoot > 0, publishedUnmatNested > 0))
        concurrentSlotRaces + 1
      else
        concurrentSlotRaces,
    loadAttempts' = loadAttempts,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  // Cold-start load when persisted regime JSON file is absent
  action loadAbsent = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  // Valid persisted regime JSON hash restored cleanly
  action loadValid = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal + 2,
    loadFaultEvents' = loadFaultEvents,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  // Corrupted JSON or IO fault: fail-closed (0 restored) + atomic fault count +1
  action loadIoOrParseFault = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents + 1,
    loadFaultsAccounted' = loadFaultsAccounted + 1,
    callerCrashes' = callerCrashes
  }

  // Non-hash JSON payload (e.g. array/scalar): fail-closed + atomic fault count +1
  action loadNonHashFault = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents + 1,
    loadFaultsAccounted' = loadFaultsAccounted + 1,
    callerCrashes' = callerCrashes
  }

  action step = any {
    publishTransitive,
    concurrentSlotRead,
    loadAbsent,
    loadValid,
    loadIoOrParseFault,
    loadNonHashFault
  }

  // ── 5 Adversarial Negative Mutants ────────────────────────────────────────

  // Mut1: Shallow root-only materialization leaves nested sub-object lazy
  action mut1ShallowNestedLazy = all {
    publishedTotal' = publishedTotal + 1,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested + 1,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  action stepMut1 = any { step, mut1ShallowNestedLazy }

  // Mut2: Publish root POO prototype without `force-object` before CAS
  action mut2UnmaterializedRootPublish = all {
    publishedTotal' = publishedTotal + 1,
    publishedUnmatRoot' = publishedUnmatRoot + 1,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  action stepMut2 = any { step, mut2UnmaterializedRootPublish }

  // Mut3: Silently swallow IO/JSON parse error without accounting fault
  action mut3SilentIoParseSwallow = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents + 1,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  action stepMut3 = any { step, mut3SilentIoParseSwallow }

  // Mut4: Silently ignore non-hash JSON payload without accounting fault
  action mut4SilentNonHashSwallow = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents + 1,
    loadFaultsAccounted' = loadFaultsAccounted,
    callerCrashes' = callerCrashes
  }

  action stepMut4 = any { step, mut4SilentNonHashSwallow }

  // Mut5: Crash caller/orchestrator on corrupted persisted JSON checkpoint
  action mut5UncaughtLoadCrash = all {
    publishedTotal' = publishedTotal,
    publishedUnmatRoot' = publishedUnmatRoot,
    publishedUnmatNested' = publishedUnmatNested,
    concurrentSlotRaces' = concurrentSlotRaces,
    loadAttempts' = loadAttempts + 1,
    restoredTotal' = restoredTotal,
    loadFaultEvents' = loadFaultEvents + 1,
    loadFaultsAccounted' = loadFaultsAccounted + 1,
    callerCrashes' = callerCrashes + 1
  }

  action stepMut5 = any { step, mut5UncaughtLoadCrash }
}
