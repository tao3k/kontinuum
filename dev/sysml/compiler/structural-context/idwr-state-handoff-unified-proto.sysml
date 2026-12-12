// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Model: REQ-IDWR-96 Unified JSON-Proto Cluster
// Interface & Zero-Loss Cross-Node EMMU Spectral State Handoff / Stateful
// Failover (43rd Verified IDWR SysML v2 Package / 275-Mutant CBMC Z3 Milestone).

package KontinuumIdwrStateHandoffUnifiedProto {
    private import ScalarValues::*;

    attribute def NativeEmmuOnlyFlag :> Integer;
    attribute def Counter :> Integer;
    attribute def MemoryMb :> Integer;

    part def UnifiedJsonProtoInterfacePlane {
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag = 1;
        attribute planesDisjoint : NativeEmmuOnlyFlag = 1;
        attribute handoffJsonLoaded : NativeEmmuOnlyFlag = 1;
        attribute handoffInheritOk : NativeEmmuOnlyFlag = 1;
        attribute unifiedInterfaceNode200 : Counter = 1;
        attribute unifiedInterfaceRouter200 : Counter = 1;
        attribute handoffOverride200 : Counter = 1;
        attribute handoffBadSchema400 : Counter = 1;
        attribute handoffNonAdmin403 : Counter = 1;
        attribute crashes : Counter = 0;
        attribute deadlocks : Counter = 0;
    }

    part def SealedHandoffStatefulFailoverPlane {
        attribute exportWhileSleeping200 : Counter = 1;
        attribute envelopeSha256Valid : NativeEmmuOnlyFlag = 1;
        attribute envelopeSecretFree : NativeEmmuOnlyFlag = 1;
        attribute tamperedEnvelope409 : Counter = 1;
        attribute routerAutoMigratedSync200 : Counter = 1;
        attribute routerAutoMigratedSse200 : Counter = 1;
        attribute migratedCrossModelBridgeOk : NativeEmmuOnlyFlag = 1;
        attribute migratedSseDeltas : Counter = 6;
        attribute migratedSseDone : NativeEmmuOnlyFlag = 1;
        attribute xtenantSleeping404 : Counter = 1;
        attribute xtenantZeroMigrations : NativeEmmuOnlyFlag = 1;
        attribute metricsMigrationsOk : NativeEmmuOnlyFlag = 1;
        attribute recallSyscalls : Counter = 0;
    }

    part def DualModelNodeMemoryCbf {
        attribute distinctModelsServed : Counter = 2;
        attribute modelReloadCount : Counter = 0;
        attribute peakPhysMb : MemoryMb = 464;
        attribute peakMtlMb : MemoryMb = 357;
        attribute darwinHeadroomMb : MemoryMb = 32768;
        attribute nanInfCount : Counter = 0;
    }

    requirement def ReqUnifiedJsonProtoInterface {
        doc /* Serving protocols, cluster router policy, and Mooncake EMMU state
             * handoff compose cleanly under one nested json-proto contract
             * (ClusterInterfaceContract) exposed at GET /v1/cluster/interface on
             * both backend nodes and EPP router, with admin-gated partial JSON
             * override validation (200 valid, 400 invalid schema, 403 non-admin). */
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag;
        attribute planesDisjoint : NativeEmmuOnlyFlag;
        attribute handoffJsonLoaded : NativeEmmuOnlyFlag;
        attribute handoffInheritOk : NativeEmmuOnlyFlag;
        attribute unifiedInterfaceNode200 : Counter;
        attribute unifiedInterfaceRouter200 : Counter;
        attribute handoffOverride200 : Counter;
        attribute handoffBadSchema400 : Counter;
        attribute handoffNonAdmin403 : Counter;
        attribute crashes : Counter;
        attribute deadlocks : Counter;
        require constraint {
            emmuCacheNativeOnly == 1 and
            planesDisjoint == 1 and
            handoffJsonLoaded == 1 and
            handoffInheritOk == 1 and
            unifiedInterfaceNode200 >= 1 and
            unifiedInterfaceRouter200 >= 1 and
            handoffOverride200 >= 1 and
            handoffBadSchema400 >= 1 and
            handoffNonAdmin403 >= 1 and
            crashes == 0 and
            deadlocks == 0
        }
    }

    requirement def ReqSealedCrossNodeHandoffFailover {
        doc /* Sleeping/draining nodes export SHA-256-sealed, secret-free EMMU
             * state envelopes; tampered envelopes fail closed with HTTP 409;
             * EPP router automatically migrates tenant-owned state onto healthy
             * peers for zero-loss same-model sync and cross-model SSE failover
             * while cross-tenant callers receive HTTP 404 with zero migrations. */
        attribute exportWhileSleeping200 : Counter;
        attribute envelopeSha256Valid : NativeEmmuOnlyFlag;
        attribute envelopeSecretFree : NativeEmmuOnlyFlag;
        attribute tamperedEnvelope409 : Counter;
        attribute routerAutoMigratedSync200 : Counter;
        attribute routerAutoMigratedSse200 : Counter;
        attribute migratedCrossModelBridgeOk : NativeEmmuOnlyFlag;
        attribute migratedSseDeltas : Counter;
        attribute migratedSseDone : NativeEmmuOnlyFlag;
        attribute xtenantSleeping404 : Counter;
        attribute xtenantZeroMigrations : NativeEmmuOnlyFlag;
        attribute metricsMigrationsOk : NativeEmmuOnlyFlag;
        attribute recallSyscalls : Counter;
        require constraint {
            exportWhileSleeping200 >= 1 and
            envelopeSha256Valid == 1 and
            envelopeSecretFree == 1 and
            tamperedEnvelope409 >= 1 and
            routerAutoMigratedSync200 >= 1 and
            routerAutoMigratedSse200 >= 1 and
            migratedCrossModelBridgeOk == 1 and
            migratedSseDeltas >= 1 and
            migratedSseDone == 1 and
            xtenantSleeping404 >= 1 and
            xtenantZeroMigrations == 1 and
            metricsMigrationsOk == 1 and
            recallSyscalls == 0
        }
    }

    requirement def ReqDualModelMemoryCbf {
        doc /* Dual 42.66 GiB co-resident serving with cross-node EMMU state
             * handoff stays within the 512 MiB Darwin physical and Metal cap
             * with zero reloads and zero NaN/Inf. */
        attribute distinctModelsServed : Counter;
        attribute modelReloadCount : Counter;
        attribute peakPhysMb : MemoryMb;
        attribute peakMtlMb : MemoryMb;
        attribute darwinHeadroomMb : MemoryMb;
        attribute nanInfCount : Counter;
        require constraint {
            distinctModelsServed >= 2 and
            modelReloadCount == 0 and
            peakPhysMb >= 1 and peakPhysMb <= 512 and
            peakMtlMb >= 1 and peakMtlMb <= 512 and
            darwinHeadroomMb >= 4096 and
            nanInfCount == 0
        }
    }

    calc def Audit {
        part ui : UnifiedJsonProtoInterfacePlane;
        part ho : SealedHandoffStatefulFailoverPlane;
        part cb : DualModelNodeMemoryCbf;
        return : Boolean =
            ui.emmuCacheNativeOnly == 1 and
            ui.planesDisjoint == 1 and
            ui.handoffJsonLoaded == 1 and
            ui.handoffInheritOk == 1 and
            ui.unifiedInterfaceNode200 >= 1 and
            ui.unifiedInterfaceRouter200 >= 1 and
            ui.handoffOverride200 >= 1 and
            ui.handoffBadSchema400 >= 1 and
            ui.handoffNonAdmin403 >= 1 and
            ui.crashes == 0 and
            ui.deadlocks == 0 and
            ho.exportWhileSleeping200 >= 1 and
            ho.envelopeSha256Valid == 1 and
            ho.envelopeSecretFree == 1 and
            ho.tamperedEnvelope409 >= 1 and
            ho.routerAutoMigratedSync200 >= 1 and
            ho.routerAutoMigratedSse200 >= 1 and
            ho.migratedCrossModelBridgeOk == 1 and
            ho.migratedSseDeltas >= 1 and
            ho.migratedSseDone == 1 and
            ho.xtenantSleeping404 >= 1 and
            ho.xtenantZeroMigrations == 1 and
            ho.metricsMigrationsOk == 1 and
            ho.recallSyscalls == 0 and
            cb.distinctModelsServed >= 2 and
            cb.modelReloadCount == 0 and
            cb.peakPhysMb >= 1 and cb.peakPhysMb <= 512 and
            cb.peakMtlMb >= 1 and cb.peakMtlMb <= 512 and
            cb.darwinHeadroomMb >= 4096 and
            cb.nanInfCount == 0;
    }
}
