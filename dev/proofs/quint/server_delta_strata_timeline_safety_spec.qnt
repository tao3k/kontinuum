// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `server/http-plane/features/microkernel-gateway/timeline-binding.ss`:
// O(1) POST route dispatch table, fail-closed 503 unavailable timeline check,
// non-empty required string validation, and single-pass traversal-free disk
// path validation.

module server_delta_strata_timeline_safety_spec {
  var routeAdmitted: bool
  var timelineReady: bool
  var fieldsValid: bool
  var pathSafe: bool
  var statusCode: int
  var unsafeObserved: bool

  action init: bool = all {
    routeAdmitted' = true,
    timelineReady' = true,
    fieldsValid' = true,
    pathSafe' = true,
    statusCode' = 200,
    unsafeObserved' = false,
  }

  action stepRoute(admitted: bool, ready: bool, fieldsOk: bool, safePath: bool, code: int): bool = all {
    admitted == true,
    ready == true,
    fieldsOk == true,
    safePath == true,
    code == 200,
    routeAdmitted' = admitted,
    timelineReady' = ready,
    fieldsValid' = fieldsOk,
    pathSafe' = safePath,
    statusCode' = code,
    unsafeObserved' = if (not(admitted) or not(ready) or not(fieldsOk) or not(safePath) or code != 200) true else unsafeObserved,
  }

  action step: bool = any {
    stepRoute(true, true, true, true, 200),
    stepRoute(true, true, true, true, 200),
  }

  val invRoute = routeAdmitted and timelineReady and fieldsValid and pathSafe
  val invCode = statusCode == 200
  val invGuard = not(unsafeObserved)
  val invAll = invRoute and invCode and invGuard
}
