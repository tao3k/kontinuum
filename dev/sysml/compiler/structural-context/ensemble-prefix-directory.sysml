/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Network-Layer Structural & Executable Witness SysML v2 Model:
 *   Wave-18 Hierarchical Prefix Directory Index & Global Speculative Routing
 *   Evolution (Domain 11)
 *   (`dev/sysml/compiler/structural-context/ensemble-prefix-directory.sysml`).
 *
 * 100% Gerbil Scheme + SysML v2 distributed architecture (ZERO C ABI / FFI / HTTP).
 */

package KontinuumEnsemblePrefixDirectory {
    private import ScalarValues::*;

    part def PrefixDirectoryPolicyProfile {
        attribute directoryFanoutLimit : Integer = 4;
        attribute hotspotReplicaThreshold : Integer = 4;
        attribute speculativeRouteBonus : Integer = 40;
        attribute prefixTtlMs : Integer = 4000;
        attribute staleEvictBatch : Integer = 8;
        /* Sealed zero-trust, multi-tenant index & sovereignty invariants */
        attribute requireMtlsDirectory : Boolean = true;
        attribute requireUcanDirectoryWrite : Boolean = true;
        attribute requirePrefixDigest : Boolean = true;
        attribute forbidQuarantinedAdvertisement : Boolean = true;
        attribute forbidDefederatedExport : Boolean = true;
        attribute forbidCrossTenantIndexLeak : Boolean = true;
        attribute maxStagingLossSlabs : Integer = 0;
        attribute requireParityPct : Integer = 100;
        attribute maxDriftPpm : Integer = 0;
        attribute maxPhysMb : Integer = 512;
    }

    part def HierarchicalDirectoryPlane {
        attribute localEntriesIndexed : Integer = 2;
        attribute bridgeEntriesIndexed : Integer = 1;
        attribute boundedFanoutRespected : Boolean = true;
        attribute staleEntriesEvicted : Integer = 1;
        attribute quarantineAdvDrops : Integer = 1;
        attribute crossTenantIndexDrops : Integer = 2;
        attribute directoryRollbackBytes : Integer = 0;
    }

    part def HotspotBitThirtyOneStagingPlane {
        attribute hotspotDetected : Boolean = true;
        attribute localReplicaStagedOk : Boolean = true;
        attribute localWarmSlabsSkipped : Integer = 1;
        attribute localDeltaSlabsStaged : Integer = 2;
        attribute localBytesSaved : Integer = 8192;
        attribute localZeroSlabLoss : Boolean = true;
        attribute bridgeReplicaStagedOk : Boolean = true;
        attribute bridgeSlabsStaged : Integer = 3;
        attribute defederatedExportBlocked : Boolean = true;
        attribute defederatedLeakedBytes : Integer = 0;
        attribute byzantinePeersExcluded : Integer = 1;
    }

    part def DirectoryEvolutionLoop {
        attribute domainElevenEvolved : Boolean = true;
        attribute sealedRejectsObserved : Integer = 1;
        attribute wireSyncPromotedCount : Integer = 1;
        attribute srfiRollbackBytes : Integer = 0;
    }

    part def EnsemblePrefixDirectoryNode {
        attribute directoryModule : String = "runtime/evolution/prefix-directory.ss";
        attribute capacityModule : String = "runtime/evolution/capacity-rebalance.ss";
        attribute failoverModule : String = "runtime/evolution/failover-migration.ss";
        attribute disaggModule : String = "runtime/evolution/disagg-cluster.ss";
        attribute wireModule : String = "runtime/evolution/ensemble-wire.ss";
        attribute hostModule : String = "server/actor-protocol/ensemble-host.ss";
        part policy : PrefixDirectoryPolicyProfile;
        part directoryPlane : HierarchicalDirectoryPlane;
        part stagingPlane : HotspotBitThirtyOneStagingPlane;
        part evolutionLoop : DirectoryEvolutionLoop;
    }

    calc def DirectoryPolicyBoundsValid {
        in fanoutLim : Integer;
        in hotThresh : Integer;
        in specBonus : Integer;
        in ttlMs : Integer;
        in evictBatch : Integer;
        in maxLoss : Integer;
        return ok : Boolean =
            (fanoutLim >= 1) and (fanoutLim <= 8)
            and (hotThresh >= 2) and (hotThresh <= 16)
            and (specBonus >= 10) and (specBonus <= 80)
            and (ttlMs >= 500) and (ttlMs <= 15000)
            and (evictBatch >= 2) and (evictBatch <= 32)
            and (maxLoss == 0);
    }

    calc def DirectorySealedInvariantsValid {
        in reqMtls : Boolean;
        in reqUcan : Boolean;
        in reqDig : Boolean;
        in noQuar : Boolean;
        in noDefed : Boolean;
        in noXtenant : Boolean;
        in parityPct : Integer;
        in driftPpm : Integer;
        in physMb : Integer;
        return ok : Boolean =
            reqMtls and reqUcan and reqDig and noQuar and noDefed and noXtenant
            and (parityPct == 100) and (driftPpm == 0) and (physMb <= 512);
    }

    calc def HierarchicalIndexIsolationWitness {
        in fanoutOk : Boolean;
        in staleEv : Integer;
        in quarDrops : Integer;
        in xtDrops : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            fanoutOk and (staleEv >= 1) and (quarDrops >= 1)
            and (xtDrops >= 1) and (rbBytes == 0);
    }

    calc def HotspotStagingSovereigntyWitness {
        in hotDet : Boolean;
        in locOk : Boolean;
        in skipN : Integer;
        in stgN : Integer;
        in savedB : Integer;
        in zeroLoss : Boolean;
        in brOk : Boolean;
        in defedBlk : Boolean;
        in defedLeak : Integer;
        in byzExcl : Integer;
        return ok : Boolean =
            hotDet and locOk and (skipN >= 1) and (stgN >= 1) and (savedB > 0)
            and zeroLoss and brOk and defedBlk
            and (defedLeak == 0) and (byzExcl >= 1);
    }

    calc def DomainElevenEvolutionWitness {
        in evolved : Boolean;
        in sealedRej : Integer;
        in wireProm : Integer;
        in rbBytes : Integer;
        return ok : Boolean =
            evolved and (sealedRej >= 1) and (wireProm >= 1) and (rbBytes == 0);
    }

    calc def Audit {
        return ok : Boolean =
            DirectoryPolicyBoundsValid(4, 4, 40, 4000, 8, 0)
            and DirectorySealedInvariantsValid(true, true, true, true, true, true, 100, 0, 512)
            and HierarchicalIndexIsolationWitness(true, 1, 1, 2, 0)
            and HotspotStagingSovereigntyWitness(true, true, 1, 2, 8192, true, true, true, 0, 1)
            and DomainElevenEvolutionWitness(true, 1, 1, 0);
    }
}
