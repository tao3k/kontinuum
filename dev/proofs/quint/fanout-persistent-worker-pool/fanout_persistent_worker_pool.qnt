// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0043 Quint Spec #49: Persistent Zero-Allocation Gambit-Multicore Worker Pool
// Lifecycle (`IDLE -> DISPATCHED -> IDLE -> SHUTDOWN`), Monotone Epoch Barrier,
// Inline Lane-0 + W-1 Background Workers, Zero Per-Wave Allocs/Spawns, and
// Idempotent Fail-Closed Shutdown.

module fanout_persistent_worker_pool {
  pure val MAX_WORKERS = 4

  var workers: int
  var liveBgThreads: int
  var phase: str          // "IDLE" | "DISPATCHED" | "SHUTDOWN"
  var epoch: int
  var pendingBg: int
  var waveThreadSpawns: int
  var waveScratchAllocs: int
  var checksumSerial: int
  var checksumPool: int
  var rejectedClosedOps: int
  var staleEpochViolation: bool

  action init = all {
    workers' = 4,
    liveBgThreads' = 3,
    phase' = "IDLE",
    epoch' = 0,
    pendingBg' = 0,
    waveThreadSpawns' = 0,
    waveScratchAllocs' = 0,
    checksumSerial' = 734490874,
    checksumPool' = 734490874,
    rejectedClosedOps' = 0,
    staleEpochViolation' = false,
  }

  // Action 1: Dispatch a wave of `n` requests across inline lane 0 + background lanes.
  action dispatchWave(n: int): bool = {
    val effW = if (n < workers) n else workers
    val bgDispatched = if (effW > 1) effW - 1 else 0
    all {
      phase == "IDLE",
      1 <= n and n <= 16,
      phase' = if (bgDispatched > 0) "DISPATCHED" else "IDLE",
      epoch' = epoch + 1,
      pendingBg' = bgDispatched,
      waveThreadSpawns' = 0,
      waveScratchAllocs' = 0,
      workers' = workers,
      liveBgThreads' = liveBgThreads,
      checksumSerial' = checksumSerial,
      checksumPool' = checksumSerial,
      rejectedClosedOps' = rejectedClosedOps,
      staleEpochViolation' = staleEpochViolation,
    }
  }

  // Action 2: One background worker completes its disjoint slice on active `epoch`.
  action completeBgSlice(gotEp: int): bool = all {
    phase == "DISPATCHED",
    pendingBg > 0,
    gotEp == epoch,
    pendingBg' = pendingBg - 1,
    phase' = if (pendingBg == 1) "IDLE" else "DISPATCHED",
    workers' = workers,
    liveBgThreads' = liveBgThreads,
    epoch' = epoch,
    waveThreadSpawns' = waveThreadSpawns,
    waveScratchAllocs' = waveScratchAllocs,
    checksumSerial' = checksumSerial,
    checksumPool' = checksumPool,
    rejectedClosedOps' = rejectedClosedOps,
    staleEpochViolation' = staleEpochViolation,
  }

  // Action 3: Clean idempotent shutdown from IDLE (joins all W-1 background threads).
  action closePool: bool = all {
    phase == "IDLE" or phase == "SHUTDOWN",
    phase' = "SHUTDOWN",
    liveBgThreads' = 0,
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

  // Action 4: Fail-closed rejection when caller attempts dispatch after SHUTDOWN.
  action rejectDispatchAfterClose: bool = all {
    phase == "SHUTDOWN",
    rejectedClosedOps' = rejectedClosedOps + 1,
    phase' = "SHUTDOWN",
    workers' = workers,
    liveBgThreads' = liveBgThreads,
    epoch' = epoch,
    pendingBg' = 0,
    waveThreadSpawns' = 0,
    waveScratchAllocs' = 0,
    checksumSerial' = checksumSerial,
    checksumPool' = checksumPool,
    staleEpochViolation' = staleEpochViolation,
  }

  action step = any {
    nondet n = Set(1, 2, 4, 8, 16).oneOf()
    dispatchWave(n),
    completeBgSlice(epoch),
    closePool,
    rejectDispatchAfterClose,
  }

  // Invariants
  val invZeroWaveChurn = waveThreadSpawns == 0 and waveScratchAllocs == 0
  val invThreadAccounting =
    (phase == "SHUTDOWN" implies liveBgThreads == 0) and
    (phase != "SHUTDOWN" implies liveBgThreads == workers - 1)
  val invPendingBounded =
    0 <= pendingBg and pendingBg <= liveBgThreads and
    (phase != "DISPATCHED" implies pendingBg == 0)
  val invEpochAndBitExact =
    epoch >= 0 and not(staleEpochViolation) and checksumPool == checksumSerial

  val invAll =
    invZeroWaveChurn and
    invThreadAccounting and
    invPendingBounded and
    invEpochAndBitExact
}
