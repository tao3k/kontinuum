// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Requirements Specification:
//   Transitive POO Registry Materialization & Observable Regime-Memory Load-Fault Isolation

package TransitiveRegistryMaterializationAndRegimeLoadFaultIsolation {
    private import ScalarValues::*;

    item def MaterializedCompositePrototype {
        attribute rootMaterialized : Boolean;
        attribute nestedUnmaterializedCount : Integer;
    }

    item def RegimeLoadAccountingSnapshot {
        attribute restoredTotal : Integer;
        attribute loadFaultsTotal : Integer;
        attribute callerLivenessPreserved : Boolean;
    }

    part def TransitiveRegistryMaterializer {
        attribute materializesMachineSubtree : Boolean = true;
        attribute materializesModelGraphProto : Boolean = true;
        attribute materializesDTypePrototypes : Boolean = true;
        attribute materializesGraphPipelineProfiles : Boolean = true;
    }

    part def RegimeChampionMemoryCheckpointLoader {
        attribute isolatesIoAndJsonFaults : Boolean = true;
        attribute accountsLoadFaultsAtomically : Boolean = true;
        attribute absentFileIsZeroFaultColdStart : Boolean = true;
    }

    requirement def TransitivePrePublicationMaterializationReq {
        doc /* Every composite POO prototype published into a wait-free atomic registry
               (machine profiles with hardware/models/catalog/ops/tile-ops, model-graph
               family slices with nested model-proto, dtype prototypes, and graph-pipeline
               profiles) must be transitively materialized via force-object before
               publication so concurrent multi-thread reads observe zero lazy-slot races. */
        subject proto : MaterializedCompositePrototype;
        require constraint {
            proto.rootMaterialized and proto.nestedUnmaterializedCount == 0
        }
    }

    requirement def ObservableRegimeLoadFaultIsolationReq {
        doc /* Loading persisted regime-champion JSON checkpoints must fail closed on
               corrupted or non-hash payloads, preserve caller liveness, and atomically
               increment load_faults_total rather than silently erasing corruption. */
        subject snap : RegimeLoadAccountingSnapshot;
        require constraint {
            snap.callerLivenessPreserved and snap.loadFaultsTotal >= 0 and snap.restoredTotal >= 0
        }
    }

    part system {
        part materializer : TransitiveRegistryMaterializer;
        part checkpointLoader : RegimeChampionMemoryCheckpointLoader;
    }
}
