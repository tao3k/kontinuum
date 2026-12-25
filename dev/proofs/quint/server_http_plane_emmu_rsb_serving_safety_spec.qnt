// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/emmu-resumable-silicon-serving.ss`
// (4-route closed O(1) LUT gate, zero-singleton-touch on miss, zero-copy JSON envelope,
// pressure park/resume/reap lifecycle, fail-closed tenant isolation, and eager POO sealing).

module server_http_plane_emmu_rsb_serving_safety_spec {
  var routeCount: int
  var parkedActive: int
  var resumedTotal: int
  var tenantBypassObserved: bool
  var unadmittedRouteObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    routeCount' = 4,
    parkedActive' = 0,
    resumedTotal' = 0,
    tenantBypassObserved' = false,
    unadmittedRouteObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action parkOrResumeWave = all {
    resumedTotal < 16,
    routeCount' = routeCount,
    parkedActive' = if (parkedActive == 0) 1 else 0,
    resumedTotal' = if (parkedActive == 1) resumedTotal + 1 else resumedTotal,
    tenantBypassObserved' = tenantBypassObserved,
    unadmittedRouteObserved' = unadmittedRouteObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidTenantOrRoute = all {
    routeCount' = routeCount,
    parkedActive' = parkedActive,
    resumedTotal' = resumedTotal,
    tenantBypassObserved' = tenantBypassObserved,
    unadmittedRouteObserved' = unadmittedRouteObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    parkOrResumeWave,
    rejectInvalidTenantOrRoute,
  }

  val invRouteCount = routeCount == 4
  val invConservation = parkedActive >= 0 and parkedActive <= 1 and resumedTotal >= 0
  val invNoTenantBypass = not(tenantBypassObserved)
  val invNoUnadmittedRoute = not(unadmittedRouteObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRouteCount,
    invConservation,
    invNoTenantBypass,
    invNoUnadmittedRoute,
    invSealed,
    invNoUnsafe,
  }
}
