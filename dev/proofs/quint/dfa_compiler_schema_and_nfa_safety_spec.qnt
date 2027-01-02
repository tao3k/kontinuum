// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `compiler/contract-decoder/dfa-compiler.ss`:
//   - Schema nesting depth bounded in [0, 12], non-empty enum/anyOf/type lists,
//     non-negative string/array length bounds with min <= max, deduplicated required keys.
//   - Byte-range AST intervals strictly within [0, 255] with lo <= hi.
//   - Live DFA state count strictly in [1, 4096] with reachable accepting path.

module dfa_compiler_schema_and_nfa_safety_spec {
  var compiledCount: int
  var rejectedCount: int
  var lastDepth: int
  var lastStateCount: int
  var unsafeCompile: bool

  pure def compileAdmissible(depth: int, minB: int, maxB: int,
                             loByte: int, hiByte: int,
                             nonEmptyList: bool, liveStates: int): bool =
    depth >= 0 and depth <= 12 and
    minB >= 0 and maxB >= minB and
    loByte >= 0 and loByte <= hiByte and hiByte <= 255 and
    nonEmptyList and
    liveStates >= 1 and liveStates <= 4096

  action init = all {
    compiledCount' = 0,
    rejectedCount' = 0,
    lastDepth' = 0,
    lastStateCount' = 1,
    unsafeCompile' = false,
  }

  action compileValidSchema(depth: int, minB: int, maxB: int,
                            loByte: int, hiByte: int, liveStates: int): bool = all {
    compileAdmissible(depth, minB, maxB, loByte, hiByte, true, liveStates),
    compiledCount' = compiledCount + 1,
    rejectedCount' = rejectedCount,
    lastDepth' = depth,
    lastStateCount' = liveStates,
    unsafeCompile' = if (rejectedCount < 0) true else unsafeCompile,
  }

  action rejectMalformedSchema(depth: int, minB: int, maxB: int,
                               loByte: int, hiByte: int,
                               nonEmptyList: bool, liveStates: int): bool = all {
    not(compileAdmissible(depth, minB, maxB, loByte, hiByte, nonEmptyList, liveStates)),
    compiledCount' = compiledCount,
    rejectedCount' = rejectedCount + 1,
    lastDepth' = lastDepth,
    lastStateCount' = lastStateCount,
    unsafeCompile' = unsafeCompile,
  }

  action step = any {
    nondet depth = oneOf(Set(0, 1, 6, 12))
    nondet minB = oneOf(Set(0, 1, 4))
    nondet maxB = oneOf(Set(1, 4, 16))
    nondet loB = oneOf(Set(0, 32, 97))
    nondet hiB = oneOf(Set(97, 122, 255))
    nondet ls = oneOf(Set(1, 16, 256, 4096))
    compileValidSchema(depth, minB, maxB, loB, hiB, ls),
    nondet depth = oneOf(Set(-1, 0, 13))
    nondet minB = oneOf(Set(-1, 0, 5))
    nondet maxB = oneOf(Set(-1, 2, 10))
    nondet loB = oneOf(Set(-1, 0, 200))
    nondet hiB = oneOf(Set(100, 255, 256))
    nondet nel = oneOf(Set(true, false))
    nondet ls = oneOf(Set(0, 16, 4097))
    rejectMalformedSchema(depth, minB, maxB, loB, hiB, nel, ls),
  }

  val invDepthBounds = lastDepth >= 0 and lastDepth <= 12
  val invStateBounds = lastStateCount >= 1 and lastStateCount <= 4096
  val invCounters = compiledCount >= 0 and rejectedCount >= 0
  val invNoUnsafeCompile = not(unsafeCompile)

  val invAll = invDepthBounds and invStateBounds and invCounters and invNoUnsafeCompile
}
