// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane
// Feature:   http-plane-sync-convergence
//
// Structural SysML v2 requirements for Kontinuum's `Server.http-plane` plane
// zero-raw-mutex convergence (all twelve residual raw-mutex modules, 69 raw ops
// -> 0) directly onto native `:std/sync/{atomic,mutex-guard}`.

package KontinuumHttpPlaneSyncConvergence {
  private import ScalarValues::*;

  requirement def HttpPlaneZeroRawMutexPlaneClosureReq {
    doc /* REQ-HPSC-1: Every executable Scheme module under `server/http-plane/`
           MUST contain zero raw `mutex-lock!` and zero raw `mutex-unlock!` calls,
           converging directly onto native `:std/sync/mutex-guard` and
           `:std/sync/atomic` with zero custom fan-out wrapper layers. */
  }

  requirement def HttpPlaneDelimitedEscapeAndUnprotectedLockClosureReq {
    doc /* REQ-HPSC-2: Critical sections across `causal-abduction-bridge.ss`,
           `decision-collapse-coordinator.ss`, and all ten EMMU serving adapters
           MUST execute under native `with-owned-mutex-wait`, eliminating the
           unprotected `qdig` sequence lock leak and `with-catch`-only SRFI-226
           delimited continuation-escape deadlocks. */
  }

  requirement def HttpPlaneWaitFreeAtomicSingletonPublicationReq {
    doc /* REQ-HPSC-3: Steady-state singleton lookups in `causal-abduction-bridge.ss`
           and all ten EMMU serving adapters MUST read from `:std/sync/atomic`
           `atomic-box` with `acquire` ordering (zero mutex acquisition on the
           hot path) and publish cold-start/reset values with `release` ordering
           inside `with-owned-mutex-wait`. */
  }

  requirement def HttpPlanePairedAtomicSnapshotAndOutOfLockDrainReq {
    doc /* REQ-HPSC-4: Dual-state EMMU serving adapters
           (`emmu-resumable-silicon-serving.ss`, `emmu-distributed-protocol-serving.ss`,
           `emmu-durable-checkpoint-serving.ss`) MUST publish their paired
           resources as ONE immutable pair inside ONE `atomic-box` so wait-free
           readers never observe torn state, and `reset-emmu-resumable-silicon-serving!`
           MUST drain the retired silicon bank strictly outside `*rsb-serving-mu*`. */
  }

  requirement def HttpPlaneFlatLockDepthDependencyResolutionReq {
    doc /* REQ-HPSC-5: Dependent EMMU serving adapters
           (`emmu-distributed-handoff-serving.ss`, `emmu-federated-reconciler-serving.ss`,
           `emmu-topology-governor-serving.ss`, `emmu-federated-bloom-serving.ss`)
           MUST resolve upstream bridge and audit singletons strictly BEFORE
           entering their local `with-owned-mutex-wait`, enforcing flat lock
           depth at most one with zero cross-adapter lock nesting. */
  }

  requirement def HttpPlaneSeparatedFormalVerificationReq {
    doc /* REQ-HPSC-6: Unbounded C3 sync precedence, typed RecordDescription
           frames, arbitrary-depth Patch/Obligation invariance,
           SharedCellRefinement singleton refinement, ComponentPublication
           permanence, paired-snapshot zero-torn-read invariance, flat lock-depth
           acyclicity, global `qdig` injectivity, and twelve-module plane closure
           MUST be mechanized in Lean 4 on `tao3k/lean-poo`, strictly separated
           from bounded multi-actor concurrent interleavings in Quint. */
  }

  part def HttpPlaneSyncArchitecture {
    attribute namespace : String = "server/http-plane";
    attribute feature   : String = "http-plane-sync-convergence";
    attribute leanSpec  : String = "dev/proofs/lean/HttpPlaneSyncSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/http_plane_sync_spec.qnt";
    attribute rawMutexLocks : Integer = 0;
    attribute rawMutexUnlocks : Integer = 0;
    attribute customFanoutWrapperLayers : Integer = 0;
    attribute convergedFiles : Integer = 12;
    attribute waitFreeSingletonAdapters : Integer = 11;
    attribute pairedAtomicSnapshotAdapters : Integer = 3;
    attribute flatLockDependencyAdapters : Integer = 4;
  }

  part httpPlaneSyncSubstrate : HttpPlaneSyncArchitecture;

  requirement reqHpscZeroRawMutex        : HttpPlaneZeroRawMutexPlaneClosureReq;
  requirement reqHpscEscapeUnwind        : HttpPlaneDelimitedEscapeAndUnprotectedLockClosureReq;
  requirement reqHpscWaitFreeSingletons  : HttpPlaneWaitFreeAtomicSingletonPublicationReq;
  requirement reqHpscPairedSnapshots     : HttpPlanePairedAtomicSnapshotAndOutOfLockDrainReq;
  requirement reqHpscFlatLockDepth       : HttpPlaneFlatLockDepthDependencyResolutionReq;
  requirement reqHpscSeparatedProofs     : HttpPlaneSeparatedFormalVerificationReq;

  satisfy reqHpscZeroRawMutex       by httpPlaneSyncSubstrate;
  satisfy reqHpscEscapeUnwind       by httpPlaneSyncSubstrate;
  satisfy reqHpscWaitFreeSingletons by httpPlaneSyncSubstrate;
  satisfy reqHpscPairedSnapshots    by httpPlaneSyncSubstrate;
  satisfy reqHpscFlatLockDepth      by httpPlaneSyncSubstrate;
  satisfy reqHpscSeparatedProofs    by httpPlaneSyncSubstrate;
}
