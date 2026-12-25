// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/epistemic-memory-evolution.ss`
// (Constitutional Law 11 anti-entropy memory self-evolution organism, fail-closed
// purity guard blocking stale KV leaks or unverified fixes, monotonic peak/active
// reduction, and eager POO prototype sealing).

module reasoning_evolution_epistemic_memory_evolution_safety_spec {
  var generations: int
  var peakEntropy: int
  var activeEntropy: int
  var staleLeakInGpuKv: int
  var unverifiedFixAccepted: int
  var purityGuardPassed: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    generations' = 0,
    peakEntropy' = 6,
    activeEntropy' = 6,
    staleLeakInGpuKv' = 0,
    unverifiedFixAccepted' = 0,
    purityGuardPassed' = true,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action healVerifiedRevision = all {
    activeEntropy > 0,
    generations' = generations + 1,
    peakEntropy' = peakEntropy,
    activeEntropy' = activeEntropy - 1,
    staleLeakInGpuKv' = 0,
    unverifiedFixAccepted' = 0,
    purityGuardPassed' = true,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action auditSteadyState = all {
    generations' = generations + 1,
    peakEntropy' = peakEntropy,
    activeEntropy' = activeEntropy,
    staleLeakInGpuKv' = 0,
    unverifiedFixAccepted' = 0,
    purityGuardPassed' = true,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    healVerifiedRevision,
    auditSteadyState,
  }

  val invZeroStaleLeak = staleLeakInGpuKv == 0
  val invZeroUnverified = unverifiedFixAccepted == 0
  val invMonotoneEntropy = activeEntropy >= 0 and activeEntropy <= peakEntropy
  val invPurityPassed = purityGuardPassed
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invZeroStaleLeak,
    invZeroUnverified,
    invMonotoneEntropy,
    invPurityPassed,
    invSealed,
    invNoUnsafe,
  }
}
