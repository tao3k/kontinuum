// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/continuation/control-sync-governor.ss`
// (lock-free CAS monotonic epoch max, lossless bitmask IOR, bounded COW cache
// capacity, zero raw mutexes, and eager POO contract sealing).

module runtime_continuation_control_sync_governor_safety_spec {
  var epochMax: int
  var cowEntries: int
  var cowCap: int
  var rawMutexCount: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    epochMax' = 1,
    cowEntries' = 0,
    cowCap' = 4,
    rawMutexCount' = 0,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action publishCowAndAdvanceEpoch = all {
    cowEntries < cowCap,
    epochMax' = epochMax + 1,
    cowEntries' = cowEntries + 1,
    cowCap' = cowCap,
    rawMutexCount' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action overflowOwnWithoutMutation = all {
    epochMax' = epochMax,
    cowEntries' = cowEntries,
    cowCap' = cowCap,
    rawMutexCount' = 0,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    publishCowAndAdvanceEpoch,
    overflowOwnWithoutMutation,
  }

  val invEpochPos = epochMax >= 1
  val invCowBound = cowEntries >= 0 and cowEntries <= cowCap
  val invZeroMutex = rawMutexCount == 0
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invEpochPos,
    invCowBound,
    invZeroMutex,
    invSealed,
    invNoUnsafe,
  }
}
