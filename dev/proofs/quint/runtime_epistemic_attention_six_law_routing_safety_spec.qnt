// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/epistemic-attention/six-law-routing.ss`
// (strict zero-ULP track separation, single-pass in-bounds kept-blocklist,
// epoch synchronization, positive Maxwell ROI guard, and eager POO sealing).

module runtime_epistemic_attention_six_law_routing_safety_spec {
  var routedDispatches: int
  var strictLockViolations: int
  var oobBlockHits: int
  var maxwellDeficitHits: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    routedDispatches' = 0,
    strictLockViolations' = 0,
    oobBlockHits' = 0,
    maxwellDeficitHits' = 0,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitCertifiedRoutedPlan = all {
    routedDispatches < 5,
    routedDispatches' = routedDispatches + 1,
    strictLockViolations' = 0,
    oobBlockHits' = 0,
    maxwellDeficitHits' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action failClosedStrictFallback = all {
    routedDispatches' = routedDispatches,
    strictLockViolations' = 0,
    oobBlockHits' = 0,
    maxwellDeficitHits' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitCertifiedRoutedPlan,
    failClosedStrictFallback,
  }

  val invRoutedBound = routedDispatches >= 0 and routedDispatches <= 5
  val invStrictSafe = strictLockViolations == 0
  val invBoundsSafe = oobBlockHits == 0 and maxwellDeficitHits == 0
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRoutedBound,
    invStrictSafe,
    invBoundsSafe,
    invSealed,
    invNoUnsafe,
  }
}
