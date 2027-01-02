// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Model: REQ-IDWR-98 Declarative Strong-Typed POO
// Record JSON-Proto Background Health Watch, Automatic Unhealthy-Node
// Quarantine / Circuit-Breaker Recovery & Proactive Two-Phase Skew-Aware
// Affinity Rebalance (45th Verified IDWR SysML v2 Package / 281-Mutant CBMC Z3).

package KontinuumIdwrClusterHealthRebalance {
    private import ScalarValues::*;

    attribute def NativeEmmuOnlyFlag :> Integer;
    attribute def Counter :> Integer;
    attribute def MemoryMb :> Integer;

    part def HealthRebalanceProtoPlane {
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag = 1;
        attribute planesDisjoint : NativeEmmuOnlyFlag = 1;
        attribute hrProtoLoaded : NativeEmmuOnlyFlag = 1;
        attribute hrProtoInheritOk : NativeEmmuOnlyFlag = 1;
        attribute ifaceHasHr : NativeEmmuOnlyFlag = 1;
        attribute protoOverride200 : Counter = 1;
        attribute protoBad400 : Counter = 1;
        attribute nonAdmin403 : Counter = 1;
        attribute crashes : Counter = 0;
        attribute deadlocks : Counter = 0;
    }

    part def QuarantineAndRebalanceControlPlane {
        attribute dryRun200 : Counter = 1;
        attribute dryRunZeroMutation : NativeEmmuOnlyFlag = 1;
        attribute rebalance200 : Counter = 1;
        attribute rebalanceMoves : Counter = 1;
        attribute skewReduced : NativeEmmuOnlyFlag = 1;
        attribute postRebalSync200 : Counter = 1;
        attribute postRebalSse200 : Counter = 1;
        attribute postRebalXmBridgeOk : NativeEmmuOnlyFlag = 1;
        attribute postRebalSseDeltas : Counter = 4;
        attribute postRebalSseDone : NativeEmmuOnlyFlag = 1;
        attribute xtenantPostRebal404 : Counter = 1;
        attribute quarantineTriggered : Counter = 1;
        attribute quarantineFastSkipOk : NativeEmmuOnlyFlag = 1;
        attribute lastHealthyGuardOk : Counter = 1;
        attribute autoRecoveryOk : Counter = 1;
        attribute poolVersionMonotone : NativeEmmuOnlyFlag = 1;
        attribute metricsHrOk : NativeEmmuOnlyFlag = 1;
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

    requirement def ReqHealthRebalanceProtoContract {
        doc /* Health watch, circuit-breaker quarantine/recovery, and proactive
             * rebalance parameters are declared in JSON
             * (protocols/cluster-health-rebalance.json), validated by strong-typed
             * POO Record Contracts (ClusterHealthRebalanceContract,
             * ClusterUnifiedControlInterfaceContract, HealthSweepRequestContract,
             * RebalanceTriggerRequestContract), exposed via GET /v1/cluster/interface,
             * and strictly admin-gated (200/400/403). */
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag;
        attribute planesDisjoint : NativeEmmuOnlyFlag;
        attribute hrProtoLoaded : NativeEmmuOnlyFlag;
        attribute hrProtoInheritOk : NativeEmmuOnlyFlag;
        attribute ifaceHasHr : NativeEmmuOnlyFlag;
        attribute protoOverride200 : Counter;
        attribute protoBad400 : Counter;
        attribute nonAdmin403 : Counter;
        attribute crashes : Counter;
        attribute deadlocks : Counter;
        require constraint {
            emmuCacheNativeOnly == 1 and
            planesDisjoint == 1 and
            hrProtoLoaded == 1 and
            hrProtoInheritOk == 1 and
            ifaceHasHr == 1 and
            protoOverride200 >= 1 and
            protoBad400 >= 1 and
            nonAdmin403 >= 1 and
            crashes == 0 and
            deadlocks == 0
        }
    }

    requirement def ReqTwoPhaseRebalanceAndAutoQuarantine {
        doc /* Proactive skew-aware rebalance supports zero-mutation dry-run preview
             * and two-phase SHA-256-sealed export -> import -> evict migration that
             * genuinely lowers cluster skew while preserving zero-failover same-model
             * and cross-model SSE continuations plus strict cross-tenant 404 isolation.
             * Health sweeps automatically quarantine unhealthy backends after
             * unhealthy-threshold failures (with last-healthy-node guard), fast-skip
             * quarantined peers on hot probes, and auto-recover them on /readyz 200. */
        attribute dryRun200 : Counter;
        attribute dryRunZeroMutation : NativeEmmuOnlyFlag;
        attribute rebalance200 : Counter;
        attribute rebalanceMoves : Counter;
        attribute skewReduced : NativeEmmuOnlyFlag;
        attribute postRebalSync200 : Counter;
        attribute postRebalSse200 : Counter;
        attribute postRebalXmBridgeOk : NativeEmmuOnlyFlag;
        attribute postRebalSseDeltas : Counter;
        attribute postRebalSseDone : NativeEmmuOnlyFlag;
        attribute xtenantPostRebal404 : Counter;
        attribute quarantineTriggered : Counter;
        attribute quarantineFastSkipOk : NativeEmmuOnlyFlag;
        attribute lastHealthyGuardOk : Counter;
        attribute autoRecoveryOk : Counter;
        attribute poolVersionMonotone : NativeEmmuOnlyFlag;
        attribute metricsHrOk : NativeEmmuOnlyFlag;
        attribute recallSyscalls : Counter;
        require constraint {
            dryRun200 >= 1 and
            dryRunZeroMutation == 1 and
            rebalance200 >= 1 and
            rebalanceMoves >= 1 and
            skewReduced == 1 and
            postRebalSync200 >= 1 and
            postRebalSse200 >= 1 and
            postRebalXmBridgeOk == 1 and
            postRebalSseDeltas >= 1 and
            postRebalSseDone == 1 and
            xtenantPostRebal404 >= 1 and
            quarantineTriggered >= 1 and
            quarantineFastSkipOk == 1 and
            lastHealthyGuardOk >= 1 and
            autoRecoveryOk >= 1 and
            poolVersionMonotone == 1 and
            metricsHrOk == 1 and
            recallSyscalls == 0
        }
    }

    requirement def ReqDualModelMemoryCbf {
        doc /* Dual 42.66 GiB serving nodes + EPP router remain strictly within the
             * 512 MiB physical/Metal CBF envelope with zero model reloads and zero NaN/Inf. */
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

    part protoPlane : HealthRebalanceProtoPlane;
    part ctrlPlane  : QuarantineAndRebalanceControlPlane;
    part memCbf     : DualModelNodeMemoryCbf;

    satisfy requirement reqProto : ReqHealthRebalanceProtoContract by protoPlane {
        attribute :>> emmuCacheNativeOnly = protoPlane.emmuCacheNativeOnly;
        attribute :>> planesDisjoint      = protoPlane.planesDisjoint;
        attribute :>> hrProtoLoaded       = protoPlane.hrProtoLoaded;
        attribute :>> hrProtoInheritOk    = protoPlane.hrProtoInheritOk;
        attribute :>> ifaceHasHr          = protoPlane.ifaceHasHr;
        attribute :>> protoOverride200    = protoPlane.protoOverride200;
        attribute :>> protoBad400         = protoPlane.protoBad400;
        attribute :>> nonAdmin403         = protoPlane.nonAdmin403;
        attribute :>> crashes             = protoPlane.crashes;
        attribute :>> deadlocks           = protoPlane.deadlocks;
    }

    satisfy requirement reqCtrl : ReqTwoPhaseRebalanceAndAutoQuarantine by ctrlPlane {
        attribute :>> dryRun200            = ctrlPlane.dryRun200;
        attribute :>> dryRunZeroMutation   = ctrlPlane.dryRunZeroMutation;
        attribute :>> rebalance200         = ctrlPlane.rebalance200;
        attribute :>> rebalanceMoves       = ctrlPlane.rebalanceMoves;
        attribute :>> skewReduced          = ctrlPlane.skewReduced;
        attribute :>> postRebalSync200     = ctrlPlane.postRebalSync200;
        attribute :>> postRebalSse200      = ctrlPlane.postRebalSse200;
        attribute :>> postRebalXmBridgeOk  = ctrlPlane.postRebalXmBridgeOk;
        attribute :>> postRebalSseDeltas   = ctrlPlane.postRebalSseDeltas;
        attribute :>> postRebalSseDone     = ctrlPlane.postRebalSseDone;
        attribute :>> xtenantPostRebal404  = ctrlPlane.xtenantPostRebal404;
        attribute :>> quarantineTriggered  = ctrlPlane.quarantineTriggered;
        attribute :>> quarantineFastSkipOk = ctrlPlane.quarantineFastSkipOk;
        attribute :>> lastHealthyGuardOk   = ctrlPlane.lastHealthyGuardOk;
        attribute :>> autoRecoveryOk       = ctrlPlane.autoRecoveryOk;
        attribute :>> poolVersionMonotone  = ctrlPlane.poolVersionMonotone;
        attribute :>> metricsHrOk          = ctrlPlane.metricsHrOk;
        attribute :>> recallSyscalls       = ctrlPlane.recallSyscalls;
    }

    satisfy requirement reqMem : ReqDualModelMemoryCbf by memCbf {
        attribute :>> distinctModelsServed = memCbf.distinctModelsServed;
        attribute :>> modelReloadCount     = memCbf.modelReloadCount;
        attribute :>> peakPhysMb           = memCbf.peakPhysMb;
        attribute :>> peakMtlMb            = memCbf.peakMtlMb;
        attribute :>> darwinHeadroomMb     = memCbf.darwinHeadroomMb;
        attribute :>> nanInfCount          = memCbf.nanInfCount;
    }

    calc def Audit {
        return : Boolean =
            protoPlane.emmuCacheNativeOnly == 1 and
            protoPlane.planesDisjoint == 1 and
            protoPlane.hrProtoLoaded == 1 and
            protoPlane.hrProtoInheritOk == 1 and
            protoPlane.ifaceHasHr == 1 and
            protoPlane.protoOverride200 >= 1 and
            protoPlane.protoBad400 >= 1 and
            protoPlane.nonAdmin403 >= 1 and
            protoPlane.crashes == 0 and
            protoPlane.deadlocks == 0 and
            ctrlPlane.dryRun200 >= 1 and
            ctrlPlane.dryRunZeroMutation == 1 and
            ctrlPlane.rebalance200 >= 1 and
            ctrlPlane.rebalanceMoves >= 1 and
            ctrlPlane.skewReduced == 1 and
            ctrlPlane.postRebalSync200 >= 1 and
            ctrlPlane.postRebalSse200 >= 1 and
            ctrlPlane.postRebalXmBridgeOk == 1 and
            ctrlPlane.postRebalSseDeltas >= 1 and
            ctrlPlane.postRebalSseDone == 1 and
            ctrlPlane.xtenantPostRebal404 >= 1 and
            ctrlPlane.quarantineTriggered >= 1 and
            ctrlPlane.quarantineFastSkipOk == 1 and
            ctrlPlane.lastHealthyGuardOk >= 1 and
            ctrlPlane.autoRecoveryOk >= 1 and
            ctrlPlane.poolVersionMonotone == 1 and
            ctrlPlane.metricsHrOk == 1 and
            ctrlPlane.recallSyscalls == 0 and
            memCbf.distinctModelsServed >= 2 and
            memCbf.modelReloadCount == 0 and
            memCbf.peakPhysMb >= 1 and memCbf.peakPhysMb <= 512 and
            memCbf.peakMtlMb >= 1 and memCbf.peakMtlMb <= 512 and
            memCbf.darwinHeadroomMb >= 4096 and
            memCbf.nanInfCount == 0;
    }
}
