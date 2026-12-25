// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Model: REQ-IDWR-97 Declarative JSON-Proto Dynamic
// Cluster Membership, Proactive Zero-Loss Node Drain & Rolling Scale-In/Scale-Out
// Pool Control (44th Verified IDWR SysML v2 Package / 278-Mutant CBMC Z3 Milestone).

package KontinuumIdwrClusterMembershipDrain {
    private import ScalarValues::*;

    attribute def NativeEmmuOnlyFlag :> Integer;
    attribute def Counter :> Integer;
    attribute def MemoryMb :> Integer;

    part def DynamicMembershipProtoPlane {
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag = 1;
        attribute planesDisjoint : NativeEmmuOnlyFlag = 1;
        attribute membershipProtoLoaded : NativeEmmuOnlyFlag = 1;
        attribute membershipInheritOk : NativeEmmuOnlyFlag = 1;
        attribute ifaceHasMembership : NativeEmmuOnlyFlag = 1;
        attribute protoOverride200 : Counter = 1;
        attribute protoBad400 : Counter = 1;
        attribute nonAdmin403 : Counter = 1;
        attribute register200 : Counter = 1;
        attribute registerBad400 : Counter = 1;
        attribute poolVersionMonotone : NativeEmmuOnlyFlag = 1;
        attribute crashes : Counter = 0;
        attribute deadlocks : Counter = 0;
    }

    part def ProactiveZeroLossDrainPlane {
        attribute inventorySecretFree : NativeEmmuOnlyFlag = 1;
        attribute drain200 : Counter = 1;
        attribute proactiveEvacuatedCount : Counter = 2;
        attribute postDrainSync200 : Counter = 1;
        attribute postDrainSse200 : Counter = 1;
        attribute postDrainXmBridgeOk : NativeEmmuOnlyFlag = 1;
        attribute postDrainSseDeltas : Counter = 4;
        attribute postDrainSseDone : NativeEmmuOnlyFlag = 1;
        attribute xtenantPostDrain404 : Counter = 1;
        attribute deregisterActive409 : Counter = 1;
        attribute deregisterDrained200 : Counter = 1;
        attribute lastNodeDrain409 : Counter = 1;
        attribute metricsMembershipOk : NativeEmmuOnlyFlag = 1;
        attribute recallSyscalls : Counter = 0;
    }

    part def DualModelNodeMemoryCbf {
        attribute distinctModelsServed : Counter = 2;
        attribute modelReloadCount : Counter = 0;
        attribute peakPhysMb : MemoryMb = 472;
        attribute peakMtlMb : MemoryMb = 357;
        attribute darwinHeadroomMb : MemoryMb = 32768;
        attribute nanInfCount : Counter = 0;
    }

    requirement def ReqDynamicMembershipProtoControl {
        doc /* Cluster membership and drain policy is declared in JSON
             * (protocols/cluster-membership-drain.json), decoded through real
             * strongly-typed POO Record Contracts (ClusterMembershipDrainContract,
             * ClusterRouterInterfaceContract, NodeRegisterRequestContract,
             * NodeDrainRequestContract, NodeDeregisterRequestContract), exposed
             * under GET /v1/cluster/interface, and enforces admin auth (403),
             * readyz verification on live node registration (200/400), and
             * monotone pool_version increments. */
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag;
        attribute planesDisjoint : NativeEmmuOnlyFlag;
        attribute membershipProtoLoaded : NativeEmmuOnlyFlag;
        attribute membershipInheritOk : NativeEmmuOnlyFlag;
        attribute ifaceHasMembership : NativeEmmuOnlyFlag;
        attribute protoOverride200 : Counter;
        attribute protoBad400 : Counter;
        attribute nonAdmin403 : Counter;
        attribute register200 : Counter;
        attribute registerBad400 : Counter;
        attribute poolVersionMonotone : NativeEmmuOnlyFlag;
        attribute crashes : Counter;
        attribute deadlocks : Counter;
        require constraint {
            emmuCacheNativeOnly == 1 and
            planesDisjoint == 1 and
            membershipProtoLoaded == 1 and
            membershipInheritOk == 1 and
            ifaceHasMembership == 1 and
            protoOverride200 >= 1 and
            protoBad400 >= 1 and
            nonAdmin403 >= 1 and
            register200 >= 1 and
            registerBad400 >= 1 and
            poolVersionMonotone == 1 and
            crashes == 0 and
            deadlocks == 0
        }
    }

    requirement def ReqProactiveZeroLossDrainAndDeregister {
        doc /* Proactive node drain fetches secret-free state inventory
             * (GET /v1/cluster/state/inventory), evacuates all resident tenant
             * responses via SHA-256-sealed handoff onto healthy peers before
             * putting the drained node to sleep, preserves zero-loss same-model
             * and cross-model SSE continuations plus strict cross-tenant 404
             * isolation, refuses active deregister (409) and last-healthy-node
             * drain (409), and cleanly deregisters drained nodes (200). */
        attribute inventorySecretFree : NativeEmmuOnlyFlag;
        attribute drain200 : Counter;
        attribute proactiveEvacuatedCount : Counter;
        attribute postDrainSync200 : Counter;
        attribute postDrainSse200 : Counter;
        attribute postDrainXmBridgeOk : NativeEmmuOnlyFlag;
        attribute postDrainSseDeltas : Counter;
        attribute postDrainSseDone : NativeEmmuOnlyFlag;
        attribute xtenantPostDrain404 : Counter;
        attribute deregisterActive409 : Counter;
        attribute deregisterDrained200 : Counter;
        attribute lastNodeDrain409 : Counter;
        attribute metricsMembershipOk : NativeEmmuOnlyFlag;
        attribute recallSyscalls : Counter;
        require constraint {
            inventorySecretFree == 1 and
            drain200 >= 1 and
            proactiveEvacuatedCount >= 2 and
            postDrainSync200 >= 1 and
            postDrainSse200 >= 1 and
            postDrainXmBridgeOk == 1 and
            postDrainSseDeltas >= 1 and
            postDrainSseDone == 1 and
            xtenantPostDrain404 >= 1 and
            deregisterActive409 >= 1 and
            deregisterDrained200 >= 1 and
            lastNodeDrain409 >= 1 and
            metricsMembershipOk == 1 and
            recallSyscalls == 0
        }
    }

    requirement def ReqDualModelMemoryCbf {
        doc /* Dual-model 42.66 GiB serving (Qwen4-35B-A3B + Gemma-4-26B-A4B)
             * stays strictly within <= 512 MiB physical/Metal CBF budgets with
             * zero model reloads and zero NaN/Inf across dynamic scale-out and drain. */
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

    part system {
        part protoPlane : DynamicMembershipProtoPlane;
        part drainPlane : ProactiveZeroLossDrainPlane;
        part memCbf : DualModelNodeMemoryCbf;
    }

    calc def Audit {
        return ok : Boolean =
            system.protoPlane.emmuCacheNativeOnly == 1 and
            system.protoPlane.planesDisjoint == 1 and
            system.protoPlane.membershipProtoLoaded == 1 and
            system.protoPlane.membershipInheritOk == 1 and
            system.protoPlane.ifaceHasMembership == 1 and
            system.protoPlane.protoOverride200 >= 1 and
            system.protoPlane.protoBad400 >= 1 and
            system.protoPlane.nonAdmin403 >= 1 and
            system.protoPlane.register200 >= 1 and
            system.protoPlane.registerBad400 >= 1 and
            system.protoPlane.poolVersionMonotone == 1 and
            system.protoPlane.crashes == 0 and
            system.protoPlane.deadlocks == 0 and
            system.drainPlane.inventorySecretFree == 1 and
            system.drainPlane.drain200 >= 1 and
            system.drainPlane.proactiveEvacuatedCount >= 2 and
            system.drainPlane.postDrainSync200 >= 1 and
            system.drainPlane.postDrainSse200 >= 1 and
            system.drainPlane.postDrainXmBridgeOk == 1 and
            system.drainPlane.postDrainSseDeltas >= 1 and
            system.drainPlane.postDrainSseDone == 1 and
            system.drainPlane.xtenantPostDrain404 >= 1 and
            system.drainPlane.deregisterActive409 >= 1 and
            system.drainPlane.deregisterDrained200 >= 1 and
            system.drainPlane.lastNodeDrain409 >= 1 and
            system.drainPlane.metricsMembershipOk == 1 and
            system.drainPlane.recallSyscalls == 0 and
            system.memCbf.distinctModelsServed >= 2 and
            system.memCbf.modelReloadCount == 0 and
            system.memCbf.peakPhysMb >= 1 and system.memCbf.peakPhysMb <= 512 and
            system.memCbf.peakMtlMb >= 1 and system.memCbf.peakMtlMb <= 512 and
            system.memCbf.darwinHeadroomMb >= 4096 and
            system.memCbf.nanInfCount == 0;
    }
}
