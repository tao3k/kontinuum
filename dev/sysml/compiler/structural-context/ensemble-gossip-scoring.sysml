// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Network-Layer Architecture Model:
// GossipSub v1.1 Peer Scoring, Stage -1 SRFI-226 Byzantine Quarantine Drop,
// Content-Addressed Lazy `IHave -> IWant -> Delta` Anti-Entropy, and Explicit
// Cross-SubCluster Bridge Qualification inside Top-Level `Runtime.evolution`
// (`runtime/evolution/gossip-scoring.ss`).

package KontinuumEnsembleGossipScoring {
    private import ScalarValues::*;

    // =========================================================================
    // 1. Structural Five-Stage Sovereign Immune System Topology
    // =========================================================================

    part def PeerScoringPolicyProfile {
        // Evolvable Genes (`EvolvablePeerScoringPolicy.`)
        attribute validDeliveryBonus : Integer;
        attribute invalidDigestPenalty : Integer;
        attribute frozenSmugglePenalty : Integer;
        attribute graylistThreshold : Integer;
        attribute pruneThreshold : Integer;
        // SRFI-226 Sealed Invariants (`frozen_slots`)
        attribute quarantineBlocksStageZero : Boolean;
        attribute minSmugglePenalty : Integer;
        attribute requireParityPct : Integer;
        attribute maxDriftPpm : Integer;
        attribute maxPhysMb : Integer;
    }

    part def StageMinusOneQuarantineGate {
        attribute srfiRollbackBytes : Integer;
        attribute dropsBeforeParseAndOracle : Boolean;
        attribute byzantineQuarantined : Integer;
        attribute stageMinusOneDrops : Integer;
    }

    part def ContentAddressedIHaveIWantEngine {
        attribute contentKeyScheme : String;
        attribute initialMissingKeys : Integer;
        attribute postSyncMissingKeys : Integer;
        attribute zeroRedundantPayloadAfterSync : Boolean;
    }

    part def ExplicitCrossSubClusterBridge {
        attribute sourceSubCluster : String;
        attribute targetSubCluster : String;
        attribute bridgedChampionsPromoted : Integer;
        attribute graftActions : Integer;
        attribute pruneActions : Integer;
    }

    part def FiveStageZeroTrustImmuneNode {
        part scoringProfile : PeerScoringPolicyProfile;
        part stageMinusOneGate : StageMinusOneQuarantineGate;
        part lazyAntiEntropy : ContentAddressedIHaveIWantEngine;
        part crossClusterBridge : ExplicitCrossSubClusterBridge;
    }

    // =========================================================================
    // 2. Executable Network-Layer Admission & Invariant Predicates
    // =========================================================================

    calc def ScoringThresholdOrderValid {
        in validDeliveryBonus : Integer;
        in frozenSmugglePenalty : Integer;
        in minSmugglePenalty : Integer;
        in graylistThreshold : Integer;
        in pruneThreshold : Integer;
        return ok : Boolean =
            validDeliveryBonus >= 1 and
            frozenSmugglePenalty >= minSmugglePenalty and
            minSmugglePenalty >= 50 and
            pruneThreshold < graylistThreshold and
            graylistThreshold < 0;
    }

    calc def FiveStageImmuneGateVerified {
        in scoringSealedRejects : Integer;
        in byzantineQuarantined : Integer;
        in stageMinusOneDrops : Integer;
        in iwantInitialMissing : Integer;
        in iwantPostSyncMissing : Integer;
        in postSyncDeltaEnvelopes : Integer;
        in bridgedPromoted : Integer;
        in graftActions : Integer;
        in pruneActions : Integer;
        in srfiRollbackBytes : Integer;
        return ok : Boolean =
            scoringSealedRejects >= 1 and
            byzantineQuarantined >= 1 and
            stageMinusOneDrops >= 1 and
            iwantInitialMissing >= 1 and
            iwantPostSyncMissing == 0 and
            postSyncDeltaEnvelopes == 0 and
            bridgedPromoted >= 1 and
            graftActions >= 1 and
            pruneActions >= 1 and
            srfiRollbackBytes == 0;
    }

    // =========================================================================
    // 3. Executable Positive & Negative Witnesses
    // =========================================================================

    calc def Audit {
        attribute orderOk : Boolean =
            ScoringThresholdOrderValid(10, 60, 50, -20, -50);

        attribute posOk : Boolean =
            FiveStageImmuneGateVerified(1, 1, 2, 2, 0, 0, 2, 1, 1, 0);

        // Negative witness 1: Rejects invalid threshold inversion
        attribute negOrderOk : Boolean =
            not ScoringThresholdOrderValid(10, 20, 50, -50, -20);

        // Negative witness 2: Rejects unquarantined Byzantine peer or missed Stage -1 drops
        attribute negQuarantineOk : Boolean =
            not FiveStageImmuneGateVerified(1, 0, 0, 2, 0, 0, 2, 1, 0, 0);

        // Negative witness 3: Rejects non-zero post-sync IWant or redundant payload transfer
        attribute negIwantOk : Boolean =
            not FiveStageImmuneGateVerified(1, 1, 2, 2, 1, 2, 2, 1, 1, 0);

        // Negative witness 4: Rejects non-zero SRFI-226 rollback allocation
        attribute negRollbackOk : Boolean =
            not FiveStageImmuneGateVerified(1, 1, 2, 2, 0, 0, 2, 1, 1, 4096);

        return ok : Boolean =
            orderOk and posOk and negOrderOk and negQuarantineOk and negIwantOk and negRollbackOk;
    }
}
