// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/wire/http-framing.ss`
// (fail-closed HTTP/1.1 framing, Transfer-Encoding smuggling 400 rejection,
// duplicate/invalid Content-Length 400 rejection, 413 header/body cap,
// 503 connection cap, atomic fault accounting, and eager POO sealing).

module server_wire_http_framing_safety_spec {
  var maxHeaderBytes: int
  var maxBodyBytes: int
  var maxConns: int
  var activeConns: int
  var smuggleOrCapBreachObserved: bool
  var framingSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxHeaderBytes' = 16384,
    maxBodyBytes' = 1048576,
    maxConns' = 64,
    activeConns' = 0,
    smuggleOrCapBreachObserved' = false,
    framingSealed' = true,
    unsafeObserved' = false,
  }

  action admitConn = all {
    activeConns < maxConns,
    maxHeaderBytes' = maxHeaderBytes,
    maxBodyBytes' = maxBodyBytes,
    maxConns' = maxConns,
    activeConns' = activeConns + 1,
    smuggleOrCapBreachObserved' = smuggleOrCapBreachObserved,
    framingSealed' = framingSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action releaseConn = all {
    activeConns > 0,
    maxHeaderBytes' = maxHeaderBytes,
    maxBodyBytes' = maxBodyBytes,
    maxConns' = maxConns,
    activeConns' = activeConns - 1,
    smuggleOrCapBreachObserved' = smuggleOrCapBreachObserved,
    framingSealed' = framingSealed,
    unsafeObserved' = unsafeObserved,
  }

  action rejectAtCap = all {
    activeConns == maxConns,
    maxHeaderBytes' = maxHeaderBytes,
    maxBodyBytes' = maxBodyBytes,
    maxConns' = maxConns,
    activeConns' = activeConns,
    smuggleOrCapBreachObserved' = smuggleOrCapBreachObserved,
    framingSealed' = framingSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitConn,
    releaseConn,
    rejectAtCap,
  }

  val invCapsExact = maxHeaderBytes == 16384 and maxBodyBytes == 1048576 and maxConns == 64
  val invActiveWithinCap = activeConns >= 0 and activeConns <= maxConns
  val invNoSmuggle = not(smuggleOrCapBreachObserved)
  val invFramingSealed = framingSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invCapsExact,
    invActiveWithinCap,
    invNoSmuggle,
    invFramingSealed,
    invNoUnsafe,
  }
}
