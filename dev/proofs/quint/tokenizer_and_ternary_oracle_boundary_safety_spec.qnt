// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/oracles/tokenizer-and-ternary-oracles.ss`.

module tokenizer_and_ternary_oracle_boundary_safety_spec {
  var bpeByte : int       // 0..255
  var tritIdx : int       // 0..127
  var ssmSlabBytes : int  // >= 0, 64B aligned
  var cudaFlags : int     // >= 0
  var q2tAllowed : bool
  var unsafeObserved : bool

  val invAll : bool =
    and {
      bpeByte >= 0,
      bpeByte <= 255,
      tritIdx >= 0,
      tritIdx < 128,
      ssmSlabBytes >= 0,
      ssmSlabBytes % 64 == 0,
      cudaFlags >= 0,
      (not(q2tAllowed) or cudaFlags >= 1048576),
      not(unsafeObserved),
    }

  action init = all {
    bpeByte' = 65,
    tritIdx' = 0,
    ssmSlabBytes' = 0,
    cudaFlags' = 0,
    q2tAllowed' = false,
    unsafeObserved' = false,
  }

  action checkTokenizerAndTritStep(b: int, idx: int): bool = all {
    b >= 0,
    b <= 255,
    idx >= 0,
    idx < 128,
    bpeByte' = b,
    tritIdx' = idx,
    ssmSlabBytes' = ssmSlabBytes,
    cudaFlags' = cudaFlags,
    q2tAllowed' = q2tAllowed,
    unsafeObserved' = if (cudaFlags < 0) true else unsafeObserved,
  }

  action checkSlabAndCudaStep(slabB: int, flags: int, allow: bool): bool = all {
    slabB >= 0,
    slabB % 64 == 0,
    flags >= 0,
    (not(allow) or flags >= 1048576),
    ssmSlabBytes' = slabB,
    cudaFlags' = flags,
    q2tAllowed' = allow,
    bpeByte' = bpeByte,
    tritIdx' = tritIdx,
    unsafeObserved' = false,
  }

  action step = any {
    nondet b = oneOf(Set(0, 32, 65, 255))
    nondet idx = oneOf(Set(0, 79, 80, 120, 127))
    checkTokenizerAndTritStep(b, idx),
    nondet slabB = oneOf(Set(0, 64, 4096))
    nondet flags = oneOf(Set(0, 1048576, 3145728))
    nondet allow = oneOf(Set(false, true))
    checkSlabAndCudaStep(slabB, flags, allow and flags >= 1048576),
  }
}
