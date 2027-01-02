// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane/features/delimited-gateway
// Feature:   delimited-control-dynamic-config-sync
//
// Structural SysML v2 requirements for Kontinuum's `Server.delimited-control`
// Dynamic Configuration & Native-Sync Convergence (`gateway-dynamic-config.ss`,
// `http-sse.ss`, `http-agent-routes.ss`, `http-session-routes.ss`,
// `http-proof-routes.ss`).

package KontinuumDelimitedControlDynamicConfigSync {
  private import ScalarValues::*;

  requirement def DelimitedControlDynamicModelsCatalogReq {
    doc /* REQ-DCDC-1: `GET /v1/models` and all model/slot routing across
           `server/http-plane/features/delimited-gateway/` (`http-sse.ss`, `http-agent-routes.ss`,
           `http-session-routes.ss`, `http-proof-routes.ss`) MUST resolve
           served models dynamically from the gateway's active POO
           `DynamicConfiguration` `models` domain (`Profiles.Config` +
           `Runtime.config`) via wait-free `:std/sync/atomic` snapshot reads,
           with ZERO hardcoded `/v1/models` lists and strict deduplication. */
  }

  requirement def DelimitedControlAdminConfigRoutesFailClosedReq {
    doc /* REQ-DCDC-2: `server/http-plane/features/delimited-gateway/http-sse.ss` MUST bridge
           `GET/POST /v1/admin/config/*` directly to `make-dynamic-config-http-dispatch`,
           enforce fail-closed `403 Forbidden` Bearer token authorization when
           an `admin-token` is configured, and atomically publish a refreshed
           immutable catalog snapshot (`atomic-box-set!` release) on every
           successful `200 OK` configuration mutation or rollback. */
  }

  requirement def DelimitedControlWaitFreeHealthTelemetrySummaryReq {
    doc /* REQ-DCDC-3: `GET /health` and `GET /v1/telemetry` in
           `server/http-plane/features/delimited-gateway/` MUST expose a wait-free `dynamic_config`
           summary (`mounted`, `active_gen`, `default_model_id`,
           `active_model_count`, `active_models`, `bundle_digest`, `doctor_ok`)
           and read all gateway counters and lifecycle flags via native
           `:std/sync/atomic` (`acquire` fences) without mutating shared plain
           boxes unsafely across concurrent HTTP Actors. */
  }

  requirement def DelimitedControlEscapeSafeSerializedAdmissionReq {
    doc /* REQ-DCDC-4: `%with-serialized-big-admission!` in `http-sse.ss` MUST
           guard single-active-big-MoE admission (`max_in_flight_big <= 1`)
           under native `:std/sync/mutex-guard` (`with-owned-mutex-wait`) with
           escape-safe `dynamic-wind` cleanup and wait-free `:std/sync/atomic`
           high-watermark/disconnect telemetry (`atomic-fxbox`), preserving
           zero raw `mutex-lock!`/`mutex-unlock!` across all nineteen trees. */
  }

  requirement def DelimitedControlBackwardCompatibleGatewayContractReq {
    doc /* REQ-DCDC-5: `make-openai-sse-gateway` and `http-model-slot-from-req`
           MUST remain backward compatible with existing five-argument gateway
           construction and legacy box readers while attaching a live
           `DefaultConfigInterface.` `DynamicConfiguration` runtime by default
           and supporting optional `dynamic-config:` and `admin-token:` overrides. */
  }

  requirement def DelimitedControlSeparatedFormalVerificationReq {
    doc /* REQ-DCDC-6: Unbounded universal proofs (four-tier C3 precedence,
           `RecordDescription` framing, arbitrary-length hot-slot `Patch.frame`
           and `Obligation.stable`, `SharedCellRefinement` single-build
           refinement, `ComponentPublication.installChecked` permanence,
           unbounded `Nodup` catalog projection, dynamic resolution closure,
           and monotone high-watermark/generation progression) MUST be
           mechanized in Lean 4 directly on `tao3k/lean-poo` (`v4.34.0`),
           strictly separated from bounded multi-Actor concurrent interleavings
           verified in Quint with zero duplicated proof obligations. */
  }

  part def DelimitedControlGatewayConfigPlane {
    attribute planeName : String = "server/http-plane/features/delimited-gateway";
    attribute zeroHardcodedModelsRoute : Boolean = true;
    attribute zeroRawMutexOps : Boolean = true;
    attribute atomicSnapshotPublish : Boolean = true;
    attribute failClosedAdminConfigAuth : Boolean = true;
  }

  part delimitedControlGatewayConfigPlane : DelimitedControlGatewayConfigPlane;

  satisfy requirement DelimitedControlDynamicModelsCatalogReq
    by delimitedControlGatewayConfigPlane;
  satisfy requirement DelimitedControlAdminConfigRoutesFailClosedReq
    by delimitedControlGatewayConfigPlane;
  satisfy requirement DelimitedControlWaitFreeHealthTelemetrySummaryReq
    by delimitedControlGatewayConfigPlane;
  satisfy requirement DelimitedControlEscapeSafeSerializedAdmissionReq
    by delimitedControlGatewayConfigPlane;
  satisfy requirement DelimitedControlBackwardCompatibleGatewayContractReq
    by delimitedControlGatewayConfigPlane;
  satisfy requirement DelimitedControlSeparatedFormalVerificationReq
    by delimitedControlGatewayConfigPlane;
}
