/*
 * Kontinuum DELC-GraphKV: Single-Authority Compiler Epistemic Sync Governor
 * & Total Zero-Raw-Mutex Non-Server Stack Closure (`REQ-DELC-39`).
 *
 * Modular SysML v2 domain package imported by `KontinuumDelcGraphKvEpistemicBackbone`.
 */

package KontinuumDelcCompilerEpistemicSync {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-39'> SingleAuthorityCompilerEpistemicSyncRequirement {
        doc /* Complete zero-raw-mutex convergence across ALL modules of `compiler/`
             * (`compiler/live-evolution/`, `compiler/stratum-graph-kv/`,
             * `compiler/ascent-scheduler/`, `compiler/extension-registry/`,
             * achieving `RAW_MUTEX_COMPILER = 0` and TOTAL ZERO raw mutexes across
             * the ENTIRE non-server repository `std/ + profiles/ + runtime/ +
             * reasoning/ + compiler/ + models/ + kernel/`) directly on native Gerbil
             * Actor and `:std/sync` (`atomic`, `mutex-guard`), mounted under Yuanxu
             * Feature `(stratum-graph-kv +compiler-sync-governor)`
             * (`CompilerSyncGovernorCoordinator.`, `CompilerEpistemicSyncContract`)
             * with strict `RUNTIME_IMPORTS_SERVER = 0` and `COMPILER_IMPORTS_SERVER = 0`:
             * (1) Release-ordered `atomic-box` `EpochHandle` publication BEFORE epoch
             *     counter advancement, wait-free `acquire` `epoch-store-current`,
             *     wait-free `eval-active-sha` fault clearing, and escape-safe
             *     `with-owned-mutex-wait` worker recreation and candidate admission
             *     (`compiler/live-evolution/objects.ss`).
             * (2) Acquire/release `atomic-box` lazy-once Ascent Datalog publication,
             *     wait-free immutable snapshot hash reads on memo hits, monotonic
             *     reset-epoch fencing rejecting stale post-reset insertions, bounded
             *     single-entry FIFO eviction eliminating 64-entry cache-wipe cliffs,
             *     and mathematically injective length-prefixed canonical EDB keys
             *     (`compiler/stratum-graph-kv/ascent-live.ss`).
             * (3) Acquire/release cached Ascent program compilation with full
             *     transitive cycle and dead-override detection (`relations.ss`) plus
             *     fail-closed graph construction, self-cycle rejection, and finite
             *     threshold guards (`compiler/stratum-graph-kv/objects.ss`).
             * (4) Owned-mutex serialized Ascent incremental scheduler updates paired
             *     with wait-free acquire/release `atomic-box` result snapshots and
             *     shared compiled Datalog program caching (`ascent-scheduler/objects.ss`).
             * (5) Unwind-safe reverse-order cleanup of every native C11/EMMU plan
             *     resource (`seqs`, `masks`, `root`, `bctx`, `arena`, `model`) on both
             *     normal return and fault unwind, non-positive batch rejection, and
             *     cached Ascent admissibility compilation (`extension-registry/objects.ss`). */
    }

    requirement <'REQ-DELC-39'> reqDelc39 : SingleAuthorityCompilerEpistemicSyncRequirement;

    calc def SingleAuthorityCompilerEpistemicSyncSafe {
        in parallelCompilerSyncEngines : Integer;
        in rawCompilerMutexCount : Integer;
        in rawNonServerStackMutexCount : Integer;
        in yuanxuFeatureMounted : Boolean;
        in handlePublishedBeforeEpochAdvance : Boolean;
        in waitFreeMemoHitAndEpochResetFenced : Boolean;
        in boundedFifoEvictionAndInjectiveKey : Boolean;
        in acquireReleaseCompilerOraclePublish : Boolean;
        in unwindSafeNativePlanResourceCleanup : Boolean;
        in tornEpochOrOracleReadCount : Integer;
        in stalePostResetInsertOrKeyCollisionCount : Integer;
        in leakedNativePlanResourceCount : Integer;
        in maxLockNestingDepth : Integer;
        return ok : Boolean =
            (parallelCompilerSyncEngines == 0) and
            (rawCompilerMutexCount == 0) and
            (rawNonServerStackMutexCount == 0) and
            yuanxuFeatureMounted and
            handlePublishedBeforeEpochAdvance and
            waitFreeMemoHitAndEpochResetFenced and
            boundedFifoEvictionAndInjectiveKey and
            acquireReleaseCompilerOraclePublish and
            unwindSafeNativePlanResourceCleanup and
            (tornEpochOrOracleReadCount == 0) and
            (stalePostResetInsertOrKeyCollisionCount == 0) and
            (leakedNativePlanResourceCount == 0) and
            (maxLockNestingDepth <= 1);
    }

    calc def Audit {
        attribute p39SingleAuthorityCompilerEpistemicSync : Boolean =
            SingleAuthorityCompilerEpistemicSyncSafe(0, 0, 0, true, true, true, true, true, true, 0, 0, 0, 1);

        attribute n81RejectRawCompilerMutexOrParallelEngine : Boolean =
            not SingleAuthorityCompilerEpistemicSyncSafe(1, 6, 6, true, true, true, true, true, true, 0, 0, 0, 1);
        attribute n82RejectTornEpochOrStaleResetKeyCollision : Boolean =
            not SingleAuthorityCompilerEpistemicSyncSafe(0, 0, 0, true, false, false, false, true, true, 1, 1, 0, 1);
        attribute n83RejectUnfencedOracleOrNativePlanLeak : Boolean =
            not SingleAuthorityCompilerEpistemicSyncSafe(0, 0, 0, true, true, true, true, false, false, 1, 0, 1, 2);

        return passed : Boolean =
            p39SingleAuthorityCompilerEpistemicSync and
            n81RejectRawCompilerMutexOrParallelEngine and
            n82RejectTornEpochOrStaleResetKeyCollision and
            n83RejectUnfencedOracleOrNativePlanLeak;
    }
}
