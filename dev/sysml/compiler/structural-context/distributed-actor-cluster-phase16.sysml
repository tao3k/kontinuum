// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumDistributedActorClusterPhase16 {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-PHASE16-DISTRIBUTED-ACTOR-CLUSTER'> distributedEnsembleActorCluster : 'KontinuumInvariant' {
        doc /* Phase 16 Native Gerbil `:std/ensemble/network` + `:std/actor` Distributed Inference Cluster:
           (1) Cross-node RPC uses a native `ActorHost` implementation (`server/actor-protocol/ensemble-host.ss`) over `:std/ensemble/network` (Ed25519 DID + UCAN capability delegation + Mutual TLS + persistent full-duplex framed streams) and `:std/actor/serde` binary DAG `Envelope` marshaling — ZERO HTTP/JSON inter-node glue and ZERO Python/Ray wrappers;
           (2) `server/actor-protocol/cluster-router.ss` (`proto:/tao3k/kontinuum/cluster/v1`) enforces deterministic COW KV-affinity routing for pinned sessions/prefixes, eliminating redundant cross-node KV prefill recomputation;
           (3) Cluster admission is strictly fail-closed for `Audit0ULP`: an `Audit0ULP` request NEVER routes to a `FastCommodity`-only worker node;
           (4) Worker faults and cross-node zero-sleep COW session reclaims advance a monotonic `clusterEpoch`, rejecting stale-epoch routes (zero split-brain KV ownership), leaving `live_cow_slabs == 0` across surviving nodes and `orphaned_actors == 0` under `with-actor-nursery`. */
    }

    part def Phase16ClusterContract {
        attribute nativeEnsembleActorHost : Boolean;
        attribute mutualTlsAndUcanCapabilityAuth : Boolean;
        attribute binaryDagEnvelopeSerde : Boolean;
        attribute zeroHttpJsonInterNodeHop : Boolean;
        attribute kvAffinityPinnedRouting : Boolean;
        attribute failClosedAudit0UlpNodeCustody : Boolean;
        attribute monotonicEpochFailoverFence : Boolean;
        attribute zeroSleepCrossNodeCowReclaim : Boolean;
        attribute actorNurseryZeroRemoteOrphans : Boolean;
    }

    calc def Phase16ClusterAdmitted {
        in c : Phase16ClusterContract;
        return : Boolean =
            c.nativeEnsembleActorHost and
            c.mutualTlsAndUcanCapabilityAuth and
            c.binaryDagEnvelopeSerde and
            c.zeroHttpJsonInterNodeHop and
            c.kvAffinityPinnedRouting and
            c.failClosedAudit0UlpNodeCustody and
            c.monotonicEpochFailoverFence and
            c.zeroSleepCrossNodeCowReclaim and
            c.actorNurseryZeroRemoteOrphans;
    }

    part admittedPhase16EnsembleCluster : Phase16ClusterContract {
        attribute :>> nativeEnsembleActorHost = true;
        attribute :>> mutualTlsAndUcanCapabilityAuth = true;
        attribute :>> binaryDagEnvelopeSerde = true;
        attribute :>> zeroHttpJsonInterNodeHop = true;
        attribute :>> kvAffinityPinnedRouting = true;
        attribute :>> failClosedAudit0UlpNodeCustody = true;
        attribute :>> monotonicEpochFailoverFence = true;
        attribute :>> zeroSleepCrossNodeCowReclaim = true;
        attribute :>> actorNurseryZeroRemoteOrphans = true;
    }

    part rejectedHttpJsonInterNodeGlue : Phase16ClusterContract {
        attribute :>> nativeEnsembleActorHost = false;
        attribute :>> mutualTlsAndUcanCapabilityAuth = false;
        attribute :>> binaryDagEnvelopeSerde = false;
        attribute :>> zeroHttpJsonInterNodeHop = false;
        attribute :>> kvAffinityPinnedRouting = true;
        attribute :>> failClosedAudit0UlpNodeCustody = true;
        attribute :>> monotonicEpochFailoverFence = true;
        attribute :>> zeroSleepCrossNodeCowReclaim = true;
        attribute :>> actorNurseryZeroRemoteOrphans = true;
    }

    part rejectedSilentClusterAuditDowngrade : Phase16ClusterContract {
        attribute :>> nativeEnsembleActorHost = true;
        attribute :>> mutualTlsAndUcanCapabilityAuth = true;
        attribute :>> binaryDagEnvelopeSerde = true;
        attribute :>> zeroHttpJsonInterNodeHop = true;
        attribute :>> kvAffinityPinnedRouting = true;
        attribute :>> failClosedAudit0UlpNodeCustody = false;
        attribute :>> monotonicEpochFailoverFence = true;
        attribute :>> zeroSleepCrossNodeCowReclaim = true;
        attribute :>> actorNurseryZeroRemoteOrphans = true;
    }

    part rejectedRandomScatterPinnedKv : Phase16ClusterContract {
        attribute :>> nativeEnsembleActorHost = true;
        attribute :>> mutualTlsAndUcanCapabilityAuth = true;
        attribute :>> binaryDagEnvelopeSerde = true;
        attribute :>> zeroHttpJsonInterNodeHop = true;
        attribute :>> kvAffinityPinnedRouting = false;
        attribute :>> failClosedAudit0UlpNodeCustody = true;
        attribute :>> monotonicEpochFailoverFence = true;
        attribute :>> zeroSleepCrossNodeCowReclaim = true;
        attribute :>> actorNurseryZeroRemoteOrphans = true;
    }

    part rejectedStaleEpochSplitBrain : Phase16ClusterContract {
        attribute :>> nativeEnsembleActorHost = true;
        attribute :>> mutualTlsAndUcanCapabilityAuth = true;
        attribute :>> binaryDagEnvelopeSerde = true;
        attribute :>> zeroHttpJsonInterNodeHop = true;
        attribute :>> kvAffinityPinnedRouting = true;
        attribute :>> failClosedAudit0UlpNodeCustody = true;
        attribute :>> monotonicEpochFailoverFence = false;
        attribute :>> zeroSleepCrossNodeCowReclaim = false;
        attribute :>> actorNurseryZeroRemoteOrphans = true;
    }

    calc def Phase16ClusterBoundary {
        return : Boolean =
            Phase16ClusterAdmitted(admittedPhase16EnsembleCluster) and
            not Phase16ClusterAdmitted(rejectedHttpJsonInterNodeGlue) and
            not Phase16ClusterAdmitted(rejectedSilentClusterAuditDowngrade) and
            not Phase16ClusterAdmitted(rejectedRandomScatterPinnedKv) and
            not Phase16ClusterAdmitted(rejectedStaleEpochSplitBrain);
    }
}
