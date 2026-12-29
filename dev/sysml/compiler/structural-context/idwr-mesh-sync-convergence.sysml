// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane/features/cluster-gateway
// Feature:   idwr-mesh-sync-convergence
//
// Structural SysML v2 requirements for Kontinuum's `Server.idwr-mesh` plane
// zero-raw-mutex convergence (all twenty-one residual raw-mutex modules, 129
// raw ops -> 0) and nineteen-tree repository-wide native `:std/sync/*` closure.

package KontinuumIdwrMeshSyncConvergence {
  private import ScalarValues::*;

  requirement def IdwrMeshZeroRawMutexRepoClosureReq {
    doc /* REQ-IMSC-1: Every executable Scheme module under `server/http-plane/features/cluster-gateway/`
           and across all nineteen repository trees MUST contain zero raw
           `mutex-lock!` and zero raw `mutex-unlock!` calls, converging directly
           onto native `:std/sync/mutex-guard` and `:std/sync/atomic` with zero
           custom fan-out wrapper layers. */
  }

  requirement def IdwrMeshBpeCacheUnwindAndOutOfLockGcReq {
    doc /* REQ-IMSC-2: All four critical sections in `gguf-tokenizer.ss`
           (`acquire-gguf-bpe-tables`, `release-gguf-bpe-tables!`, and
           `gguf-tok-cache-stats`) MUST execute under native
           `with-owned-mutex-wait`, closing unprotected lock leaks while keeping
           disk loads and `(##gc)` strictly outside `*gguf-bpe-cache-mutex*`. */
  }

  requirement def IdwrMeshWaitFreeAscentAndAtomicFsSeqReq {
    doc /* REQ-IMSC-3: Compiled Datalog program singletons across
           `ascent-cluster-governance.ss`, `ascent-traffic-governance.ss`, and
           `ascent-tenant-health-governance.ss`, plus lazy protocol-registry
           initialization in `distributed-cache-affinity.ss`, MUST use
           `:std/sync/atomic` `atomic-box` (`acquire`/`release`) with
           `with-owned-mutex-wait` cold-start fallback; `%next-atomic-tmp-path`
           MUST use wait-free `atomic-fxbox-add!` (`acq-rel`) with zero mutex. */
  }

  requirement def IdwrMeshAuthReloadMonotonicAndRegistryAtomicVersionReq {
    doc /* REQ-IMSC-4: `packstore-tenant-auth-policy.ss` MUST compute omitted
           auto-incremented policy versions strictly inside
           `with-owned-mutex-wait`, eliminating concurrent HTTP/SIGHUP reload
           TOCTOU duplicates; `protocol-registry.ss` and
           `packstore-daemon-lifecycle.ss` MUST expose wait-free `acquire`
           readers (`protocol-registry-version`, `gateway-lifecycle-draining?`)
           backed by `release` atomic publication under `with-owned-mutex-wait`. */
  }

  requirement def IdwrMeshPlasDelimitedEscapeAndRankedLocksReq {
    doc /* REQ-IMSC-5: All critical sections across `plas-serving-router.ss`,
           `plas-policy-evolution.ss`, `mesh-predictive-stress.ss`,
           `mesh-wormhole-attractor.ss`, `universal-spectral-basis.ss`,
           `spectral-cluster-router.ss`, and `cross-model-emmu-transfer.ss`
           MUST execute under native `with-owned-mutex-wait` (closing SRFI-226
           delimited continuation-escape deadlocks) and strictly preserve the
           acyclic lock rank hierarchy `gpu-mutex` (rank 0) < `state-mtx` (rank 1). */
  }

  requirement def IdwrMeshSeparatedFormalVerificationReq {
    doc /* REQ-IMSC-6: Unbounded C3 sync precedence, typed RecordDescription
           frames, arbitrary-depth Patch/Obligation invariance,
           SharedCellRefinement singleton refinement, ComponentPublication
           permanence, unbounded atomic-fx sequence injectivity, auto-version
           monotonicity, lock-rank acyclicity, and nineteen-tree repo-wide
           closure MUST be mechanized in Lean 4 on `tao3k/lean-poo`, strictly
           separated from bounded multi-Actor concurrent interleavings in Quint. */
  }

  part def IdwrMeshSyncArchitecture {
    attribute namespace : String = "server/http-plane/features/cluster-gateway";
    attribute feature   : String = "idwr-mesh-sync-convergence";
    attribute leanSpec  : String = "dev/proofs/lean/IdwrMeshSyncSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/idwr_mesh_sync_spec.qnt";
    attribute rawMutexLocks : Integer = 0;
    attribute rawMutexUnlocks : Integer = 0;
    attribute customFanoutWrapperLayers : Integer = 0;
    attribute convergedModules : Integer = 21;
    attribute repoWideZeroRawMutexTrees : Integer = 19;
    attribute waitFreeAtomicSingletons : Integer = 7;
    attribute waitFreeAtomicFxCounters : Integer = 2;
  }

  part idwrMeshSyncSubstrate : IdwrMeshSyncArchitecture;

  requirement reqImscZeroRawMutex      : IdwrMeshZeroRawMutexRepoClosureReq;
  requirement reqImscBpeCacheUnwind    : IdwrMeshBpeCacheUnwindAndOutOfLockGcReq;
  requirement reqImscWaitFreeAscent    : IdwrMeshWaitFreeAscentAndAtomicFsSeqReq;
  requirement reqImscAuthAndRegistry   : IdwrMeshAuthReloadMonotonicAndRegistryAtomicVersionReq;
  requirement reqImscPlasRankedLocks   : IdwrMeshPlasDelimitedEscapeAndRankedLocksReq;
  requirement reqImscSeparatedProofs   : IdwrMeshSeparatedFormalVerificationReq;

  satisfy reqImscZeroRawMutex    by idwrMeshSyncSubstrate;
  satisfy reqImscBpeCacheUnwind  by idwrMeshSyncSubstrate;
  satisfy reqImscWaitFreeAscent  by idwrMeshSyncSubstrate;
  satisfy reqImscAuthAndRegistry by idwrMeshSyncSubstrate;
  satisfy reqImscPlasRankedLocks by idwrMeshSyncSubstrate;
  satisfy reqImscSeparatedProofs by idwrMeshSyncSubstrate;
}
