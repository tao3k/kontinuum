// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Model: Ensemble Transport, IDWR Mesh, and Cadence
// Orchestrator Fault Accounting, Atomic State Visibility, and Eager POO
// Materialization.

package ResidencyTransportMeshAndCadenceFaultSafety {
  private import ScalarValues::*;

  part def EnsembleTransportFaultPlane {
    attribute hostTeardownFaults : Integer;
    attribute txFaults : Integer;
    attribute rxTeardownFaults : Integer;
    attribute disconnectWakeups : Integer;
    attribute disconnectDelivered : Integer;
  }

  part def IdwrMeshFaultPlane {
    attribute rpcIoFaults : Integer;
    attribute spanCleanupFaults : Integer;
    attribute journalCleanupFaults : Integer;
    attribute allMeshFactoriesMaterialized : Boolean;
  }

  part def CadenceOrchestratorAtomicPlane {
    attribute cadenceFaults : Integer;
    attribute atomicStagesPublished : Boolean;
    attribute atomicHeadroomPublished : Boolean;
    attribute allCadenceObjectsMaterialized : Boolean;
  }

  part def ResidencyTransportMeshAndCadenceSystem {
    part transport : EnsembleTransportFaultPlane;
    part mesh : IdwrMeshFaultPlane;
    part cadence : CadenceOrchestratorAtomicPlane;
  }

  requirement def ZeroSilentTransportMeshCadenceFaultsReq {
    doc /* Every teardown, close, wake, persistence, and cleanup exception across
         * ensemble-host, ensemble-peer-tx, ensemble-peer-rx, idwr-mesh, and
         * cadence-orchestrator must be atomically accounted and logged rather
         * than discarded via (with-catch void ...). */
  }

  requirement def TruthfulDisconnectWakeupAccountingReq {
    doc /* deliver-disconnect-entry! increments disconnect-wakeups strictly after
         * thread-send-fast! succeeds; send failures increment txFaults only. */
  }

  requirement def AtomicCadenceSnapshotVisibilityReq {
    doc /* cadence-orchestrator stage lists, evolution state, and headroom
         * telemetry snapshots use acquire/release atomic-box cells (zero raw
         * non-atomic boxes). */
  }

  requirement def EagerPooMaterializationReq {
    doc /* Every static concrete POO prototype and factory-constructed instance
         * across ensemble-peer-rx, idwr-mesh, and cadence-orchestrator is
         * eagerly forced via force-object before concurrent publication. */
  }

  part system : ResidencyTransportMeshAndCadenceSystem;

  requirement zeroSilentFaults : ZeroSilentTransportMeshCadenceFaultsReq;
  requirement truthfulDisconnectWakeups : TruthfulDisconnectWakeupAccountingReq;
  requirement atomicCadenceVisibility : AtomicCadenceSnapshotVisibilityReq;
  requirement eagerPooMaterialization : EagerPooMaterializationReq;

  satisfy zeroSilentFaults by system;
  satisfy truthfulDisconnectWakeups by system;
  satisfy atomicCadenceVisibility by system;
  satisfy eagerPooMaterialization by system;
}
