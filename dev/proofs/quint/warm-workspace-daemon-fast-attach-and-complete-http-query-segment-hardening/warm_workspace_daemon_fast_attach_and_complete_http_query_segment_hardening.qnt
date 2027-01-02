// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint formal safety specification for ADR-0169 (REQ-JPROTO-66..70):
//   1. Fail-closed warm WorkspaceDaemon fast-attach with manifest-mtime freshness
//      gating, stale-manifest `--no-daemon` fallback, boundary-check preservation,
//      per-profile isolated daemon state dirs, and `daemon start` json-proto tracking.
//   2. Anchored `/v1/emmu/sessions/telemetry` query-parameter parsing (`rc-query-exact-int`),
//      strict single-segment `/v1/protocols/{id}` extraction (`rc-single-segment-tail`),
//      and 0 remaining silent `%json-int` / `%fbi-int` fallbacks across all 13 EMMU routers.

module warm_workspace_daemon_fast_attach_and_complete_http_query_segment_hardening {

  type DaemonProfile = str
  type BuildCmd = str
  type ParamKind = str

  pure val PROFILES: Set[DaemonProfile] = Set("ffi", "server-libs", "server", "core")
  pure val MAX_BUILD_SS_LOC: int = 60
  pure val MIN_DAEMON_HEAP_MB: int = 4096

  var endpointMtime: int
  var manifestMtime: int
  var daemonRunning: bool
  var daemonProfile: DaemonProfile
  var daemonHeapMb: int
  var daemonHasJsonProtoInputs: bool
  var lastCmd: BuildCmd
  var lastCompileFreshAtStart: bool
  var lastSkippedProjection: bool
  var lastForcedNoDaemon: bool
  var lastBoundaryChecked: bool
  var rootBuildLoc: int

  var silentJsonIntHelpers: int
  var lastRouteKind: str
  var lastRouteHasTraversal: bool
  var lastRouteAnchoredOk: bool
  var lastParamKind: ParamKind
  var lastHttpStatus: int
  var staleDaemonAttachCount: int
  var unanchoredAcceptCount: int
  var silentFallbackCount: int

  pure def manifestFresh(ep: int, man: int): bool =
    ep > 0 and man <= ep

  pure def canFastAttachCompile(ep: int, man: int, live: bool, boundaryOk: bool): bool =
    live and manifestFresh(ep, man) and boundaryOk

  pure def mustForceNoDaemon(ep: int, man: int, cmd: BuildCmd): bool =
    ep > 0 and not(manifestFresh(ep, man)) and cmd == "compile-cas"

  pure def classifyParamStatus(kind: ParamKind, isTenant: bool): int =
    if (kind == "absent" or kind == "valid-exact-int") 200
    else if (isTenant) 403
    else 400

  pure def telemetryPathAdmitted(exactOrQuery: bool, queryValid: bool): bool =
    exactOrQuery and queryValid

  pure def singleSegmentAdmitted(nonEmpty: bool, hasSlashOrQueryOrDotDot: bool): bool =
    nonEmpty and not(hasSlashOrQueryOrDotDot)

  action init = all {
    endpointMtime' = 0,
    manifestMtime' = 10,
    daemonRunning' = false,
    daemonProfile' = "server-libs",
    daemonHeapMb' = 4096,
    daemonHasJsonProtoInputs' = false,
    lastCmd' = "none",
    lastCompileFreshAtStart' = false,
    lastSkippedProjection' = false,
    lastForcedNoDaemon' = false,
    lastBoundaryChecked' = true,
    rootBuildLoc' = 56,
    silentJsonIntHelpers' = 0,
    lastRouteKind' = "telemetry",
    lastRouteHasTraversal' = false,
    lastRouteAnchoredOk' = true,
    lastParamKind' = "valid-exact-int",
    lastHttpStatus' = 200,
    staleDaemonAttachCount' = 0,
    unanchoredAcceptCount' = 0,
    silentFallbackCount' = 0,
  }

  action startDaemon = {
    nondet prof = PROFILES.oneOf()
    val newEp = manifestMtime + 1
    all {
      endpointMtime' = newEp,
      manifestMtime' = manifestMtime,
      daemonRunning' = true,
      daemonProfile' = prof,
      daemonHeapMb' = 4096,
      daemonHasJsonProtoInputs' = true,
      lastCmd' = "daemon-start",
      lastCompileFreshAtStart' = lastCompileFreshAtStart,
      lastSkippedProjection' = false,
      lastForcedNoDaemon' = false,
      lastBoundaryChecked' = true,
      rootBuildLoc' = rootBuildLoc,
      silentJsonIntHelpers' = silentJsonIntHelpers,
      lastRouteKind' = lastRouteKind,
      lastRouteHasTraversal' = lastRouteHasTraversal,
      lastRouteAnchoredOk' = lastRouteAnchoredOk,
      lastParamKind' = lastParamKind,
      lastHttpStatus' = lastHttpStatus,
      staleDaemonAttachCount' = staleDaemonAttachCount,
      unanchoredAcceptCount' = unanchoredAcceptCount,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  action stopDaemon = all {
    endpointMtime' = 0,
    manifestMtime' = manifestMtime,
    daemonRunning' = false,
    daemonProfile' = daemonProfile,
    daemonHeapMb' = daemonHeapMb,
    daemonHasJsonProtoInputs' = false,
    lastCmd' = "daemon-stop",
    lastCompileFreshAtStart' = lastCompileFreshAtStart,
    lastSkippedProjection' = true,
    lastForcedNoDaemon' = false,
    lastBoundaryChecked' = lastBoundaryChecked,
    rootBuildLoc' = rootBuildLoc,
    silentJsonIntHelpers' = silentJsonIntHelpers,
    lastRouteKind' = lastRouteKind,
    lastRouteHasTraversal' = lastRouteHasTraversal,
    lastRouteAnchoredOk' = lastRouteAnchoredOk,
    lastParamKind' = lastParamKind,
    lastHttpStatus' = lastHttpStatus,
    staleDaemonAttachCount' = staleDaemonAttachCount,
    unanchoredAcceptCount' = unanchoredAcceptCount,
    silentFallbackCount' = silentFallbackCount,
  }

  action editManifest = all {
    endpointMtime' = endpointMtime,
    manifestMtime' = manifestMtime + 2,
    daemonRunning' = daemonRunning,
    daemonProfile' = daemonProfile,
    daemonHeapMb' = daemonHeapMb,
    daemonHasJsonProtoInputs' = daemonHasJsonProtoInputs,
    lastCmd' = "edit-manifest",
    lastCompileFreshAtStart' = lastCompileFreshAtStart,
    lastSkippedProjection' = false,
    lastForcedNoDaemon' = false,
    lastBoundaryChecked' = lastBoundaryChecked,
    rootBuildLoc' = rootBuildLoc,
    silentJsonIntHelpers' = silentJsonIntHelpers,
    lastRouteKind' = lastRouteKind,
    lastRouteHasTraversal' = lastRouteHasTraversal,
    lastRouteAnchoredOk' = lastRouteAnchoredOk,
    lastParamKind' = lastParamKind,
    lastHttpStatus' = lastHttpStatus,
    staleDaemonAttachCount' = staleDaemonAttachCount,
    unanchoredAcceptCount' = unanchoredAcceptCount,
    silentFallbackCount' = silentFallbackCount,
  }

  action runCompileCas = {
    val fresh = manifestFresh(endpointMtime, manifestMtime)
    val fast = canFastAttachCompile(endpointMtime, manifestMtime, daemonRunning, true)
    val forced = mustForceNoDaemon(endpointMtime, manifestMtime, "compile-cas")
    all {
      endpointMtime' = endpointMtime,
      manifestMtime' = manifestMtime,
      daemonRunning' = daemonRunning,
      daemonProfile' = daemonProfile,
      daemonHeapMb' = daemonHeapMb,
      daemonHasJsonProtoInputs' = daemonHasJsonProtoInputs,
      lastCmd' = "compile-cas",
      lastCompileFreshAtStart' = fresh,
      lastSkippedProjection' = fast,
      lastForcedNoDaemon' = forced,
      lastBoundaryChecked' = true,
      rootBuildLoc' = rootBuildLoc,
      silentJsonIntHelpers' = silentJsonIntHelpers,
      lastRouteKind' = lastRouteKind,
      lastRouteHasTraversal' = lastRouteHasTraversal,
      lastRouteAnchoredOk' = lastRouteAnchoredOk,
      lastParamKind' = lastParamKind,
      lastHttpStatus' = lastHttpStatus,
      staleDaemonAttachCount' = if (fast and not(manifestFresh(endpointMtime, manifestMtime))) staleDaemonAttachCount + 1 else staleDaemonAttachCount,
      unanchoredAcceptCount' = unanchoredAcceptCount,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  action runFastControlCmd = {
    nondet cmd = Set("cas-stats", "daemon-status", "meta").oneOf()
    all {
      endpointMtime' = endpointMtime,
      manifestMtime' = manifestMtime,
      daemonRunning' = daemonRunning,
      daemonProfile' = daemonProfile,
      daemonHeapMb' = daemonHeapMb,
      daemonHasJsonProtoInputs' = daemonHasJsonProtoInputs,
      lastCmd' = cmd,
      lastCompileFreshAtStart' = lastCompileFreshAtStart,
      lastSkippedProjection' = true,
      lastForcedNoDaemon' = false,
      lastBoundaryChecked' = lastBoundaryChecked,
      rootBuildLoc' = rootBuildLoc,
      silentJsonIntHelpers' = silentJsonIntHelpers,
      lastRouteKind' = lastRouteKind,
      lastRouteHasTraversal' = lastRouteHasTraversal,
      lastRouteAnchoredOk' = lastRouteAnchoredOk,
      lastParamKind' = lastParamKind,
      lastHttpStatus' = lastHttpStatus,
      staleDaemonAttachCount' = staleDaemonAttachCount,
      unanchoredAcceptCount' = unanchoredAcceptCount,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  action dispatchTelemetryRoute = {
    nondet exactOrQuery = Set(true, false).oneOf()
    nondet queryValid = Set(true, false).oneOf()
    val admitted = telemetryPathAdmitted(exactOrQuery, queryValid)
    val st = if (not(exactOrQuery)) 404 else if (not(queryValid)) 403 else 200
    all {
      endpointMtime' = endpointMtime,
      manifestMtime' = manifestMtime,
      daemonRunning' = daemonRunning,
      daemonProfile' = daemonProfile,
      daemonHeapMb' = daemonHeapMb,
      daemonHasJsonProtoInputs' = daemonHasJsonProtoInputs,
      lastCmd' = lastCmd,
      lastCompileFreshAtStart' = lastCompileFreshAtStart,
      lastSkippedProjection' = lastSkippedProjection,
      lastForcedNoDaemon' = lastForcedNoDaemon,
      lastBoundaryChecked' = lastBoundaryChecked,
      rootBuildLoc' = rootBuildLoc,
      silentJsonIntHelpers' = silentJsonIntHelpers,
      lastRouteKind' = "telemetry",
      lastRouteHasTraversal' = not(exactOrQuery),
      lastRouteAnchoredOk' = exactOrQuery,
      lastParamKind' = if (queryValid) "valid-exact-int" else "malformed-query",
      lastHttpStatus' = st,
      staleDaemonAttachCount' = staleDaemonAttachCount,
      unanchoredAcceptCount' = if (admitted and not(exactOrQuery)) unanchoredAcceptCount + 1 else unanchoredAcceptCount,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  action dispatchProtocolItemRoute = {
    nondet nonEmpty = Set(true, false).oneOf()
    nondet hasBadChars = Set(true, false).oneOf()
    val admitted = singleSegmentAdmitted(nonEmpty, hasBadChars)
    val st = if (admitted) 200 else 404
    all {
      endpointMtime' = endpointMtime,
      manifestMtime' = manifestMtime,
      daemonRunning' = daemonRunning,
      daemonProfile' = daemonProfile,
      daemonHeapMb' = daemonHeapMb,
      daemonHasJsonProtoInputs' = daemonHasJsonProtoInputs,
      lastCmd' = lastCmd,
      lastCompileFreshAtStart' = lastCompileFreshAtStart,
      lastSkippedProjection' = lastSkippedProjection,
      lastForcedNoDaemon' = lastForcedNoDaemon,
      lastBoundaryChecked' = lastBoundaryChecked,
      rootBuildLoc' = rootBuildLoc,
      silentJsonIntHelpers' = silentJsonIntHelpers,
      lastRouteKind' = "protocol-item",
      lastRouteHasTraversal' = (hasBadChars or not(nonEmpty)),
      lastRouteAnchoredOk' = admitted,
      lastParamKind' = "valid-exact-int",
      lastHttpStatus' = st,
      staleDaemonAttachCount' = staleDaemonAttachCount,
      unanchoredAcceptCount' = if (admitted and (hasBadChars or not(nonEmpty))) unanchoredAcceptCount + 1 else unanchoredAcceptCount,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  action dispatchExactIntParam = {
    nondet kind = Set("absent", "valid-exact-int", "json-false", "inexact-float", "string-bad", "negative-bad").oneOf()
    nondet isTenant = Set(true, false).oneOf()
    val st = classifyParamStatus(kind, isTenant)
    all {
      endpointMtime' = endpointMtime,
      manifestMtime' = manifestMtime,
      daemonRunning' = daemonRunning,
      daemonProfile' = daemonProfile,
      daemonHeapMb' = daemonHeapMb,
      daemonHasJsonProtoInputs' = daemonHasJsonProtoInputs,
      lastCmd' = lastCmd,
      lastCompileFreshAtStart' = lastCompileFreshAtStart,
      lastSkippedProjection' = lastSkippedProjection,
      lastForcedNoDaemon' = lastForcedNoDaemon,
      lastBoundaryChecked' = lastBoundaryChecked,
      rootBuildLoc' = rootBuildLoc,
      silentJsonIntHelpers' = silentJsonIntHelpers,
      lastRouteKind' = "json-int-route",
      lastRouteHasTraversal' = false,
      lastRouteAnchoredOk' = true,
      lastParamKind' = kind,
      lastHttpStatus' = st,
      staleDaemonAttachCount' = staleDaemonAttachCount,
      unanchoredAcceptCount' = unanchoredAcceptCount,
      silentFallbackCount' = if (st == 200 and kind != "absent" and kind != "valid-exact-int") silentFallbackCount + 1 else silentFallbackCount,
    }
  }

  action step = any {
    startDaemon,
    stopDaemon,
    editManifest,
    runCompileCas,
    runFastControlCmd,
    dispatchTelemetryRoute,
    dispatchProtocolItemRoute,
    dispatchExactIntParam,
  }

  val invZeroStaleDaemonAttach: bool = staleDaemonAttachCount == 0
  val invZeroUnanchoredAccepts: bool = unanchoredAcceptCount == 0
  val invZeroSilentFallbacks: bool = silentFallbackCount == 0 and silentJsonIntHelpers == 0
  val invRootBuildLocBounded: bool = rootBuildLoc <= MAX_BUILD_SS_LOC
  val invDaemonProfileValid: bool = PROFILES.contains(daemonProfile)
  val invDaemonHeapSafe: bool = daemonHeapMb >= MIN_DAEMON_HEAP_MB
  val invRunningDaemonHasJsonProtoInputs: bool = not(daemonRunning) or daemonHasJsonProtoInputs
  val invCompileAlwaysBoundaryChecked: bool = lastCmd != "compile-cas" or lastBoundaryChecked
  val invStaleCompileNeverSkipsAndForcesNoDaemon: bool =
    (lastCmd != "compile-cas") or
    lastCompileFreshAtStart or
    (not(lastSkippedProjection) and (endpointMtime == 0 or lastForcedNoDaemon))
  val invTraversalNeverReturnsOk: bool = not(lastRouteHasTraversal) or lastHttpStatus != 200

  val invAll: bool = all {
    invZeroStaleDaemonAttach,
    invZeroUnanchoredAccepts,
    invZeroSilentFallbacks,
    invRootBuildLocBounded,
    invDaemonProfileValid,
    invDaemonHeapSafe,
    invRunningDaemonHasJsonProtoInputs,
    invCompileAlwaysBoundaryChecked,
    invStaleCompileNeverSkipsAndForcesNoDaemon,
    invTraversalNeverReturnsOk,
  }
}
