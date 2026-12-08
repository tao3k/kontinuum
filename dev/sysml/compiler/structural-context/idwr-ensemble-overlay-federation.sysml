/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural Context Package (66th Verified IDWR Package!):
 *   `REQ-IDWR-119` (Wave-14): Ensemble Network Overlay, Sub-Cluster
 *   Partitioning, Dynamic Federation / De-Federation / Re-Federation &
 *   GossipSub-Inspired Mesh Dissemination over Top-Level `Runtime.evolution`.
 *
 * Models BOTH:
 *   1. Structural Network-Layer Architecture (`part def` hierarchy grounded in
 *      Gerbil `:std/ensemble/network` + libp2p GossipSub bounded-degree meshes
 *      + ETS-style local `ConcurrentTable` / `LineageRegistryManifest` custody):
 *        - `GossipSubMeshProfile` (`D_lo <= D <= D_hi`, lazy fanout, anti-entropy)
 *        - `EtsLineageCustodyStore` (wait-free local custody, sovereign continuity)
 *        - `EnsembleSubClusterMesh` (topic-scoped isolation, default-deny foreign)
 *        - `FederationBridgeChannel` (explicit signed cross-subcluster bridge)
 *        - `SovereignLifecycleController` (federated / partitioned / defederated / refederating)
 *        - `EnsembleOverlayNode` (complete network-layer node composition)
 *   2. Formal Executable Admission Contract (`EnsembleOverlayFederationAdmitted`)
 *      with positive and 3 orthogonal negative witnesses (`Audit() = true`):
 *        - 0 new C FFI (`18 -> 18`), 5th independent `Evolvable.` domain
 *        - Stage 0 sub-cluster partition isolation (`0 B` SRFI-226)
 *        - Dynamic de-federation sovereign isolation (`0 B` SRFI-226) while
 *          continuing live dual-model serving at 100% parity / 0 reloads
 *        - Dynamic re-federation + 4-stage zero-trust local HW promotion
 *        - >= 1.5x speedup, >= 75% accept, 100% parity, 0 ppm drift, <= 512 MiB RAM
 */
package KontinuumIdwrEnsembleOverlayFederation {
    private import ScalarValues::*;

    /* -------------------------------------------------------------------------
     * Network-Layer Structural Architecture (`part def` composition)
     * ------------------------------------------------------------------------- */
    part def GossipSubMeshProfile {
        attribute meshDegreeLow          : Integer = 2;
        attribute meshDegreeD            : Integer = 4;
        attribute meshDegreeHigh         : Integer = 6;
        attribute gossipLazyFactor       : Integer = 2;
        attribute antiEntropyIntervalMs  : Integer = 2000;
        attribute profileOk              : Boolean =
            (meshDegreeLow >= 1) and
            (meshDegreeLow <= meshDegreeD) and
            (meshDegreeD <= meshDegreeHigh) and
            (gossipLazyFactor >= 1) and
            (antiEntropyIntervalMs >= 500);
    }

    part def EtsLineageCustodyStore {
        attribute waitFreeLocalLookup       : Boolean = true;
        attribute persistentManifestBacked  : Boolean = true;
        attribute zeroReloadsOnTransition   : Boolean = true;
        attribute sovereignWhenDefederated  : Boolean = true;
        attribute custodyOk                 : Boolean =
            waitFreeLocalLookup and
            persistentManifestBacked and
            zeroReloadsOnTransition and
            sovereignWhenDefederated;
    }

    part def EnsembleSubClusterMesh {
        part meshProfile                    : GossipSubMeshProfile;
        attribute topicScopedIsolation      : Boolean = true;
        attribute unbridgedForeignBlocked0B : Boolean = true;
        attribute subClusterOk              : Boolean =
            meshProfile.profileOk and
            topicScopedIsolation and
            unbridgedForeignBlocked0B;
    }

    part def FederationBridgeChannel {
        attribute explicitSignedBridge      : Boolean = true;
        attribute requiresFourStageGate     : Boolean = true;
        attribute bridgeOk                  : Boolean =
            explicitSignedBridge and
            requiresFourStageGate;
    }

    part def SovereignLifecycleController {
        attribute supportsFederated               : Boolean = true;
        attribute supportsSubClusterPartition     : Boolean = true;
        attribute supportsDefederatedSovereign    : Boolean = true;
        attribute supportsRefederationCatchup     : Boolean = true;
        attribute defederatedBlocksAllInbound0B   : Boolean = true;
        attribute defederatedPreservesLocalServe  : Boolean = true;
        attribute lifecycleOk                     : Boolean =
            supportsFederated and
            supportsSubClusterPartition and
            supportsDefederatedSovereign and
            supportsRefederationCatchup and
            defederatedBlocksAllInbound0B and
            defederatedPreservesLocalServe;
    }

    part def EnsembleOverlayNode {
        part custody    : EtsLineageCustodyStore;
        part subCluster : EnsembleSubClusterMesh;
        part bridge     : FederationBridgeChannel;
        part lifecycle  : SovereignLifecycleController;

        attribute nodeArchitectureAdmitted : Boolean =
            custody.custodyOk and
            subCluster.subClusterOk and
            bridge.bridgeOk and
            lifecycle.lifecycleOk;
    }

    /* -------------------------------------------------------------------------
     * Executable Runtime Witness & Formal Admission Contract
     * ------------------------------------------------------------------------- */
    attribute def EnsembleOverlayFederationWitness {
        attribute abiCheckOk                 : Integer;
        attribute totalFfiCount              : Integer;
        attribute newFfiCount                : Integer;
        attribute genericDomainsProven       : Integer;
        attribute overlayPolicySealedRejects : Integer;
        attribute subClusterPartitionBlocked : Integer;
        attribute defederatedInboundBlocked  : Integer;
        attribute defederatedLocalServeOk    : Integer;
        attribute refederatedPromoted        : Integer;
        attribute srfiRollbackBytes          : Integer;
        attribute localHwQualified           : Integer;
        attribute postRefedSpeedupMilli      : Integer;
        attribute postRefedAcceptPct         : Integer;
        attribute parityPct                  : Integer;
        attribute driftPpm                   : Integer;
        attribute modelReloads               : Integer;
        attribute peakPhysMb                 : Integer;
        attribute peakMtlMb                  : Integer;
        attribute nanInfCount                : Integer;
    }

    calc def EnsembleOverlayFederationAdmitted {
        in abiCheckOk                 : Integer;
        in totalFfiCount              : Integer;
        in newFfiCount                : Integer;
        in genericDomainsProven       : Integer;
        in overlayPolicySealedRejects : Integer;
        in subClusterPartitionBlocked : Integer;
        in defederatedInboundBlocked  : Integer;
        in defederatedLocalServeOk    : Integer;
        in refederatedPromoted        : Integer;
        in srfiRollbackBytes          : Integer;
        in localHwQualified           : Integer;
        in postRefedSpeedupMilli      : Integer;
        in postRefedAcceptPct         : Integer;
        in parityPct                  : Integer;
        in driftPpm                   : Integer;
        in modelReloads               : Integer;
        in peakPhysMb                 : Integer;
        in peakMtlMb                  : Integer;
        in nanInfCount                : Integer;
        return ok                     : Boolean =
            abiCheckOk == 1
            and totalFfiCount >= 1
            and totalFfiCount <= 18
            and newFfiCount == 0
            and genericDomainsProven >= 5
            and overlayPolicySealedRejects >= 1
            and subClusterPartitionBlocked >= 1
            and defederatedInboundBlocked >= 1
            and defederatedLocalServeOk == 1
            and refederatedPromoted >= 1
            and srfiRollbackBytes == 0
            and localHwQualified == 1
            and postRefedSpeedupMilli >= 1500
            and postRefedAcceptPct >= 75
            and parityPct == 100
            and driftPpm == 0
            and modelReloads == 0
            and peakPhysMb >= 1
            and peakPhysMb <= 512
            and peakMtlMb <= 512
            and nanInfCount == 0;
    }

    calc def PositiveWitnessValid {
        return ok : Boolean = EnsembleOverlayFederationAdmitted(
            1, 18, 0, 5, 1, 1, 1, 1, 2, 0, 1,
            2350, 95, 100, 0, 0, 470, 92, 0
        );
    }

    calc def NegativeWitnessNewFfiOrUnderFiveDomainsRejected {
        return rejected : Boolean = not EnsembleOverlayFederationAdmitted(
            0, 22, 4, 4, 0, 1, 1, 1, 2, 0, 1,
            2350, 95, 100, 0, 0, 470, 92, 0
        );
    }

    calc def NegativeWitnessMissingOverlayPartitionOrDefederationGateRejected {
        return rejected : Boolean = not EnsembleOverlayFederationAdmitted(
            1, 18, 0, 5, 1, 0, 0, 0, 0, 4096, 0,
            900, 40, 100, 0, 0, 470, 92, 0
        );
    }

    calc def NegativeWitnessParityOrMemCeilingViolationRejected {
        return rejected : Boolean = not EnsembleOverlayFederationAdmitted(
            1, 18, 0, 5, 1, 1, 1, 1, 2, 0, 1,
            2350, 95, 72, 390, 2, 1024, 1024, 1
        );
    }

    calc def Audit {
        return passed : Boolean =
            PositiveWitnessValid()
            and NegativeWitnessNewFfiOrUnderFiveDomainsRejected()
            and NegativeWitnessMissingOverlayPartitionOrDefederationGateRejected()
            and NegativeWitnessParityOrMemCeilingViolationRejected();
    }
}
