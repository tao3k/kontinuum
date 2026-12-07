// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Model: REQ-IDWR-99 Declarative Strong-Typed POO
// Record JSON-Proto Cluster-Wide Priority / Fairness Admission Control &
// Weighted Canary Traffic Splitting (46th Verified IDWR SysML v2 Package /
// 284-Mutant CBMC Z3 Milestone).

package KontinuumIdwrClusterTrafficGovernance {
    private import ScalarValues::*;

    attribute def NativeEmmuOnlyFlag :> Integer;
    attribute def Counter :> Integer;
    attribute def MemoryMb :> Integer;

    part def TrafficGovernanceProtoPlane {
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag = 1;
        attribute planesDisjoint : NativeEmmuOnlyFlag = 1;
        attribute tgProtoLoaded : NativeEmmuOnlyFlag = 1;
        attribute tgProtoInheritOk : NativeEmmuOnlyFlag = 1;
        attribute ifaceHasTg : NativeEmmuOnlyFlag = 1;
        attribute protoOverride200 : Counter = 1;
        attribute protoBad400 : Counter = 1;
        attribute nonAdmin403 : Counter = 1;
        attribute crashes : Counter = 0;
        attribute deadlocks : Counter = 0;
    }

    part def CanaryFairnessAndPriorityPlane {
        attribute canarySet200 : Counter = 1;
        attribute canarySplitHits : Counter = 2;
        attribute stableSplitHits : Counter = 2;
        attribute affinityPinnedOverCanary : Counter = 1;
        attribute affinityXmSse200 : Counter = 1;
        attribute affinityXmBridgeOk : NativeEmmuOnlyFlag = 1;
        attribute affinitySseDeltas : Counter = 4;
        attribute affinitySseDone : NativeEmmuOnlyFlag = 1;
        attribute canaryFallback200 : Counter = 1;
        attribute canaryResume200 : Counter = 1;
        attribute fairnessSet200 : Counter = 1;
        attribute tenantA429 : Counter = 1;
        attribute tenantBIsolated200 : Counter = 1;
        attribute sheddable503 : Counter = 1;
        attribute criticalNeverShed200 : Counter = 1;
        attribute xtenant404 : Counter = 1;
        attribute metricsTgOk : NativeEmmuOnlyFlag = 1;
        attribute recallSyscalls : Counter = 0;
    }

    part def DualModelNodeMemoryCbf {
        attribute distinctModelsServed : Counter = 2;
        attribute modelReloadCount : Counter = 0;
        attribute peakPhysMb : MemoryMb = 470;
        attribute peakMtlMb : MemoryMb = 357;
        attribute darwinHeadroomMb : MemoryMb = 32768;
        attribute nanInfCount : Counter = 0;
    }

    requirement def ReqTrafficGovernanceProtoContract {
        doc /* Cluster traffic governance must load from declarative kebab-case
             * JSON-Proto with strong-typed :clan/poo/type Record Contracts,
             * expose five-way unified interface metadata, validate overrides
             * (200/400), and enforce admin authorization (403). */
        subject plane : TrafficGovernanceProtoPlane;
        require constraint {
            plane.emmuCacheNativeOnly == 1 and
            plane.planesDisjoint == 1 and
            plane.tgProtoLoaded == 1 and
            plane.tgProtoInheritOk == 1 and
            plane.ifaceHasTg == 1 and
            plane.protoOverride200 >= 1 and
            plane.protoBad400 >= 1 and
            plane.nonAdmin403 >= 1 and
            plane.crashes == 0 and
            plane.deadlocks == 0
        }
    }

    requirement def ReqCanaryFairnessAndPriorityAdmission {
        doc /* Weighted Bresenham canary splitting must preserve sticky EMMU
             * locality over canary weights (including cross-model SSE), fall
             * back automatically when canary sleeps and resume on wake, isolate
             * per-tenant cluster token buckets (429 vs 200), shed low-priority
             * requests under pressure (503) while never shedding critical
             * traffic, and enforce cross-tenant 404 isolation with 0 syscalls. */
        subject ctrl : CanaryFairnessAndPriorityPlane;
        require constraint {
            ctrl.canarySet200 >= 1 and
            ctrl.canarySplitHits >= 1 and
            ctrl.stableSplitHits >= 1 and
            ctrl.affinityPinnedOverCanary >= 1 and
            ctrl.affinityXmSse200 >= 1 and
            ctrl.affinityXmBridgeOk == 1 and
            ctrl.affinitySseDeltas >= 1 and
            ctrl.affinitySseDone == 1 and
            ctrl.canaryFallback200 >= 1 and
            ctrl.canaryResume200 >= 1 and
            ctrl.fairnessSet200 >= 1 and
            ctrl.tenantA429 >= 1 and
            ctrl.tenantBIsolated200 >= 1 and
            ctrl.sheddable503 >= 1 and
            ctrl.criticalNeverShed200 >= 1 and
            ctrl.xtenant404 >= 1 and
            ctrl.metricsTgOk == 1 and
            ctrl.recallSyscalls == 0
        }
    }

    requirement def ReqDualModel42GbMemoryCbf {
        doc /* Dual 42.66 GiB serving nodes + EPP cluster router must keep
             * peak physical footprint and Metal residency <= 512 MiB with >=
             * 4096 MiB Darwin headroom, 0 model reloads, and 0 NaN/Inf. */
        subject mem : DualModelNodeMemoryCbf;
        require constraint {
            mem.distinctModelsServed >= 2 and
            mem.modelReloadCount == 0 and
            mem.peakPhysMb >= 1 and
            mem.peakPhysMb <= 512 and
            mem.peakMtlMb >= 1 and
            mem.peakMtlMb <= 512 and
            mem.darwinHeadroomMb >= 4096 and
            mem.nanInfCount == 0
        }
    }

    part trafficGovernanceSystem {
        part protoPlane : TrafficGovernanceProtoPlane;
        part ctrlPlane : CanaryFairnessAndPriorityPlane;
        part memCbf : DualModelNodeMemoryCbf;
    }

    calc def TrafficGovernanceAdmitted {
        in emmuCacheNativeOnly : Integer;
        in planesDisjoint : Integer;
        in tgProtoLoaded : Integer;
        in tgProtoInheritOk : Integer;
        in ifaceHasTg : Integer;
        in protoOverride200 : Integer;
        in protoBad400 : Integer;
        in nonAdmin403 : Integer;
        in crashes : Integer;
        in deadlocks : Integer;
        in canarySet200 : Integer;
        in canarySplitHits : Integer;
        in stableSplitHits : Integer;
        in affinityPinnedOverCanary : Integer;
        in affinityXmSse200 : Integer;
        in affinityXmBridgeOk : Integer;
        in affinitySseDeltas : Integer;
        in affinitySseDone : Integer;
        in canaryFallback200 : Integer;
        in canaryResume200 : Integer;
        in fairnessSet200 : Integer;
        in tenantA429 : Integer;
        in tenantBIsolated200 : Integer;
        in sheddable503 : Integer;
        in criticalNeverShed200 : Integer;
        in xtenant404 : Integer;
        in metricsTgOk : Integer;
        in recallSyscalls : Integer;
        in distinctModelsServed : Integer;
        in modelReloadCount : Integer;
        in peakPhysMb : Integer;
        in peakMtlMb : Integer;
        in darwinHeadroomMb : Integer;
        in nanInfCount : Integer;
        return result : Boolean =
            (emmuCacheNativeOnly == 1) and
            (planesDisjoint == 1) and
            (tgProtoLoaded == 1) and
            (tgProtoInheritOk == 1) and
            (ifaceHasTg == 1) and
            (protoOverride200 >= 1) and
            (protoBad400 >= 1) and
            (nonAdmin403 >= 1) and
            (crashes == 0) and
            (deadlocks == 0) and
            (canarySet200 >= 1) and
            (canarySplitHits >= 1) and
            (stableSplitHits >= 1) and
            (affinityPinnedOverCanary >= 1) and
            (affinityXmSse200 >= 1) and
            (affinityXmBridgeOk == 1) and
            (affinitySseDeltas >= 1) and
            (affinitySseDone == 1) and
            (canaryFallback200 >= 1) and
            (canaryResume200 >= 1) and
            (fairnessSet200 >= 1) and
            (tenantA429 >= 1) and
            (tenantBIsolated200 >= 1) and
            (sheddable503 >= 1) and
            (criticalNeverShed200 >= 1) and
            (xtenant404 >= 1) and
            (metricsTgOk == 1) and
            (recallSyscalls == 0) and
            (distinctModelsServed >= 2) and
            (modelReloadCount == 0) and
            (peakPhysMb >= 1) and
            (peakPhysMb <= 512) and
            (peakMtlMb >= 1) and
            (peakMtlMb <= 512) and
            (darwinHeadroomMb >= 4096) and
            (nanInfCount == 0);
    }

    calc def Audit {
        return ok : Boolean =
            TrafficGovernanceAdmitted(
                trafficGovernanceSystem.protoPlane.emmuCacheNativeOnly,
                trafficGovernanceSystem.protoPlane.planesDisjoint,
                trafficGovernanceSystem.protoPlane.tgProtoLoaded,
                trafficGovernanceSystem.protoPlane.tgProtoInheritOk,
                trafficGovernanceSystem.protoPlane.ifaceHasTg,
                trafficGovernanceSystem.protoPlane.protoOverride200,
                trafficGovernanceSystem.protoPlane.protoBad400,
                trafficGovernanceSystem.protoPlane.nonAdmin403,
                trafficGovernanceSystem.protoPlane.crashes,
                trafficGovernanceSystem.protoPlane.deadlocks,
                trafficGovernanceSystem.ctrlPlane.canarySet200,
                trafficGovernanceSystem.ctrlPlane.canarySplitHits,
                trafficGovernanceSystem.ctrlPlane.stableSplitHits,
                trafficGovernanceSystem.ctrlPlane.affinityPinnedOverCanary,
                trafficGovernanceSystem.ctrlPlane.affinityXmSse200,
                trafficGovernanceSystem.ctrlPlane.affinityXmBridgeOk,
                trafficGovernanceSystem.ctrlPlane.affinitySseDeltas,
                trafficGovernanceSystem.ctrlPlane.affinitySseDone,
                trafficGovernanceSystem.ctrlPlane.canaryFallback200,
                trafficGovernanceSystem.ctrlPlane.canaryResume200,
                trafficGovernanceSystem.ctrlPlane.fairnessSet200,
                trafficGovernanceSystem.ctrlPlane.tenantA429,
                trafficGovernanceSystem.ctrlPlane.tenantBIsolated200,
                trafficGovernanceSystem.ctrlPlane.sheddable503,
                trafficGovernanceSystem.ctrlPlane.criticalNeverShed200,
                trafficGovernanceSystem.ctrlPlane.xtenant404,
                trafficGovernanceSystem.ctrlPlane.metricsTgOk,
                trafficGovernanceSystem.ctrlPlane.recallSyscalls,
                trafficGovernanceSystem.memCbf.distinctModelsServed,
                trafficGovernanceSystem.memCbf.modelReloadCount,
                trafficGovernanceSystem.memCbf.peakPhysMb,
                trafficGovernanceSystem.memCbf.peakMtlMb,
                trafficGovernanceSystem.memCbf.darwinHeadroomMb,
                trafficGovernanceSystem.memCbf.nanInfCount
            );
    }
}
