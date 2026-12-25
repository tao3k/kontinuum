// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.SysML.Server.MeshGatewaySyncLifecycle
// Feature: Structural contract for modular dual-model serving gateway native std/sync
//   convergence, exception-safe GPU/EMMU locking, off-lock SSE streaming, bounded
//   four-state CAS HTTP lifecycle, tear-free telemetry snapshots, and fail-closed
//   input and verdict firewalls.

package KontinuumMeshGatewaySyncLifecycle {
  private import ScalarValues::*;

  requirement def MeshGatewaySyncLifecycleReqDef {
    doc /* Modular dual-model serving gateway safety invariants. */
  }

  requirement <'REQ-MGW-1'> exceptionSafeMutexGuard : MeshGatewaySyncLifecycleReqDef {
    doc /* Zero raw mutex-lock calls; all GPU and EMMU critical sections use native std/sync/mutex-guard so exceptions never abandon gpu-mutex. */
  }

  requirement <'REQ-MGW-2'> offLockSseStreaming : MeshGatewaySyncLifecycleReqDef {
    doc /* Decoded SSE response pieces are flushed to the TCP client strictly after releasing gpu-mutex so slow clients cannot starve the GPU critical section. */
  }

  requirement <'REQ-MGW-3'> boundedCasHttpLifecycle : MeshGatewaySyncLifecycleReqDef {
    doc /* Four-state atomic CAS HTTP lifecycle prevents double-start socket leaks and post-close resurrection while capping concurrent active client handlers with saturating floor-at-zero decrement. */
  }

  requirement <'REQ-MGW-4'> tearFreeAtomicTelemetry : MeshGatewaySyncLifecycleReqDef {
    doc /* Gateway telemetry is published as an immutable atomic snapshot guaranteeing totalRequests == servedQwen + servedGemma, monotonic peaks, anti-monotonic headroom, and zero reloads. */
  }

  requirement <'REQ-MGW-5'> failClosedInputAndVerdictFirewall : MeshGatewaySyncLifecycleReqDef {
    doc /* Chat and EMMU routes validate model, session IDs, prompt length, token bounds, and strict absorb/reject feedback verdicts fail-closed before mutating state or opening SSE streams. */
  }

  requirement <'REQ-MGW-6'> reverseOrderPartialInitRollback : MeshGatewaySyncLifecycleReqDef {
    doc /* Partial initialization failures unwind every already-opened subsystem and writer lock in reverse order with zero resource leaks, across modular single-responsibility files below 600 lines. */
  }

  requirement <'REQ-MGW-7'> profileDrivenDynamicModelCatalog : MeshGatewaySyncLifecycleReqDef {
    doc /* Active serving models, /v1/models, /health, /v1/profiles, and model slot selection resolve dynamically from profiles/inference without hardcoded model literals in response builders. */
  }

  part def MeshGatewayCodecModule {
    attribute maxLines : Integer = 500;
    attribute rawMutexCount : Integer = 0;
  }

  part def MeshGatewayStateModule {
    attribute maxLines : Integer = 600;
    attribute rawMutexCount : Integer = 0;
    attribute usesNativeStdSyncAtomic : Boolean = true;
    attribute usesNativeStdSyncMutexGuard : Boolean = true;
  }

  part def MeshGatewayExecModule {
    attribute maxLines : Integer = 500;
    attribute rawMutexCount : Integer = 0;
    attribute profileDrivenLoader : Boolean = true;
    attribute streamsSseOffLock : Boolean = true;
  }

  part def MeshGatewayRoutesModule {
    attribute maxLines : Integer = 500;
    attribute rawMutexCount : Integer = 0;
    attribute streamsSseOffLock : Boolean = true;
  }

  part def MeshGatewayFacadeModule {
    attribute maxLines : Integer = 300;
    attribute rawMutexCount : Integer = 0;
    attribute eagerPooMaterialized : Boolean = true;
  }

  part def ModularMeshGatewaySystem {
    part codecMod  : MeshGatewayCodecModule;
    part stateMod  : MeshGatewayStateModule;
    part execMod   : MeshGatewayExecModule;
    part routesMod : MeshGatewayRoutesModule;
    part facadeMod : MeshGatewayFacadeModule;
  }

  verification def MeshGatewaySyncLifecycleVerification {
    subject gateway : ModularMeshGatewaySystem;
    objective {
      verify requirement : MeshGatewaySyncLifecycleReqDef;
    }
  }
}
