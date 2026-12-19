// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Single-Authority Std Epistemic Sync Governor and Total Zero-Raw-Mutex Std Closure

package KontinuumDelcStdEpistemicSync {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-35'> SingleAuthorityStdEpistemicSyncRequirement {
        doc /* Single-Authority Std Epistemic Sync Governor & Total Zero-Raw-Mutex Std Tree Closure:
             * (1) `std/algorithms/epistemic-sync-governor.ss` mounted via Yuanxu Feature
             *     `(algorithms +epistemic-sync-governor)` (`EpistemicSyncGovernorCoordinator.`,
             *     `StdEpistemicSyncFeatureContract`) together with all stateful `std/algorithms/*`
             *     and `std/contracts/protocols.ss` completes total native Gerbil Actor and
             *     `:std/sync` convergence across BOTH `std/` and `runtime/` (`RAW_MUTEX_STD = 0`,
             *     `RAW_MUTEX_RUNTIME = 0`, `RUNTIME_IMPORTS_SERVER = 0`);
             * (2) `std/algorithms/latent-micro-propagator.ss` MUST run its persistent overlap
             *     Actor on native `:std/sync/mutex-guard` (`with-owned-mutex-wait` +
             *     `owned-mutex-wait!`) with exception-isolated wave completion (zero join
             *     deadlock), monotonic once-closed latch (forbidding post-close resurrection),
             *     wave-matched result delivery, and synchronized overlap telemetry;
             * (3) `std/algorithms/epistemic-tlb-slab.ss` MUST eliminate the raw-mutex fallback,
             *     serialize concurrent per-slot seqlock writers lock-free via atomic even-to-odd
             *     CAS with unwind-safe even commit, protect probation-to-graduated state updates
             *     under the slot seqlock, and execute an acquire fence before the closing seqlock
             *     check on hot probes;
             * (4) `std/algorithms/{content-packstore,epistemic-slab-packstore,epistemic-decision-packstore}.ss`
             *     MUST allocate temp paths via wait-free atomic counters, bound directory commit
             *     serialization to a fixed-size striped owned-mutex table (zero unbounded map
             *     growth), and enforce `lstat` no-follow regular-file and bounded-size I/O on
             *     all reads and atomic writes;
             * (5) `std/algorithms/residency-vm.ss` MUST reject negative `file-off` and negative
             *     `new-budget` fail-closed, attach only regular shard files, invoke telemetry
             *     callbacks strictly outside the VM mutex (flat lock depth), and reset resident
             *     slot counters cleanly on close;
             * (6) `std/algorithms/{epistemic-fabric-governor,epistemic-state-algebra}.ss` and
             *     `std/contracts/protocols.ss` MUST migrate all write locks and bundle activation
             *     to native `with-owned-mutex-wait`, enforce acquire/release seqlock fences,
             *     drain in-flight writers during exact-once close, and reject post-close revocations. */
    }

    requirement <'REQ-DELC-35'> reqDelc35 : SingleAuthorityStdEpistemicSyncRequirement;

    calc def SingleAuthorityStdEpistemicSyncSafe {
        in parallelStdSyncEngines : Integer;
        in rawStdMutexCount : Integer;
        in rawRuntimeMutexCount : Integer;
        in epistemicSyncFeatureMounted : Boolean;
        in overlapActorNoDeadlockOrResurrection : Boolean;
        in tlbCasSeqlockAndAcquireFenceSafe : Boolean;
        in packstoreNoFollowBoundedAndFixedStripes : Boolean;
        in residencyVmBoundsOffLockStatsAndCleanClose : Boolean;
        in fabricAlgebraDrainedCloseAndBundleGuardSafe : Boolean;
        in overlapJoinDeadlockOrZombieCount : Integer;
        in tlbTornConcurrentWriteCount : Integer;
        in packstoreSymlinkOrUnboundedLockLeakCount : Integer;
        in residencyVmNegOffsetOrCallbackInversionCount : Integer;
        in undrainedCloseOrDuplicateBundleCount : Integer;
        in activeDirLockStripes : Integer;
        in maxDirLockStripes : Integer;
        return ok : Boolean =
            (parallelStdSyncEngines == 0) and
            (rawStdMutexCount == 0) and
            (rawRuntimeMutexCount == 0) and
            epistemicSyncFeatureMounted and
            overlapActorNoDeadlockOrResurrection and
            tlbCasSeqlockAndAcquireFenceSafe and
            packstoreNoFollowBoundedAndFixedStripes and
            residencyVmBoundsOffLockStatsAndCleanClose and
            fabricAlgebraDrainedCloseAndBundleGuardSafe and
            (overlapJoinDeadlockOrZombieCount == 0) and
            (tlbTornConcurrentWriteCount == 0) and
            (packstoreSymlinkOrUnboundedLockLeakCount == 0) and
            (residencyVmNegOffsetOrCallbackInversionCount == 0) and
            (undrainedCloseOrDuplicateBundleCount == 0) and
            (activeDirLockStripes > 0) and
            (activeDirLockStripes <= maxDirLockStripes);
    }

    calc def Audit {
        attribute p35SingleAuthorityStdEpistemicSync : Boolean =
            SingleAuthorityStdEpistemicSyncSafe(0, 0, 0, true, true, true, true, true, true, 0, 0, 0, 0, 0, 64, 64);

        attribute n75RejectRawStdMutexOrParallelSyncEngine : Boolean =
            not SingleAuthorityStdEpistemicSyncSafe(1, 20, 0, true, true, true, true, true, true, 0, 0, 0, 0, 0, 64, 64);
        attribute n76RejectOverlapDeadlockTlbTearOrPackstoreSymlink : Boolean =
            not SingleAuthorityStdEpistemicSyncSafe(0, 0, 0, true, false, false, false, true, true, 1, 1, 1, 0, 0, 64, 64);
        attribute n77RejectNegVmOffsetUndrainedCloseOrUnboundedStripes : Boolean =
            not SingleAuthorityStdEpistemicSyncSafe(0, 0, 0, true, true, true, true, false, false, 0, 0, 0, 1, 1, 128, 64);

        return passed : Boolean =
            p35SingleAuthorityStdEpistemicSync and
            n75RejectRawStdMutexOrParallelSyncEngine and
            n76RejectOverlapDeadlockTlbTearOrPackstoreSymlink and
            n77RejectNegVmOffsetUndrainedCloseOrUnboundedStripes;
    }
}
