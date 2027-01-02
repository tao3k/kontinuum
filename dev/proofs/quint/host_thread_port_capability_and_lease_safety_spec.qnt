// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/host-thread-port-capability.ss`
// (Target: `host-thread-port-capability-and-lease-safety`).

module host_thread_port_capability_and_lease_safety_spec {
  var mainThreadId: int
  var spawnedCount: int
  var yieldCount: int
  var mailboxDepth: int
  var terminatedCount: int
  var denySpawnActive: bool
  var unsafeObserved: bool

  action init = all {
    mainThreadId' = 1,
    spawnedCount' = 0,
    yieldCount' = 0,
    mailboxDepth' = 0,
    terminatedCount' = 0,
    denySpawnActive' = false,
    unsafeObserved' = false,
  }

  action spawnAndComplete(addMsgs: int): bool = all {
    not(denySpawnActive),
    spawnedCount < 6,
    addMsgs >= 0,
    addMsgs <= 2,
    mainThreadId' = mainThreadId,
    spawnedCount' = spawnedCount + 1,
    yieldCount' = yieldCount + 1,
    mailboxDepth' = mailboxDepth + addMsgs,
    terminatedCount' = terminatedCount + 1,
    denySpawnActive' = denySpawnActive,
    unsafeObserved' = if (denySpawnActive or spawnedCount < 0) true else unsafeObserved,
  }

  action popMailbox = all {
    mailboxDepth > 0,
    mainThreadId' = mainThreadId,
    spawnedCount' = spawnedCount,
    yieldCount' = yieldCount,
    mailboxDepth' = mailboxDepth - 1,
    terminatedCount' = terminatedCount,
    denySpawnActive' = denySpawnActive,
    unsafeObserved' = false,
  }

  action toggleDenySpawn(deny: bool): bool = all {
    mainThreadId' = mainThreadId,
    spawnedCount' = spawnedCount,
    yieldCount' = yieldCount,
    mailboxDepth' = mailboxDepth,
    terminatedCount' = terminatedCount,
    denySpawnActive' = deny,
    unsafeObserved' = false,
  }

  action step = any {
    nondet m = oneOf(Set(0, 1, 2))
    spawnAndComplete(m),
    popMailbox,
    nondet d = oneOf(Set(false, true))
    toggleDenySpawn(d),
  }

  val invAll =
    mainThreadId >= 1 and
    spawnedCount >= 0 and
    yieldCount >= 0 and
    mailboxDepth >= 0 and
    terminatedCount >= 0 and
    terminatedCount <= spawnedCount and
    not(unsafeObserved)
}
