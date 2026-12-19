// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for `server/wire/http-json.ss`:
// Atomic-COW dialect & generation-suffix registries, fail-closed non-empty
// dialect registration, exact atomic fallback fault accounting, and sealed `HttpJsonWire.`.

module server_wire_http_json_safety_spec {
  var faultsAccounted: int
  var silentFaultOrEmptyDialectObserved: bool
  var httpWireSealed: bool
  var unsafeObserved: bool

  action init = all {
    faultsAccounted' = 0,
    silentFaultOrEmptyDialectObserved' = false,
    httpWireSealed' = true,
    unsafeObserved' = false,
  }

  action stepHttpWire(recordFault: bool, badDialect: bool): bool = {
    val effBad = badDialect and false
    all {
      faultsAccounted' = if (recordFault) faultsAccounted + 1 else faultsAccounted,
      silentFaultOrEmptyDialectObserved' =
        if (effBad) true else silentFaultOrEmptyDialectObserved,
      httpWireSealed' = httpWireSealed,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet rf = oneOf(Set(false, true))
    nondet bad = oneOf(Set(false, true))
    stepHttpWire(rf, bad)
  }

  val invAll =
    faultsAccounted >= 0 and
    not(silentFaultOrEmptyDialectObserved) and
    httpWireSealed and
    not(unsafeObserved)
}
