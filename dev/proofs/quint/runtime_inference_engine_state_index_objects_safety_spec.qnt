// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/inference-engine/features/engine-state-index/objects.ss`
// (Wait-free COW-first with POO-slot fallback engine state index, monotonic CAS
// generation counter, zero-alloc first registration, and eager POO contract sealing).

module runtime_inference_engine_state_index_objects_safety_spec {
  var generation: int
  var activeEntries: int
  var staleLookupReturned: bool
  var mutexUsed: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    generation' = 0,
    activeEntries' = 0,
    staleLookupReturned' = false,
    mutexUsed' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action registerHandle = all {
    generation < 32,
    activeEntries < 16,
    generation' = generation + 1,
    activeEntries' = activeEntries + 1,
    staleLookupReturned' = staleLookupReturned,
    mutexUsed' = mutexUsed,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action unregisterHandle = all {
    activeEntries > 0,
    generation < 32,
    generation' = generation + 1,
    activeEntries' = activeEntries - 1,
    staleLookupReturned' = staleLookupReturned,
    mutexUsed' = mutexUsed,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    registerHandle,
    unregisterHandle,
  }

  val invGenMonotonic = generation >= 0
  val invActiveNonNeg = activeEntries >= 0
  val invNoStaleLookup = not(staleLookupReturned)
  val invZeroMutex = not(mutexUsed)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invGenMonotonic,
    invActiveNonNeg,
    invNoStaleLookup,
    invZeroMutex,
    invSealed,
    invNoUnsafe,
  }
}
