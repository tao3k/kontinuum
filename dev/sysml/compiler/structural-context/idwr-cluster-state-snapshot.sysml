// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Model: REQ-IDWR-101 Declarative Strong-Typed POO
// Record JSON-Proto Durable Cluster Control-Plane State Persistence,
// SHA-256-Sealed A/B Checkpoint & Zero-Loss EPP Router Crash-Restart Recovery
// (48th Verified IDWR SysML v2 Package / 290-Mutant CBMC Z3 Milestone).

package KontinuumIdwrClusterStateSnapshot {
    private import ScalarValues::*;

    attribute def NativeEmmuOnlyFlag :> Integer;
    attribute def Counter :> Integer;
    attribute def MemoryMb :> Integer;

    part def StateSnapshotProtoPlane {
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag = 1;
        attribute planesDisjoint : NativeEmmuOnlyFlag = 1;
        attribute ssProtoLoaded : NativeEmmuOnlyFlag = 1;
        attribute ssProtoInheritOk : NativeEmmuOnlyFlag = 1;
        attribute ifaceHasSs : NativeEmmuOnlyFlag = 1;
        attribute protoOverride200 : Counter = 1;
        attribute protoBad400 : Counter = 1;
        attribute nonAdmin403 : Counter = 1;
        attribute crashes : Counter = 0;
        attribute deadlocks : Counter = 0;
    }

    part def DurableCheckpointRecoveryPlane {
        attribute checkpointGen1200 : Counter = 1;
        attribute checkpointGen2200 : Counter = 1;
        attribute verifyIntact200 : Counter = 1;
        attribute restartAutorestoreOk : NativeEmmuOnlyFlag = 1;
        attribute restoredBackendsCount : Counter = 2;
        attribute restoredOwnersCount : Counter = 2;
        attribute restoredCanaryWeight : Counter = 50;
        attribute postRestartSync200 : Counter = 1;
        attribute postRestartXmSse200 : Counter = 1;
        attribute postRestartXmBridgeOk : NativeEmmuOnlyFlag = 1;
        attribute postRestartSseDeltas : Counter = 4;
        attribute postRestartSseDone : NativeEmmuOnlyFlag = 1;
        attribute tamperVerify409 : Counter = 1;
        attribute backupFallbackOk : NativeEmmuOnlyFlag = 1;
        attribute dualTamper409 : Counter = 1;
        attribute postFallbackSync200 : Counter = 1;
        attribute xtenant404 : Counter = 1;
        attribute metricsSsOk : NativeEmmuOnlyFlag = 1;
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

    requirement def ReqStateSnapshotProtoContract {
        doc /* Cluster state snapshot controller must load from declarative
             * kebab-case JSON-Proto with strong-typed :clan/poo/type Record
             * Contracts, expose seven-way unified control-plane interface
             * metadata, validate overrides (200/400), and enforce admin
             * authorization (403). */
        subject plane : StateSnapshotProtoPlane;
        require constraint {
            plane.emmuCacheNativeOnly == 1 and
            plane.planesDisjoint == 1 and
            plane.ssProtoLoaded == 1 and
            plane.ssProtoInheritOk == 1 and
            plane.ifaceHasSs == 1 and
            plane.protoOverride200 >= 1 and
            plane.protoBad400 >= 1 and
            plane.nonAdmin403 >= 1 and
            plane.crashes == 0 and
            plane.deadlocks == 0
        }
    }

    requirement def ReqDurableCheckpointAndTamperFallback {
        doc /* Control-plane state must persist via atomic SHA-256-sealed A/B
             * checkpoints, auto-restore backends, tenant ownership affinities,
             * canary weights, and fairness rules across router crash-restart
             * without losing resident state, detect primary tampering (409),
             * automatically fall back to verified backup generation, and fail
             * closed (409) when both primary and backup are tampered. */
        subject snap : DurableCheckpointRecoveryPlane;
        require constraint {
            snap.checkpointGen1200 >= 1 and
            snap.checkpointGen2200 >= 1 and
            snap.verifyIntact200 >= 1 and
            snap.restartAutorestoreOk == 1 and
            snap.restoredBackendsCount >= 2 and
            snap.restoredOwnersCount >= 2 and
            snap.restoredCanaryWeight >= 1 and
            snap.postRestartSync200 >= 1 and
            snap.postRestartXmSse200 >= 1 and
            snap.postRestartXmBridgeOk == 1 and
            snap.postRestartSseDeltas >= 1 and
            snap.postRestartSseDone == 1 and
            snap.tamperVerify409 >= 1 and
            snap.backupFallbackOk == 1 and
            snap.dualTamper409 >= 1 and
            snap.postFallbackSync200 >= 1 and
            snap.xtenant404 >= 1 and
            snap.metricsSsOk == 1 and
            snap.recallSyscalls == 0
        }
    }

    requirement def ReqDualModelMemoryCbf {
        doc /* Dual-process 42.66 GiB cluster nodes must preserve zero model
             * reloads, zero NaN/Inf, and honest Darwin physical footprint
             * under the 512 MiB CBF ceiling across router crash-restart. */
        subject mem : DualModelNodeMemoryCbf;
        require constraint {
            mem.distinctModelsServed >= 2 and
            mem.modelReloadCount == 0 and
            mem.peakPhysMb >= 1 and mem.peakPhysMb <= 512 and
            mem.peakMtlMb >= 1 and mem.peakMtlMb <= 512 and
            mem.darwinHeadroomMb >= 4096 and
            mem.nanInfCount == 0
        }
    }

    part def ClusterStateSnapshotSystem {
        part protoPlane : StateSnapshotProtoPlane;
        part recoveryPlane : DurableCheckpointRecoveryPlane;
        part memoryCbf : DualModelNodeMemoryCbf;

        satisfy requirement reqProto : ReqStateSnapshotProtoContract by protoPlane;
        satisfy requirement reqRecovery : ReqDurableCheckpointAndTamperFallback by recoveryPlane;
        satisfy requirement reqMemory : ReqDualModelMemoryCbf by memoryCbf;
    }

    calc def Admitted {
        in emmuCacheNativeOnly : Integer;
        in planesDisjoint : Integer;
        in ssProtoLoaded : Integer;
        in ssProtoInheritOk : Integer;
        in ifaceHasSs : Integer;
        in protoOverride200 : Integer;
        in protoBad400 : Integer;
        in nonAdmin403 : Integer;
        in crashes : Integer;
        in deadlocks : Integer;
        in checkpointGen1200 : Integer;
        in checkpointGen2200 : Integer;
        in verifyIntact200 : Integer;
        in restartAutorestoreOk : Integer;
        in restoredBackendsCount : Integer;
        in restoredOwnersCount : Integer;
        in restoredCanaryWeight : Integer;
        in postRestartSync200 : Integer;
        in postRestartXmSse200 : Integer;
        in postRestartXmBridgeOk : Integer;
        in postRestartSseDeltas : Integer;
        in postRestartSseDone : Integer;
        in tamperVerify409 : Integer;
        in backupFallbackOk : Integer;
        in dualTamper409 : Integer;
        in postFallbackSync200 : Integer;
        in xtenant404 : Integer;
        in metricsSsOk : Integer;
        in recallSyscalls : Integer;
        in distinctModelsServed : Integer;
        in modelReloadCount : Integer;
        in peakPhysMb : Integer;
        in peakMtlMb : Integer;
        in darwinHeadroomMb : Integer;
        in nanInfCount : Integer;
        return : Boolean =
            emmuCacheNativeOnly == 1 and planesDisjoint == 1 and
            ssProtoLoaded == 1 and ssProtoInheritOk == 1 and ifaceHasSs == 1 and
            protoOverride200 >= 1 and protoBad400 >= 1 and nonAdmin403 >= 1 and
            crashes == 0 and deadlocks == 0 and
            checkpointGen1200 >= 1 and checkpointGen2200 >= 1 and verifyIntact200 >= 1 and
            restartAutorestoreOk == 1 and restoredBackendsCount >= 2 and restoredOwnersCount >= 2 and
            restoredCanaryWeight >= 1 and postRestartSync200 >= 1 and postRestartXmSse200 >= 1 and
            postRestartXmBridgeOk == 1 and postRestartSseDeltas >= 1 and postRestartSseDone == 1 and
            tamperVerify409 >= 1 and backupFallbackOk == 1 and dualTamper409 >= 1 and
            postFallbackSync200 >= 1 and xtenant404 >= 1 and metricsSsOk == 1 and
            recallSyscalls == 0 and
            distinctModelsServed >= 2 and modelReloadCount == 0 and
            peakPhysMb >= 1 and peakPhysMb <= 512 and
            peakMtlMb >= 1 and peakMtlMb <= 512 and
            darwinHeadroomMb >= 4096 and nanInfCount == 0;
    }

    calc def Audit {
        return : Boolean =
            Admitted(1, 1, 1, 1, 1, 1, 1, 1, 0, 0,
                     1, 1, 1, 1, 2, 2, 50, 1, 1, 1, 4, 1, 1, 1, 1, 1, 1, 1, 0,
                     2, 0, 470, 357, 32768, 0) and
            not Admitted(0, 0, 0, 0, 0, 0, 0, 0, 1, 1,
                         1, 1, 1, 1, 2, 2, 50, 1, 1, 1, 4, 1, 1, 1, 1, 1, 1, 1, 0,
                         2, 0, 470, 357, 32768, 0) and
            not Admitted(1, 1, 1, 1, 1, 1, 1, 1, 0, 0,
                         0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2,
                         2, 0, 470, 357, 32768, 0) and
            not Admitted(1, 1, 1, 1, 1, 1, 1, 1, 0, 0,
                         1, 1, 1, 1, 2, 2, 50, 1, 1, 1, 4, 1, 1, 1, 1, 1, 1, 1, 0,
                         1, 2, 2048, 2048, 512, 1);
    }
}
