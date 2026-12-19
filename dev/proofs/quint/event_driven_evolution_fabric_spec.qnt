// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrency Interleaving Spec for EventDrivenEvolutionFabric (`REQ-DELC-70`).
//
// Strict Division of Labor:
//   - Lean 4 (`EventDrivenEvolutionFabricSafety.lean`): UNBOUNDED waiter net-zero
//     cleanup, per-DID dedup bound, monotone bounded exponential backoff, and
//     zero-sleep/stop-cancellation patch laws.
//   - Quint + Apalache BMC (this file): BOUNDED concurrent interleavings of
//     EventLatch disconnect waiters, timeout unwind cleanup, hostile peer push
//     storms, and stop! cancellation.

module event_driven_evolution_fabric_spec {
  pure val WAITERS: Set[int] = Set(1, 2, 3)
  pure val DIDS: Set[int] = Set(1, 2)

  var stopped: bool
  var peerDisc: int -> bool
  var waiterState: int -> int       // 0 = idle, 1 = waiting, 2 = signaled, 3 = timed_out, 4 = cancelled
  var waiterInTable: int -> bool
  var didDiscPending: int -> bool
  var activeDiscWorkers: int
  var sleepCalls: int
  var condvarOps: int

  action init = all {
    stopped' = false,
    peerDisc' = DIDS.mapBy(_ => false),
    waiterState' = WAITERS.mapBy(_ => 0),
    waiterInTable' = WAITERS.mapBy(_ => false),
    didDiscPending' = DIDS.mapBy(_ => false),
    activeDiscWorkers' = 0,
    sleepCalls' = 0,
    condvarOps' = 0,
  }

  action waiterRegister(w: int): bool = all {
    w.in(WAITERS),
    not(stopped),
    waiterState.get(w) == 0,
    waiterState' = waiterState.set(w, 1),
    waiterInTable' = waiterInTable.set(w, true),
    stopped' = stopped, peerDisc' = peerDisc, didDiscPending' = didDiscPending,
    activeDiscWorkers' = activeDiscWorkers, sleepCalls' = sleepCalls, condvarOps' = condvarOps,
  }

  action waiterWakeSignaled(w: int): bool = all {
    w.in(WAITERS),
    waiterState.get(w) == 1,
    waiterState' = waiterState.set(w, 2),
    waiterInTable' = waiterInTable.set(w, false),
    stopped' = stopped, peerDisc' = peerDisc, didDiscPending' = didDiscPending,
    activeDiscWorkers' = activeDiscWorkers, sleepCalls' = sleepCalls, condvarOps' = condvarOps,
  }

  // Unwind-protected timeout ALWAYS removes waiter from table (zero leak!)
  action waiterTimeoutCleanup(w: int): bool = all {
    w.in(WAITERS),
    waiterState.get(w) == 1,
    waiterState' = waiterState.set(w, 3),
    waiterInTable' = waiterInTable.set(w, false),
    stopped' = stopped, peerDisc' = peerDisc, didDiscPending' = didDiscPending,
    activeDiscWorkers' = activeDiscWorkers, sleepCalls' = sleepCalls, condvarOps' = condvarOps,
  }

  // Hostile peer push triggers per-DID CAS deduplicated disconnect scheduling
  action hostilePushScheduleDisc(d: int): bool = all {
    d.in(DIDS),
    not(stopped),
    if (didDiscPending.get(d)) all {
      // CAS already claimed: coalesce without spawning a duplicate worker!
      didDiscPending' = didDiscPending,
      activeDiscWorkers' = activeDiscWorkers,
    } else all {
      didDiscPending' = didDiscPending.set(d, true),
      activeDiscWorkers' = activeDiscWorkers + 1,
    },
    stopped' = stopped, peerDisc' = peerDisc, waiterState' = waiterState,
    waiterInTable' = waiterInTable, sleepCalls' = sleepCalls, condvarOps' = condvarOps,
  }

  action completeDiscWorker(d: int): bool = all {
    d.in(DIDS),
    didDiscPending.get(d),
    didDiscPending' = didDiscPending.set(d, false),
    activeDiscWorkers' = activeDiscWorkers - 1,
    peerDisc' = peerDisc.set(d, true),
    stopped' = stopped, waiterState' = waiterState, waiterInTable' = waiterInTable,
    sleepCalls' = sleepCalls, condvarOps' = condvarOps,
  }

  action stopFabric: bool = all {
    not(stopped),
    stopped' = true,
    waiterState' = WAITERS.mapBy(w => if (waiterState.get(w) == 1) 4 else waiterState.get(w)),
    waiterInTable' = WAITERS.mapBy(_ => false),
    peerDisc' = peerDisc, didDiscPending' = didDiscPending,
    activeDiscWorkers' = activeDiscWorkers, sleepCalls' = sleepCalls, condvarOps' = condvarOps,
  }

  action step = any {
    nondet w = WAITERS.oneOf()
    any {
      waiterRegister(w),
      waiterWakeSignaled(w),
      waiterTimeoutCleanup(w),
    },
    nondet d = DIDS.oneOf()
    any {
      hostilePushScheduleDisc(d),
      completeDiscWorker(d),
    },
    stopFabric,
  }

  val invZeroWaiterLeak: bool =
    WAITERS.forall(w => waiterInTable.get(w) iff (waiterState.get(w) == 1))

  val invBoundedDiscWorkers: bool =
    activeDiscWorkers >= 0 and
    activeDiscWorkers <= DIDS.size() and
    activeDiscWorkers == DIDS.filter(d => didDiscPending.get(d)).size()

  val invZeroSleepAndStopFence: bool =
    sleepCalls == 0 and
    condvarOps == 0 and
    (stopped implies WAITERS.forall(w => not(waiterInTable.get(w))))

  val invAll: bool = invZeroWaiterLeak and invBoundedDiscWorkers and invZeroSleepAndStopFence

  run hostileStormAndTimeoutTest =
    init
      .then(waiterRegister(1))
      .then(waiterTimeoutCleanup(1))
      .then(hostilePushScheduleDisc(1))
      .then(hostilePushScheduleDisc(1))
      .then(hostilePushScheduleDisc(1))
      .then(completeDiscWorker(1))
      .then(stopFabric)
      .expect(invAll)
}
