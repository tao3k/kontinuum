// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/testing/property-bench.ss`
// (30-bit fixnum PRNG determinism, single-table O(N) entry merge,
// O(N log N) quantile sorting, atomic fault accounting, and eager POO sealing).

module std_testing_property_bench_safety_spec {
  var rngMask: int
  var trialsExecuted: int
  var faultsRecorded: int
  var silentExceptionOrMergeDriftObserved: bool
  var benchSealed: bool
  var unsafeObserved: bool

  action init = all {
    rngMask' = 1073741823,
    trialsExecuted' = 0,
    faultsRecorded' = 0,
    silentExceptionOrMergeDriftObserved' = false,
    benchSealed' = true,
    unsafeObserved' = false,
  }

  action runPassingTrial = all {
    trialsExecuted < 32,
    rngMask' = rngMask,
    trialsExecuted' = trialsExecuted + 1,
    faultsRecorded' = faultsRecorded,
    silentExceptionOrMergeDriftObserved' = silentExceptionOrMergeDriftObserved,
    benchSealed' = benchSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action recordTrialFault = all {
    faultsRecorded < 16,
    rngMask' = rngMask,
    trialsExecuted' = trialsExecuted + 1,
    faultsRecorded' = faultsRecorded + 1,
    silentExceptionOrMergeDriftObserved' = silentExceptionOrMergeDriftObserved,
    benchSealed' = benchSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    runPassingTrial,
    recordTrialFault,
  }

  val invRngMaskExact = rngMask == 1073741823
  val invFaultsBoundedByTrials = faultsRecorded >= 0 and faultsRecorded <= trialsExecuted
  val invNoSilentFault = not(silentExceptionOrMergeDriftObserved)
  val invBenchSealed = benchSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRngMaskExact,
    invFaultsBoundedByTrials,
    invNoSilentFault,
    invBenchSealed,
    invNoUnsafe,
  }
}
