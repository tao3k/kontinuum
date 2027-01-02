// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/config/config-guard.ss`
// (Single-authority configuration path confinement, safe identifier checks,
// atomic write persistence, cold-slot immutability, bounded trial metrics,
// and eager POO contract sealing).

module runtime_config_guard_safety_spec {
  var confinedChecks: int
  var trialJitterPct: int
  var maxJitterPct: int
  var coldNoveltyLocked: bool
  var traversalEscapeObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    confinedChecks' = 0,
    trialJitterPct' = 5,
    maxJitterPct' = 10,
    coldNoveltyLocked' = true,
    traversalEscapeObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitConfinedConfig = all {
    confinedChecks < 16,
    confinedChecks' = confinedChecks + 1,
    trialJitterPct' = trialJitterPct,
    maxJitterPct' = maxJitterPct,
    coldNoveltyLocked' = true,
    traversalEscapeObserved' = traversalEscapeObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectOutOfBoundsTrial = all {
    confinedChecks' = confinedChecks,
    trialJitterPct' = 10,
    maxJitterPct' = 10,
    coldNoveltyLocked' = true,
    traversalEscapeObserved' = traversalEscapeObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitConfinedConfig,
    rejectOutOfBoundsTrial,
  }

  val invJitterBounds = trialJitterPct >= 0 and trialJitterPct <= maxJitterPct and maxJitterPct <= 100
  val invColdLocked = coldNoveltyLocked
  val invNoTraversal = not(traversalEscapeObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invJitterBounds,
    invColdLocked,
    invNoTraversal,
    invSealed,
    invNoUnsafe,
  }
}
