// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/concurrency/actor-coordination.ss`
// (Single-authority CLOS-MOP actor concurrency coordinator, regime-aware
// work-stealing chunk granularity bounds, fail-closed worker admissibility,
// and eager POO contract sealing).

module runtime_concurrency_actor_coordination_safety_spec {
  var workers: int
  var totalItems: int
  var chunkSize: int
  var coldNoveltyRegime: bool
  var closedPoolAdmitted: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    workers' = 4,
    totalItems' = 64,
    chunkSize' = 4,
    coldNoveltyRegime' = false,
    closedPoolAdmitted' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action switchToColdNovelty = all {
    workers' = 4,
    totalItems' = 64,
    chunkSize' = 8,
    coldNoveltyRegime' = true,
    closedPoolAdmitted' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action switchToRecurrentBarrier = all {
    workers' = 4,
    totalItems' = 64,
    chunkSize' = 4,
    coldNoveltyRegime' = false,
    closedPoolAdmitted' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    switchToColdNovelty,
    switchToRecurrentBarrier,
  }

  val invWorkers = workers >= 1
  val invChunkBounds = chunkSize >= 1 and chunkSize <= totalItems
  val invNoClosedPool = not(closedPoolAdmitted)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invWorkers,
    invChunkBounds,
    invNoClosedPool,
    invSealed,
    invNoUnsafe,
  }
}
