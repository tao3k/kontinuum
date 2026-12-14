// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/A1A5CrucibleDagRaiiSpec.lean`.
// Audit Closures A1 (Blind GPU Crucible DAG + Scoped RAII) and A5 (Opt-In DecodeEngine).

module a1_a5_core {
  pure val TIER_STD = 0
  pure val TIER_KERNEL = 1
  pure val TIER_RUNTIME = 2
  pure val TIER_SERVER = 3

  var kernelUsesRuntimeEdge: bool
  var capRegistered: bool
  var liveBufs: int
  var leakedBufs: int
  var scopeDepth: int
  var scopeAllocs: int
  var featureMounted: bool
  var optInEnabled: bool
  var baselineMutatedWhenDisabled: bool

  pure def strictlyDownward(srcTier: int, dstTier: int): bool =
    (dstTier < srcTier)

  action init = all {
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

  action registerCap: bool = all {
    capRegistered' = true,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, liveBufs' = liveBufs, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, scopeAllocs' = scopeAllocs, featureMounted' = featureMounted,
    optInEnabled' = optInEnabled, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action unregisterCap: bool = all {
    (scopeDepth == 0),
    (liveBufs == 0),
    capRegistered' = false,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, liveBufs' = liveBufs, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, scopeAllocs' = scopeAllocs, featureMounted' = featureMounted,
    optInEnabled' = optInEnabled, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action enterCrucibleScope: bool = all {
    (scopeDepth == 0),
    scopeDepth' = 1,
    scopeAllocs' = 0,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, liveBufs' = liveBufs, leakedBufs' = leakedBufs, featureMounted' = featureMounted, optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action allocInScope: bool = all {
    (scopeDepth == 1),
    capRegistered,
    (scopeAllocs < 8),
    liveBufs' = (liveBufs + 1),
    scopeAllocs' = (scopeAllocs + 1),
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, featureMounted' = featureMounted, optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action failClosedAllocUnregistered: bool = all {
    not(capRegistered),
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, liveBufs' = liveBufs, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted, optInEnabled' = optInEnabled, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action exitCrucibleScopeUnwindProtect: bool = all {
    (scopeDepth == 1),
    scopeDepth' = 0,
    liveBufs' = (liveBufs - scopeAllocs),
    scopeAllocs' = 0,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, leakedBufs' = leakedBufs, featureMounted' = featureMounted, optInEnabled' = optInEnabled, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action toggleOptIn(enable: bool): bool = all {
    featureMounted,
    optInEnabled' = enable,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, liveBufs' = liveBufs, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action baseStep = any {
    registerCap,
    unregisterCap,
    enterCrucibleScope,
    allocInScope,
    failClosedAllocUnregistered,
    exitCrucibleScopeUnwindProtect,
    {
      nondet enable = oneOf(Set(true, false))
      toggleOptIn(enable)
    },
  }

  val invDagAcyclic = and {
    not(kernelUsesRuntimeEdge),
    strictlyDownward(TIER_KERNEL, TIER_STD),
    strictlyDownward(TIER_RUNTIME, TIER_STD),
    not(strictlyDownward(TIER_KERNEL, TIER_RUNTIME))
  }
  val invZeroBufferLeak = and {
    (leakedBufs == 0),
    (liveBufs >= 0),
    (if ((scopeDepth == 0)) (liveBufs == 0) else (liveBufs == scopeAllocs))
  }
  val invUnregisteredFailClosed = (if (not(capRegistered)) (liveBufs == 0) else true)
  val invDecodeBaselineIsolation = not(baselineMutatedWhenDisabled)

  val invAll = all {
    invDagAcyclic,
    invZeroBufferLeak,
    invUnregisteredFailClosed,
    invDecodeBaselineIsolation,
  }
}

module a1_a5_positive {
  import a1_a5_core.*
  export a1_a5_core.*

  action step = baseStep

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
      .expect(and {
    invAll,
    (liveBufs == 0),
    not(optInEnabled)
  })
}

module neg_kernel_imports_runtime_breaks_dag {
  import a1_a5_core.*

  action bugKernelImportsRuntime: bool = all {
    kernelUsesRuntimeEdge' = true,
    capRegistered' = capRegistered, liveBufs' = liveBufs, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, scopeAllocs' = scopeAllocs, featureMounted' = featureMounted,
    optInEnabled' = optInEnabled, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action step = any {
    baseStep,
    bugKernelImportsRuntime,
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
      .expect(and {
    invAll,
    (liveBufs == 0),
    not(optInEnabled)
  })
}

module neg_crucible_exception_skips_buffer_reclaim_leaks {
  import a1_a5_core.*

  action exitCrucibleScopeUnwindProtect__mut: bool = all {
    (scopeDepth == 1),
    (scopeAllocs > 0),
    scopeDepth' = 0,
    leakedBufs' = (leakedBufs + scopeAllocs),
    scopeAllocs' = 0,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, liveBufs' = liveBufs, featureMounted' = featureMounted, optInEnabled' = optInEnabled, baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action step = any {
    registerCap,
    unregisterCap,
    enterCrucibleScope,
    allocInScope,
    failClosedAllocUnregistered,
    exitCrucibleScopeUnwindProtect__mut,
    {
      nondet enable = oneOf(Set(true, false))
      toggleOptIn(enable)
    },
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
      .expect(and {
    invAll,
    (liveBufs == 0),
    not(optInEnabled)
  })
}

module neg_unregistered_cap_allocates_phantom_buf {
  import a1_a5_core.*

  action failClosedAllocUnregistered__mut: bool = all {
    not(capRegistered),
    liveBufs' = (liveBufs + 1),
    scopeAllocs' = (scopeAllocs + 1),
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, featureMounted' = featureMounted, optInEnabled' = optInEnabled,
    baselineMutatedWhenDisabled' = baselineMutatedWhenDisabled,
  }

  action step = any {
    registerCap,
    unregisterCap,
    enterCrucibleScope,
    allocInScope,
    failClosedAllocUnregistered__mut,
    exitCrucibleScopeUnwindProtect,
    {
      nondet enable = oneOf(Set(true, false))
      toggleOptIn(enable)
    },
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
      .expect(and {
    invAll,
    (liveBufs == 0),
    not(optInEnabled)
  })
}

module neg_opt_in_disabled_mutates_baseline_decode_output {
  import a1_a5_core.*

  action bugDisabledMutatesBaseline: bool = all {
    featureMounted,
    not(optInEnabled),
    baselineMutatedWhenDisabled' = true,
    kernelUsesRuntimeEdge' = kernelUsesRuntimeEdge, capRegistered' = capRegistered, liveBufs' = liveBufs, leakedBufs' = leakedBufs, scopeDepth' = scopeDepth, scopeAllocs' = scopeAllocs,
    featureMounted' = featureMounted, optInEnabled' = optInEnabled,
  }

  action step = any {
    baseStep,
    bugDisabledMutatesBaseline,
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
      .expect(and {
    invAll,
    (liveBufs == 0),
    not(optInEnabled)
  })
}
