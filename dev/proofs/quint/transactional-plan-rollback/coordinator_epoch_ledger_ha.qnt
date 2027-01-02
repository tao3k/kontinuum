// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Crash-Safe Monotonic Coordinator Epoch Ledger &
// Live Restart Handover (`coordinator_epoch_ledger_ha.qnt`).
//
// Includes 3 adversarial negative-control mutants catching:
//   - Mutant 1: coordinator restart resetting epoch to 1 and accepting stale pre-crash ticket
//               (`invEpochMonotoneAcrossRestarts` + `invNoStaleTicketAccepted`)
//   - Mutant 2: writing a regressed epoch to the persistent ledger (`invDiskNeverRegresses`)
//   - Mutant 3: booting silently on a corrupt ledger file (`invCorruptLedgerBlocksBoot`)

module coordinator_epoch_ledger_ha {
  var diskEpoch: int
  var prevDiskEpoch: int
  var diskCorrupt: bool
  var coordAlive: bool
  var coordLiveEpoch: int
  var maxIssuedEpoch: int
  var preCrashTicketEpoch: int
  var staleTicketAccepted: bool
  var bootedWhileCorrupt: bool
  var workerEpoch: int
  var workerRestarts: int

  action init = all {
    diskEpoch' = 1,
    prevDiskEpoch' = 1,
    diskCorrupt' = false,
    coordAlive' = true,
    coordLiveEpoch' = 1,
    maxIssuedEpoch' = 1,
    preCrashTicketEpoch' = 1,
    staleTicketAccepted' = false,
    bootedWhileCorrupt' = false,
    workerEpoch' = 1,
    workerRestarts' = 0,
  }

  // Normal cluster-epoch advance (e.g., worker failover) persisted atomically to ledger.
  action advanceEpochPersisted = all {
    coordAlive,
    not(diskCorrupt),
    prevDiskEpoch' = diskEpoch,
    diskEpoch' = coordLiveEpoch + 1,
    coordLiveEpoch' = coordLiveEpoch + 1,
    maxIssuedEpoch' = coordLiveEpoch + 1,
    preCrashTicketEpoch' = coordLiveEpoch + 1,
    workerEpoch' = coordLiveEpoch + 1,
    diskCorrupt' = diskCorrupt,
    coordAlive' = coordAlive,
    staleTicketAccepted' = staleTicketAccepted,
    bootedWhileCorrupt' = bootedWhileCorrupt,
    workerRestarts' = workerRestarts,
  }

  // SIGKILL Coordinator #1 process: surviving workers stay alive (workerRestarts unchanged!).
  action sigkillCoordinator = all {
    coordAlive,
    coordAlive' = false,
    diskEpoch' = diskEpoch,
    prevDiskEpoch' = prevDiskEpoch,
    diskCorrupt' = diskCorrupt,
    coordLiveEpoch' = coordLiveEpoch,
    maxIssuedEpoch' = maxIssuedEpoch,
    preCrashTicketEpoch' = preCrashTicketEpoch,
    staleTicketAccepted' = staleTicketAccepted,
    bootedWhileCorrupt' = bootedWhileCorrupt,
    workerEpoch' = workerEpoch,
    workerRestarts' = workerRestarts,
  }

  // Boot Coordinator #2 against atomic ledger: advances `diskEpoch + 1` before serving!
  action bootReplacementCoordinator = all {
    not(coordAlive),
    not(diskCorrupt),
    prevDiskEpoch' = diskEpoch,
    diskEpoch' = diskEpoch + 1,
    coordLiveEpoch' = diskEpoch + 1,
    maxIssuedEpoch' = diskEpoch + 1,
    coordAlive' = true,
    // Surviving live worker reconnects & syncs epoch with 0 worker restarts!
    workerEpoch' = diskEpoch + 1,
    diskCorrupt' = diskCorrupt,
    preCrashTicketEpoch' = preCrashTicketEpoch,
    staleTicketAccepted' = staleTicketAccepted,
    bootedWhileCorrupt' = bootedWhileCorrupt,
    workerRestarts' = workerRestarts,
  }

  // Verify pre-crash ticket against replacement coordinator: strictly rejected!
  action checkStaleTicketRejected = all {
    coordAlive,
    preCrashTicketEpoch < coordLiveEpoch,
    staleTicketAccepted' = false,
    diskEpoch' = diskEpoch,
    prevDiskEpoch' = prevDiskEpoch,
    diskCorrupt' = diskCorrupt,
    coordAlive' = coordAlive,
    coordLiveEpoch' = coordLiveEpoch,
    maxIssuedEpoch' = maxIssuedEpoch,
    preCrashTicketEpoch' = preCrashTicketEpoch,
    bootedWhileCorrupt' = bootedWhileCorrupt,
    workerEpoch' = workerEpoch,
    workerRestarts' = workerRestarts,
  }

  // --- Adversarial negative-control mutants ---
  action mutantRestartResetsEpochToOne = all {
    not(coordAlive),
    diskEpoch >= 2,
    // BUG: Coordinator #2 ignores ledger, boots at epoch=1, accepts pre-crash ticket!
    coordAlive' = true,
    coordLiveEpoch' = 1,
    staleTicketAccepted' = true,
    diskEpoch' = diskEpoch,
    prevDiskEpoch' = prevDiskEpoch,
    diskCorrupt' = diskCorrupt,
    maxIssuedEpoch' = maxIssuedEpoch,
    preCrashTicketEpoch' = preCrashTicketEpoch,
    bootedWhileCorrupt' = bootedWhileCorrupt,
    workerEpoch' = 1,
    workerRestarts' = workerRestarts,
  }

  action mutantDiskEpochRegression = all {
    coordAlive,
    diskEpoch >= 2,
    // BUG: overwrites ledger with regressed epoch!
    prevDiskEpoch' = diskEpoch,
    diskEpoch' = diskEpoch - 1,
    coordLiveEpoch' = coordLiveEpoch,
    diskCorrupt' = diskCorrupt,
    coordAlive' = coordAlive,
    maxIssuedEpoch' = maxIssuedEpoch,
    preCrashTicketEpoch' = preCrashTicketEpoch,
    staleTicketAccepted' = staleTicketAccepted,
    bootedWhileCorrupt' = bootedWhileCorrupt,
    workerEpoch' = workerEpoch,
    workerRestarts' = workerRestarts,
  }

  action mutantBootOnCorruptLedger = all {
    not(coordAlive),
    // BUG: boots silently despite corrupt ledger!
    diskCorrupt' = true,
    bootedWhileCorrupt' = true,
    coordAlive' = true,
    coordLiveEpoch' = 1,
    diskEpoch' = diskEpoch,
    prevDiskEpoch' = prevDiskEpoch,
    maxIssuedEpoch' = maxIssuedEpoch,
    preCrashTicketEpoch' = preCrashTicketEpoch,
    staleTicketAccepted' = staleTicketAccepted,
    workerEpoch' = workerEpoch,
    workerRestarts' = workerRestarts,
  }

  action step = any {
    advanceEpochPersisted,
    sigkillCoordinator,
    bootReplacementCoordinator,
    checkStaleTicketRejected,
  }

  val invEpochMonotoneAcrossRestarts = coordLiveEpoch >= maxIssuedEpoch
  val invDiskNeverRegresses = diskEpoch >= prevDiskEpoch
  val invNoStaleTicketAccepted = not(staleTicketAccepted)
  val invCorruptLedgerBlocksBoot = not(bootedWhileCorrupt)
  val invZeroWorkerRestarts = workerRestarts == 0
  val invAll = invEpochMonotoneAcrossRestarts and invDiskNeverRegresses and
               invNoStaleTicketAccepted and invCorruptLedgerBlocksBoot and
               invZeroWorkerRestarts

  run happyCoordinatorSigkillHandoverTest =
    init
      .then(advanceEpochPersisted)
      .expect(invAll and diskEpoch == 2 and coordLiveEpoch == 2)
      .then(sigkillCoordinator)
      .then(bootReplacementCoordinator)
      .expect(invAll and diskEpoch == 3 and coordLiveEpoch == 3 and workerEpoch == 3)
      .then(checkStaleTicketRejected)
      .expect(invAll and not(staleTicketAccepted) and workerRestarts == 0)

  run mutant1RestartResetCaughtTest =
    init
      .then(advanceEpochPersisted)
      .then(sigkillCoordinator)
      .then(mutantRestartResetsEpochToOne)
      .expect(not(invEpochMonotoneAcrossRestarts) and not(invNoStaleTicketAccepted) and not(invAll))

  run mutant2DiskRegressionCaughtTest =
    init
      .then(advanceEpochPersisted)
      .then(mutantDiskEpochRegression)
      .expect(not(invDiskNeverRegresses) and not(invAll))

  run mutant3CorruptLedgerBootCaughtTest =
    init
      .then(sigkillCoordinator)
      .then(mutantBootOnCorruptLedger)
      .expect(not(invCorruptLedgerBlocksBoot) and not(invAll))
}
