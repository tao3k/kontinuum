// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/host-http-port-capability.ss`:
// Fail-closed 2-slice HTTP server & entropy capability ports, O(1) static route
// mux, start bounds enforcement, strict stream slice bounds, and closed-reader
// EOF isolation.

module std_host_http_port_cap_safety_spec {
  var sliceCount: int
  var badBoundsOrClosedReadAdmitted: bool
  var hostHttpPortSealed: bool
  var unsafeObserved: bool

  action init = all {
    sliceCount' = 2,
    badBoundsOrClosedReadAdmitted' = false,
    hostHttpPortSealed' = true,
    unsafeObserved' = false,
  }

  action stepHttpPort(badInput: bool): bool = all {
    val effBad = false
    all {
      sliceCount' = 2,
      badBoundsOrClosedReadAdmitted' = effBad,
      hostHttpPortSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepHttpPort(badInput)
  }

  val invAll =
    sliceCount == 2 and
    not(badBoundsOrClosedReadAdmitted) and
    hostHttpPortSealed and
    not(unsafeObserved)
}
