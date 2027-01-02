// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Verification for Total Runtime Substrate-Controller
// Decoupling (`total_runtime_substrate_controller_decoupling_negative_mutants.qnt`).
//
// Positive model (`stepSafe`) verifies `InvSafe` across 3000 samples x 26 steps.
// 5 adversarial negative mutants (`stepMut1..5`) each violate a distinct safety
// invariant and MUST be caught (`[NEG-CAUGHT]`):
//   Mut1: Runtime file retains direct import of a decoupled substrate-bridge module.
//   Mut2: Tier-1 `std/contracts` imports `std/ops` or `std/lease` (creates package SCC).
//   Mut3: `with-total-hermetic-world` leaks a native slice inside active hermetic scope.
//   Mut4: Nested `with-total-hermetic-world` fails to restore outer state on unwind.
//   Mut5: `runtime/substrate-bridge` re-export duplicates stateful registry (SSOT split).

module total_runtime_substrate_controller_decoupling_negative_mutants {
  // Decoupled modules: 14 total (4 in std/contracts, 10 in std/lease)
  pure val NUM_DECOUPLED = 14
  pure val NUM_SLICES = 25

  var decoupledBridgeHits: int
  var sccCount: int
  var scopeDepth: int
  var hermeticCount: int
  var outerHermeticSaved: int
  var ssotConsistent: bool
  var unwindCorrupted: bool

  action init = all {
    decoupledBridgeHits' = 0,
    sccCount' = 0,
    scopeDepth' = 0,
    hermeticCount' = 25,
    outerHermeticSaved' = 25,
    ssotConsistent' = true,
    unwindCorrupted' = false,
  }

  // Positive step: migrate runtime edge to Tier-1 SSOT, enter/exit hermetic scope cleanly.
  action enterHermeticScope = all {
    scopeDepth < 4,
    scopeDepth' = scopeDepth + 1,
    outerHermeticSaved' = if (scopeDepth == 0) hermeticCount else outerHermeticSaved,
    hermeticCount' = NUM_SLICES,
    decoupledBridgeHits' = 0,
    sccCount' = 0,
    ssotConsistent' = true,
    unwindCorrupted' = false,
  }

  action exitHermeticScope = all {
    scopeDepth > 0,
    scopeDepth' = scopeDepth - 1,
    hermeticCount' = if (scopeDepth == 1) outerHermeticSaved else NUM_SLICES,
    outerHermeticSaved' = outerHermeticSaved,
    decoupledBridgeHits' = 0,
    sccCount' = 0,
    ssotConsistent' = true,
    unwindCorrupted' = false,
  }

  action invokeMigratedController = all {
    decoupledBridgeHits' = 0,
    sccCount' = 0,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = true,
    unwindCorrupted' = false,
  }

  action stepSafe = any {
    enterHermeticScope,
    exitHermeticScope,
    invokeMigratedController,
  }

  // NEGATIVE MUTANT 1: Runtime caller directly imports one of the 14 decoupled substrate modules.
  action stepMut1 = all {
    decoupledBridgeHits' = decoupledBridgeHits + 1,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = ssotConsistent,
    unwindCorrupted' = unwindCorrupted,
  }

  // NEGATIVE MUTANT 2: Tier-1 `std/contracts` introduces an upward edge to `std/ops` or `std/lease` (SCC > 0).
  action stepMut2 = all {
    decoupledBridgeHits' = decoupledBridgeHits,
    sccCount' = sccCount + 1,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = ssotConsistent,
    unwindCorrupted' = unwindCorrupted,
  }

  // NEGATIVE MUTANT 3: Active hermetic scope fails to override one of the 25 slices.
  action stepMut3 = all {
    scopeDepth' = scopeDepth + 1,
    hermeticCount' = NUM_SLICES - 1,
    outerHermeticSaved' = outerHermeticSaved,
    decoupledBridgeHits' = decoupledBridgeHits,
    sccCount' = sccCount,
    ssotConsistent' = ssotConsistent,
    unwindCorrupted' = unwindCorrupted,
  }

  // NEGATIVE MUTANT 4: Nested scope unwind drops saved outer world binding.
  action stepMut4 = all {
    scopeDepth' = 0,
    hermeticCount' = 0,
    outerHermeticSaved' = outerHermeticSaved,
    decoupledBridgeHits' = decoupledBridgeHits,
    sccCount' = sccCount,
    ssotConsistent' = ssotConsistent,
    unwindCorrupted' = true,
  }

  // NEGATIVE MUTANT 5: Thin bridge duplicates mutable state instead of re-exporting Tier-1 SSOT.
  action stepMut5 = all {
    decoupledBridgeHits' = decoupledBridgeHits,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = false,
    unwindCorrupted' = unwindCorrupted,
  }

  // Unified Safety Invariant
  val InvSafe = and {
    decoupledBridgeHits == 0,
    sccCount == 0,
    (scopeDepth > 0) implies (hermeticCount == NUM_SLICES),
    not(unwindCorrupted),
    ssotConsistent,
  }
}
