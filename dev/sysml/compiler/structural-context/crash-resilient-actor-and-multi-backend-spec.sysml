/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Crash-Resilient Actor & Multi-Backend ModelSpec Architecture Boundary
 * (`dev/sysml/compiler/structural-context/crash-resilient-actor-and-multi-backend-spec.sysml`):
 *   - Multi-Backend ModelSpec: Unified `ModelSpec` Graph IR across CPU, Metal, CUDA, and Ascend
 *     plus live HTTP telemetry separating `fast` bare-pointer MPS dispatches
 *     from strict 0-ULP `audit` isolation (`audit_external_dispatches == 0`).
 *   - Crash-Resilient Actor Wire: Event-driven peer-disconnect waiter wake-up inside
 *     `EnsembleActorHost` (`< 5 ms`, zero 30s timeout hang, zero `thread-sleep!`)
 *     and `SIGKILL`-resilient multi-process distributed tree-race with fail-closed
 *     `Audit0ULP` custody and zero leaked COW slabs across surviving workers.
 */

package KontinuumCrashResilientActorAndMultiBackendSpec {
  private import ScalarValues::*;

  part def MultiBackendModelSpecContract {
    attribute cpuDrivenByModelSpec : Boolean = true;
    attribute metalDrivenByModelSpec : Boolean = true;
    attribute cudaDrivenByModelSpec : Boolean = true;
    attribute ascendDerivesModelSpec : Boolean = true;
    attribute hardcodedFamilyStringBranches : Integer = 0;
    attribute fastHttpDispatchesBarePtrMps : Boolean = true;
    attribute auditExternalLinearDispatches : Integer = 0;
    attribute contractOk : Boolean =
      cpuDrivenByModelSpec and metalDrivenByModelSpec and
      cudaDrivenByModelSpec and ascendDerivesModelSpec and
      (hardcodedFamilyStringBranches == 0) and
      fastHttpDispatchesBarePtrMps and
      (auditExternalLinearDispatches == 0);
  }

  part def EnsembleDisconnectWakeupContract {
    attribute tracksWaiterPeerDid : Boolean = true;
    attribute wakesBlockedCallersOnEof : Boolean = true;
    attribute zeroSleepPollingCalls : Integer = 0;
    attribute blockedWaitersAfterPeerDeath : Integer = 0;
    attribute wakeupOk : Boolean =
      tracksWaiterPeerDid and wakesBlockedCallersOnEof and
      (zeroSleepPollingCalls == 0) and
      (blockedWaitersAfterPeerDeath == 0);
  }

  part def CrashResilientDistributedRaceContract {
    attribute auditFailClosedOnCrash : Boolean = true;
    attribute fastWorkerServedUnderAudit : Integer = 0;
    attribute deadShardMarkedDownAndEpochBumped : Boolean = true;
    attribute cancelSentOnlyToHealthyLosers : Boolean = true;
    attribute survivingWorkersLiveCowSlabs : Integer = 0;
    attribute allAuditCrashFailsClosed : Boolean = true;
    attribute raceOk : Boolean =
      auditFailClosedOnCrash and
      (fastWorkerServedUnderAudit == 0) and
      deadShardMarkedDownAndEpochBumped and
      cancelSentOnlyToHealthyLosers and
      (survivingWorkersLiveCowSlabs == 0) and
      allAuditCrashFailsClosed;
  }

  part def CrashResilientAndMultiBackendBoundary {
    part specContract : MultiBackendModelSpecContract;
    part wakeupContract : EnsembleDisconnectWakeupContract;
    part raceContract : CrashResilientDistributedRaceContract;

    attribute admitted : Boolean =
      specContract.contractOk and
      wakeupContract.wakeupOk and
      raceContract.raceOk;
  }
}
