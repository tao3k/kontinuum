/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production Serve Dual-Plane Ensemble Cluster Architecture Boundary
 * (`dev/sysml/compiler/structural-context/production-serve-ensemble-cluster.sysml`):
 *   - Production `kontinuum-serve` Dual-Plane Co-Design:
 *       1. Sealed 5-route OpenAI HTTP/1.1 + SSE surface (`/health`, `/v1/models`,
 *          `/metrics`, `/v1/chat/completions`, `/v1/completions`; zero extra routes).
 *       2. Optional authenticated native `:std/ensemble/network` `EngineActor`
 *          listener (`KONTINUUM_ENSEMBLE_LISTEN`, Mutual TLS + Ed25519 DID + UCAN
 *          + binary DAG `:std/actor/serde`) sharing the single-writer
 *          `scheduler-loop!` and C11 COW KV Arena with HTTP serving.
 *       3. Strict `SIGTERM` teardown ordering (`HTTP -> Scheduler -> Ensemble -> Arena`)
 *          ensuring `live_cow_slabs == 0` and `dram_live_slabs == 0`.
 *       4. Dual-mode external linear telemetry: `audit` never enters the external
 *          MPS commodity provider (`ext_dispatches == 0` and `ext_fallbacks == 0`).
 */

package KontinuumProductionServeEnsembleCluster {
  private import ScalarValues::*;

  part def SealedHttpSurfaceContract {
    attribute sealedHttpRouteCount : Integer = 5;
    attribute extraClusterHttpRoutesAdded : Integer = 0;
    attribute healthExposesEnsembleReadOnlyTelemetry : Boolean = true;
    attribute httpOk : Boolean =
      (sealedHttpRouteCount == 5) and
      (extraClusterHttpRoutesAdded == 0) and
      healthExposesEnsembleReadOnlyTelemetry;
  }

  part def DualPlaneSingleWriterContract {
    attribute sharedSingleWriterScheduler : Boolean = true;
    attribute maxConcurrentArenaWriters : Integer = 1;
    attribute interNodeUsesBinaryEnsembleNotHttp : Boolean = true;
    attribute zeroSleepPollingCalls : Integer = 0;
    attribute dualPlaneOk : Boolean =
      sharedSingleWriterScheduler and
      (maxConcurrentArenaWriters == 1) and
      interNodeUsesBinaryEnsembleNotHttp and
      (zeroSleepPollingCalls == 0);
  }

  part def GracefulTeardownAndCustodyContract {
    attribute closesEnsembleBeforeArenaDestroy : Boolean = true;
    attribute liveCowSlabsAfterSigterm : Integer = 0;
    attribute dramLiveSlabsAfterSigterm : Integer = 0;
    attribute auditExternalDispatches : Integer = 0;
    attribute auditExternalFallbacks : Integer = 0;
    attribute teardownAndCustodyOk : Boolean =
      closesEnsembleBeforeArenaDestroy and
      (liveCowSlabsAfterSigterm == 0) and
      (dramLiveSlabsAfterSigterm == 0) and
      (auditExternalDispatches == 0) and
      (auditExternalFallbacks == 0);
  }

  part def ProductionServeEnsembleBoundary {
    part httpContract : SealedHttpSurfaceContract;
    part dualPlaneContract : DualPlaneSingleWriterContract;
    part teardownContract : GracefulTeardownAndCustodyContract;

    attribute admitted : Boolean =
      httpContract.httpOk and
      dualPlaneContract.dualPlaneOk and
      teardownContract.teardownAndCustodyOk;
  }
}
