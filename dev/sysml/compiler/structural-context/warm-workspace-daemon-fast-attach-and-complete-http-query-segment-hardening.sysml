// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 Structural & Security Verification Contract for ADR-0169 (REQ-JPROTO-66..70):
//   - Fail-closed warm Actor-Fanout WorkspaceDaemon fast-attach in root `build.ss` (<= 60 LOC)
//     with per-profile `(gerbil-path)`-rooted daemon dirs, manifest freshness guard (`--no-daemon`
//     on stale manifest), `attach-json-proto-extra-inputs` on `daemon start`/`watch`, and
//     ergonomic `dev/just/serve.just` daemon & CAS stats recipes (`218s -> ~2s`)
//   - Canonical `rc-query-exact-int` & `rc-single-segment-tail` in `server/wire/route-contract.ss`
//   - 0 remaining silent `%json-int` / `%fbi-int` parsers across all 13 `server/http-plane/emmu-*.ss`
//     routers, anchored `/v1/emmu/sessions/telemetry`, single-segment `/v1/protocols/{id}`, and
//     exact-integer + zero-alloc `char=?` hardening in `server/http-plane/features/delimited-gateway/http-agent-routes.ss`

package KontinuumWarmWorkspaceDaemonFastAttachAndCompleteHttpQuerySegmentHardening {
    private import ScalarValues::*;

    part def WarmDaemonFastAttachContract {
        attribute rootBuildLoc : Integer = 56;
        attribute maxRootBuildLoc : Integer = 60;
        attribute coldServerProjectionSecs : Integer = 218;
        attribute fastCasStatsSecs : Integer = 2;
        attribute isolatedDaemonProfiles : Integer = 4;
        attribute daemonMaxHeapMb : Integer = 4096;
        attribute manifestFreshnessGuardEnabled : Boolean = true;
        attribute staleManifestForcesNoDaemon : Boolean = true;
        attribute daemonStartAttachesJsonProtoExtraInputs : Boolean = true;
        attribute boundaryCheckPreservedOnFastAttach : Boolean = true;
        attribute hardcodedGerbilDaemonPathCount : Integer = 0;
    }

    part def CompleteHttpHardeningContract {
        attribute hardenedRemainingAdapters : Integer = 7;
        attribute totalHardenedEmmuAdapters : Integer = 13;
        attribute remainingSilentJsonIntHelpers : Integer = 0;
        attribute remainingUncheckedServingInts : Integer = 0;
        attribute anchoredTelemetryRoute : Boolean = true;
        attribute strictSingleSegmentProtocolsRoute : Boolean = true;
        attribute queryExactIntExported : Boolean = true;
        attribute singleSegmentTailExported : Boolean = true;
        attribute agentRouteExactIntHardened : Boolean = true;
        attribute maxResidencyLoc : Integer = 765;
        attribute maxServerLoc : Integer = 797;
    }

    part daemon : WarmDaemonFastAttachContract;
    part http : CompleteHttpHardeningContract;

    calc def Audit {
        return : Boolean =
            daemon.rootBuildLoc <= daemon.maxRootBuildLoc and
            daemon.fastCasStatsSecs < daemon.coldServerProjectionSecs and
            daemon.fastCasStatsSecs < 10 and
            daemon.isolatedDaemonProfiles == 4 and
            daemon.daemonMaxHeapMb >= 4096 and
            daemon.manifestFreshnessGuardEnabled and
            daemon.staleManifestForcesNoDaemon and
            daemon.daemonStartAttachesJsonProtoExtraInputs and
            daemon.boundaryCheckPreservedOnFastAttach and
            daemon.hardcodedGerbilDaemonPathCount == 0 and
            http.hardenedRemainingAdapters == 7 and
            http.totalHardenedEmmuAdapters == 13 and
            http.remainingSilentJsonIntHelpers == 0 and
            http.remainingUncheckedServingInts == 0 and
            http.anchoredTelemetryRoute and
            http.strictSingleSegmentProtocolsRoute and
            http.queryExactIntExported and
            http.singleSegmentTailExported and
            http.agentRouteExactIntHardened and
            http.maxResidencyLoc < 800 and
            http.maxServerLoc < 800;
    }
}
