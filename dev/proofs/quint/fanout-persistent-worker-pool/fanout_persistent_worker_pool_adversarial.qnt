// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for ADR-0043 Quint Spec #49 (5 negative mutants).

module fanout_persistent_worker_pool_adversarial {
  import fanout_persistent_worker_pool.* from "./fanout_persistent_worker_pool"

  // Mutant 1: Spawns fresh threads per wave (violates zero-churn invariant).
  action mutantSpawnPerWave = all {
    waveThreadSpawns' = 3,
    workers' = workers,
    liveBgThreads' = liveBgThreads,
    phase' = phase,
    epoch' = epoch + 1,
    pendingBg' = pendingBg,
    waveScratchAllocs' = waveScratchAllocs,
    checksumSerial' = checksumSerial,
    checksumPool' = checksumPool,
    rejectedClosedOps' = rejectedClosedOps,
    staleEpochViolation' = staleEpochViolation,
  }

  // Mutant 2: Allocates fresh scratch vector per request (causes GC tail spikes).
  action mutantAllocScratchPerWave = all {
    waveScratchAllocs' = 64,
    workers' = workers,
    liveBgThreads' = liveBgThreads,
    phase' = phase,
    epoch' = epoch + 1,
    pendingBg' = pendingBg,
    waveThreadSpawns' = waveThreadSpawns,
    checksumSerial' = checksumSerial,
    checksumPool' = checksumPool,
    rejectedClosedOps' = rejectedClosedOps,
    staleEpochViolation' = staleEpochViolation,
  }

  // Mutant 3: Shutdown leaks live background OS threads.
  action mutantLeakBgThreadsOnClose = all {
    phase' = "SHUTDOWN",
    liveBgThreads' = 2, // Bug: forgot to join background threads!
    pendingBg' = 0,
    workers' = workers,
    epoch' = epoch,
    waveThreadSpawns' = 0,
    waveScratchAllocs' = 0,
    checksumSerial' = checksumSerial,
    checksumPool' = checksumPool,
    rejectedClosedOps' = rejectedClosedOps,
    staleEpochViolation' = staleEpochViolation,
  }

  // Mutant 4: Accepts stale completion token from prior epoch.
  action mutantAcceptStaleEpoch = all {
    staleEpochViolation' = true,
    workers' = workers,
    liveBgThreads' = liveBgThreads,
    phase' = phase,
    epoch' = epoch,
    pendingBg' = pendingBg,
    waveThreadSpawns' = waveThreadSpawns,
    waveScratchAllocs' = waveScratchAllocs,
    checksumSerial' = checksumSerial,
    checksumPool' = checksumPool,
    rejectedClosedOps' = rejectedClosedOps,
  }

  // Mutant 5: Pool output drifts from serial reference checksum.
  action mutantNonDeterministicPoolChecksum = all {
    checksumPool' = checksumSerial + 1,
    checksumSerial' = checksumSerial,
    workers' = workers,
    liveBgThreads' = liveBgThreads,
    phase' = phase,
    epoch' = epoch,
    pendingBg' = pendingBg,
    waveThreadSpawns' = waveThreadSpawns,
    waveScratchAllocs' = waveScratchAllocs,
    rejectedClosedOps' = rejectedClosedOps,
    staleEpochViolation' = staleEpochViolation,
  }

  run testMutant1SpawnChurnCaught =
    init.then(mutantSpawnPerWave).expect(not(invZeroWaveChurn))

  run testMutant2ScratchAllocCaught =
    init.then(mutantAllocScratchPerWave).expect(not(invZeroWaveChurn))

  run testMutant3LeakThreadsCaught =
    init.then(mutantLeakBgThreadsOnClose).expect(not(invThreadAccounting))

  run testMutant4StaleEpochCaught =
    init.then(mutantAcceptStaleEpoch).expect(not(invEpochAndBitExact))

  run testMutant5ChecksumDriftCaught =
    init.then(mutantNonDeterministicPoolChecksum).expect(not(invEpochAndBitExact))
}
