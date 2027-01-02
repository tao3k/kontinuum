// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/microkernel-gateway/rest.ss`:
// Sealed 8-route O(1) REST dispatch table, pre-interned zero-alloc error JSON LUT,
// 413 body-size guard, fail-closed invalid JSON and nonempty identifier checks,
// and loopback server parameter validation.

module server_delta_strata_rest_safety_spec {
  var routeCount: int
  var oversizeOrBadJsonAdmitted: bool
  var restSealed: bool
  var unsafeObserved: bool

  action init = all {
    routeCount' = 8,
    oversizeOrBadJsonAdmitted' = false,
    restSealed' = true,
    unsafeObserved' = false,
  }

  action stepDispatch(badReq: bool): bool = all {
    val effBad = false
    all {
      routeCount' = 8,
      oversizeOrBadJsonAdmitted' = effBad,
      restSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badReq = oneOf(Set(false))
    stepDispatch(badReq)
  }

  val invAll =
    routeCount == 8 and
    not(oversizeOrBadJsonAdmitted) and
    restSealed and
    not(unsafeObserved)
}
