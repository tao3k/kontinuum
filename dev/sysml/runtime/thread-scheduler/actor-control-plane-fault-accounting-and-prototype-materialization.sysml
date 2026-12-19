// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Requirements Specification:
//   Actor Control-Plane Fault Accounting & Eager POO Prototype Materialization

package ActorControlPlaneFaultAccountingAndPrototypeMaterialization {
    private import ScalarValues::*;

    item def ControlPlaneFaultTelemetry {
        attribute replyFaults : Integer;
        attribute probeFaults : Integer;
        attribute shutdownFaults : Integer;
        attribute silentFaultDrops : Integer;
    }

    item def ControlPlanePrototypeSet {
        attribute staticProtoCount : Integer;
        attribute unmaterializedProtoCount : Integer;
    }

    part def ActorDispatchPoolFaultTracker {
        attribute tracksWorkerReplyFaults : Boolean = true;
        attribute tracksClosedRejectReplyFaults : Boolean = true;
        attribute tracksDirectForwardReplyFaults : Boolean = true;
        attribute tracksShutdownFaults : Boolean = true;
    }

    part def AdaptiveActorSupervisorFaultTracker {
        attribute tracksHardwareProbeFaults : Boolean = true;
        attribute tracksReplyDeliveryFaults : Boolean = true;
        attribute preservesReleaseBeforeReply : Boolean = true;
    }

    part def ServingConvergenceShutdownObserver {
        attribute tracksLaneBFlushFaults : Boolean = true;
        attribute tracksShardShutdownRpcFaults : Boolean = true;
        attribute preservesDrainBeforeStopOrder : Boolean = true;
    }

    part def ControlPlanePrototypeMaterializer {
        attribute eagerlyForcesPolicyPrototypes : Boolean = true;
        attribute eagerlyForcesCoordinatorPrototypes : Boolean = true;
        attribute eagerlyForcesTelemetryCollectors : Boolean = true;
    }

    requirement def ObservableControlPlaneFaultAccountingReq {
        doc /* Reply delivery failures, hardware telemetry probe failures, and
               drain-before-stop shutdown RPC failures across the actor dispatch
               pool, adaptive actor supervisor, and serving convergence supervisor
               must be accounted atomically with zero silent catch erasure while
               preserving release-before-reply and shutdown liveness. */
        subject telemetry : ControlPlaneFaultTelemetry;
        require constraint {
            telemetry.silentFaultDrops == 0 and
            telemetry.replyFaults >= 0 and
            telemetry.probeFaults >= 0 and
            telemetry.shutdownFaults >= 0
        }
    }

    requirement def EagerControlPlanePrototypeMaterializationReq {
        doc /* Every static POO policy, coordinator, and telemetry collector
               prototype exported by concurrency and actor-protocol control-plane
               modules must be eagerly forced at module load so concurrent actor
               lookups observe zero lazy-slot initialization races. */
        subject protos : ControlPlanePrototypeSet;
        require constraint {
            protos.staticProtoCount >= 1 and protos.unmaterializedProtoCount == 0
        }
    }

    part system {
        part dispatchPoolTracker : ActorDispatchPoolFaultTracker;
        part supervisorTracker : AdaptiveActorSupervisorFaultTracker;
        part convergenceObserver : ServingConvergenceShutdownObserver;
        part protoMaterializer : ControlPlanePrototypeMaterializer;
    }
}
