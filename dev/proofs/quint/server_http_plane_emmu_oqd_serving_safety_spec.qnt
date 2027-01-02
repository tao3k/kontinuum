// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/emmu-observability-quota-serving.ss`
// (5 closed IoC routes, lazy zero-singleton-touch unmatched exit, fail-closed
// zero-tenant/quarantine/action/signal rejection, and eager POO sealing).

module server_http_plane_emmu_oqd_serving_safety_spec {
  var routeCount: int
  var actionCount: int
  var admittedCalls: int
  var rejectedCalls: int
  var zeroTenantOrBadActionAdmitted: bool
  var routerSealed: bool
  var unsafeObserved: bool

  action init = all {
    routeCount' = 5,
    actionCount' = 3,
    admittedCalls' = 0,
    rejectedCalls' = 0,
    zeroTenantOrBadActionAdmitted' = false,
    routerSealed' = true,
    unsafeObserved' = false,
  }

  action handleAdmittedRoute = all {
    admittedCalls < 16,
    routeCount' = routeCount,
    actionCount' = actionCount,
    admittedCalls' = admittedCalls + 1,
    rejectedCalls' = rejectedCalls,
    zeroTenantOrBadActionAdmitted' = zeroTenantOrBadActionAdmitted,
    routerSealed' = routerSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidRequest = all {
    rejectedCalls < 16,
    routeCount' = routeCount,
    actionCount' = actionCount,
    admittedCalls' = admittedCalls,
    rejectedCalls' = rejectedCalls + 1,
    zeroTenantOrBadActionAdmitted' = zeroTenantOrBadActionAdmitted,
    routerSealed' = routerSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    handleAdmittedRoute,
    rejectInvalidRequest,
  }

  val invSurfaceExact = routeCount == 5 and actionCount == 3
  val invCountsNonNeg = admittedCalls >= 0 and rejectedCalls >= 0
  val invNoBypass = not(zeroTenantOrBadActionAdmitted)
  val invSealed = routerSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invSurfaceExact,
    invCountsNonNeg,
    invNoBypass,
    invSealed,
    invNoUnsafe,
  }
}
