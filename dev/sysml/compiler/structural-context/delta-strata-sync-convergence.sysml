// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane/features/microkernel-gateway
// Feature:   delta-strata-sync-convergence
//
// Structural SysML v2 requirements for Kontinuum's `Server.delta-strata` plane
// zero-raw-mutex convergence (all 15 residual raw-mutex files, 70 raw ops -> 0)
// directly onto native `:std/sync/{atomic,mutex-guard}`.

package KontinuumDeltaStrataSyncConvergence {
  private import ScalarValues::*;

  requirement def DeltaStrataZeroRawMutexPlaneClosureReq {
    doc /* REQ-DSSC-1: Every executable Scheme module under `server/http-plane/features/microkernel-gateway/`
           MUST contain zero raw `mutex-lock!` and zero raw `mutex-unlock!` calls,
           converging directly onto native `:std/sync/mutex-guard` and
           `:std/sync/atomic` with zero custom fan-out wrapper layers. */
  }

  requirement def DeltaStrataDelimitedEscapeMutexUnwindReq {
    doc /* REQ-DSSC-2: All critical sections across `epistemic-microkernel.ss`,
           `trap-syscall.ss`, `async-microkernel-wave.ss`, `subspace-head-bank.ss`,
           `subspace-head-bank-governor.ss`, `lookahead-plane.ss`,
           `unified-http-listener.ss`, `rest.ss`, `timeline-binding.ss`,
           `cartridge-plane.ss`, and `incremental-witness.ss` MUST execute under
           native `with-owned-mutex-wait` so both exceptions and SRFI-226
           delimited continuation escapes release ownership without deadlock. */
  }

  requirement def DeltaStrataAtomicBoxDclAndWaitFreeScorerReq {
    doc /* REQ-DSSC-3: Policy-cone Ascent Datalog compilation and write-once
           wavefront scorers in `runtime/residency/features/ascent-policy-cone/cone.ss`, `subspace-head-scorer.ss`,
           and `microkernel-serving.ss` MUST publish immutable snapshots via
           `:std/sync/atomic` `atomic-box` (`release`/`acquire` fences) and
           account per-token calls via wait-free `atomic-fxbox` increments. */
  }

  requirement def DeltaStrataLoopbackAdmissionRollbackAndAtomicLatchReq {
    doc /* REQ-DSSC-4: Loopback HTTP framing in `http-framing.ss` MUST guard
           active/peak connection admission under `with-owned-mutex-wait` with
           immediate rollback if worker thread creation throws, publish shutdown
           via `atomic-fxbox` (`release`/`acquire`), and count 503/408/400
           counters wait-free. */
  }

  requirement def DeltaStrataWaitFreeAtomicTempFileNoncesReq {
    doc /* REQ-DSSC-5: Atomic snapshot and cartridge writers in
           `timeline-binding.ss` and `cartridge-plane.ss` MUST allocate unique
           temporary-file sequence numbers via wait-free `atomic-fxbox` fetch-add
           without a global mutex. */
  }

  requirement def DeltaStrataSeparatedFormalVerificationReq {
    doc /* REQ-DSSC-6: Unbounded C3 sync precedence, typed RecordDescription
           frames, arbitrary-depth Patch/Obligation invariance,
           SharedCellRefinement single-build DCL refinement, ComponentPublication
           permanence, head-bank slot conservation, loopback admission rollback
           conservation, global nonce injectivity, and fifteen-module zero-raw-mutex
           closure MUST be mechanized in Lean 4 on `tao3k/lean-poo`, strictly
           separated from bounded multi-actor concurrent interleavings in Quint. */
  }

  part def DeltaStrataSyncArchitecture {
    attribute namespace : String = "server/http-plane/features/microkernel-gateway";
    attribute feature   : String = "delta-strata-sync-convergence";
    attribute leanSpec  : String = "dev/proofs/lean/DeltaStrataSyncSafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/delta_strata_sync_spec.qnt";
    attribute rawMutexLocks : Integer = 0;
    attribute rawMutexUnlocks : Integer = 0;
    attribute customFanoutWrapperLayers : Integer = 0;
    attribute convergedFiles : Integer = 15;
    attribute waitFreeAtomicDclCaches : Integer = 3;
    attribute waitFreeAtomicNonceProducers : Integer = 2;
  }

  part deltaStrataSyncSubstrate : DeltaStrataSyncArchitecture;

  requirement reqDsscZeroRawMutex      : DeltaStrataZeroRawMutexPlaneClosureReq;
  requirement reqDsscEscapeUnwind      : DeltaStrataDelimitedEscapeMutexUnwindReq;
  requirement reqDsscAtomicDclScorer   : DeltaStrataAtomicBoxDclAndWaitFreeScorerReq;
  requirement reqDsscLoopbackRollback  : DeltaStrataLoopbackAdmissionRollbackAndAtomicLatchReq;
  requirement reqDsscWaitFreeNonces    : DeltaStrataWaitFreeAtomicTempFileNoncesReq;
  requirement reqDsscSeparatedProofs   : DeltaStrataSeparatedFormalVerificationReq;

  satisfy reqDsscZeroRawMutex     by deltaStrataSyncSubstrate;
  satisfy reqDsscEscapeUnwind     by deltaStrataSyncSubstrate;
  satisfy reqDsscAtomicDclScorer  by deltaStrataSyncSubstrate;
  satisfy reqDsscLoopbackRollback by deltaStrataSyncSubstrate;
  satisfy reqDsscWaitFreeNonces   by deltaStrataSyncSubstrate;
  satisfy reqDsscSeparatedProofs  by deltaStrataSyncSubstrate;
}
