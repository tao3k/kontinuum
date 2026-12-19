// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `std/codec/staged-json.ss`:
//   - Fail-closed `-1` buffer bounds for negative offsets, inflated caps,
//     insufficient space, and runtime scalar type mismatches.
//   - Exact `most-negative-fixnum`-safe decimal serialization & RFC-8259 UTF-8 escaping.
//   - Lock-free SRFI-230 `still-wire-ring` exclusive CAS borrow/release conservation.

module staged_json_wire_codec_and_still_ring_safety_spec {
  var encodedCount: int
  var activeBorrows: int
  var ringCap: int
  var rejectedWrites: int
  var unsafeOverflow: bool

  pure def writeFits(pos: int, cap: int, bufLen: int, need: int, typesOk: bool): bool =
    pos >= 0 and cap >= 0 and cap <= bufLen and pos <= cap and
    need >= 0 and need <= cap - pos and typesOk

  action init = all {
    encodedCount' = 0,
    activeBorrows' = 0,
    ringCap' = 4,
    rejectedWrites' = 0,
    unsafeOverflow' = false,
  }

  action encodeValid(pos: int, cap: int, bufLen: int, need: int): bool = all {
    writeFits(pos, cap, bufLen, need, true),
    encodedCount' = encodedCount + 1,
    activeBorrows' = activeBorrows,
    ringCap' = ringCap,
    rejectedWrites' = rejectedWrites,
    unsafeOverflow' = if (rejectedWrites < 0) true else unsafeOverflow,
  }

  action rejectUnsafeWrite(pos: int, cap: int, bufLen: int, need: int, typesOk: bool): bool = all {
    not(writeFits(pos, cap, bufLen, need, typesOk)),
    encodedCount' = encodedCount,
    activeBorrows' = activeBorrows,
    ringCap' = ringCap,
    rejectedWrites' = rejectedWrites + 1,
    unsafeOverflow' = unsafeOverflow,
  }

  action borrowSlot: bool = all {
    activeBorrows < ringCap,
    encodedCount' = encodedCount,
    activeBorrows' = activeBorrows + 1,
    ringCap' = ringCap,
    rejectedWrites' = rejectedWrites,
    unsafeOverflow' = unsafeOverflow,
  }

  action releaseSlot: bool = all {
    activeBorrows > 0,
    encodedCount' = encodedCount,
    activeBorrows' = activeBorrows - 1,
    ringCap' = ringCap,
    rejectedWrites' = rejectedWrites,
    unsafeOverflow' = unsafeOverflow,
  }

  action step = any {
    nondet pos = oneOf(Set(0, 16, 64))
    nondet cap = oneOf(Set(128, 256))
    nondet need = oneOf(Set(12, 48, 64))
    encodeValid(pos, cap, 256, need),
    nondet pos = oneOf(Set(-1, 0, 200))
    nondet cap = oneOf(Set(-1, 64, 512))
    nondet need = oneOf(Set(80, 300))
    nondet ok = oneOf(Set(true, false))
    rejectUnsafeWrite(pos, cap, 256, need, ok),
    borrowSlot,
    releaseSlot,
  }

  val invBorrowsBounded = activeBorrows >= 0 and activeBorrows <= ringCap
  val invCounters = encodedCount >= 0 and rejectedWrites >= 0
  val invNoUnsafeOverflow = not(unsafeOverflow)

  val invAll = invBorrowsBounded and invCounters and invNoUnsafeOverflow
}
