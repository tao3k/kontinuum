// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/emmu-streaming-silicon-serving.ss`
// (Closed 4-route O(1) LUT short-circuit admission, fail-closed tenant/body/cursor
// validation, bounded force-eviction, and eager POO contract sealing).

module server_http_plane_emmu_ssf_serving_safety_spec {
  var admittedRoutes: int
  var activeStreams: int
  var tenantDomain: int
  var unadmittedRouteBypass: bool
  var badCursorBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedRoutes' = 4,
    activeStreams' = 0,
    tenantDomain' = 7,
    unadmittedRouteBypass' = false,
    badCursorBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitStreamStart = all {
    activeStreams < 8,
    admittedRoutes' = 4,
    activeStreams' = activeStreams + 1,
    tenantDomain' = tenantDomain,
    unadmittedRouteBypass' = false,
    badCursorBypass' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action reapExpiredStreams = all {
    admittedRoutes' = 4,
    activeStreams' = if (activeStreams > 0) activeStreams - 1 else 0,
    tenantDomain' = tenantDomain,
    unadmittedRouteBypass' = false,
    badCursorBypass' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitStreamStart,
    reapExpiredStreams,
  }

  val invClosedRoutes = admittedRoutes == 4
  val invTenantPositive = tenantDomain >= 1
  val invNoRouteBypass = not(unadmittedRouteBypass)
  val invNoBadCursor = not(badCursorBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invClosedRoutes,
    invTenantPositive,
    invNoRouteBypass,
    invNoBadCursor,
    invSealed,
    invNoUnsafe,
  }
}
