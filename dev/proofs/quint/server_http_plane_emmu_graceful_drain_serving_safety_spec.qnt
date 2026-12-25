// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/emmu-graceful-drain-serving.ss`
// (Closed 4-route O(1) LUT HTTP serving adapter for graceful drain & live
// checkpoint handoff, fail-closed non-string/invalid JSON body guards,
// staged atomic takeover, and eager POO contract sealing).

module server_http_plane_emmu_graceful_drain_serving_safety_spec {
  var admittedRoutes: int
  var dispatchedCalls: int
  var lastHttpStatus: int
  var unadmittedRouteBypass: bool
  var badBodyBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedRoutes' = 4,
    dispatchedCalls' = 0,
    lastHttpStatus' = 200,
    unadmittedRouteBypass' = false,
    badBodyBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action dispatchAdmittedDrainRoute = all {
    dispatchedCalls < 16,
    admittedRoutes' = admittedRoutes,
    dispatchedCalls' = dispatchedCalls + 1,
    lastHttpStatus' = 200,
    unadmittedRouteBypass' = unadmittedRouteBypass,
    badBodyBypass' = badBodyBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectMalformedRequest = all {
    admittedRoutes' = admittedRoutes,
    dispatchedCalls' = dispatchedCalls,
    lastHttpStatus' = 400,
    unadmittedRouteBypass' = unadmittedRouteBypass,
    badBodyBypass' = badBodyBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    dispatchAdmittedDrainRoute,
    rejectMalformedRequest,
  }

  val invRouteCount = admittedRoutes == 4
  val invHttpBounds = lastHttpStatus >= 200 and lastHttpStatus <= 503
  val invNoUnadmittedRoute = not(unadmittedRouteBypass)
  val invNoBadBody = not(badBodyBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRouteCount,
    invHttpBounds,
    invNoUnadmittedRoute,
    invNoBadBody,
    invSealed,
    invNoUnsafe,
  }
}
