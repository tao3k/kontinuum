// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.NativeActorDirectForwardDispatchProtocol
// Feature:   NativeActorDirectForwardDispatchProtocol
//
// Structural contract for hardware-adaptive persistent native `spawn-actor`
// request dispatch pools, Drain-Before-Stop close conservation, zero-thread
// `DirectReplyPeer` single-hop proxy reply forwarding, and native adaptive
// spin-wait companion protocol Actors across `server/actor-protocol/`.

package KontinuumNativeActorDirectForwardDispatchProtocol {
  private import ScalarValues::*;

  part def NativeActorDirectForwardDispatchProtocolContract {
    attribute repoProductionCondvarBudget : Integer = 0;
    attribute rawMutexBudget : Integer = 0;
    attribute perRequestEngineSpawnBudget : Integer = 0;
    attribute perRequestRouterSpawnBudget : Integer = 0;
    attribute cacheLinePadSlots : Integer = 16;
    attribute maxModuleLines : Integer = 650;
  }

  requirement def <'REQ-NADFDP-1'> ZeroPerRequestThreadSpawnAcrossEngineAndRouter {
    doc /* server/actor-protocol/engine-actor.ss and server/actor-protocol/cluster-router.ss must spawn zero ephemeral per-request threads while preserving zero condition variables and zero raw mutexes across all production trees. */
  }

  requirement def <'REQ-NADFDP-2'> HardwareAdaptivePersistentDispatchPoolAndDrainBeforeStop {
    doc /* server/actor-protocol/native-actor-dispatch-pool.ss derives persistent native spawn-actor worker cardinality from live host hardware telemetry via compute-adaptive-actor-plan (zero hardcoded thread counts), runs eager ActorState adaptive spin-before-park burst loops, and enforces 128B-isolated packed (closed-bit | in-flight) admission with strict 4-step Drain-Before-Stop shutdown. */
  }

  requirement def <'REQ-NADFDP-3'> ZeroThreadDirectReplyPeerSingleHopForwarding {
    doc /* Single-hop LocalActor cluster-router forwards (generate-repairable, tree-repair-race) bypass intermediate thread spawning and dispatch workers via static zero-closure DirectReplyPeer callbacks with 128B-isolated inline CAS exact-once handled guards and stale-seqno rejection. */
  }

  requirement def <'REQ-NADFDP-4'> ExceptionSafeExactOnceReplySettlementAndFailClosedClose {
    doc /* Every admitted dispatch-pool request settles its caller Envelope exact-once (translating uncaught worker exceptions into explicit error reply alists) inside unwind-protect that decrements in-flight and signals drain on the (closed && in-flight == 0) edge; closed pools reject new admissions fail-closed. */
  }

  requirement def <'REQ-NADFDP-5'> NativeSpawnActorBurstConvergenceForCompanionActors {
    doc /* engine-actor supervisor, engine-fast-lanes (kv and ctrl), single-flight-forest, merkle-kv-prefix, branch-steal-mesh, spec-memo-tree, offheap-session, and triple-overlap-scheduler all spawn via native spawn-actor with eager ActorState, mailbox-take-deadline! + mailbox-take-nonblocking! burst draining, and thread-send-fast! signaling. */
  }

  requirement def <'REQ-NADFDP-6'> StrictLeanQuintDivisionAndVerifiedSmpEvidence {
    doc /* Lean 4 on tao3k/lean-poo mechanizes unbounded C3 precedence, typed RecordDescription cold-slot framing, Patch/Obligation stability, SharedCellRefinement, ComponentPublication, hardware-adaptive worker sizing bounds and pressure antitonicity, packed admission bijection, Drain-Before-Stop conservation, and DirectReplyPeer exact-once delivery; Quint independently model-checks bounded fine-grained multi-Actor interleavings with zero duplicated obligations. */
  }

  part contractInstance : NativeActorDirectForwardDispatchProtocolContract;
}
