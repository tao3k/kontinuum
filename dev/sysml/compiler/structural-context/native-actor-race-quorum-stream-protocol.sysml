/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: SysML.Runtime.Concurrency
 * Feature:   NativeActorRaceQuorumStreamProtocol
 */

package NativeActorRaceQuorumStreamProtocol {
  private import ScalarValues::*;

  requirement def ZeroCondvarStreamRaceArbiterRequirement {
    doc /* REQ-NARQS-1: `runtime/concurrency/race-coordinator.ss` replaces
         * `stream-race-arbiter` mutexes, condition variables, and heap-boxed
         * atomics with 128-byte cache-line-isolated inline MOP atomic slots
         * (`struct-atomic-*`) and Gerbil-SMP native 4-state lock-free
         * `:std/sync/completion` gates (`win-comp`, `drain-comp`), plus an
         * exact-once shard settlement bitmask and 16-shard striped
         * `race-cancel-fence` using `thread-send-fast!`. */
  }

  requirement def ZeroCondvarCalmQuorumCompletionRequirement {
    doc /* REQ-NARQS-2: `calm-quorum-collector` replaces its condition variable
         * and `%cv-wait-relock-timeout!` loop with a native `:std/sync/completion`
         * (`ready-comp`) posted strictly outside the collector mutex, preserving
         * distinct-issuer replay rejection, monotone early-wakeup / fail-fast,
         * and non-monotone full frontier closure with `spawn-actor` workers. */
  }

  requirement def LockFreeThreeStateMicroStreamBrokerRequirement {
    doc /* REQ-NARQS-3: `runtime/concurrency/micro-stream.ss` eliminates the
         * last condition variable in `runtime/concurrency/` by replacing
         * `wake-mu`/`wake-cv` on `micro-stream-broker` with a 100% lock-free
         * 3-state `wake-comp-slot` (`IDLE | WAKE_PENDING | SLEEPING(comp)`)
         * Dekker SeqCst Completion-slot exchange, 128-byte isolated inline MOP
         * atomics on `two-queue-merger` and `micro-stream-broker`, and
         * `thread-send-fast!` receipt delivery. */
  }

  requirement def AdaptiveSpinWorkStealPoolRequirement {
    doc /* REQ-NARQS-4: `ws-steal-pool` and `%ws-lease-entry` eliminate `err-mu`
         * via lock-free inline atomic CAS (`#f -> err`), convert hot counters
         * to inline MOP atomic slots, and run Chase-Lev background workers as
         * native `spawn-actor` actors with eager `(actor-local-state)` and
         * `mailbox-take-deadline!` woken by `thread-send-fast!`. */
  }

  requirement def ZeroThreadDirectReplyClusterDispatchRequirement {
    doc /* REQ-NARQS-5: `server/actor-protocol/cluster-router.ss` activates
         * eager `ActorState` adaptive spin on `start-cluster-router!`, uses
         * zero-thread `DirectReplyPeer` callback envelopes via `thread-send-fast!`
         * for `LocalActor` workers in `dispatch-distributed-tree-race!`,
         * `dispatch-calm-quorum!`, and `%dispatch-cancel-race-epoch!` with
         * exact-once shard settlement, and pipelines `cluster-fanout-branches!`
         * over `cluster-call-async` Completions. */
  }

  requirement def DualFormalVerificationAndRuntimeZeroCondvarRequirement {
    doc /* REQ-NARQS-6: Unbounded 3-state broker wake-slot conservation,
         * exact-once `DirectReplyPeer` settlement, race linearizability, and
         * CALM barrier soundness are mechanized in Lean 4 on `tao3k/lean-poo`;
         * bounded fine-grained multi-Actor Dekker and duplicate-reply
         * interleavings are verified in Quint with zero duplicated obligations;
         * compiled 12-core SMP stress and `Std.Testing` PBT/complexity/bench
         * verify `RUNTIME_CONCURRENCY_CONDVAR_CALLS=0`,
         * `ACTOR_PROTOCOL_CONDVAR_CALLS=0`, and `RAW_MUTEX_PRODUCTION_TREES=0`. */
  }

  part def InlineAtomicRaceAndCalmCoordinator {
    doc /* Zero-condvar 16-shard `race-cancel-fence`, lock-free `stream-race-arbiter`,
         * and `Completion`-backed `calm-quorum-collector`
         * (`runtime/concurrency/race-coordinator.ss`). */
  }

  part def LockFreeMicroStreamAndWsStealPool {
    doc /* Lock-free 3-state `Completion`-slot `micro-stream-broker`, inline-atomic
         * `two-queue-merger`, and eager `ActorState` Chase-Lev `ws-steal-pool`
         * (`runtime/concurrency/micro-stream.ss`). */
  }

  part def DirectReplyClusterRouterMesh {
    doc /* Zero-thread `DirectReplyPeer` callback dispatch for distributed races,
         * CALM quorums, cancel broadcasts, and pipelined `cluster-call-async`
         * fan-out (`server/actor-protocol/cluster-router.ss`). */
  }

  part def NativeActorRaceQuorumStreamSystem {
    part raceCalmCoord   : InlineAtomicRaceAndCalmCoordinator;
    part microStreamPool : LockFreeMicroStreamAndWsStealPool;
    part clusterMesh     : DirectReplyClusterRouterMesh;

    requirement reqNarqsStreamRace  : ZeroCondvarStreamRaceArbiterRequirement;
    requirement reqNarqsCalmQuorum  : ZeroCondvarCalmQuorumCompletionRequirement;
    requirement reqNarqsBrokerWake  : LockFreeThreeStateMicroStreamBrokerRequirement;
    requirement reqNarqsWsStealPool : AdaptiveSpinWorkStealPoolRequirement;
    requirement reqNarqsDirectReply : ZeroThreadDirectReplyClusterDispatchRequirement;
    requirement reqNarqsDualFormal  : DualFormalVerificationAndRuntimeZeroCondvarRequirement;

    satisfy reqNarqsStreamRace  by raceCalmCoord;
    satisfy reqNarqsCalmQuorum  by raceCalmCoord;
    satisfy reqNarqsBrokerWake  by microStreamPool;
    satisfy reqNarqsWsStealPool by microStreamPool;
    satisfy reqNarqsDirectReply by clusterMesh;
    satisfy reqNarqsDualFormal  by clusterMesh;
  }
}
