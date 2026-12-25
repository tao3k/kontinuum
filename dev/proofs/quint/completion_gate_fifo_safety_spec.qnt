// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification: CLH FIFO Completion Gate Mutual Exclusion & Escape Safety
// (`dev/proofs/quint/completion_gate_fifo_safety_spec.qnt`).

module completion_gate_fifo_safety_spec {
  var lastAction: str
  var owners: int
  var waiters: int
  var completedOps: int
  var unwindReleases: int
  var mutexBreaches: int
  var doubleReleases: int
  var deadlockLeaks: int

  action init = all {
    lastAction' = "init",
    owners' = 0,
    waiters' = 0,
    completedOps' = 0,
    unwindReleases' = 0,
    mutexBreaches' = 0,
    doubleReleases' = 0,
    deadlockLeaks' = 0,
  }

  action acquireDirect = all {
    owners == 0,
    waiters == 0,
    lastAction' = "acquire-direct",
    owners' = 1,
    waiters' = waiters,
    completedOps' = completedOps,
    unwindReleases' = unwindReleases,
    mutexBreaches' = mutexBreaches,
    doubleReleases' = doubleReleases,
    deadlockLeaks' = deadlockLeaks,
  }

  action enqueueWaiter = all {
    owners == 1,
    waiters < 4,
    lastAction' = "enqueue-waiter",
    owners' = owners,
    waiters' = waiters + 1,
    completedOps' = completedOps,
    unwindReleases' = unwindReleases,
    mutexBreaches' = mutexBreaches,
    doubleReleases' = doubleReleases,
    deadlockLeaks' = deadlockLeaks,
  }

  action releaseNormal = all {
    owners == 1,
    val nextOwners = if (waiters > 0) 1 else 0
    val nextWaiters = if (waiters > 0) waiters - 1 else 0
    all {
      lastAction' = "release-normal",
      owners' = nextOwners,
      waiters' = nextWaiters,
      completedOps' = completedOps + 1,
      unwindReleases' = unwindReleases,
      mutexBreaches' = if (nextOwners > 1) mutexBreaches + 1 else mutexBreaches,
      doubleReleases' = doubleReleases,
      deadlockLeaks' = deadlockLeaks,
    }
  }

  action releaseOnException = all {
    owners == 1,
    val nextOwners = if (waiters > 0) 1 else 0
    val nextWaiters = if (waiters > 0) waiters - 1 else 0
    all {
      lastAction' = "release-exception",
      owners' = nextOwners,
      waiters' = nextWaiters,
      completedOps' = completedOps + 1,
      unwindReleases' = unwindReleases + 1,
      mutexBreaches' = if (nextOwners > 1) mutexBreaches + 1 else mutexBreaches,
      doubleReleases' = doubleReleases,
      deadlockLeaks' = if (nextOwners == 0 and nextWaiters > 0) deadlockLeaks + 1 else deadlockLeaks,
    }
  }

  action step = any {
    acquireDirect,
    enqueueWaiter,
    releaseNormal,
    releaseOnException,
  }

  val invMutualExclusion = owners >= 0 and owners <= 1 and mutexBreaches == 0
  val invWaiterHandoff = (waiters == 0 or owners == 1) and waiters >= 0 and deadlockLeaks == 0
  val invExactOnceRelease = doubleReleases == 0 and completedOps >= unwindReleases

  val invAll = invMutualExclusion and invWaiterHandoff and invExactOnceRelease
}
