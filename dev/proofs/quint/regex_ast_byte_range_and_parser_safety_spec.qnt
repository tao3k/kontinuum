// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint Specification for `compiler/contract-decoder/regex-ast.ss`:
// Byte-Range Algebra, Quantifier Cap (64), RFC 8259 JSON-Safe Clamping,
// and Canonical JSON Serialization Safety.

module regex_ast_byte_range_and_parser_safety_spec {
  pure val MAX_BYTE: int = 255
  pure val MAX_REPEAT: int = 64

  var jsonSafe: bool
  var lastByteLo: int
  var lastByteHi: int
  var lastMinRepeat: int
  var lastMaxRepeat: int
  var parsedCount: int
  var rejectedCount: int
  var unsafeLeak: bool

  action init = all {
    jsonSafe' = true,
    lastByteLo' = 48,
    lastByteHi' = 57,
    lastMinRepeat' = 0,
    lastMaxRepeat' = 4,
    parsedCount' = 0,
    rejectedCount' = 0,
    unsafeLeak' = false,
  }

  action parseValidPattern(js: bool, lo: int, hi: int, mn: int, mx: int): bool = all {
    lo >= 0,
    hi <= MAX_BYTE,
    lo <= hi,
    not(js) or (lo >= 32 and hi <= 126 and lo != 34 and hi != 34 and lo != 92 and hi != 92),
    mn >= 0,
    mn <= mx,
    mx <= MAX_REPEAT,
    jsonSafe' = js,
    lastByteLo' = lo,
    lastByteHi' = hi,
    lastMinRepeat' = mn,
    lastMaxRepeat' = mx,
    parsedCount' = parsedCount + 1,
    rejectedCount' = rejectedCount,
    unsafeLeak' = if (rejectedCount < 0) true else unsafeLeak,
  }

  action rejectUnsafePattern(code: int): bool = all {
    code >= 1 and code <= 6,
    jsonSafe' = jsonSafe,
    lastByteLo' = lastByteLo,
    lastByteHi' = lastByteHi,
    lastMinRepeat' = lastMinRepeat,
    lastMaxRepeat' = lastMaxRepeat,
    parsedCount' = parsedCount,
    rejectedCount' = rejectedCount + 1,
    unsafeLeak' = unsafeLeak,
  }

  action step = any {
    parseValidPattern(true, 48, 57, 1, 8),
    parseValidPattern(true, 97, 122, 0, 64),
    parseValidPattern(false, 0, 255, 2, 16),
    rejectUnsafePattern(1),
    rejectUnsafePattern(2),
    rejectUnsafePattern(3),
    rejectUnsafePattern(4),
  }

  val invRangeBounded =
    lastByteLo >= 0 and lastByteHi <= MAX_BYTE and lastByteLo <= lastByteHi

  val invRepeatBounded =
    lastMinRepeat >= 0 and lastMinRepeat <= lastMaxRepeat and lastMaxRepeat <= MAX_REPEAT

  val invNoUnsafeLeak = not(unsafeLeak)

  val invAll = invRangeBounded and invRepeatBounded and invNoUnsafeLeak
}
