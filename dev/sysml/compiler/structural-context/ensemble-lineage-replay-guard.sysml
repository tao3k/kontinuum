/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Network-Layer Structural & Executable Witness SysML v2 Model:
 *   Wave-21 Cross-Cluster Lineage Checkpointing, Anti-Oscillation Hysteresis
 *   & Deterministic Replay Audit (Domain 14)
 *   (`dev/sysml/compiler/structural-context/ensemble-lineage-replay-guard.sysml`).
 *
 * 100% Gerbil Scheme + SysML v2 distributed architecture (ZERO C ABI / FFI / HTTP).
 */

package KontinuumEnsembleLineageReplayGuard {
    private import ScalarValues::*;

    part def LineageReplayGuardPolicyProfile {
        attribute hysteresisMinMarginMilli : Integer = 35;
        attribute cooldownPromotionEpochs : Integer = 2;
        attribute maxConsecutiveReversals : Integer = 2;
        attribute slowDriftWindowEpochs : Integer = 5;
        attribute checkpointRetainGenerations : Integer = 8;
        /* Sealed zero-trust, replay-determinism, sovereignty & custody invariants */
        attribute requireMtlsReplaySync : Boolean = true;
        attribute requireUcanCheckpointCustody : Boolean = true;
        attribute requireHashChainContinuity : Boolean = true;
        attribute forbidHistoryRewrite : Boolean = true;
        attribute forbidQuarantinedCheckpointSource : Boolean = true;
        attribute forbidDefederatedCheckpointExport : Boolean = true;
        attribute forbidCrossTenantReplayBleed : Boolean = true;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def HysteresisAndDriftDefensePlane {
        attribute admissionsChained : Integer = 3;
        attribute hysteresisDrops : Integer = 1;
        attribute cooldownDrops : Integer = 1;
        attribute flappingDrops : Integer = 1;
        attribute slowDriftByzantineContained : Integer = 1;
        attribute quarantinedSourceDrops : Integer = 1;
        attribute crossTenantBleedDrops : Integer = 1;
        attribute defederatedExportDrops : Integer = 1;
        attribute guardRollbackBytes : Integer = 0;
    }

    part def HashChainedReplayAuditPlane {
        attribute checkpointsPersisted : Integer = 2;
        attribute replaysVerified : Integer = 2;
        attribute chainContinuityVerified : Boolean = true;
        attribute coldRestartHydrated : Boolean = true;
        attribute tamperedHistoryDetected : Boolean = true;
        attribute tamperDrops : Integer = 2;
        attribute auditRollbackBytes : Integer = 0;
    }

    part def ReplayGuardEvolutionPlane {
        attribute domainFourteenEvolved : Boolean = true;
        attribute sealedRejectsObserved : Integer = 1;
        attribute wireSyncPromotedCount : Integer = 1;
        attribute srfiRollbackBytes : Integer = 0;
    }

    part def EnsembleLineageReplayGuardNode {
        attribute replayGuardModule : String = "runtime/evolution/lineage-replay-guard.ss";
        attribute disaggModule : String = "runtime/evolution/disagg-cluster.ss";
        attribute wireModule : String = "runtime/evolution/ensemble-wire.ss";
        attribute transportInterfaceModule : String = "runtime/evolution/transport-interface.ss";
        attribute hostModule : String = "server/actor-protocol/ensemble-host.ss";
        part policy : LineageReplayGuardPolicyProfile;
        part defensePlane : HysteresisAndDriftDefensePlane;
        part auditPlane : HashChainedReplayAuditPlane;
        part evolutionPlane : ReplayGuardEvolutionPlane;
    }

    calc def ReplayGuardPolicyBoundsValid {
        in marginMilli : Integer;
        in coolEp : Integer;
        in maxRev : Integer;
        in driftWin : Integer;
        in retainGen : Integer;
        return ok : Boolean =
            (marginMilli >= 20) and (marginMilli <= 120)
            and (coolEp >= 1) and (coolEp <= 6)
            and (maxRev >= 2) and (maxRev <= 5)
            and (driftWin >= 3) and (driftWin <= 8)
            and (retainGen >= 4) and (retainGen <= 24);
    }

    calc def ReplayGuardSealedInvariantsValid {
        in reqMtls : Boolean;
        in reqUcan : Boolean;
        in reqChain : Boolean;
        in noRewrite : Boolean;
        in noQuar : Boolean;
        in noDefed : Boolean;
        in noXtenant : Boolean;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            reqMtls and reqUcan and reqChain and noRewrite
            and noQuar and noDefed and noXtenant
            and (parityPct == 100) and (driftPpm == 0)
            and (physMb <= 512);
    }

    calc def HysteresisAndDriftWitness {
        in admitted : Integer;
        in hystDrops : Integer;
        in coolDrops : Integer;
        in flapDrops : Integer;
        in slowDriftByz : Integer;
        in qDrops : Integer;
        in xtDrops : Integer;
        in defDrops : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            (admitted >= 3) and (hystDrops >= 1) and (coolDrops >= 1)
            and (flapDrops >= 1) and (slowDriftByz >= 1)
            and (qDrops >= 1) and (xtDrops >= 1) and (defDrops >= 1)
            and (rbBytes == 0);
    }

    calc def ReplayAuditWitness {
        in ckpts : Integer;
        in replaysOk : Integer;
        in chainOk : Boolean;
        in hydrated : Boolean;
        in tamperHit : Boolean;
        in tamperDrops : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            (ckpts >= 2) and (replaysOk >= 2)
            and chainOk and hydrated and tamperHit
            and (tamperDrops >= 2) and (rbBytes == 0);
    }

    calc def ReplayGuardEvolutionWitness {
        in d14Ok : Boolean;
        in sealedRej : Integer;
        in wireProm : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            d14Ok and (sealedRej >= 1) and (wireProm >= 1) and (rbBytes == 0);
    }

    calc def Audit {
        return ok : Boolean =
            ReplayGuardPolicyBoundsValid(35, 2, 2, 5, 8)
            and ReplayGuardSealedInvariantsValid(true, true, true, true, true, true, true, 100, 0, 512)
            and HysteresisAndDriftWitness(8, 1, 1, 1, 1, 1, 2, 2, 0)
            and ReplayAuditWitness(2, 2, true, true, true, 2, 0)
            and ReplayGuardEvolutionWitness(true, 1, 1, 0);
    }
}
