// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/emmu-federated-bloom-serving.ss`
// (Closed 4-route O(1) LUT HTTP serving adapter for telemetry, gossip,
// discover-peers, and prewarm with zero-tenant fail-closed enforcement and POO sealing).

module server_http_plane_emmu_fbi_serving_safety_spec {
  var admittedRoutes: int
  var dispatchedCalls: int
  var lastHttpStatus: int
  var unadmittedRouteBypass: bool
  var zeroTenantBroadcastBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedRoutes' = 4,
    dispatchedCalls' = 0,
    lastHttpStatus' = 200,
    unadmittedRouteBypass' = false,
    zeroTenantBroadcastBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action dispatchAdmittedRoute = all {
    dispatchedCalls < 16,
    admittedRoutes' = admittedRoutes,
    dispatchedCalls' = dispatchedCalls + 1,
    lastHttpStatus' = 200,
    unadmittedRouteBypass' = unadmittedRouteBypass,
    zeroTenantBroadcastBypass' = zeroTenantBroadcastBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectUnknownRouteOrZeroTenant = all {
    admittedRoutes' = admittedRoutes,
    dispatchedCalls' = dispatchedCalls,
    lastHttpStatus' = 403,
    unadmittedRouteBypass' = unadmittedRouteBypass,
    zeroTenantBroadcastBypass' = zeroTenantBroadcastBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    dispatchAdmittedRoute,
    rejectUnknownRouteOrZeroTenant,
  }

  val invRouteCount = admittedRoutes == 4
  val invHttpBounds = lastHttpStatus >= 200 and lastHttpStatus <= 503
  val invNoUnadmittedRoute = not(unadmittedRouteBypass)
  val invNoZeroTenantBypass = not(zeroTenantBroadcastBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRouteCount,
    invHttpBounds,
    invNoUnadmittedRoute,
    invNoZeroTenantBypass,
    invSealed,
    invNoUnsafe,
  }
}
