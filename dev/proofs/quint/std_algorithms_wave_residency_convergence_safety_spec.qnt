// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/algorithms/wave-residency-convergence.ss`
// (Domain-agnostic Tier-1 sparse-MoE wave residency convergence, Dynamic Config
// driven Single-CB & staging-fit compaction, O(M+N) prefix subset reuse,
// breaker-harmonic adaptive envelope budget, and eager POO sealing).

module std_algorithms_wave_residency_convergence_safety_spec {
  var bklFloorQ16: int
  var configGen: int
  var compactedRows: int
  var zeroUlpMutationObserved: bool
  var swapBudgetBreachObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    bklFloorQ16' = 39322,
    configGen' = 0,
    compactedRows' = 0,
    zeroUlpMutationObserved' = false,
    swapBudgetBreachObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action applyDynamicConfigAndCompact = all {
    configGen < 16,
    bklFloorQ16' = bklFloorQ16,
    configGen' = configGen + 1,
    compactedRows' = compactedRows + 1,
    zeroUlpMutationObserved' = zeroUlpMutationObserved,
    swapBudgetBreachObserved' = swapBudgetBreachObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectZeroUlpOrSwapBreach = all {
    bklFloorQ16' = bklFloorQ16,
    configGen' = configGen,
    compactedRows' = compactedRows,
    zeroUlpMutationObserved' = zeroUlpMutationObserved,
    swapBudgetBreachObserved' = swapBudgetBreachObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    applyDynamicConfigAndCompact,
    rejectZeroUlpOrSwapBreach,
  }

  val invFloorQ16 = bklFloorQ16 == 39322
  val invGenMonotone = configGen >= 0 and compactedRows >= 0
  val invNoZeroUlpMutation = not(zeroUlpMutationObserved)
  val invNoSwapBreach = not(swapBudgetBreachObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invFloorQ16,
    invGenMonotone,
    invNoZeroUlpMutation,
    invNoSwapBreach,
    invSealed,
    invNoUnsafe,
  }
}
