// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: KontinuumComputePlaneExecutorLifecycle
// Feature:   Modular Three-Lane Compute-Plane Executor, Drain-Safe Async IO
//            Shutdown Barrier, QSBR-Preserving Delimited-Continuation Actor
//            Lifecycle, and Atomic Policy-Envelope Snapshot Publication.

package KontinuumComputePlaneExecutorLifecycle {
  private import ScalarValues::*;

  part def AsyncIoLanePool {
    attribute maxPrefetchLanes : Integer = 4;
    attribute channelCapacity : Integer = 256;
    attribute ioClosing : Boolean;
    attribute ioSubmitInFlight : Integer;
    attribute unwindProtectedLock : Boolean = true;
    attribute failClosedShutdownRejection : Boolean = true;
  }

  part def ContinuationActorScheduler {
    attribute closed : Boolean;
    attribute maxParkedActors : Integer;
    attribute waitFreeSuspendedCount : Boolean = true;
    attribute unwindProtectedLock : Boolean = true;
    attribute dirtyDrainDeterministicAbort : Boolean = true;
    attribute qsbrSnapshotPreservesPending : Boolean = true;
    attribute cloneDisarmsRollbackBeforePublish : Boolean = true;
  }

  part def AtomicPolicySnapshotFacade {
    attribute policyGeneration : Integer;
    attribute envelopeGeneration : Integer;
    attribute singleAtomicSnapshotBox : Boolean = true;
    attribute modularFilesUnderLineCap : Boolean = true;
    attribute zeroFfiAndZeroAny : Boolean = true;
  }

  part def ComputePlaneExecutorSystem {
    part ioLane : AsyncIoLanePool;
    part contLane : ContinuationActorScheduler;
    part facade : AtomicPolicySnapshotFacade;
  }

  requirement def <'REQ-CPEL-1'> DrainSafeAsyncIoSubmitAndShutdown {
    doc /* Lane B async IO admission serializes submission against shutdown via
           an atomic closing gate and in-flight submitter drain barrier so every
           submitted completion is either executed before worker exit or posted
           fail-closed with an error, with zero unposted completions and partial
           start rollback. */
  }

  requirement def <'REQ-CPEL-2'> QsbrSafeDirtyActorMemPressureDrain {
    doc /* Memory-pressure continuation draining snapshots candidates without
           prematurely removing pending actors from QSBR epoch tracking,
           deterministically aborts dirty invalidated actors so affine resources
           never leak, and counts only genuinely resumed actors. */
  }

  requirement def <'REQ-CPEL-3'> AtomicContinuationSchedulerShutdownAndLockSafety {
    doc /* Every continuation scheduler exposes an exact-once atomic shutdown
           fence that aborts and drops all parked affine resources, blocks
           post-close parking fail-closed, and guards every mutex critical
           section with unwind-protect. */
  }

  requirement def <'REQ-CPEL-4'> ExactOnceCloneAffineResourceConservation {
    doc /* Multi-shot continuation cloning verifies scheduler openness under the
           scheduler mutex before publishing the duplicate and disarms rollback
           on publish, preventing double-drops and post-close clone leaks. */
  }

  requirement def <'REQ-CPEL-5'> AtomicPolicySnapshotAndModularComputePlane {
    doc /* Concurrency policy and memory envelope publish atomically in a single
           immutable snapshot box with zero torn pairs, and the compute-plane
           executor is modularized cleanly below 800 lines per file with POO,
           tracked CLOS-MOP, and Std.Telemetry/Pipelines integration. */
  }
}
