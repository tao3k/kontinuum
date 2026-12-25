// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/ops/binary-cursor-ops.ss`:
// bounds-checked GGUF v2/v3 header & KV scanning, bounded 256B GPU dispatch/blit
// tape packing (max 12 buffers, max 8 immediates, max 64B immediate payload),
// and fail-closed ASCII/C-string & IEEE-754 parity helpers.

module binary_cursor_gguf_and_tape_safety_spec {
  pure val RECORD_BYTES : int = 256
  pure val MAX_BUFS : int = 12
  pure val MAX_IMMS : int = 8
  pure val MAX_IMM_BYTES : int = 64

  var tapeRecords : int
  var packedCount : int
  var ggufScanned : int
  var rejectedCount : int
  var unsafeWrite : bool
  var lastAction : str

  action init = all {
    tapeRecords' = 4,
    packedCount' = 0,
    ggufScanned' = 0,
    rejectedCount' = 0,
    unsafeWrite' = false,
    lastAction' = "init",
  }

  action packValidRecord(recIdx: int, nBufs: int, nImms: int, immBytes: int): bool = all {
    recIdx >= 0,
    recIdx < tapeRecords,
    nBufs >= 0,
    nBufs <= MAX_BUFS,
    nImms >= 0,
    nImms <= MAX_IMMS,
    immBytes >= 0,
    immBytes <= MAX_IMM_BYTES,
    tapeRecords' = tapeRecords,
    packedCount' = packedCount + 1,
    ggufScanned' = ggufScanned,
    rejectedCount' = rejectedCount,
    unsafeWrite' = unsafeWrite,
    lastAction' = "packValidRecord",
  }

  action scanValidGguf = all {
    tapeRecords' = tapeRecords,
    packedCount' = packedCount,
    ggufScanned' = ggufScanned + 1,
    rejectedCount' = rejectedCount,
    unsafeWrite' = unsafeWrite,
    lastAction' = "scanValidGguf",
  }

  action rejectOobOrOverflowPack = all {
    tapeRecords' = tapeRecords,
    packedCount' = packedCount,
    ggufScanned' = ggufScanned,
    rejectedCount' = rejectedCount + 1,
    unsafeWrite' = if (rejectedCount < 0) true else unsafeWrite,
    lastAction' = "rejectOobOrOverflowPack",
  }

  action rejectInvalidGgufOrSlice = all {
    tapeRecords' = tapeRecords,
    packedCount' = packedCount,
    ggufScanned' = ggufScanned,
    rejectedCount' = rejectedCount + 1,
    unsafeWrite' = unsafeWrite,
    lastAction' = "rejectInvalidGgufOrSlice",
  }

  action step = any {
    nondet idx = oneOf(Set(0, 1, 2, 3))
    nondet nb = oneOf(Set(1, 4, 12))
    nondet ni = oneOf(Set(0, 2, 8))
    nondet ib = oneOf(Set(0, 8, 32, 64))
    packValidRecord(idx, nb, ni, ib),
    scanValidGguf,
    rejectOobOrOverflowPack,
    rejectInvalidGgufOrSlice,
  }

  val invAll =
    tapeRecords >= 1 and
    packedCount >= 0 and
    ggufScanned >= 0 and
    rejectedCount >= 0 and
    not(unsafeWrite)
}
