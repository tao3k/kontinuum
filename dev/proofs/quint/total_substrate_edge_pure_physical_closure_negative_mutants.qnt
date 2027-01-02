// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Verification for Total Substrate-Edge Pure Physical
// Closure (`total_substrate_edge_pure_physical_closure_negative_mutants.qnt`).
//
// Positive model (`stepSafe`) verifies `InvSafe` across 3000 samples x 26 steps.
// 5 adversarial negative mutants (`stepMut1..5`) each violate a distinct safety
// invariant and MUST be caught (`[NEG-CAUGHT]`):
//   Mut1: External production file imports a non-adapter module from
//         `runtime/substrate-bridge/*` (e.g. simd-kernels, shm-slab-engine,
//         emmu-slab-storage, emmu-slab-arena, objects/types/interface).
//   Mut2: `std/ops/simd-kernels` introduces an upward dependency to `std/lease`
//         or `runtime/*` (breaks DAG rank / `sccCount > 0`).
//   Mut3: `std/lease` slab engine retains an upward import from
//         `runtime/substrate-bridge/` (package cycle).
//   Mut4: Active 25-slice hermetic world leaks native GPU or host-probe slice.
//   Mut5: Thin substrate-bridge re-export duplicates stateful slab/SIMD code
//         instead of single-source downward re-export (`ssotConsistent = false`).

module total_substrate_edge_pure_physical_closure_negative_mutants {
  pure val NUM_LIFTED = 18
  pure val NUM_SLICES = 25
  pure val NUM_GATES = 38

  var nonAdapterBridgeHits: int
  var opsUpwardHits: int
  var leaseSubstrateHits: int
  var sccCount: int
  var scopeDepth: int
  var hermeticCount: int
  var outerHermeticSaved: int
  var ssotConsistent: bool
  var soleAdapterOnly: bool

  action init = all {
    nonAdapterBridgeHits' = 0,
    opsUpwardHits' = 0,
    leaseSubstrateHits' = 0,
    sccCount' = 0,
    scopeDepth' = 0,
    hermeticCount' = NUM_SLICES,
    outerHermeticSaved' = NUM_SLICES,
    ssotConsistent' = true,
    soleAdapterOnly' = true,
  }

  action enterHermeticScope = all {
    scopeDepth < 4,
    scopeDepth' = scopeDepth + 1,
    outerHermeticSaved' = if (scopeDepth == 0) hermeticCount else outerHermeticSaved,
    hermeticCount' = NUM_SLICES,
    nonAdapterBridgeHits' = 0,
    opsUpwardHits' = 0,
    leaseSubstrateHits' = 0,
    sccCount' = 0,
    ssotConsistent' = true,
    soleAdapterOnly' = true,
  }

  action exitHermeticScope = all {
    scopeDepth > 0,
    scopeDepth' = scopeDepth - 1,
    hermeticCount' = if (scopeDepth == 1) outerHermeticSaved else NUM_SLICES,
    outerHermeticSaved' = outerHermeticSaved,
    nonAdapterBridgeHits' = 0,
    opsUpwardHits' = 0,
    leaseSubstrateHits' = 0,
    sccCount' = 0,
    ssotConsistent' = true,
    soleAdapterOnly' = true,
  }

  action dispatchTier1SlabOrSimd = all {
    nonAdapterBridgeHits' = 0,
    opsUpwardHits' = 0,
    leaseSubstrateHits' = 0,
    sccCount' = 0,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = true,
    soleAdapterOnly' = true,
  }

  action stepSafe = any {
    enterHermeticScope,
    exitHermeticScope,
    dispatchTier1SlabOrSimd,
  }

  // NEGATIVE MUTANT 1: External production file imports a non-adapter substrate-bridge module.
  action stepMut1 = all {
    nonAdapterBridgeHits' = nonAdapterBridgeHits + 1,
    soleAdapterOnly' = false,
    opsUpwardHits' = opsUpwardHits,
    leaseSubstrateHits' = leaseSubstrateHits,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = ssotConsistent,
  }

  // NEGATIVE MUTANT 2: `std/ops/simd-kernels` imports upward into `std/lease` or `runtime/*`.
  action stepMut2 = all {
    opsUpwardHits' = opsUpwardHits + 1,
    sccCount' = sccCount + 1,
    nonAdapterBridgeHits' = nonAdapterBridgeHits,
    leaseSubstrateHits' = leaseSubstrateHits,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = ssotConsistent,
    soleAdapterOnly' = soleAdapterOnly,
  }

  // NEGATIVE MUTANT 3: `std/lease` slab engine imports `runtime/substrate-bridge/*`.
  action stepMut3 = all {
    leaseSubstrateHits' = leaseSubstrateHits + 1,
    sccCount' = sccCount + 1,
    nonAdapterBridgeHits' = nonAdapterBridgeHits,
    opsUpwardHits' = opsUpwardHits,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    ssotConsistent' = ssotConsistent,
    soleAdapterOnly' = soleAdapterOnly,
  }

  // NEGATIVE MUTANT 4: Active 25-slice hermetic scope drops a physical capability override.
  action stepMut4 = all {
    scopeDepth' = scopeDepth + 1,
    hermeticCount' = NUM_SLICES - 1,
    outerHermeticSaved' = outerHermeticSaved,
    nonAdapterBridgeHits' = nonAdapterBridgeHits,
    opsUpwardHits' = opsUpwardHits,
    leaseSubstrateHits' = leaseSubstrateHits,
    sccCount' = sccCount,
    ssotConsistent' = ssotConsistent,
    soleAdapterOnly' = soleAdapterOnly,
  }

  // NEGATIVE MUTANT 5: Thin `runtime/substrate-bridge` re-export forks/duplicates SSOT logic.
  action stepMut5 = all {
    ssotConsistent' = false,
    nonAdapterBridgeHits' = nonAdapterBridgeHits,
    opsUpwardHits' = opsUpwardHits,
    leaseSubstrateHits' = leaseSubstrateHits,
    sccCount' = sccCount,
    scopeDepth' = scopeDepth,
    hermeticCount' = hermeticCount,
    outerHermeticSaved' = outerHermeticSaved,
    soleAdapterOnly' = soleAdapterOnly,
  }

  val InvSafe = and {
    nonAdapterBridgeHits == 0,
    opsUpwardHits == 0,
    leaseSubstrateHits == 0,
    sccCount == 0,
    ssotConsistent,
    soleAdapterOnly,
    scopeDepth >= 0,
    (scopeDepth > 0) implies (hermeticCount == NUM_SLICES),
    (scopeDepth == 0) implies (hermeticCount == outerHermeticSaved),
  }
}
