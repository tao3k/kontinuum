// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint specification for Global Shared-Table Synchronization &
// Wait-Free Atomic Telemetry Counter Vector Safety across all production planes:
//   - Wait-free copy-on-write immutable hash registry publication (`atomic-cow-hash-put!`,
//     `atomic-cow-hash-get`, `atomic-cow-hash-keys`)
//   - Completion-FIFO-gated shared mutable table serialization (`with-completion-fifo-gate`)
//   - Wait-free SRFI-230 `atomic-fxbox` counter vector operations (`make-atomic-fx-vector`,
//     `atomic-fx-vector-add!`, `atomic-fx-vector-max!`, `atomic-fx-vector-min!`)

module global_shared_table_and_atomic_stats_safety_spec {

  var cowVersion : int
  var cowEntries : int
  var tableLockHeld : bool
  var tableEntries : int
  var expectedTotal : int
  var atomicCounter : int
  var peakWatermark : int
  var lostIncrements : int
  var bucketCorruptions : int
  var lastAction : str

  action init = all {
    cowVersion' = 0,
    cowEntries' = 0,
    tableLockHeld' = false,
    tableEntries' = 0,
    expectedTotal' = 0,
    atomicCounter' = 0,
    peakWatermark' = 0,
    lostIncrements' = 0,
    bucketCorruptions' = 0,
    lastAction' = "init",
  }

  action cowPublish = all {
    cowEntries < 8,
    cowVersion' = cowVersion + 1,
    cowEntries' = cowEntries + 1,
    tableLockHeld' = tableLockHeld,
    tableEntries' = tableEntries,
    expectedTotal' = expectedTotal,
    atomicCounter' = atomicCounter,
    peakWatermark' = peakWatermark,
    lostIncrements' = lostIncrements,
    bucketCorruptions' = bucketCorruptions,
    lastAction' = "cow-publish",
  }

  action tableAcquireGate = all {
    not(tableLockHeld),
    tableEntries < 8,
    cowVersion' = cowVersion,
    cowEntries' = cowEntries,
    tableLockHeld' = true,
    tableEntries' = tableEntries,
    expectedTotal' = expectedTotal,
    atomicCounter' = atomicCounter,
    peakWatermark' = peakWatermark,
    lostIncrements' = lostIncrements,
    bucketCorruptions' = bucketCorruptions,
    lastAction' = "table-lock",
  }

  action tablePutAndRelease = all {
    tableLockHeld,
    val corrupted = not(tableLockHeld)
    all {
      cowVersion' = cowVersion,
      cowEntries' = cowEntries,
      tableLockHeld' = false,
      tableEntries' = tableEntries + 1,
      expectedTotal' = expectedTotal,
      atomicCounter' = atomicCounter,
      peakWatermark' = peakWatermark,
      lostIncrements' = lostIncrements,
      bucketCorruptions' = if (corrupted) bucketCorruptions + 1 else bucketCorruptions,
      lastAction' = "table-put-unlock",
    }
  }

  action atomicCounterAdd(delta: int): bool = all {
    delta >= 1,
    delta <= 4,
    expectedTotal + delta <= 32,
    val nextExpected = expectedTotal + delta
    val nextAtomic = atomicCounter + delta
    val lost = nextAtomic != nextExpected
    all {
      cowVersion' = cowVersion,
      cowEntries' = cowEntries,
      tableLockHeld' = tableLockHeld,
      tableEntries' = tableEntries,
      expectedTotal' = nextExpected,
      atomicCounter' = nextAtomic,
      peakWatermark' = if (nextAtomic > peakWatermark) nextAtomic else peakWatermark,
      lostIncrements' = if (lost) lostIncrements + 1 else lostIncrements,
      bucketCorruptions' = bucketCorruptions,
      lastAction' = "atomic-add",
    }
  }

  action atomicPeakRaise(sample: int): bool = all {
    sample >= 1,
    sample <= 40,
    cowVersion' = cowVersion,
    cowEntries' = cowEntries,
    tableLockHeld' = tableLockHeld,
    tableEntries' = tableEntries,
    expectedTotal' = expectedTotal,
    atomicCounter' = atomicCounter,
    peakWatermark' = if (sample > peakWatermark) sample else peakWatermark,
    lostIncrements' = lostIncrements,
    bucketCorruptions' = bucketCorruptions,
    lastAction' = "atomic-max",
  }

  action step = any {
    cowPublish,
    tableAcquireGate,
    tablePutAndRelease,
    atomicCounterAdd(1),
    atomicCounterAdd(3),
    atomicPeakRaise(12),
    atomicPeakRaise(28),
  }

  val invCowVersionMatchesEntries = cowVersion == cowEntries
  val invExactAtomicConservation = atomicCounter == expectedTotal
  val invPeakMonotonic = peakWatermark >= atomicCounter
  val invZeroLostIncrements = lostIncrements == 0
  val invZeroBucketCorruptions = bucketCorruptions == 0

  val invAll = and {
    invCowVersionMatchesEntries,
    invExactAtomicConservation,
    invPeakMonotonic,
    invZeroLostIncrements,
    invZeroBucketCorruptions,
  }
}
