// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Single-Authority Runtime Config Governance and EMMU-KV Fabric Session Planes

package KontinuumDelcConfigAndEmmuKvPlanes {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-29'> SingleAuthorityRuntimeConfigGovernanceRequirement {
        doc /* Single-Authority Runtime Config Governance, Atomic Hot-Reload & Zero-Raw-Mutex Convergence:
             * (1) `runtime/config/governed-reload.ss` and `runtime/config/config-guard.ss` mounted via
             *     Yuanxu Feature `(config +governed-reload)` (`ConfigGovernanceCoordinator.`,
             *     `ConfigGovernedReloadFeatureContract`) constitute the sole authoritative live
             *     configuration reload and evolution plane built natively on Gerbil Actor and
             *     `:std/sync` with strict `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes
             *     across all modules in `runtime/config/`;
             * (2) `dynamic-config-{codec,state,io}.ss` MUST enforce `retired-slots` tombstones and
             *     post-composition `cold-slots` immutability across ALL hot-swap paths (JSON, Scheme
             *     constant and computed overlays, Evolution, UserCase, and Shadow candidates), confine
             *     all directory interface paths strictly within `config-dir`, and return fail-closed
             *     HTTP status responses on unknown/retired domains or unconfigured directories;
             * (3) `dynamic-config-eval-shadow-candidate` and `dynamic-config-promote-if-gen!` MUST
             *     bind every shadow snapshot with an unforgeable module seal plus exact
             *     `(canonical-domain, base-gen, runtime-handle)` provenance, rejecting forged,
             *     cross-domain, cross-runtime, or stale-generation promotions fail-closed;
             * (4) `dynamic-config-rollback!` MUST advance generation strictly monotonically while
             *     discarding the rolled-back head (`historyLen' = historyLen - 1`) so repeated
             *     rollbacks traverse strictly backward with zero bad-config resurrection;
             * (5) `cli-bridge.ss` MUST publish `(rt, gen, proto, desc)` as ONE immutable snapshot
             *     through a single acquire/release atomic box per domain (zero torn reads) with
             *     lock-free atomic throttling and generation-flip refresh on programmatic reloads;
             * (6) `config-evolution.ss` MUST synchronize governor and winner-table state unwind-safely,
             *     validate non-negative bounded host jitter (`0 <= jitter <= 15`) and scores, enforce
             *     strictly monotonic best-score persistence, and write evolution leaves atomically
             *     via confined temp-file rename. */
    }

    requirement <'REQ-DELC-29'> reqDelc29 : SingleAuthorityRuntimeConfigGovernanceRequirement;

    calc def SingleAuthorityRuntimeConfigGovernanceSafe {
        in parallelServerConfigEngines : Integer;
        in rawUnguardedMutexCount : Integer;
        in governedReloadFeatureMounted : Boolean;
        in schemeColdAndRetiredGuarded : Boolean;
        in shadowSealDomainGenBound : Boolean;
        in rollbackNonResurrecting : Boolean;
        in singleAtomicServeSnapshotSafe : Boolean;
        in monotonicEvolutionWinnerSafe : Boolean;
        in pathConfinementSafe : Boolean;
        in coldSlotMutationCount : Integer;
        in forgedShadowPromoteCount : Integer;
        in badConfigResurrectionCount : Integer;
        in tornServeSnapshotCount : Integer;
        in winnerScoreRegressionCount : Integer;
        in trialsTotal : Integer;
        in trialsPromoted : Integer;
        in trialsRolledBack : Integer;
        in trialsContractRejected : Integer;
        in trialsStaleConflict : Integer;
        return ok : Boolean =
            (parallelServerConfigEngines == 0) and
            (rawUnguardedMutexCount == 0) and
            governedReloadFeatureMounted and
            schemeColdAndRetiredGuarded and
            shadowSealDomainGenBound and
            rollbackNonResurrecting and
            singleAtomicServeSnapshotSafe and
            monotonicEvolutionWinnerSafe and
            pathConfinementSafe and
            (coldSlotMutationCount == 0) and
            (forgedShadowPromoteCount == 0) and
            (badConfigResurrectionCount == 0) and
            (tornServeSnapshotCount == 0) and
            (winnerScoreRegressionCount == 0) and
            (trialsPromoted >= 0) and
            (trialsRolledBack >= 0) and
            (trialsContractRejected >= 0) and
            (trialsStaleConflict >= 0) and
            ((trialsPromoted + trialsRolledBack + trialsContractRejected + trialsStaleConflict) == trialsTotal);
    }

    requirement def <'REQ-DELC-31'> SingleAuthorityEmmuKvFabricSessionRequirement {
        doc /* Single-Authority EMMU-KV Fabric Session, Zero-Raw-Mutex Storage/Transport & Atomic Epoch-Ledger Convergence:
             * (1) `runtime/emmu-kv/fabric-session.ss` mounted via Yuanxu Feature `(emmu-kv +fabric-session)`
             *     (`EmmuKvFabricSessionCoordinator.`, `EmmuKvFabricSessionFeatureContract`) completes full
             *     native Gerbil Actor and `:std/sync` convergence across the entire `runtime/emmu-kv/`
             *     tree with strict `RUNTIME_IMPORTS_SERVER=0` and ZERO raw unguarded mutexes across every
             *     module in `runtime/emmu-kv/`;
             * (2) `delc-graph-session.ss` MUST capture all mutable session counters inside an owned-mutex
             *     critical section in `delc-projection-telemetry-hash` so concurrent actors never observe
             *     torn `(steps, nodes, invalidations)` snapshots;
             * (3) `still-arena-ops.ss` MUST record owned file paths at `still-arena-open`, clear `'mem`
             *     buffer references on exact-once CAS close, and unlink ONLY the slot-owned file path when
             *     the exact-once close CAS wins on a `'file` slot (blocking unowned and double unlink);
             * (4) `profile-bundle.ss` MUST enforce strictly monotonic high-water generation advancement
             *     (`generation > maxGen`), single-step non-resurrecting rollback (`canRollback` cleared on
             *     rollback), and zero inactive-slot ticket overlap before overwriting;
             * (5) `container-lineage-ops.ss` MUST read epoch ledgers without following symlinks (`lstat`)
             *     and serialize `epoch-ledger-persist!` read-check-rename under an owned mutex with a
             *     lock-free atomic temp-sequence counter so concurrent writers can never regress epochs;
             * (6) `spec-memo-index.ss` and `epoch-continuation-ring.ss` MUST expose wait-free exact-once
             *     atomic close latches, clear retained slot vectors and `live-traces` to zero on destroy,
             *     and strictly bounds-check `forced-toks` slices inside `smt-h21-compact-batch-native!`;
             * (7) `offheap-tcp-lane.ss`, `delc-zero-trust-ensemble.ss`, `epistemic-arena.ss`,
             *     `emmu-slab-storage.ss`, `tier-disk-store.ss`, and `branch-steal-table.ss` MUST execute
             *     all lock and condition-variable waits via `:std/sync/mutex-guard` (`with-owned-mutex-wait`,
             *     `%cv-wait-relock!`, `%cv-broadcast!`). */
    }

    requirement <'REQ-DELC-31'> reqDelc31 : SingleAuthorityEmmuKvFabricSessionRequirement;

    calc def SingleAuthorityEmmuKvFabricSessionSafe {
        in parallelFabricEngines : Integer;
        in rawEmmuKvMutexCount : Integer;
        in fabricSessionFeatureMounted : Boolean;
        in telemetryLockedTearFree : Boolean;
        in arenaUnlinkOwnershipVerified : Boolean;
        in profileBundleMonotonicNonResurrecting : Boolean;
        in epochLedgerSerializedNoFollow : Boolean;
        in memoAndRingWaitFreeBoundsSafe : Boolean;
        in tcpLaneOwnedCondvarSafe : Boolean;
        in tornTelemetryCount : Integer;
        in unownedUnlinkCount : Integer;
        in bundleResurrectionOrDowngradeCount : Integer;
        in epochRegressionCount : Integer;
        in forcedTokOobCount : Integer;
        in retainedSlotsAfterDestroy : Integer;
        in activeTickets : Integer;
        in inactiveTicketsOnOverwrite : Integer;
        return ok : Boolean =
            (parallelFabricEngines == 0) and
            (rawEmmuKvMutexCount == 0) and
            fabricSessionFeatureMounted and
            telemetryLockedTearFree and
            arenaUnlinkOwnershipVerified and
            profileBundleMonotonicNonResurrecting and
            epochLedgerSerializedNoFollow and
            memoAndRingWaitFreeBoundsSafe and
            tcpLaneOwnedCondvarSafe and
            (tornTelemetryCount == 0) and
            (unownedUnlinkCount == 0) and
            (bundleResurrectionOrDowngradeCount == 0) and
            (epochRegressionCount == 0) and
            (forcedTokOobCount == 0) and
            (retainedSlotsAfterDestroy == 0) and
            (activeTickets >= 0) and
            (inactiveTicketsOnOverwrite == 0);
    }

    calc def Audit {
        attribute p29SingleAuthorityRuntimeConfigGovernance : Boolean =
            SingleAuthorityRuntimeConfigGovernanceSafe(0, 0, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 10, 3, 4, 2, 1);
        attribute p31SingleAuthorityEmmuKvFabricSession : Boolean =
            SingleAuthorityEmmuKvFabricSessionSafe(0, 0, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 0, 4, 0);

        attribute n61RejectRawConfigMutexOrParallelEngine : Boolean =
            not SingleAuthorityRuntimeConfigGovernanceSafe(1, 13, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 10, 3, 4, 2, 1);
        attribute n62RejectSchemeColdSlotBypassOrForgedShadowPromote : Boolean =
            not SingleAuthorityRuntimeConfigGovernanceSafe(0, 0, true, false, false, true, true, true, false, 1, 1, 0, 0, 0, 10, 3, 4, 2, 1);
        attribute n63RejectRollbackResurrectionTornCacheOrWinnerRegression : Boolean =
            not SingleAuthorityRuntimeConfigGovernanceSafe(0, 0, true, true, true, false, false, false, true, 0, 0, 1, 1, 1, 10, 3, 4, 2, 2);
        attribute n66RejectRawEmmuKvMutexOrParallelFabricEngine : Boolean =
            not SingleAuthorityEmmuKvFabricSessionSafe(1, 22, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 0, 0, 0);
        attribute n67RejectTornTelemetryUnownedUnlinkOrBundleResurrection : Boolean =
            not SingleAuthorityEmmuKvFabricSessionSafe(0, 0, true, false, false, false, true, true, true, 1, 1, 1, 0, 0, 0, 1, 1);
        attribute n68RejectEpochRegressionForcedTokOobOrRetainedDestroyLeak : Boolean =
            not SingleAuthorityEmmuKvFabricSessionSafe(0, 0, true, true, true, true, false, false, false, 0, 0, 0, 1, 1, 4, 0, 0);

        return passed : Boolean =
            p29SingleAuthorityRuntimeConfigGovernance and p31SingleAuthorityEmmuKvFabricSession and n61RejectRawConfigMutexOrParallelEngine and
            n62RejectSchemeColdSlotBypassOrForgedShadowPromote and n63RejectRollbackResurrectionTornCacheOrWinnerRegression and n66RejectRawEmmuKvMutexOrParallelFabricEngine and
            n67RejectTornTelemetryUnownedUnlinkOrBundleResurrection and n68RejectEpochRegressionForcedTokOobOrRetainedDestroyLeak;
    }
}
