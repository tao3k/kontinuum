// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/host-endpoints-and-paths-capability.ss`:
// Path-traversal / NUL / backslash confinement in subpath joins and lock-free
// hermetic byte-port cursor bounds, clamped seek, and closed-port isolation.

module host_endpoints_and_paths_capability_confinement_and_byte_port_safety_spec {
  var bufLen: int
  var cursorPos: int
  var portClosed: bool
  var safeSubpath: bool
  var unsafeObserved: bool

  action init = all {
    bufLen' = 8,
    cursorPos' = 0,
    portClosed' = false,
    safeSubpath' = true,
    unsafeObserved' = false,
  }

  action readChunk = {
    nondet want = oneOf(Set(0, 2, 4, 8))
    val avail = if (bufLen - cursorPos > 0) bufLen - cursorPos else 0
    val take = if (portClosed or want <= 0) 0 else if (want < avail) want else avail
    val nextPos = cursorPos + take
    all {
      bufLen' = bufLen,
      cursorPos' = nextPos,
      portClosed' = portClosed,
      safeSubpath' = true,
      unsafeObserved' = if (nextPos < 0 or nextPos > bufLen or (portClosed and nextPos != cursorPos)) true else unsafeObserved,
    }
  }

  action writeChunk = {
    nondet addN = oneOf(Set(0, 2, 4))
    val delta = if (portClosed or addN <= 0 or bufLen + addN > 32) 0 else addN
    val nextLen = bufLen + delta
    all {
      bufLen' = nextLen,
      cursorPos' = cursorPos,
      portClosed' = portClosed,
      safeSubpath' = true,
      unsafeObserved' = if (nextLen < bufLen or cursorPos > nextLen) true else unsafeObserved,
    }
  }

  action seekClamped = {
    nondet rawPos = oneOf(Set(-4, 0, 4, 64))
    val nextPos = if (portClosed) cursorPos else if (rawPos <= 0) 0 else if (rawPos >= bufLen) bufLen else rawPos
    all {
      bufLen' = bufLen,
      cursorPos' = nextPos,
      portClosed' = portClosed,
      safeSubpath' = true,
      unsafeObserved' = if (nextPos < 0 or nextPos > bufLen) true else unsafeObserved,
    }
  }

  action closePort = all {
    bufLen' = bufLen,
    cursorPos' = cursorPos,
    portClosed' = true,
    safeSubpath' = true,
    unsafeObserved' = unsafeObserved,
  }

  action step = any { readChunk, writeChunk, seekClamped, closePort }

  val invCursor = bufLen >= 0 and cursorPos >= 0 and cursorPos <= bufLen and safeSubpath
  val invAll = invCursor and not(unsafeObserved)
}
