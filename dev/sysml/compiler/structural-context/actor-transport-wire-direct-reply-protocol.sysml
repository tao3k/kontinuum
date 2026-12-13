// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.ActorTransportWireDirectReplyProtocol
// Feature:   ActorTransportWireDirectReplyProtocol
//
// Structural contract for zero-raw-spawn transport convergence across all of
// `server/actor-protocol/`, native remote `Handle` wire `DirectReplyPeer`
// delivery & crash wakeup, symmetric native `spawn-actor` RX lane extraction,
// Drain-Before-Stop disconnect-hook dispatch pool, and structured nursery
// parallel dial & tri-plane verification.

package KontinuumActorTransportWireDirectReplyProtocol {
  private import ScalarValues::*;

  part def ActorTransportWireDirectReplyContract {
    attribute serverActorProtocolRawSpawnBudget : Integer = 0;
    attribute repoProductionCondvarBudget : Integer = 0;
    attribute rawMutexBudget : Integer = 0;
    attribute maxTransportHostLines : Integer = 650;
    attribute disconnectHookPostCloseBudget : Integer = 0;
    attribute orphanDialLeakBudget : Integer = 0;
  }

  requirement def <'REQ-NATWDRP-1'> ZeroRawSpawnAcrossAllServerActorProtocol {
    doc /* Every module under server/actor-protocol/ eliminates raw spawn/name and bare spawn calls, converging onto native spawn-actor, persistent native-actor-dispatch-pool, DirectReplyPeer, and structured :std/sync/nursery while preserving zero production condition variables and zero raw mutexes. */
  }

  requirement def <'REQ-NATWDRP-2'> RemoteWireDirectReplyPeerExactOnceAndCrashWakeup {
    doc /* ensemble-host-send! and ensemble-host-send-direct-tracked! natively accept DirectReplyPeer sources over remote Handle wire envelopes, registering them in reply-waiters and channel waiter-q; dispatch-inbound-envelope!, deliver-disconnect-entry!, and ensemble-host-cancel-reply-waiter! atomically claim 0->1 for exact-once callback delivery, protocol/seqno validation, sub-millisecond disconnect wakeup, and zero-leak timeout reclamation. */
  }

  requirement def <'REQ-NATWDRP-3'> SymmetricNativeSpawnActorRxLaneModularization {
    doc /* runtime/residency/features/ensemble-peer-rx/rx.ss (mounted via Runtime.residency +ensemble-peer-rx) extracts inbound wire envelope/fast-rpc/raw-slab dispatch and spawns per-channel RX actors via native spawn-actor with eager actor-local-state, bringing ensemble-host.ss cleanly below 650 lines while preserving 100 percent of public ABI. */
  }

  requirement def <'REQ-NATWDRP-4'> DrainBeforeStopDisconnectHookDispatchPool {
    doc /* ensemble-actor-host routes peer disconnect hooks through a lazily initialized hardware-adaptive native-actor-dispatch-pool bounded by probe-adaptive-actor-hardware and drains all admitted hooks via native-actor-dispatch-pool-close! inside ensemble-host-close! before returning, eliminating post-close hook execution and unbounded disconnect thread storms. */
  }

  requirement def <'REQ-NATWDRP-5'> StructuredNurseryParallelDialAndTriplaneVerifiers {
    doc /* ensemble-host-connect-data! uses :std/sync/nursery with-nursery and nursery-spawn/name with deterministic partial-failure rollback of channels and data networks, while idwr-triplane-tx.ss and idwr-nested-triplane.ss execute parallel verifiers via hardware-bounded :std/sync/nursery parallel-map with zero orphan threads. */
  }

  requirement def <'REQ-NATWDRP-6'> ZeroThreadRemoteHandleRaceQuorumAndCancelDispatch {
    doc /* server/actor-protocol/cluster-race-quorum-dispatch.ss dispatches distributed tree-race shards, CALM k-of-n quorum calls, and fire-and-forget race cancellations over ensemble-actor-host remote Handles via zero-thread DirectReplyPeer and non-blocking connected-channel sends, with lazy persistent native-actor-dispatch-pool fallback for generic mock ActorHosts and zero spawn/name calls. */
  }

  part contractInstance : ActorTransportWireDirectReplyContract;
}
