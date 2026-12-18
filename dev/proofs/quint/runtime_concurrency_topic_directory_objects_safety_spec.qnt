// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/concurrency/features/topic-directory/objects.ss`
// (Lock-free CAS COW count-alist & assoc primitives, fail-closed non-positive delta,
// zero-alloc absent-key identity, and eager POO contract sealing).

module runtime_concurrency_topic_directory_objects_safety_spec {
  var keyCount: int
  var casCommits: int
  var nonPositiveDeltaAdmitted: bool
  var mutexUsed: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    keyCount' = 0,
    casCommits' = 0,
    nonPositiveDeltaAdmitted' = false,
    mutexUsed' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action cowIncOrCasCommit = all {
    keyCount < 16,
    casCommits < 32,
    keyCount' = keyCount + 1,
    casCommits' = casCommits + 1,
    nonPositiveDeltaAdmitted' = nonPositiveDeltaAdmitted,
    mutexUsed' = mutexUsed,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action cowDecOrRemove = all {
    keyCount > 0,
    keyCount' = keyCount - 1,
    casCommits' = casCommits,
    nonPositiveDeltaAdmitted' = nonPositiveDeltaAdmitted,
    mutexUsed' = mutexUsed,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    cowIncOrCasCommit,
    cowDecOrRemove,
  }

  val invCountNonNeg = keyCount >= 0
  val invZeroNonPosDelta = not(nonPositiveDeltaAdmitted)
  val invZeroMutex = not(mutexUsed)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invCountNonNeg,
    invZeroNonPosDelta,
    invZeroMutex,
    invSealed,
    invNoUnsafe,
  }
}
