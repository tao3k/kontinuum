// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.ActorLockFreeCoordinationProtocol
// Feature:   ActorLockFreeCoordinationProtocol

package KontinuumActorLockFreeCoordinationProtocol {
  private import ScalarValues::*;

  requirement <'REQ-ALFCP-1'> LockFreePageBufferDirectory {
    doc /* offheap-data-lane eliminates its raw page-buffer mutex via a 16-shard
         * inline struct-atomic CAS persistent directory whose linearizable pop
         * guarantees strictly at-most-once arena unmap under concurrent frees. */
  }

  requirement <'REQ-ALFCP-2'> LockFreeAscentOnceCacheAndCdclStore {
    doc /* idwr-ascent-mesh eliminates all four raw mutexes via a 3-slot inline
         * struct-atomic CAS once-compiled program cache and a sealed final
         * cdcl-clause-store using CAS deduplicating set-union with wait-free reads. */
  }

  requirement <'REQ-ALFCP-3'> LockFreeMonotonicRaceEpochCas {
    doc /* branch-steal-mesh eliminates its raw victim mutex and boxed atomic
         * counters via an inline struct-atomic CAS monotonic race-epoch lattice
         * supporting arbitrary fixnum and bignum epochs plus inline telemetry. */
  }

  requirement <'REQ-ALFCP-4'> LockFreeCoalescerRegistryAndObsWindow {
    doc /* bitplane-fastweight-actor and bitplane-fastweight-turn-exec eliminate
         * both active-coalescer and observation-window raw mutexes via inline
         * struct-atomic CAS persistent lists with bounded 16-entry window capacity. */
  }

  requirement <'REQ-ALFCP-5'> ZeroMutexPerTurnAtomicAccumulator {
    doc /* mcone-hole-turn-exec eliminates per-turn raw mutex allocation and all
         * locked stat updates via a sealed inline struct-atomic turn accumulator
         * with first-writer-wins CAS abort-reason latching. */
  }

  requirement <'REQ-ALFCP-6'> UniversalDirectReplyPeerServingConvergence {
    doc /* Local serving actor facades across span-serving-actor, mcone-hole-actor,
         * bitplane-fastweight-actor, idwr-mesh-actor (upgraded to spawn-actor and
         * eager actor-local-state), live-serving-convergence-actor/turn, and
         * adaptive-actor-supervisor/types route local RPCs through static
         * DirectReplyPeer + Completion with zero caller-mailbox scan and keep
         * every server/actor-protocol module at or below 650 lines. */
  }

  part def ActorLockFreeCoordinationContract {
    attribute rawCoordinationMutexCount     : Integer = 0;
    attribute doublePageUnmapCount          : Integer = 0;
    attribute duplicateCdclClauseCount      : Integer = 0;
    attribute epochRegressionCount          : Integer = 0;
    attribute maxObservationWindow          : Integer = 16;
    attribute maxActorProtocolModuleLines   : Integer = 650;
    attribute serverRawSpawnCount           : Integer = 0;
    attribute serverLegacyThreadReceiveCount : Integer = 0;
    attribute repoProductionCondvarCount    : Integer = 0;
  }

  part actorLockFreeCoordination : ActorLockFreeCoordinationContract;

  satisfy LockFreePageBufferDirectory by actorLockFreeCoordination;
  satisfy LockFreeAscentOnceCacheAndCdclStore by actorLockFreeCoordination;
  satisfy LockFreeMonotonicRaceEpochCas by actorLockFreeCoordination;
  satisfy LockFreeCoalescerRegistryAndObsWindow by actorLockFreeCoordination;
  satisfy ZeroMutexPerTurnAtomicAccumulator by actorLockFreeCoordination;
  satisfy UniversalDirectReplyPeerServingConvergence by actorLockFreeCoordination;
}
