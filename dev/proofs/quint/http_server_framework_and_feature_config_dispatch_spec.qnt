// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine: Pure Gerbil-Stdlib HTTP Server Framework,
// POO Feature Dynamic-Config Pull, Native Status Preservation, Atomic ServerMux
// Non-Aliasing, and LIFO Drain-Before-Release Conservation.

module http_server_framework_and_feature_config_dispatch_spec {
  type Phase = str   // "init" | "running" | "stopped"
  type RouteKey = { methodId: int, pathId: int, isPrefix: bool }

  pure def validConfig(port: int, maxConns: int, reqTo: int, respTo: int,
                       maxBody: int, maxHdr: int, drainTo: int): bool =
    and {
      0 <= port, port <= 65535,
      1 <= maxConns, maxConns <= 65536,
      1 <= reqTo, reqTo <= 3600,
      1 <= respTo, respTo <= 7200,
      reqTo <= respTo,
      1024 <= maxBody, maxBody <= 268435456,
      1024 <= maxHdr, maxHdr <= 1048576,
      1 <= drainTo, drainTo <= 300,
    }

  pure def resolveStatus(code: int): int =
    if (100 <= code and code <= 599) code else 500

  pure def dispatchPriority(smuggled: bool, matched: bool, isPrefix: bool, pfxLen: int): int =
    if (smuggled or not(matched)) 0
    else if (not(isPrefix)) 2000000
    else 1 + (if (pfxLen < 999999) pfxLen else 999999)

  // State
  var phase: Phase
  var cfgGen: int
  var cfgMaxConns: int
  var cfgReqTo: int
  var cfgRespTo: int
  var cfgMaxBody: int
  var mountOrder: List[int]              // newest at head (LIFO stack)
  var mountedSet: Set[int]               // active mounted module IDs
  var moduleSyncedGen: int -> int        // moduleId -> synced dynamic config gen
  var routeOwner: RouteKey -> int        // RouteKey -> owning moduleId
  var releaseHistory: List[int]          // ordered record of on-release hook invocations
  var releaseCountByMod: int -> int      // moduleId -> count of on-release calls (must be <= 1 per mount cycle)
  var lastStatusCode: int
  var lastRequestAdmitted: bool
  var violationCount: int

  val ALL_MODS: Set[int] = Set(1, 2, 3, 4)
  val ALL_PATHS: Set[int] = Set(10, 20, 30, 40)
  val ALL_METHODS: Set[int] = Set(1, 2)

  action init = all {
    phase' = "init",
    cfgGen' = 1,
    cfgMaxConns' = 512,
    cfgReqTo' = 60,
    cfgRespTo' = 600,
    cfgMaxBody' = 33554432,
    mountOrder' = List(),
    mountedSet' = Set(),
    moduleSyncedGen' = Map(),
    routeOwner' = Map(),
    releaseHistory' = List(),
    releaseCountByMod' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    lastStatusCode' = 200,
    lastRequestAdmitted' = false,
    violationCount' = 0,
  }

  action startServer = all {
    phase == "init",
    validConfig(19440, cfgMaxConns, cfgReqTo, cfgRespTo, cfgMaxBody, 16384, 15),
    phase' = "running",
    cfgGen' = cfgGen,
    cfgMaxConns' = cfgMaxConns,
    cfgReqTo' = cfgReqTo,
    cfgRespTo' = cfgRespTo,
    cfgMaxBody' = cfgMaxBody,
    mountOrder' = mountOrder,
    mountedSet' = mountedSet,
    moduleSyncedGen' = moduleSyncedGen,
    routeOwner' = routeOwner,
    releaseHistory' = releaseHistory,
    releaseCountByMod' = releaseCountByMod,
    lastStatusCode' = 200,
    lastRequestAdmitted' = lastRequestAdmitted,
    violationCount' = violationCount,
  }

  // Feature pulls Dynamic Config and mounts a route bundle atomically (rejecting aliases fail-closed)
  action mountModule = {
    nondet modId = oneOf(ALL_MODS)
    nondet methodId = oneOf(ALL_METHODS)
    nondet pathId = oneOf(ALL_PATHS)
    nondet isPrefix = oneOf(Set(false, true))
    val rk: RouteKey = { methodId: methodId, pathId: pathId, isPrefix: isPrefix }
    val conflict = rk.in(routeOwner.keys()) and routeOwner.get(rk) != modId
    all {
      phase != "stopped",
      not(modId.in(mountedSet)),
      if (conflict) all {
        // Fail-closed rejection: zero mutation to ServerMux or mounts
        phase' = phase,
        cfgGen' = cfgGen,
        cfgMaxConns' = cfgMaxConns,
        cfgReqTo' = cfgReqTo,
        cfgRespTo' = cfgRespTo,
        cfgMaxBody' = cfgMaxBody,
        mountOrder' = mountOrder,
        mountedSet' = mountedSet,
        moduleSyncedGen' = moduleSyncedGen,
        routeOwner' = routeOwner,
        releaseHistory' = releaseHistory,
        releaseCountByMod' = releaseCountByMod,
        lastStatusCode' = 409,
        lastRequestAdmitted' = false,
        violationCount' = violationCount,
      } else all {
        phase' = phase,
        cfgGen' = cfgGen,
        cfgMaxConns' = cfgMaxConns,
        cfgReqTo' = cfgReqTo,
        cfgRespTo' = cfgRespTo,
        cfgMaxBody' = cfgMaxBody,
        mountOrder' = concat(List(modId), mountOrder),
        mountedSet' = mountedSet.union(Set(modId)),
        moduleSyncedGen' = moduleSyncedGen.put(modId, cfgGen),
        routeOwner' = routeOwner.put(rk, modId),
        releaseHistory' = releaseHistory,
        releaseCountByMod' = releaseCountByMod,
        lastStatusCode' = 200,
        lastRequestAdmitted' = lastRequestAdmitted,
        violationCount' = violationCount,
      }
    }
  }

  // Orthogonal unmount: removes ONLY modId's routes and runs its on-release hook once
  action unmountModule = {
    nondet modId = oneOf(ALL_MODS)
    val remainingKeys = routeOwner.keys().filter(k => routeOwner.get(k) != modId)
    val newRoutes = remainingKeys.mapBy(k => routeOwner.get(k))
    val newOrder = mountOrder.select(m => m != modId)
    val newSynced = mountedSet.exclude(Set(modId)).mapBy(m => moduleSyncedGen.get(m))
    all {
      phase != "stopped",
      modId.in(mountedSet),
      phase' = phase,
      cfgGen' = cfgGen,
      cfgMaxConns' = cfgMaxConns,
      cfgReqTo' = cfgReqTo,
      cfgRespTo' = cfgRespTo,
      cfgMaxBody' = cfgMaxBody,
      mountOrder' = newOrder,
      mountedSet' = mountedSet.exclude(Set(modId)),
      moduleSyncedGen' = newSynced,
      routeOwner' = newRoutes,
      releaseHistory' = releaseHistory.append(modId),
      releaseCountByMod' = releaseCountByMod.set(modId, releaseCountByMod.get(modId) + 1),
      lastStatusCode' = 200,
      lastRequestAdmitted' = lastRequestAdmitted,
      violationCount' = violationCount,
    }
  }

  // Dynamic Config reload: valid config advances generation & resyncs all mounted modules atomically;
  // invalid config fails closed with zero mutation.
  action reloadDynamicConfig = {
    nondet newMaxConns = oneOf(Set(0, 256, 1024))
    nondet newReqTo = oneOf(Set(30, 120, 700))
    nondet newRespTo = oneOf(Set(600, 300))
    nondet newMaxBody = oneOf(Set(512, 16777216, 67108864))
    val ok = validConfig(19440, newMaxConns, newReqTo, newRespTo, newMaxBody, 16384, 15)
    all {
      phase != "stopped",
      if (ok) all {
        phase' = phase,
        cfgGen' = cfgGen + 1,
        cfgMaxConns' = newMaxConns,
        cfgReqTo' = newReqTo,
        cfgRespTo' = newRespTo,
        cfgMaxBody' = newMaxBody,
        mountOrder' = mountOrder,
        mountedSet' = mountedSet,
        moduleSyncedGen' = mountedSet.mapBy(_m => cfgGen + 1),
        routeOwner' = routeOwner,
        releaseHistory' = releaseHistory,
        releaseCountByMod' = releaseCountByMod,
        lastStatusCode' = 200,
        lastRequestAdmitted' = lastRequestAdmitted,
        violationCount' = violationCount,
      } else all {
        phase' = phase,
        cfgGen' = cfgGen,
        cfgMaxConns' = cfgMaxConns,
        cfgReqTo' = cfgReqTo,
        cfgRespTo' = cfgRespTo,
        cfgMaxBody' = cfgMaxBody,
        mountOrder' = mountOrder,
        mountedSet' = mountedSet,
        moduleSyncedGen' = moduleSyncedGen,
        routeOwner' = routeOwner,
        releaseHistory' = releaseHistory,
        releaseCountByMod' = releaseCountByMod,
        lastStatusCode' = 422,
        lastRequestAdmitted' = false,
        violationCount' = violationCount,
      }
    }
  }

  // Dispatch request through native Gerbil status + ServerMux priority gate
  action handleRequest = {
    nondet smuggled = oneOf(Set(false, true))
    nondet code = oneOf(Set(200, 202, 400, 403, 404, 408, 413, 422, 429, 502, 503, 999))
    val admitted = (phase == "running") and not(smuggled)
    val resolved = if (phase != "running") 503
                   else if (smuggled) 404
                   else resolveStatus(code)
    all {
      phase' = phase,
      cfgGen' = cfgGen,
      cfgMaxConns' = cfgMaxConns,
      cfgReqTo' = cfgReqTo,
      cfgRespTo' = cfgRespTo,
      cfgMaxBody' = cfgMaxBody,
      mountOrder' = mountOrder,
      mountedSet' = mountedSet,
      moduleSyncedGen' = moduleSyncedGen,
      routeOwner' = routeOwner,
      releaseHistory' = releaseHistory,
      releaseCountByMod' = releaseCountByMod,
      lastStatusCode' = resolved,
      lastRequestAdmitted' = admitted,
      violationCount' = violationCount,
    }
  }

  // Drain-before-release LIFO stop (strictly idempotent)
  action stopServer = all {
    if (phase == "stopped") all {
      phase' = "stopped",
      cfgGen' = cfgGen,
      cfgMaxConns' = cfgMaxConns,
      cfgReqTo' = cfgReqTo,
      cfgRespTo' = cfgRespTo,
      cfgMaxBody' = cfgMaxBody,
      mountOrder' = mountOrder,
      mountedSet' = mountedSet,
      moduleSyncedGen' = moduleSyncedGen,
      routeOwner' = routeOwner,
      releaseHistory' = releaseHistory,
      releaseCountByMod' = releaseCountByMod,
      lastStatusCode' = 503,
      lastRequestAdmitted' = false,
      violationCount' = violationCount,
    } else all {
      phase' = "stopped",
      cfgGen' = cfgGen,
      cfgMaxConns' = cfgMaxConns,
      cfgReqTo' = cfgReqTo,
      cfgRespTo' = cfgRespTo,
      cfgMaxBody' = cfgMaxBody,
      mountOrder' = List(),
      mountedSet' = Set(),
      moduleSyncedGen' = Map(),
      routeOwner' = Map(),
      releaseHistory' = concat(releaseHistory, mountOrder),
      releaseCountByMod' = ALL_MODS.mapBy(m =>
        releaseCountByMod.get(m) + (if (m.in(mountedSet)) 1 else 0)
      ),
      lastStatusCode' = 503,
      lastRequestAdmitted' = false,
      violationCount' = violationCount,
    }
  }

  action step = any {
    startServer,
    mountModule,
    unmountModule,
    reloadDynamicConfig,
    handleRequest,
    stopServer,
  }

  // Safety Invariants
  val invConfigAlwaysValid =
    validConfig(19440, cfgMaxConns, cfgReqTo, cfgRespTo, cfgMaxBody, 16384, 15)

  val invAllMountedModulesSyncedToActiveGen =
    mountedSet.forall(m => m.in(moduleSyncedGen.keys()) and moduleSyncedGen.get(m) == cfgGen)

  val invAllRoutesOwnedByMountedModules =
    routeOwner.keys().forall(k => routeOwner.get(k).in(mountedSet))

  val invMountOrderMatchesMountedSet =
    mountOrder.length() == mountedSet.size() and
    mountOrder.foldl(true, (acc, m) => acc and m.in(mountedSet))

  val invStoppedRejectsRequestsAndZeroActiveMounts =
    (phase == "stopped") implies
      (not(lastRequestAdmitted) and mountedSet.size() == 0 and routeOwner.keys().size() == 0)

  val invNativeStatusCodeValid =
    100 <= lastStatusCode and lastStatusCode <= 599

  val invExactBeatsPrefixAndLongerPrefixWins =
    dispatchPriority(false, true, false, 0) > dispatchPriority(false, true, true, 50) and
    dispatchPriority(false, true, true, 26) > dispatchPriority(false, true, true, 16) and
    dispatchPriority(true, true, false, 0) == 0

  val invAll = and {
    invConfigAlwaysValid,
    invAllMountedModulesSyncedToActiveGen,
    invAllRoutesOwnedByMountedModules,
    invMountOrderMatchesMountedSet,
    invStoppedRejectsRequestsAndZeroActiveMounts,
    invNativeStatusCodeValid,
    invExactBeatsPrefixAndLongerPrefixWins,
  }
}
