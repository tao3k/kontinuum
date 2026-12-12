// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXIII (M32): Live Profile-Driven DecisionHead HTTP/SSE Integration
// on the Sealed 5-Route OpenAI Server — Quint Specification.

module live_decision_head_serving_spec {
  pure val MAX_SESSIONS = 8
  pure val MAX_ROUTES = 5

  var headMounted: bool
  var routeCount: int
  var activeSessions: int
  var liveGdnSlots: int
  var requestsServed: int
  var rejectedBadReq: int
  var evictions: int
  var configReloads: int
  var weightReloads: int
  var leakedSlots: int

  action init = all {
    headMounted' = false,
    routeCount' = MAX_ROUTES,
    activeSessions' = 0,
    liveGdnSlots' = 0,
    requestsServed' = 0,
    rejectedBadReq' = 0,
    evictions' = 0,
    configReloads' = 0,
    weightReloads' = 0,
    leakedSlots' = 0,
  }

  // Mount profile-driven DecisionHead onto Metal GPU at startup
  action mountDecisionHead = all {
    not(headMounted),
    activeSessions == 0,
    headMounted' = true,
    routeCount' = routeCount,
    activeSessions' = 0,
    liveGdnSlots' = 0,
    requestsServed' = requestsServed,
    rejectedBadReq' = rejectedBadReq,
    evictions' = evictions,
    configReloads' = configReloads,
    weightReloads' = weightReloads,
    leakedSlots' = leakedSlots,
  }

  // Fail-closed 400 when unmounted or invalid option cardinality
  action rejectInvalidOrUnmounted = {
    nondet kOpts = oneOf(Set(0, 1, 4, 17))
    all {
      not(headMounted) or kOpts < 2 or kOpts > 16,
      headMounted' = headMounted,
      routeCount' = routeCount,
      activeSessions' = activeSessions,
      liveGdnSlots' = liveGdnSlots,
      requestsServed' = requestsServed,
      rejectedBadReq' = rejectedBadReq + 1,
      evictions' = evictions,
      configReloads' = configReloads,
      weightReloads' = weightReloads,
      leakedSlots' = leakedSlots,
    }
  }

  // Serve valid sync or SSE decision_request on existing session (or stateless)
  action serveExistingOrStateless = all {
    headMounted,
    headMounted' = headMounted,
    routeCount' = routeCount,
    activeSessions' = activeSessions,
    liveGdnSlots' = liveGdnSlots,
    requestsServed' = requestsServed + 1,
    rejectedBadReq' = rejectedBadReq,
    evictions' = evictions,
    configReloads' = configReloads,
    weightReloads' = weightReloads,
    leakedSlots' = leakedSlots,
  }

  // Serve valid decision_request creating a new M29 session cache (with bounded LRU eviction)
  action serveNewSession = all {
    headMounted,
    headMounted' = headMounted,
    routeCount' = routeCount,
    activeSessions' = if (activeSessions >= MAX_SESSIONS) activeSessions else activeSessions + 1,
    liveGdnSlots' = if (activeSessions >= MAX_SESSIONS) liveGdnSlots else liveGdnSlots + 1,
    requestsServed' = requestsServed + 1,
    rejectedBadReq' = rejectedBadReq,
    evictions' = if (activeSessions >= MAX_SESSIONS) evictions + 1 else evictions,
    configReloads' = configReloads,
    weightReloads' = weightReloads,
    leakedSlots' = leakedSlots,
  }

  // Hot-reload .data/config/interface.ss with 0 weight reloads
  action hotReloadConfig = all {
    headMounted' = headMounted,
    routeCount' = routeCount,
    activeSessions' = activeSessions,
    liveGdnSlots' = liveGdnSlots,
    requestsServed' = requestsServed,
    rejectedBadReq' = rejectedBadReq,
    evictions' = evictions,
    configReloads' = configReloads + 1,
    weightReloads' = weightReloads,
    leakedSlots' = leakedSlots,
  }

  // Graceful shutdown releases all pinned M15 session slots
  action gracefulShutdown = all {
    headMounted,
    headMounted' = false,
    routeCount' = routeCount,
    activeSessions' = 0,
    liveGdnSlots' = 0,
    requestsServed' = requestsServed,
    rejectedBadReq' = rejectedBadReq,
    evictions' = evictions,
    configReloads' = configReloads,
    weightReloads' = weightReloads,
    leakedSlots' = leakedSlots,
  }

  action step = any {
    mountDecisionHead,
    rejectInvalidOrUnmounted,
    serveExistingOrStateless,
    serveNewSession,
    hotReloadConfig,
    gracefulShutdown,
  }

  val invSealedFiveRoutes = routeCount == MAX_ROUTES
  val invBoundedSessions =
    activeSessions >= 0 and
    activeSessions <= MAX_SESSIONS and
    liveGdnSlots == activeSessions and
    (not(headMounted) implies activeSessions == 0)
  val invZeroLeaksAndWeightReloads =
    leakedSlots == 0 and weightReloads == 0

  val invAll =
    invSealedFiveRoutes and
    invBoundedSessions and
    invZeroLeaksAndWeightReloads
}
