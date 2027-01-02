// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint Model & Negative Mutants for:
//   - Concurrency pool / actor-protocol atomic teardown fault accounting,
//   - Waiter wakeup fault separation (`wakeupsOk + wakeupFaults == attempts`),
//   - Fiber clone rollback fault accounting & guaranteed PENDING header recovery,
//   - Lock-free exact-once `atomic-box-swap!` teardown (`handleCloseCount <= 1`),
//   - Cross-thread acquire/release atomic visibility.

module concurrency_pool_actor_teardown_and_atomic_state_negative_mutants {
  var poolTeardownOps: int
  var poolTeardownFaults: int
  var silentPoolFaultSwallowed: bool
  var waiterAttempts: int
  var waiterWakeupsOk: int
  var waiterWakeupFaults: int
  // 0 = PENDING, 1 = CLONING
  var fiberState: int
  var fiberRollbackFaults: int
  var fiberStuckCloning: bool
  var handleLive: bool
  var handleCloseCount: int
  var actorTeardownOps: int
  var actorTeardownFaults: int
  var atomicPublishEpoch: int
  var atomicObservedEpoch: int
  var staleVisibilityFault: bool

  action init = all {
    poolTeardownOps' = 0,
    poolTeardownFaults' = 0,
    silentPoolFaultSwallowed' = false,
    waiterAttempts' = 0,
    waiterWakeupsOk' = 0,
    waiterWakeupFaults' = 0,
    fiberState' = 0,
    fiberRollbackFaults' = 0,
    fiberStuckCloning' = false,
    handleLive' = true,
    handleCloseCount' = 0,
    actorTeardownOps' = 0,
    actorTeardownFaults' = 0,
    atomicPublishEpoch' = 0,
    atomicObservedEpoch' = 0,
    staleVisibilityFault' = false,
  }

  val InvSafe = and {
    poolTeardownFaults <= poolTeardownOps,
    not(silentPoolFaultSwallowed),
    waiterWakeupsOk + waiterWakeupFaults == waiterAttempts,
    not(fiberStuckCloning),
    handleCloseCount <= 1,
    handleLive implies (handleCloseCount == 0),
    not(handleLive) implies (handleCloseCount == 1),
    actorTeardownFaults <= actorTeardownOps,
    atomicObservedEpoch <= atomicPublishEpoch,
    not(staleVisibilityFault),
  }

  action stepPoolTeardown(faulted: bool): bool = all {
    poolTeardownOps' = poolTeardownOps + 1,
    poolTeardownFaults' = if (faulted) poolTeardownFaults + 1 else poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts,
    waiterWakeupsOk' = waiterWakeupsOk,
    waiterWakeupFaults' = waiterWakeupFaults,
    fiberState' = fiberState,
    fiberRollbackFaults' = fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = handleLive,
    handleCloseCount' = handleCloseCount,
    actorTeardownOps' = actorTeardownOps,
    actorTeardownFaults' = actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch,
    atomicObservedEpoch' = atomicObservedEpoch,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepNotifyWaiter(sendFaulted: bool): bool = all {
    poolTeardownOps' = poolTeardownOps,
    poolTeardownFaults' = poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts + 1,
    waiterWakeupsOk' = if (sendFaulted) waiterWakeupsOk else waiterWakeupsOk + 1,
    waiterWakeupFaults' = if (sendFaulted) waiterWakeupFaults + 1 else waiterWakeupFaults,
    fiberState' = fiberState,
    fiberRollbackFaults' = fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = handleLive,
    handleCloseCount' = handleCloseCount,
    actorTeardownOps' = actorTeardownOps,
    actorTeardownFaults' = actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch,
    atomicObservedEpoch' = atomicObservedEpoch,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepFiberBeginClone: bool = all {
    fiberState == 0,
    poolTeardownOps' = poolTeardownOps,
    poolTeardownFaults' = poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts,
    waiterWakeupsOk' = waiterWakeupsOk,
    waiterWakeupFaults' = waiterWakeupFaults,
    fiberState' = 1,
    fiberRollbackFaults' = fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = handleLive,
    handleCloseCount' = handleCloseCount,
    actorTeardownOps' = actorTeardownOps,
    actorTeardownFaults' = actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch,
    atomicObservedEpoch' = atomicObservedEpoch,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepFiberCloneRollback(dropFaulted: bool): bool = all {
    fiberState == 1,
    poolTeardownOps' = poolTeardownOps,
    poolTeardownFaults' = poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts,
    waiterWakeupsOk' = waiterWakeupsOk,
    waiterWakeupFaults' = waiterWakeupFaults,
    fiberState' = 0,
    fiberRollbackFaults' = if (dropFaulted) fiberRollbackFaults + 1 else fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = handleLive,
    handleCloseCount' = handleCloseCount,
    actorTeardownOps' = actorTeardownOps,
    actorTeardownFaults' = actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch,
    atomicObservedEpoch' = atomicObservedEpoch,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepAtomicSwapClose: bool = all {
    poolTeardownOps' = poolTeardownOps,
    poolTeardownFaults' = poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts,
    waiterWakeupsOk' = waiterWakeupsOk,
    waiterWakeupFaults' = waiterWakeupFaults,
    fiberState' = fiberState,
    fiberRollbackFaults' = fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = false,
    handleCloseCount' = if (handleLive) handleCloseCount + 1 else handleCloseCount,
    actorTeardownOps' = actorTeardownOps,
    actorTeardownFaults' = actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch,
    atomicObservedEpoch' = atomicObservedEpoch,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepActorTeardown(faulted: bool): bool = all {
    poolTeardownOps' = poolTeardownOps,
    poolTeardownFaults' = poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts,
    waiterWakeupsOk' = waiterWakeupsOk,
    waiterWakeupFaults' = waiterWakeupFaults,
    fiberState' = fiberState,
    fiberRollbackFaults' = fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = handleLive,
    handleCloseCount' = handleCloseCount,
    actorTeardownOps' = actorTeardownOps + 1,
    actorTeardownFaults' = if (faulted) actorTeardownFaults + 1 else actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch,
    atomicObservedEpoch' = atomicObservedEpoch,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepAtomicPublishAndObserve: bool = all {
    poolTeardownOps' = poolTeardownOps,
    poolTeardownFaults' = poolTeardownFaults,
    silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
    waiterAttempts' = waiterAttempts,
    waiterWakeupsOk' = waiterWakeupsOk,
    waiterWakeupFaults' = waiterWakeupFaults,
    fiberState' = fiberState,
    fiberRollbackFaults' = fiberRollbackFaults,
    fiberStuckCloning' = fiberStuckCloning,
    handleLive' = handleLive,
    handleCloseCount' = handleCloseCount,
    actorTeardownOps' = actorTeardownOps,
    actorTeardownFaults' = actorTeardownFaults,
    atomicPublishEpoch' = atomicPublishEpoch + 1,
    atomicObservedEpoch' = atomicPublishEpoch + 1,
    staleVisibilityFault' = staleVisibilityFault,
  }

  action stepSafe = any {
    stepPoolTeardown(false),
    stepPoolTeardown(true),
    stepNotifyWaiter(false),
    stepNotifyWaiter(true),
    stepFiberBeginClone,
    stepFiberCloneRollback(false),
    stepFiberCloneRollback(true),
    stepAtomicSwapClose,
    stepActorTeardown(false),
    stepActorTeardown(true),
    stepAtomicPublishAndObserve,
  }

  // NEGATIVE MUTANT 1: Silent `(with-catch void ...)` swallows pool teardown fault.
  action stepMut1 = any {
    stepSafe,
    all {
      poolTeardownOps' = poolTeardownOps + 1,
      poolTeardownFaults' = poolTeardownFaults,
      silentPoolFaultSwallowed' = true,
      waiterAttempts' = waiterAttempts,
      waiterWakeupsOk' = waiterWakeupsOk,
      waiterWakeupFaults' = waiterWakeupFaults,
      fiberState' = fiberState,
      fiberRollbackFaults' = fiberRollbackFaults,
      fiberStuckCloning' = fiberStuckCloning,
      handleLive' = handleLive,
      handleCloseCount' = handleCloseCount,
      actorTeardownOps' = actorTeardownOps,
      actorTeardownFaults' = actorTeardownFaults,
      atomicPublishEpoch' = atomicPublishEpoch,
      atomicObservedEpoch' = atomicObservedEpoch,
      staleVisibilityFault' = staleVisibilityFault,
    }
  }

  // NEGATIVE MUTANT 2: Waiter send fault still increments `waiterWakeupsOk` (inflated wakeups).
  action stepMut2 = any {
    stepSafe,
    all {
      poolTeardownOps' = poolTeardownOps,
      poolTeardownFaults' = poolTeardownFaults,
      silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
      waiterAttempts' = waiterAttempts + 1,
      waiterWakeupsOk' = waiterWakeupsOk + 1,
      waiterWakeupFaults' = waiterWakeupFaults + 1,
      fiberState' = fiberState,
      fiberRollbackFaults' = fiberRollbackFaults,
      fiberStuckCloning' = fiberStuckCloning,
      handleLive' = handleLive,
      handleCloseCount' = handleCloseCount,
      actorTeardownOps' = actorTeardownOps,
      actorTeardownFaults' = actorTeardownFaults,
      atomicPublishEpoch' = atomicPublishEpoch,
      atomicObservedEpoch' = atomicObservedEpoch,
      staleVisibilityFault' = staleVisibilityFault,
    }
  }

  // NEGATIVE MUTANT 3: Uncaught fiber rollback resource-drop fault skips PENDING header restore.
  action stepMut3 = any {
    stepSafe,
    all {
      fiberState == 1,
      poolTeardownOps' = poolTeardownOps,
      poolTeardownFaults' = poolTeardownFaults,
      silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
      waiterAttempts' = waiterAttempts,
      waiterWakeupsOk' = waiterWakeupsOk,
      waiterWakeupFaults' = waiterWakeupFaults,
      fiberState' = 1,
      fiberRollbackFaults' = fiberRollbackFaults,
      fiberStuckCloning' = true,
      handleLive' = handleLive,
      handleCloseCount' = handleCloseCount,
      actorTeardownOps' = actorTeardownOps,
      actorTeardownFaults' = actorTeardownFaults,
      atomicPublishEpoch' = atomicPublishEpoch,
      atomicObservedEpoch' = atomicObservedEpoch,
      staleVisibilityFault' = staleVisibilityFault,
    }
  }

  // NEGATIVE MUTANT 4: Non-atomic `unbox` + `set-box! #f` allows concurrent double-close.
  action stepMut4 = any {
    stepSafe,
    all {
      not(handleLive),
      poolTeardownOps' = poolTeardownOps,
      poolTeardownFaults' = poolTeardownFaults,
      silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
      waiterAttempts' = waiterAttempts,
      waiterWakeupsOk' = waiterWakeupsOk,
      waiterWakeupFaults' = waiterWakeupFaults,
      fiberState' = fiberState,
      fiberRollbackFaults' = fiberRollbackFaults,
      fiberStuckCloning' = fiberStuckCloning,
      handleLive' = false,
      handleCloseCount' = handleCloseCount + 1,
      actorTeardownOps' = actorTeardownOps,
      actorTeardownFaults' = actorTeardownFaults,
      atomicPublishEpoch' = atomicPublishEpoch,
      atomicObservedEpoch' = atomicObservedEpoch,
      staleVisibilityFault' = staleVisibilityFault,
    }
  }

  // NEGATIVE MUTANT 5: Non-atomic cross-thread `(box ...)` loses release/acquire visibility.
  action stepMut5 = any {
    stepSafe,
    all {
      poolTeardownOps' = poolTeardownOps,
      poolTeardownFaults' = poolTeardownFaults,
      silentPoolFaultSwallowed' = silentPoolFaultSwallowed,
      waiterAttempts' = waiterAttempts,
      waiterWakeupsOk' = waiterWakeupsOk,
      waiterWakeupFaults' = waiterWakeupFaults,
      fiberState' = fiberState,
      fiberRollbackFaults' = fiberRollbackFaults,
      fiberStuckCloning' = fiberStuckCloning,
      handleLive' = handleLive,
      handleCloseCount' = handleCloseCount,
      actorTeardownOps' = actorTeardownOps,
      actorTeardownFaults' = actorTeardownFaults,
      atomicPublishEpoch' = atomicPublishEpoch + 1,
      atomicObservedEpoch' = atomicObservedEpoch,
      staleVisibilityFault' = true,
    }
  }
}
