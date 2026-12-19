// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Verification for Total Substrate Shim Excision,
// Tier-1 Host-OS-Probe Lift, and Processor-ID VM Closure
// (`total_substrate_shim_excision_and_vm_closure_negative_mutants.qnt`).
//
// Positive model (`stepSafe`) verifies `InvSafe` across 3000 samples x 26 steps.
// 5 adversarial negative mutants (`stepMut1..5`) each violate a distinct safety
// invariant and MUST be caught (`[NEG-CAUGHT]`):
//   Mut1: A redundant shim file reappears inside `runtime/substrate-bridge/`
//         (`substrateAllowlistViolations > 0`).
//   Mut2: Production code outside `std/contracts/` directly invokes raw
//         `processor-id` / `current-processor` (`rawProcessorIdHits > 0`).
//   Mut3: Any repo file (`std/`..`server/`, `t/`, `benchmarks/`, `dev/`)
//         imports an excised `runtime/substrate-bridge/*` shim (`excisedShimRefs > 0`).
//   Mut4: `std/lease/host-os-probe` introduces an upward dependency to
//         `runtime/*` (`sccCount > 0`).
//   Mut5: Active hermetic world leaks native physical processor-id instead of
//         the scoped hermetic stripe (`hermeticProcIdDeterministic = false`).

module total_substrate_shim_excision_and_vm_closure_negative_mutants {
  pure val NUM_EXCISED = 18
  pure val ALLOWLIST_SIZE = 5
  pure val NUM_GATES = 41
  pure val NUM_STRIPES = 16

  var substrateFileCount: int
  var substrateAllowlistViolations: int
  var rawProcessorIdHits: int
  var excisedShimRefs: int
  var sccCount: int
  var scopeDepth: int
  var hermeticProcId: int
  var lastStripeIdx: int
  var hermeticProcIdDeterministic: bool

  action init = all {
    substrateFileCount' = ALLOWLIST_SIZE,
    substrateAllowlistViolations' = 0,
    rawProcessorIdHits' = 0,
    excisedShimRefs' = 0,
    sccCount' = 0,
    scopeDepth' = 0,
    hermeticProcId' = 0,
    lastStripeIdx' = 0,
    hermeticProcIdDeterministic' = true,
  }

  action enterHermeticWorld = all {
    scopeDepth < 4,
    scopeDepth' = scopeDepth + 1,
    hermeticProcId' = (scopeDepth + 1) % NUM_STRIPES,
    lastStripeIdx' = (scopeDepth + 1) % NUM_STRIPES,
    substrateFileCount' = ALLOWLIST_SIZE,
    substrateAllowlistViolations' = 0,
    rawProcessorIdHits' = 0,
    excisedShimRefs' = 0,
    sccCount' = 0,
    hermeticProcIdDeterministic' = true,
  }

  action exitHermeticWorld = all {
    scopeDepth > 0,
    scopeDepth' = scopeDepth - 1,
    hermeticProcId' = (scopeDepth - 1) % NUM_STRIPES,
    lastStripeIdx' = (scopeDepth - 1) % NUM_STRIPES,
    substrateFileCount' = ALLOWLIST_SIZE,
    substrateAllowlistViolations' = 0,
    rawProcessorIdHits' = 0,
    excisedShimRefs' = 0,
    sccCount' = 0,
    hermeticProcIdDeterministic' = true,
  }

  action stripeCounterUpdate = all {
    substrateFileCount' = ALLOWLIST_SIZE,
    substrateAllowlistViolations' = 0,
    rawProcessorIdHits' = 0,
    excisedShimRefs' = 0,
    sccCount' = 0,
    scopeDepth' = scopeDepth,
    hermeticProcId' = hermeticProcId,
    lastStripeIdx' = hermeticProcId % NUM_STRIPES,
    hermeticProcIdDeterministic' = true,
  }

  action stepSafe = any {
    enterHermeticWorld,
    exitHermeticWorld,
    stripeCounterUpdate,
  }

  // ── 5 Adversarial Negative Mutants (Each MUST violate InvSafe) ─────────────

  // Mut1: Redundant shim reintroduced into runtime/substrate-bridge/
  action mutReintroduceShim = all {
    substrateFileCount' = ALLOWLIST_SIZE + 1,
    substrateAllowlistViolations' = 1,
    rawProcessorIdHits' = rawProcessorIdHits,
    excisedShimRefs' = excisedShimRefs,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticProcId' = hermeticProcId,
    lastStripeIdx' = lastStripeIdx,
    hermeticProcIdDeterministic' = hermeticProcIdDeterministic,
  }

  // Mut2: Raw processor-id / current-processor call outside std/contracts/
  action mutRawProcessorIdLeak = all {
    substrateFileCount' = substrateFileCount,
    substrateAllowlistViolations' = substrateAllowlistViolations,
    rawProcessorIdHits' = 1,
    excisedShimRefs' = excisedShimRefs,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticProcId' = hermeticProcId,
    lastStripeIdx' = lastStripeIdx,
    hermeticProcIdDeterministic' = hermeticProcIdDeterministic,
  }

  // Mut3: Stale import of excised runtime/substrate-bridge/* module in repo
  action mutStaleExcisedShimRef = all {
    substrateFileCount' = substrateFileCount,
    substrateAllowlistViolations' = substrateAllowlistViolations,
    rawProcessorIdHits' = rawProcessorIdHits,
    excisedShimRefs' = 1,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticProcId' = hermeticProcId,
    lastStripeIdx' = lastStripeIdx,
    hermeticProcIdDeterministic' = hermeticProcIdDeterministic,
  }

  // Mut4: Upward dependency from std/lease/host-os-probe to runtime/*
  action mutLeaseProbeUpwardCycle = all {
    substrateFileCount' = substrateFileCount,
    substrateAllowlistViolations' = substrateAllowlistViolations,
    rawProcessorIdHits' = rawProcessorIdHits,
    excisedShimRefs' = excisedShimRefs,
    sccCount' = 1,
    scopeDepth' = scopeDepth,
    hermeticProcId' = hermeticProcId,
    lastStripeIdx' = lastStripeIdx,
    hermeticProcIdDeterministic' = hermeticProcIdDeterministic,
  }

  // Mut5: Hermetic world leaks native physical processor-id
  action mutHermeticProcIdEscape = all {
    substrateFileCount' = substrateFileCount,
    substrateAllowlistViolations' = substrateAllowlistViolations,
    rawProcessorIdHits' = rawProcessorIdHits,
    excisedShimRefs' = excisedShimRefs,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticProcId' = hermeticProcId,
    lastStripeIdx' = lastStripeIdx,
    hermeticProcIdDeterministic' = false,
  }

  action stepMut1 = any { stepSafe, mutReintroduceShim }
  action stepMut2 = any { stepSafe, mutRawProcessorIdLeak }
  action stepMut3 = any { stepSafe, mutStaleExcisedShimRef }
  action stepMut4 = any { stepSafe, mutLeaseProbeUpwardCycle }
  action stepMut5 = any { stepSafe, mutHermeticProcIdEscape }

  val InvSafe = and {
    substrateFileCount == ALLOWLIST_SIZE,
    substrateAllowlistViolations == 0,
    rawProcessorIdHits == 0,
    excisedShimRefs == 0,
    sccCount == 0,
    scopeDepth >= 0,
    lastStripeIdx >= 0,
    lastStripeIdx < NUM_STRIPES,
    hermeticProcIdDeterministic,
  }
}
