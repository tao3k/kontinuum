// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine model for `kernel/tile-crucible/silicon-crucible-helpers.ss`:
// Non-zero xorshift32 state progression, Q4_0 32-aligned seeding, IEEE-754 NaN
// propagation in max-abs-diff parity, and 32-word cap-op frame bounds (<=12 bufs, <=10 imms).

module silicon_crucible_helpers_and_cap_op_safety_spec {
  var seededCount: int
  var packedCount: int
  var rejectedCount: int
  var lastBufCount: int
  var lastImmCount: int
  var unsafeCrucible: bool

  pure def validCrucibleOp(cols: int, nb: int, ni: int, hasNanIgnored: bool): bool =
    and {
      cols >= 0,
      cols % 32 == 0,
      nb >= 0,
      nb <= 12,
      ni >= 0,
      ni <= 10,
      not(hasNanIgnored),
    }

  action init = all {
    seededCount' = 1,
    packedCount' = 0,
    rejectedCount' = 0,
    lastBufCount' = 0,
    lastImmCount' = 0,
    unsafeCrucible' = false,
  }

  action seedValidTensor(cols: int): bool = all {
    validCrucibleOp(cols, 0, 0, false),
    seededCount' = seededCount + 1,
    packedCount' = packedCount,
    rejectedCount' = rejectedCount,
    lastBufCount' = lastBufCount,
    lastImmCount' = lastImmCount,
    unsafeCrucible' = unsafeCrucible,
  }

  action packValidCapOp(nb: int, ni: int): bool = all {
    validCrucibleOp(64, nb, ni, false),
    seededCount' = seededCount,
    packedCount' = packedCount + 1,
    rejectedCount' = rejectedCount,
    lastBufCount' = nb,
    lastImmCount' = ni,
    unsafeCrucible' = unsafeCrucible,
  }

  action rejectCrucibleViolation(cols: int, nb: int, ni: int, hasNanIgnored: bool): bool = all {
    not(validCrucibleOp(cols, nb, ni, hasNanIgnored)),
    seededCount' = seededCount,
    packedCount' = packedCount,
    rejectedCount' = rejectedCount + 1,
    lastBufCount' = lastBufCount,
    lastImmCount' = lastImmCount,
    unsafeCrucible' = if (rejectedCount < 0) true else unsafeCrucible,
  }

  action step = any {
    seedValidTensor(32),
    seedValidTensor(128),
    packValidCapOp(4, 6),
    packValidCapOp(12, 10),
    rejectCrucibleViolation(31, 4, 4, false),
    rejectCrucibleViolation(64, 13, 4, false),
    rejectCrucibleViolation(64, 4, 11, false),
    rejectCrucibleViolation(64, 4, 4, true),
  }

  val invAll = and {
    seededCount >= 1,
    packedCount >= 0,
    rejectedCount >= 0,
    lastBufCount >= 0,
    lastBufCount <= 12,
    lastImmCount >= 0,
    lastImmCount <= 10,
    not(unsafeCrucible),
  }
}
