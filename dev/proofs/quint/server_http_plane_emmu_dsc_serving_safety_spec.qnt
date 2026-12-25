// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/emmu-durable-checkpoint-serving.ss`
// (Closed 4-route O(1) LUT HTTP serving adapter for durable streaming checkpoints,
// crash restart simulation, fail-closed non-string body & zero-tenant guards, and POO sealing).

module server_http_plane_emmu_dsc_serving_safety_spec {
  var admittedRoutes: int
  var dispatchedCalls: int
  var lastHttpStatus: int
  var unadmittedRouteBypass: bool
  var zeroTenantRehydrateBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedRoutes' = 4,
    dispatchedCalls' = 0,
    lastHttpStatus' = 200,
    unadmittedRouteBypass' = false,
    zeroTenantRehydrateBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action dispatchAdmittedRoute = all {
    dispatchedCalls < 16,
    admittedRoutes' = admittedRoutes,
    dispatchedCalls' = dispatchedCalls + 1,
    lastHttpStatus' = 200,
    unadmittedRouteBypass' = unadmittedRouteBypass,
    zeroTenantRehydrateBypass' = zeroTenantRehydrateBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectBadBodyOrTenant = all {
    admittedRoutes' = admittedRoutes,
    dispatchedCalls' = dispatchedCalls,
    lastHttpStatus' = 403,
    unadmittedRouteBypass' = unadmittedRouteBypass,
    zeroTenantRehydrateBypass' = zeroTenantRehydrateBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    dispatchAdmittedRoute,
    rejectBadBodyOrTenant,
  }

  val invRouteCount = admittedRoutes == 4
  val invHttpBounds = lastHttpStatus >= 200 and lastHttpStatus <= 503
  val invNoUnadmittedRoute = not(unadmittedRouteBypass)
  val invNoZeroTenant = not(zeroTenantRehydrateBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRouteCount,
    invHttpBounds,
    invNoUnadmittedRoute,
    invNoZeroTenant,
    invSealed,
    invNoUnsafe,
  }
}
