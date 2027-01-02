/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Network-Layer Structural & Witness SysML v2 Model:
 *   Ensemble Network Overlay, Sub-Cluster Partitioning, Dynamic Federation,
 *   Sovereign De-Federation, and Epoch-Stamped Re-Federation
 *   (`dev/sysml/compiler/structural-context/ensemble-overlay-federation.sysml`).
 *
 * Pure Gerbil Scheme + SysML v2 network architecture (ZERO C ABI / FFI coupling).
 */

package KontinuumEnsembleOverlayFederation {
    private import ScalarValues::*;

    attribute def EnsembleFederationState {
        attribute stateName : String;
        attribute outboundAllowed : Boolean;
        attribute inboundSameClusterAllowed : Boolean;
        attribute inboundBridgedAllowed : Boolean;
        attribute localAutonomyActive : Boolean;
    }

    part def GossipSubMeshProfile {
        attribute meshDegreeD : Integer = 4;
        attribute meshDegreeLow : Integer = 2;
        attribute meshDegreeHigh : Integer = 6;
        attribute gossipLazyFactor : Integer = 2;
        attribute antiEntropyIntervalMs : Integer = 500;
        /* Sealed sovereignty and safety invariants */
        attribute requireZeroTrustDigest : Boolean = true;
        attribute requireFrozenSeal : Boolean = true;
        attribute allowDefederatedImport : Boolean = false;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def SovereignLifecycleController {
        attribute federationEpoch : Integer = 4;
        attribute defederatedOutboundEnvelopes : Integer = 0;
        attribute defederatedInboundBlocked : Integer = 1;
        attribute defederatedLocalServeOk : Boolean = true;
        attribute subclusterPartitionBlocked : Integer = 1;
        attribute refederatedPromoted : Integer = 2;
    }

    part def EnsembleOverlayNode {
        attribute nodeId : String = "peer-alpha-01";
        attribute subclusterId : String = "cluster-alpha";
        attribute overlayModule : String = "runtime/evolution/ensemble-federation.ss";
        attribute lineageModule : String = "runtime/evolution/lineage-registry.ss";
        attribute srfiRollbackBytes : Integer = 0;
        part meshProfile : GossipSubMeshProfile;
        part lifecycle : SovereignLifecycleController;
    }

    calc def MeshDegreeBoundsValid {
        in dLow : Integer;
        in dTarget : Integer;
        in dHigh : Integer;
        in lazyFactor : Integer;
        return ok : Boolean =
            (dLow >= 1) and (dLow <= dTarget) and (dTarget <= dHigh)
            and (dHigh <= 12) and (lazyFactor >= 1) and (lazyFactor <= 6);
    }

    calc def SovereignOverlayAdmitted {
        in meshBoundsOk : Boolean;
        in reqDigest : Boolean;
        in reqSeal : Boolean;
        in allowDefedImport : Boolean;
        in subclusterBlocked : Integer;
        in defedBlocked : Integer;
        in defedLocalOk : Boolean;
        in refedPromoted : Integer;
        in srfiRollbackBytes : Integer;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            meshBoundsOk and reqDigest and reqSeal and (not allowDefedImport)
            and (subclusterBlocked >= 1) and (defedBlocked >= 1)
            and defedLocalOk and (refedPromoted >= 1)
            and (srfiRollbackBytes == 0)
            and (parityPct == 100) and (driftPpm == 0)
            and (physMb >= 1) and (physMb <= 512);
    }

    part witnessNode : EnsembleOverlayNode;

    calc def Audit {
        in meshOk : Boolean = MeshDegreeBoundsValid(
            witnessNode.meshProfile.meshDegreeLow,
            witnessNode.meshProfile.meshDegreeD,
            witnessNode.meshProfile.meshDegreeHigh,
            witnessNode.meshProfile.gossipLazyFactor
        );
        return ok : Boolean = SovereignOverlayAdmitted(
            meshOk,
            witnessNode.meshProfile.requireZeroTrustDigest,
            witnessNode.meshProfile.requireFrozenSeal,
            witnessNode.meshProfile.allowDefederatedImport,
            witnessNode.lifecycle.subclusterPartitionBlocked,
            witnessNode.lifecycle.defederatedInboundBlocked,
            witnessNode.lifecycle.defederatedLocalServeOk,
            witnessNode.lifecycle.refederatedPromoted,
            witnessNode.srfiRollbackBytes,
            witnessNode.meshProfile.requireParityPct,
            witnessNode.meshProfile.maxDriftPpm,
            witnessNode.meshProfile.maxPhysMb
        );
    }
}
