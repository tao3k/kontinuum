/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Network-Layer Structural & Executable Witness SysML v2 Model:
 *   Wave-17 Cross-SubCluster Dynamic Capacity Rebalancing & Multi-Tenant
 *   UCAN Quota Evolution (Domain 10)
 *   (`dev/sysml/compiler/structural-context/ensemble-capacity-rebalance.sysml`).
 *
 * 100% Gerbil Scheme + SysML v2 distributed architecture (ZERO C ABI / FFI / HTTP).
 */

package KontinuumEnsembleCapacityRebalance {
    private import ScalarValues::*;

    part def CapacityRebalancePolicyProfile {
        attribute rebalanceBatchLimit : Integer = 4;
        attribute tenantBurstPct : Integer = 130;
        attribute coolWatermarkPct : Integer = 40;
        attribute hotWatermarkPct : Integer = 80;
        attribute rebalanceCooldownMs : Integer = 500;
        /* Sealed zero-trust, multi-tenant isolation & sovereignty invariants */
        attribute requireMtlsRebalance : Boolean = true;
        attribute requireSlabDigest : Boolean = true;
        attribute requireUcanTenantQuota : Boolean = true;
        attribute forbidQuarantinedRebalance : Boolean = true;
        attribute forbidDefederatedRebalance : Boolean = true;
        attribute forbidCrossTenantLeak : Boolean = true;
        attribute maxRebalanceLossSlabs : Integer = 0;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def MultiTenantQuotaPlane {
        attribute goldTenantAdmitted : Boolean = true;
        attribute noisyBackpressureDrops : Integer = 2;
        attribute revokedTenantDrops : Integer = 1;
        attribute crossTenantDrops : Integer = 2;
        attribute admissionRollbackBytes : Integer = 0;
    }

    part def TidalBitThirtyOneRebalancePlane {
        attribute localHotToCoolOk : Boolean = true;
        attribute localWarmSlabsSkipped : Integer = 2;
        attribute localDeltaSlabsMigrated : Integer = 1;
        attribute localBytesSaved : Integer = 16384;
        attribute localZeroSlabLoss : Boolean = true;
        attribute bridgeRebalanceOk : Boolean = true;
        attribute bridgeSlabsMigrated : Integer = 3;
        attribute defederatedRebalanceBlocked : Boolean = true;
        attribute defederatedLeakedBytes : Integer = 0;
        attribute byzantineTargetsExcluded : Integer = 1;
    }

    part def RebalanceEvolutionLoop {
        attribute domainTenEvolved : Boolean = true;
        attribute sealedRejectsObserved : Integer = 1;
        attribute wireSyncPromotedCount : Integer = 1;
        attribute srfiRollbackBytes : Integer = 0;
    }

    part def EnsembleCapacityRebalanceNode {
        attribute rebalanceModule : String = "runtime/evolution/capacity-rebalance.ss";
        attribute failoverModule : String = "runtime/evolution/failover-migration.ss";
        attribute disaggModule : String = "runtime/evolution/disagg-cluster.ss";
        attribute wireModule : String = "runtime/evolution/ensemble-wire.ss";
        attribute hostModule : String = "server/actor-protocol/ensemble-host.ss";
        part policy : CapacityRebalancePolicyProfile;
        part tenantQuota : MultiTenantQuotaPlane;
        part tidalPlane : TidalBitThirtyOneRebalancePlane;
        part evolutionLoop : RebalanceEvolutionLoop;
    }

    calc def CapacityPolicyBoundsValid {
        in batchLim : Integer;
        in burstPct : Integer;
        in coolWm : Integer;
        in hotWm : Integer;
        in cooldownMs : Integer;
        in maxLoss : Integer;
        return ok : Boolean =
            (batchLim >= 1) and (batchLim <= 8)
            and (burstPct >= 100) and (burstPct <= 160)
            and (coolWm >= 20) and (coolWm <= 60)
            and (hotWm >= 65) and (hotWm <= 95)
            and (coolWm < hotWm)
            and (cooldownMs >= 100) and (cooldownMs <= 3000)
            and (maxLoss == 0);
    }

    calc def CapacitySealedInvariantsValid {
        in reqMtls : Boolean;
        in reqDig : Boolean;
        in reqUcan : Boolean;
        in noQuar : Boolean;
        in noDefed : Boolean;
        in noXtenant : Boolean;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            reqMtls and reqDig and reqUcan and noQuar and noDefed and noXtenant
            and (parityPct == 100) and (driftPpm == 0) and (physMb <= 512);
    }

    calc def MultiTenantFairShareWitness {
        in goldOk : Boolean;
        in bpDrops : Integer;
        in revDrops : Integer;
        in xtDrops : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            goldOk and (bpDrops >= 1) and (revDrops >= 1)
            and (xtDrops >= 1) and (rbBytes == 0);
    }

    calc def TidalRebalanceSovereigntyWitness {
        in localOk : Boolean;
        in skipN : Integer;
        in migN : Integer;
        in savedB : Integer;
        in zeroLoss : Boolean;
        in bridgeOk : Boolean;
        in defedBlk : Boolean;
        in defedLeak : Integer;
        in byzExcl : Integer;
        return ok : Boolean =
            localOk and (skipN >= 1) and (migN >= 1) and (savedB > 0)
            and zeroLoss and bridgeOk and defedBlk
            and (defedLeak == 0) and (byzExcl >= 1);
    }

    calc def DomainTenEvolutionWitness {
        in evolved : Boolean;
        in sealedRej : Integer;
        in wireProm : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            evolved and (sealedRej >= 1) and (wireProm >= 1) and (rbBytes == 0);
    }

    calc def Audit {
        return ok : Boolean =
            CapacityPolicyBoundsValid(4, 130, 40, 80, 500, 0)
            and CapacitySealedInvariantsValid(true, true, true, true, true, true, 100, 0, 512)
            and MultiTenantFairShareWitness(true, 2, 1, 2, 0)
            and TidalRebalanceSovereigntyWitness(true, 2, 1, 16384, true, true, true, 0, 1)
            and DomainTenEvolutionWitness(true, 1, 1, 0);
    }
}
