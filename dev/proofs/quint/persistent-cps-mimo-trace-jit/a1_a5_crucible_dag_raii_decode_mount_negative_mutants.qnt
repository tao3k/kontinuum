// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Red-Blue Specification & Surgical Single-Fault Negative Mutants
// for Audit Closures A1 (Blind GPU Crucible Capability DAG + Scoped RAII
// Buffer Reclamation) and A5 (Opt-In DecodeEngine Feature Mounting).

module a1_a5_core {
  // Architectural tier ranks: std=0 < kernel=1 < runtime=2 < server=3
  pure val TIER_STD     = 0
  pure val TIER_KERNEL  = 1
  pure val TIER_RUNTIME = 2
  pure val TIER_SERVER  = 3

  pure def strictlyDownward(srcTier: int, dstTier: int): bool =
    dstTier < srcTier

  var kernelUsesRuntimeEdge: bool
  var capRegistered: bool
  var liveBufs: int
  var leakedBufs: int
  var scopeDepth: int
  var scopeAllocs: int
  var featureMounted: bool
  var optInEnabled: bool
  var baselineMutatedWhenDisabled: bool

  action initCore = all {
    kernelUsesRuntimeEdge' = false,
    capRegistered' = false,
    liveBufs' = 0,
    leakedBufs' = 0,
    scopeDepth' = 0,
    scopeAllocs' = 0,
    featureMounted' = true,
    optInEnabled' = false,
    baselineMutatedWhenDisabled' = false,
  }

  action registerCap = all {
    capRegistered' = true,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    liveBufs' = liveBufs,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action unregisterCap = all {
    scopeDepth == 0,
    liveBufs == 0,
    capRegistered' = false,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    liveBufs' = liveBufs,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action enterCrucibleScope = all {
    scopeDepth == 0,
    scopeDepth' = 1,
    scopeAllocs' = 0,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    liveBufs' = liveBufs,
    leakedBufs' = leakedBufs,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  // Alloc succeeds strictly when provider is registered and inside a scoped RAII frame.
  action allocInScope = all {
    scopeDepth == 1,
    capRegistered,
    scopeAllocs < 8,
    liveBufs' = liveBufs + 1,
    scopeAllocs' = scopeAllocs + 1,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  // Fail-closed alloc attempt while unregistered leaves liveBufs == 0.
  action failClosedAllocUnregistered = all {
    not(capRegistered),
    liveBufs' = liveBufs,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  // Normal or exception unwind via unwind-protect reclaims ALL scopeAllocs buffers.
  action exitCrucibleScopeUnwindProtect = all {
    scopeDepth == 1,
    scopeDepth' = 0,
    liveBufs' = liveBufs - scopeAllocs,
    scopeAllocs' = 0,
    leakedBufs' = leakedBufs,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  // Opt-in DecodeEngine capability toggle + clean teardown.
  action toggleOptIn(enable: bool): bool = all {
    featureMounted,
    optInEnabled' = enable,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    liveBufs' = liveBufs,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted,
  }

  val invDagAcyclic =
    not(kernelUsesRuntimeEdge) and
    strictlyDownward(TIER_KERNEL, TIER_STD) and
    strictlyDownward(TIER_RUNTIME, TIER_STD) and
    not(strictlyDownward(TIER_KERNEL, TIER_RUNTIME))

  val invZeroBufferLeak =
    (leakedBufs == 0) and
    (liveBufs >= 0) and
    (if (scopeDepth == 0) (liveBufs == 0) else (liveBufs == scopeAllocs))

  val invUnregisteredFailClosed =
    if (not(capRegistered)) (liveBufs == 0) else true

  val invDecodeBaselineIsolation =
    not(baselineMutatedWhenDisabled)

  val invAll =
    invDagAcyclic and invZeroBufferLeak and invUnregisteredFailClosed and invDecodeBaselineIsolation
}

module a1_a5_positive {
  import a1_a5_core.*

  action init = initCore

  action step = any {
    registerCap,
    unregisterCap,
    enterCrucibleScope,
    allocInScope,
    failClosedAllocUnregistered,
    exitCrucibleScopeUnwindProtect,
    toggleOptIn(true),
    toggleOptIn(false),
  }

  run positiveLifecycleTest =
    init
      .then(failClosedAllocUnregistered)
      .then(registerCap)
      .then(enterCrucibleScope)
      .then(allocInScope)
      .then(allocInScope)
      .then(exitCrucibleScopeUnwindProtect)
      .then(toggleOptIn(true))
      .then(toggleOptIn(false))
      .expect(invAll and liveBufs == 0 and not(optInEnabled))
}

// NEGATIVE MUTANT 1: kernel/tile-crucible directly imports runtime/device-evaluator.
module neg_kernel_imports_runtime_breaks_dag {
  import a1_a5_core.*
  action init = initCore
  action step = all {
    kernelUsesRuntimeEdge' = true,
    capRegistered' = capRegistered,
    liveBufs' = liveBufs,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }
}

// NEGATIVE MUTANT 2: exception exits crucible scope without unwind-protect buffer free.
module neg_crucible_exception_skips_buffer_reclaim_leaks {
  import a1_a5_core.*
  action init = initCore
  action step = any {
    registerCap,
    enterCrucibleScope,
    allocInScope,
    all {
      scopeDepth == 1,
      scopeAllocs > 0,
      scopeDepth' = 0,
      leakedBufs' = leakedBufs + scopeAllocs,
      liveBufs' = liveBufs,
      scopeAllocs' = 0,
      kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
      capRegistered' = capRegistered,
      featureMounted' = featureMounted,
      optInEnabled' = optInEnabled,
      baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
    },
  }
}

// NEGATIVE MUTANT 3: unregistered blind capability allocates a phantom buffer instead of failing closed.
module neg_unregistered_cap_allocates_phantom_buf {
  import a1_a5_core.*
  action init = initCore
  action step = all {
    not(capRegistered),
    liveBufs' = liveBufs + 1,
    scopeAllocs' = scopeAllocs + 1,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }
}

// NEGATIVE MUTANT 4: mounted DecodeEngine feature mutates baseline decode output while disabled.
module neg_opt_in_disabled_mutates_baseline_decode_output {
  import a1_a5_core.*
  action init = initCore
  action step = all {
    featureMounted,
    not(optInEnabled),
    baselineMutatedWhenDisabled' = true,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge,
    capRegistered' = capRegistered,
    liveBufs' = liveBufs,
    leakedBufs' = leakedBufs,
    scopeDepth' = scopeDepth,
    scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted,
    optInEnabled' = optInEnabled,
  }
}
