// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.NativeActorServingSupervisorProtocol
// Feature:   NativeActorServingSupervisorProtocol
//
// Structural contract for native `spawn-actor` serving supervisor convergence,
// hardware-adaptive coordinator & distiller shard sizing, pre-enqueue atomic
// Drain-Before-Stop close ordering, modularized serving supervisor facades
// (<= 650 lines per module), and zero-poll event-driven gossip sentinel
// termination across `server/actor-protocol/`.

package KontinuumNativeActorServingSupervisorProtocol {
  private import ScalarValues::*;

  part def NativeActorServingSupervisorProtocolContract {
    attribute repoProductionCondvarBudget : Integer = 0;
    attribute rawMutexBudget : Integer = 0;
    attribute perTurnSupervisorSpawnBudget : Integer = 0;
    attribute gossipPollSleepMsBudget : Integer = 0;
    attribute maxSupervisorModuleLines : Integer = 650;
  }

  requirement def <'REQ-NASSP-1'> ZeroPerTurnThreadSpawnAcrossServingSupervisors {
    doc /* live-serving-convergence-actor, mcone-hole-actor, bitplane-fastweight-actor, and span-serving-actor spawn zero ephemeral per-turn worker threads and run their supervisor and distiller loops via native spawn-actor with eager actor-local-state while preserving zero condition variables and zero raw mutexes across all production trees. */
  }

  requirement def <'REQ-NASSP-2'> HardwareAdaptiveCoordinatorAndDistillerShardMesh {
    doc /* live-serving-convergence-actor derives coordinator and background distiller shard counts from live host hardware telemetry via probe-adaptive-actor-hardware and resolve-adaptive-dispatch-workers (zero hardcoded core counts) and gates coordinator startup on an explicit completion publication barrier before serving turns. */
  }

  requirement def <'REQ-NASSP-3'> AtomicPreEnqueueAdmissionAndDrainBeforeCloseOrdering {
    doc /* live-serving-convergence-actor, mcone-hole-actor, and bitplane-fastweight-actor dispatch concurrent turns and distillation RPCs through persistent native-actor-dispatch-pool instances whose packed (closed | in-flight) admission increments before enqueue and whose 4-step Drain-Before-Stop close completes before any lease ledger, epistemic backbone, distiller shard, or owned child supervisor teardown. */
  }

  requirement def <'REQ-NASSP-4'> ModularizedServingSupervisorFacadesUnderSixFiftyLines {
    doc /* span-serving-actor, mcone-hole-actor, bitplane-fastweight-actor, and live-serving-convergence-actor are cleanly decomposed into turn-execution submodules and native supervisor facades, keeping every touched and newly authored module at or below 650 lines while preserving 100 percent of public exports and ABI. */
  }

  requirement def <'REQ-NASSP-5'> EventDrivenZeroPollFederatedStrategyGossipActor {
    doc /* server/actor-protocol/residency-mesh-bridge.ss runs its federated strategy gossip receiver as a native spawn-actor using event-driven mailbox-take-deadline! + mailbox-take-nonblocking! burst draining and immediate thread-send-fast! stop-sentinel shutdown with zero 50ms polling sleep wakeups. */
  }

  requirement def <'REQ-NASSP-6'> StrictLeanQuintDivisionAndVerifiedTwelveCoreEvidence {
    doc /* Lean 4 on tao3k/lean-poo proves unbounded C3 precedence, RecordDescription cold-slot framing, Patch/Obligation stability, SharedCellRefinement, ComponentPublication, hardware-adaptive coordinator/distiller sizing bounds and pressure antitonicity, pre-enqueue teardown ordering conservation, and zero-poll gossip sentinel prefix completeness; Quint independently explores bounded multi-Actor startup barrier, pre-increment drain race, unwind, and gossip sentinel interleavings with zero duplicated obligations. */
  }

  part contractInstance : NativeActorServingSupervisorProtocolContract;
}
