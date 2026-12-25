/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Network-Layer Structural & Executable Witness SysML v2 Model:
 *   Wave-16 Multi-SubCluster Autonomous Failover, Live Bit-31 Prefix-State
 *   Migration & Coordinated Multi-Domain Evolution (Domain 8 + Domain 9)
 *   (`dev/sysml/compiler/structural-context/ensemble-failover-migration.sysml`).
 *
 * 100% Gerbil Scheme + SysML v2 distributed architecture (ZERO C ABI / FFI / HTTP).
 */

package KontinuumEnsembleFailoverMigration {
    private import ScalarValues::*;

    part def FailoverMigrationPolicyProfile {
        attribute healthProbeMs : Integer = 200;
        attribute drainTimeoutMs : Integer = 800;
        attribute migrationMaxRetries : Integer = 3;
        attribute crossBridgeFailoverBias : Integer = 25;
        attribute standbyPrewarmDepth : Integer = 4;
        /* Sealed zero-trust failover & sovereignty invariants */
        attribute requireMtlsMigration : Boolean = true;
        attribute requireSlabDigest : Boolean = true;
        attribute requireUcanAdmission : Boolean = true;
        attribute forbidQuarantinedTarget : Boolean = true;
        attribute forbidDefederatedSpillover : Boolean = true;
        attribute maxFailoverLossSlabs : Integer = 0;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def LiveDisconnectFailoverPlane {
        attribute realDisconnectHookFired : Boolean = true;
        attribute localFailoverSelectedStandby : Boolean = true;
        attribute localPrewarmedSlabsSkipped : Integer = 2;
        attribute localDeltaSlabsMigrated : Integer = 1;
        attribute localBytesSaved : Integer = 16384;
        attribute localZeroSlabLoss : Boolean = true;
        attribute quarantinedTargetsExcluded : Integer = 1;
        attribute revokedTargetsExcluded : Integer = 1;
    }

    part def CrossBridgeSovereigntyPlane {
        attribute bridgeFailoverSucceeded : Boolean = true;
        attribute bridgeSlabsMigrated : Integer = 3;
        attribute bridgeZeroSlabLoss : Boolean = true;
        attribute defederatedSpilloverBlocked : Boolean = true;
        attribute defederatedForeignBytesLeaked : Integer = 0;
    }

    part def CoordinatedMultiDomainLoop {
        attribute disaggDomainEvolved : Boolean = true;
        attribute failoverDomainEvolved : Boolean = true;
        attribute sealedRejectsObserved : Integer = 2;
        attribute wireSyncPromotedCount : Integer = 2;
        attribute srfiRollbackBytes : Integer = 0;
    }

    part def EnsembleFailoverMigrationNode {
        attribute failoverModule : String = "runtime/evolution/failover-migration.ss";
        attribute disaggModule : String = "runtime/evolution/disagg-cluster.ss";
        attribute wireModule : String = "runtime/evolution/ensemble-wire.ss";
        attribute hostModule : String = "server/actor-protocol/ensemble-host.ss";
        part failoverPolicy : FailoverMigrationPolicyProfile;
        part liveFailover : LiveDisconnectFailoverPlane;
        part bridgeSovereignty : CrossBridgeSovereigntyPlane;
        part coordinatedLoop : CoordinatedMultiDomainLoop;
    }

    calc def FailoverPolicyBoundsValid {
        in probeMs : Integer;
        in drainMs : Integer;
        in retries : Integer;
        in bridgeBias : Integer;
        in prewarmDepth : Integer;
        in maxLoss : Integer;
        return ok : Boolean =
            (probeMs >= 100) and (probeMs <= 5000)
            and (drainMs >= 200) and (drainMs <= 10000)
            and (retries >= 1) and (retries <= 5)
            and (bridgeBias >= 0) and (bridgeBias <= 40)
            and (prewarmDepth >= 1) and (prewarmDepth <= 8)
            and (maxLoss == 0);
    }

    calc def FailoverMigrationAdmitted {
        in boundsOk : Boolean;
        in reqMtls : Boolean;
        in reqDigest : Boolean;
        in reqUcan : Boolean;
        in forbidQuarantined : Boolean;
        in forbidDefedSpillover : Boolean;
        in hookFired : Boolean;
        in localStandbySelected : Boolean;
        in prewarmSkipped : Integer;
        in localDeltaMigrated : Integer;
        in localBytesSaved : Integer;
        in localZeroLoss : Boolean;
        in qExcluded : Integer;
        in revExcluded : Integer;
        in bridgeOk : Boolean;
        in bridgeMigrated : Integer;
        in bridgeZeroLoss : Boolean;
        in defedBlocked : Boolean;
        in defedLeakedBytes : Integer;
        in disaggEvolved : Boolean;
        in failoverEvolved : Boolean;
        in sealedRejects : Integer;
        in wirePromoted : Integer;
        in srfiRollbackBytes : Integer;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            boundsOk and reqMtls and reqDigest and reqUcan
            and forbidQuarantined and forbidDefedSpillover
            and hookFired and localStandbySelected
            and (prewarmSkipped >= 1) and (localDeltaMigrated >= 1)
            and (localBytesSaved >= 4096) and localZeroLoss
            and (qExcluded >= 1) and (revExcluded >= 1)
            and bridgeOk and (bridgeMigrated >= 1) and bridgeZeroLoss
            and defedBlocked and (defedLeakedBytes == 0)
            and disaggEvolved and failoverEvolved
            and (sealedRejects >= 2) and (wirePromoted >= 2)
            and (srfiRollbackBytes == 0)
            and (parityPct == 100) and (driftPpm == 0)
            and (physMb >= 1) and (physMb <= 512);
    }

    part witnessFailoverNode : EnsembleFailoverMigrationNode;

    calc def Audit {
        in boundsOk : Boolean = FailoverPolicyBoundsValid(
            witnessFailoverNode.failoverPolicy.healthProbeMs,
            witnessFailoverNode.failoverPolicy.drainTimeoutMs,
            witnessFailoverNode.failoverPolicy.migrationMaxRetries,
            witnessFailoverNode.failoverPolicy.crossBridgeFailoverBias,
            witnessFailoverNode.failoverPolicy.standbyPrewarmDepth,
            witnessFailoverNode.failoverPolicy.maxFailoverLossSlabs
        );
        return ok : Boolean = FailoverMigrationAdmitted(
            boundsOk,
            witnessFailoverNode.failoverPolicy.requireMtlsMigration,
            witnessFailoverNode.failoverPolicy.requireSlabDigest,
            witnessFailoverNode.failoverPolicy.requireUcanAdmission,
            witnessFailoverNode.failoverPolicy.forbidQuarantinedTarget,
            witnessFailoverNode.failoverPolicy.forbidDefederatedSpillover,
            witnessFailoverNode.liveFailover.realDisconnectHookFired,
            witnessFailoverNode.liveFailover.localFailoverSelectedStandby,
            witnessFailoverNode.liveFailover.localPrewarmedSlabsSkipped,
            witnessFailoverNode.liveFailover.localDeltaSlabsMigrated,
            witnessFailoverNode.liveFailover.localBytesSaved,
            witnessFailoverNode.liveFailover.localZeroSlabLoss,
            witnessFailoverNode.liveFailover.quarantinedTargetsExcluded,
            witnessFailoverNode.liveFailover.revokedTargetsExcluded,
            witnessFailoverNode.bridgeSovereignty.bridgeFailoverSucceeded,
            witnessFailoverNode.bridgeSovereignty.bridgeSlabsMigrated,
            witnessFailoverNode.bridgeSovereignty.bridgeZeroSlabLoss,
            witnessFailoverNode.bridgeSovereignty.defederatedSpilloverBlocked,
            witnessFailoverNode.bridgeSovereignty.defederatedForeignBytesLeaked,
            witnessFailoverNode.coordinatedLoop.disaggDomainEvolved,
            witnessFailoverNode.coordinatedLoop.failoverDomainEvolved,
            witnessFailoverNode.coordinatedLoop.sealedRejectsObserved,
            witnessFailoverNode.coordinatedLoop.wireSyncPromotedCount,
            witnessFailoverNode.coordinatedLoop.srfiRollbackBytes,
            witnessFailoverNode.failoverPolicy.requireParityPct,
            witnessFailoverNode.failoverPolicy.maxDriftPpm,
            witnessFailoverNode.failoverPolicy.maxPhysMb
        );
    }
}
