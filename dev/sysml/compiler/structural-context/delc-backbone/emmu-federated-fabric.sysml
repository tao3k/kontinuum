// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Single-Authority EMMU Federated Fabric and Total Zero-Raw-Mutex Runtime Closure

package KontinuumDelcEmmuFederatedFabric {
    private import ScalarValues::*;

    requirement def <'REQ-DELC-33'> SingleAuthorityEmmuFederatedFabricRequirement {
        doc /* Single-Authority EMMU Federated Fabric & Total Zero-Raw-Mutex Runtime Tree Closure:
             * (1) `runtime/emmu-kv/federated-fabric.ss` mounted via Yuanxu Feature `(emmu +federated-fabric)`
             *     (`EmmuFederatedFabricCoordinator.`, `EmmuFederatedFabricFeatureContract`) together with
             *     `runtime/substrate-bridge/substrate-bridge.ss` and `runtime/recurrent-state/objects.ss`
             *     completes total native Gerbil Actor and `:std/sync` convergence across the ENTIRE
             *     `runtime/` module tree (`RAW_MUTEX_RUNTIME = 0`, `RUNTIME_IMPORTS_SERVER = 0`);
             * (2) `runtime/substrate-bridge/substrate-bridge.ss` MUST cache verified capability manifests
             *     via wait-free acquire/release SRFI-230 `atomic-box` publication with unwind-safe
             *     single-flight initialization and zero raw mutex deadlock risk;
             * (3) `runtime/recurrent-state/objects.ss` MUST guard `state-reclaim!` with a per-branch
             *     exact-once SRFI-230 atomic latch (preventing COW sibling double-free and post-reclaim
             *     fork resurrection) and reject unknown storage tiers outside `{hbm, dram, rdma}`;
             * (4) `durable-checkpoint-codec.ss` and `durable-streaming-checkpoint.ss` MUST use a wait-free
             *     atomic temp-sequence counter, enforce `lstat` no-follow regular-file and bounded-size
             *     checkpoint I/O, and advance `live-sessions` strictly monotonically without tenant flip;
             * (5) `federated-quorum-reconciler.ss` and `topology-governor.ss` MUST fail-closed deduplicate
             *     peer lists before capacity admission, reject cross-tenant or term/epoch-downgrading
             *     stream overwrites and chunk overflow, enforce non-negative pure bounds, and emit audit
             *     entries strictly outside coordinator mutexes (flat depth-1 lock discipline);
             * (6) `federated-bloom-inventory.ss` and `distributed-protocol-bridge.ss` MUST isolate local
             *     Bloom digests per tenant, reject zero-tenant registration and future-skewed `sent-ms`
             *     gossip timestamps, and block cross-tenant or epoch-regressing session overwrites;
             * (7) `resumable-silicon-bank.ss` and `streaming-silicon-fabric.ss` MUST guard `DualSiliconLease`
             *     release via an exact-once SRFI-230 atomic latch, roll back parked checkpoint state when
             *     `dual-silicon-bank-acquire!` fails transiently, and enforce parked session capacity
             *     atomically inside the registry mutex. */
    }

    requirement <'REQ-DELC-33'> reqDelc33 : SingleAuthorityEmmuFederatedFabricRequirement;

    calc def SingleAuthorityEmmuFederatedFabricSafe {
        in parallelFederatedEngines : Integer;
        in rawRuntimeMutexCount : Integer;
        in federatedFabricFeatureMounted : Boolean;
        in waitFreeCapsAndExactOnceCowReclaim : Boolean;
        in noFollowCheckpointAndMonotoneCache : Boolean;
        in dedupPeersAndTenantBoundStreams : Boolean;
        in flatAuditLockOrder : Boolean;
        in tenantIsolatedBloomAndNoFutureSkew : Boolean;
        in leaseAtomicAndParkRollbackCapacitySafe : Boolean;
        in cowDoubleFreeCount : Integer;
        in symlinkOrStaleCacheRegressionCount : Integer;
        in duplicatePeerCapacityOverflowCount : Integer;
        in crossTenantHijackOrDowngradeCount : Integer;
        in bloomCrossTenantLeakCount : Integer;
        in lostCheckpointOnAcquireFailCount : Integer;
        in parkedSessions : Integer;
        in maxParkedSessions : Integer;
        return ok : Boolean =
            (parallelFederatedEngines == 0) and
            (rawRuntimeMutexCount == 0) and
            federatedFabricFeatureMounted and
            waitFreeCapsAndExactOnceCowReclaim and
            noFollowCheckpointAndMonotoneCache and
            dedupPeersAndTenantBoundStreams and
            flatAuditLockOrder and
            tenantIsolatedBloomAndNoFutureSkew and
            leaseAtomicAndParkRollbackCapacitySafe and
            (cowDoubleFreeCount == 0) and
            (symlinkOrStaleCacheRegressionCount == 0) and
            (duplicatePeerCapacityOverflowCount == 0) and
            (crossTenantHijackOrDowngradeCount == 0) and
            (bloomCrossTenantLeakCount == 0) and
            (lostCheckpointOnAcquireFailCount == 0) and
            (parkedSessions >= 0) and
            (parkedSessions <= maxParkedSessions);
    }

    calc def Audit {
        attribute p33SingleAuthorityEmmuFederatedFabric : Boolean =
            SingleAuthorityEmmuFederatedFabricSafe(0, 0, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 0, 12, 64);

        attribute n71RejectRawRuntimeMutexOrParallelFederatedEngine : Boolean =
            not SingleAuthorityEmmuFederatedFabricSafe(1, 10, true, true, true, true, true, true, true, 0, 0, 0, 0, 0, 0, 4, 64);
        attribute n72RejectCowDoubleFreeSymlinkOrDuplicatePeerOverflow : Boolean =
            not SingleAuthorityEmmuFederatedFabricSafe(0, 0, true, false, false, false, true, true, true, 1, 1, 1, 0, 0, 0, 4, 64);
        attribute n73RejectCrossTenantHijackBloomLeakOrLostCheckpoint : Boolean =
            not SingleAuthorityEmmuFederatedFabricSafe(0, 0, true, true, true, true, false, false, false, 0, 0, 0, 1, 1, 1, 70, 64);

        return passed : Boolean =
            p33SingleAuthorityEmmuFederatedFabric and
            n71RejectRawRuntimeMutexOrParallelFederatedEngine and
            n72RejectCowDoubleFreeSymlinkOrDuplicatePeerOverflow and
            n73RejectCrossTenantHijackBloomLeakOrLostCheckpoint;
    }
}
