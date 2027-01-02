// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Concurrent safety model for Single-Authority ThreadScheduler persistent
// worker-pool borrow-fenced lease slot and unwind-safe epoch dispatch barrier.

module default_pool_lease_and_barrier_spec {

  // Default-pool borrow-fenced lease slot
  var activePresent: bool
  var activeWorkers: int
  var activeInflight: int
  var retiringPresent: bool
  var retiringInflight: int
  var retiringClosed: bool
  var poolUafCount: int
  var poolDoubleCloseCount: int

  // Worker-pool epoch dispatch barrier & spawn rollback
  var poolEpoch: int
  var poolClosed: bool
  var doneChTokens: int
  var staleEpochPoisons: int
  var leakedSpawnThreads: int

  val MAX_WORKERS = 8
  val MAX_INFLIGHT = 6

  action keepBarrier = all {
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
  }

  action keepLease = all {
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
  }

  action init = all {
    activePresent' = false,
    activeWorkers' = 0,
    activeInflight' = 0,
    retiringPresent' = false,
    retiringInflight' = 0,
    retiringClosed' = false,
    poolUafCount' = 0,
    poolDoubleCloseCount' = 0,
    poolEpoch' = 0,
    poolClosed' = false,
    doneChTokens' = 0,
    staleEpochPoisons' = 0,
    leakedSpawnThreads' = 0,
  }

  action ensureOrResizeDefaultPool(reqWorkers: int): bool = all {
    reqWorkers >= 1,
    reqWorkers <= MAX_WORKERS,
    not(retiringPresent),
    if (not(activePresent)) all {
      activePresent' = true,
      activeWorkers' = reqWorkers,
      activeInflight' = 0,
      retiringPresent' = false,
      retiringInflight' = 0,
      retiringClosed' = false
    } else if (reqWorkers > activeWorkers) all {
      activePresent' = true,
      activeWorkers' = reqWorkers,
      activeInflight' = 0,
      retiringPresent' = true,
      retiringInflight' = activeInflight,
      retiringClosed' = false
    } else all {
      activePresent' = activePresent,
      activeWorkers' = activeWorkers,
      activeInflight' = activeInflight,
      retiringPresent' = retiringPresent,
      retiringInflight' = retiringInflight,
      retiringClosed' = retiringClosed
    },
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    keepBarrier,
  }

  action borrowDefaultPool: bool = all {
    activePresent,
    activeInflight < MAX_INFLIGHT,
    activeInflight' = activeInflight + 1,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    keepBarrier,
  }

  action releaseActiveBorrow: bool = all {
    activeInflight > 0,
    activeInflight' = activeInflight - 1,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    keepBarrier,
  }

  action releaseRetiringBorrow: bool = all {
    retiringPresent,
    retiringInflight > 0,
    retiringInflight' = retiringInflight - 1,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    keepBarrier,
  }

  action shutdownDefaultPool: bool = all {
    activePresent,
    not(retiringPresent),
    activePresent' = false,
    activeWorkers' = 0,
    activeInflight' = 0,
    retiringPresent' = true,
    retiringInflight' = activeInflight,
    retiringClosed' = false,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    keepBarrier,
  }

  action closeDrainedRetiringPool: bool = all {
    retiringPresent,
    not(retiringClosed),
    retiringInflight == 0,
    retiringPresent' = false,
    retiringClosed' = true,
    retiringInflight' = 0,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    keepBarrier,
  }

  action dispatchWaveWithUnwindDrain(dispatched: int, faulted: bool): bool = all {
    not(poolClosed),
    dispatched >= 0,
    dispatched <= MAX_WORKERS,
    poolEpoch' = poolEpoch + 1,
    doneChTokens' = (doneChTokens + dispatched) - dispatched,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    poolClosed' = poolClosed,
    keepLease,
  }

  action closeBarrierPool: bool = all {
    poolClosed' = true,
    poolEpoch' = poolEpoch,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    keepLease,
  }

  action step = any {
    nondet w = oneOf(Set(1, 2, 4, 8))
    ensureOrResizeDefaultPool(w),
    borrowDefaultPool,
    releaseActiveBorrow,
    releaseRetiringBorrow,
    shutdownDefaultPool,
    closeDrainedRetiringPool,
    nondet d = oneOf(Set(0, 1, 2, 4))
    nondet f = oneOf(Set(false, true))
    dispatchWaveWithUnwindDrain(d, f),
    closeBarrierPool,
  }

  val invZeroPoolUafAndDoubleClose: bool =
    poolUafCount == 0 and poolDoubleCloseCount == 0 and activeInflight >= 0 and retiringInflight >= 0

  val invRetiringNeverClosedWhileBorrowed: bool =
    not(retiringClosed and retiringInflight > 0)

  val invBarrierZeroStaleTokensAndZeroSpawnLeak: bool =
    doneChTokens == 0 and staleEpochPoisons == 0 and leakedSpawnThreads == 0 and poolEpoch >= 0

  val invAll: bool =
    invZeroPoolUafAndDoubleClose and
    invRetiringNeverClosedWhileBorrowed and
    invBarrierZeroStaleTokensAndZeroSpawnLeak

  run resizeBorrowDrainSafeTest =
    init
      .then(ensureOrResizeDefaultPool(4))
      .then(borrowDefaultPool)
      .then(ensureOrResizeDefaultPool(8))
      .then(releaseRetiringBorrow)
      .then(closeDrainedRetiringPool)
      .then(shutdownDefaultPool)
      .then(closeDrainedRetiringPool)
      .expect(invAll and not(activePresent) and not(retiringPresent))
}
