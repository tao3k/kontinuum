/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Network-Layer Structural & Executable Witness SysML v2 Model:
 *   RT-5 Disaggregated P/D Sub-Cluster Capability-Aware Routing, Bit-31
 *   Zero-Serde Raw Binary State Slab Streaming over Parallel mTLS 1.3 Data
 *   Lanes & Online `EvolvableDisaggClusterPolicy.` Auto-Evolution
 *   (`dev/sysml/compiler/structural-context/ensemble-disagg-capability-routing.sysml`).
 *
 * 100% Gerbil Scheme + SysML v2 distributed architecture (ZERO C ABI / FFI / HTTP).
 */

package KontinuumEnsembleDisaggCapabilityRouting {
    private import ScalarValues::*;

    part def DisaggClusterPolicyProfile {
        attribute prefillBatchCap : Integer = 32;
        attribute decodeBatchCap : Integer = 64;
        attribute dataLaneStripes : Integer = 2;
        attribute slabChunkBytes : Integer = 8192;
        attribute prefixAffinityWeight : Integer = 8;
        /* Sealed zero-trust data-plane & sovereignty invariants */
        attribute requireMtlsDataLanes : Boolean = true;
        attribute requireSlabDigest : Boolean = true;
        attribute requireUcanAdmission : Boolean = true;
        attribute allowQuarantinedRoute : Boolean = false;
        attribute maxSlabBytes : Integer = 65536;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def CapabilityAffinityRouter {
        attribute warmTargetSelected : Boolean = true;
        attribute quarantinedExcluded : Integer = 1;
        attribute unbridgedForeignExcluded : Integer = 1;
        attribute defederatedForeignBlocked : Integer = 1;
        attribute roundOneWarmHits : Integer = 1;
        attribute roundOneMissingSlabs : Integer = 2;
        attribute roundTwoWarmHits : Integer = 3;
        attribute roundTwoMissingSlabs : Integer = 0;
    }

    part def Bit31RawSlabDataPlane {
        attribute parallelMtlsLanes : Integer = 2;
        attribute roundOneSlabsSent : Integer = 2;
        attribute roundOneSlabsSkipped : Integer = 1;
        attribute roundOneBytesSaved : Integer = 8192;
        attribute roundTwoSlabsSent : Integer = 0;
        attribute roundTwoBytesSent : Integer = 0;
        attribute roundTwoDeltaSkipped : Boolean = true;
        attribute senderRevokedAborts : Integer = 1;
        attribute receiverRevokedDrops : Integer = 1;
        attribute receiverDigestDrops : Integer = 1;
        attribute wirePolicyPromoted : Integer = 1;
    }

    part def EnsembleDisaggClusterNode {
        attribute disaggModule : String = "runtime/evolution/disagg-cluster.ss";
        attribute wireModule : String = "runtime/evolution/ensemble-wire.ss";
        attribute hostModule : String = "server/actor-protocol/ensemble-host.ss";
        attribute srfiRollbackBytes : Integer = 0;
        part clusterPolicy : DisaggClusterPolicyProfile;
        part router : CapabilityAffinityRouter;
        part dataPlane : Bit31RawSlabDataPlane;
    }

    calc def DisaggPolicyBoundsValid {
        in prefillCap : Integer;
        in decodeCap : Integer;
        in stripes : Integer;
        in chunkBytes : Integer;
        in affinityW : Integer;
        in maxSlab : Integer;
        return ok : Boolean =
            (prefillCap >= 4) and (prefillCap <= 64)
            and (decodeCap >= 8) and (decodeCap <= 128)
            and (stripes >= 1) and (stripes <= 8)
            and (chunkBytes >= 4096) and (chunkBytes <= maxSlab)
            and (maxSlab <= 65536)
            and (affinityW >= 1) and (affinityW <= 10);
    }

    calc def DisaggCapabilityRoutingAdmitted {
        in boundsOk : Boolean;
        in reqMtls : Boolean;
        in reqDigest : Boolean;
        in reqUcan : Boolean;
        in allowQuarantined : Boolean;
        in warmSelected : Boolean;
        in qExcluded : Integer;
        in unbridgedExcluded : Integer;
        in defedBlocked : Integer;
        in lanes : Integer;
        in r1Sent : Integer;
        in r1Skipped : Integer;
        in r2Sent : Integer;
        in r2Bytes : Integer;
        in r2DeltaSkipped : Boolean;
        in txRevAborts : Integer;
        in rxRevDrops : Integer;
        in rxDigDrops : Integer;
        in wirePromoted : Integer;
        in srfiRollbackBytes : Integer;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            boundsOk and reqMtls and reqDigest and reqUcan
            and (not allowQuarantined)
            and warmSelected
            and (qExcluded >= 1) and (unbridgedExcluded >= 1) and (defedBlocked >= 1)
            and (lanes >= 2) and (r1Sent >= 1) and (r1Skipped >= 1)
            and (r2Sent == 0) and (r2Bytes == 0) and r2DeltaSkipped
            and (txRevAborts >= 1) and (rxRevDrops >= 1) and (rxDigDrops >= 1)
            and (wirePromoted >= 1) and (srfiRollbackBytes == 0)
            and (parityPct == 100) and (driftPpm == 0)
            and (physMb >= 1) and (physMb <= 512);
    }

    part witnessDisaggNode : EnsembleDisaggClusterNode;

    calc def Audit {
        in boundsOk : Boolean = DisaggPolicyBoundsValid(
            witnessDisaggNode.clusterPolicy.prefillBatchCap,
            witnessDisaggNode.clusterPolicy.decodeBatchCap,
            witnessDisaggNode.clusterPolicy.dataLaneStripes,
            witnessDisaggNode.clusterPolicy.slabChunkBytes,
            witnessDisaggNode.clusterPolicy.prefixAffinityWeight,
            witnessDisaggNode.clusterPolicy.maxSlabBytes
        );
        return ok : Boolean = DisaggCapabilityRoutingAdmitted(
            boundsOk,
            witnessDisaggNode.clusterPolicy.requireMtlsDataLanes,
            witnessDisaggNode.clusterPolicy.requireSlabDigest,
            witnessDisaggNode.clusterPolicy.requireUcanAdmission,
            witnessDisaggNode.clusterPolicy.allowQuarantinedRoute,
            witnessDisaggNode.router.warmTargetSelected,
            witnessDisaggNode.router.quarantinedExcluded,
            witnessDisaggNode.router.unbridgedForeignExcluded,
            witnessDisaggNode.router.defederatedForeignBlocked,
            witnessDisaggNode.dataPlane.parallelMtlsLanes,
            witnessDisaggNode.dataPlane.roundOneSlabsSent,
            witnessDisaggNode.dataPlane.roundOneSlabsSkipped,
            witnessDisaggNode.dataPlane.roundTwoSlabsSent,
            witnessDisaggNode.dataPlane.roundTwoBytesSent,
            witnessDisaggNode.dataPlane.roundTwoDeltaSkipped,
            witnessDisaggNode.dataPlane.senderRevokedAborts,
            witnessDisaggNode.dataPlane.receiverRevokedDrops,
            witnessDisaggNode.dataPlane.receiverDigestDrops,
            witnessDisaggNode.dataPlane.wirePolicyPromoted,
            witnessDisaggNode.srfiRollbackBytes,
            witnessDisaggNode.clusterPolicy.requireParityPct,
            witnessDisaggNode.clusterPolicy.maxDriftPpm,
            witnessDisaggNode.clusterPolicy.maxPhysMb
        );
    }
}
