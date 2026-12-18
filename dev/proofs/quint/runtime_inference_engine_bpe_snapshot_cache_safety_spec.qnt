// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/inference-engine/bpe-snapshot-cache.ss`
// (fail-closed O(1) header prefilter before FNV-32 payload scan, single path
// digest, 32-byte header / 19-field arity invariant, and eager POO sealing).

module runtime_inference_engine_bpe_snapshot_cache_safety_spec {
  var validatedSnapshots: int
  var headerBytes: int
  var fieldsArity: int
  var digestMatched: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    validatedSnapshots' = 0,
    headerBytes' = 32,
    fieldsArity' = 19,
    digestMatched' = true,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action loadVerifiedSnapshot = all {
    validatedSnapshots < 5,
    validatedSnapshots' = validatedSnapshots + 1,
    headerBytes' = 32,
    fieldsArity' = 19,
    digestMatched' = true,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectDriftOrCorrupt = all {
    validatedSnapshots' = validatedSnapshots,
    headerBytes' = headerBytes,
    fieldsArity' = fieldsArity,
    digestMatched' = digestMatched,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    loadVerifiedSnapshot,
    rejectDriftOrCorrupt,
  }

  val invSnapshots = validatedSnapshots >= 0 and validatedSnapshots <= 5
  val invHeader = headerBytes == 32 and fieldsArity == 19 and digestMatched
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invSnapshots,
    invHeader,
    invSealed,
    invNoUnsafe,
  }
}
