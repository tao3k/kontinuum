/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: SysML.Server.ServingPlane
 * Feature:   ActorServingPlaneProtocol
 */

package ActorServingPlaneProtocol {
  private import ScalarValues::*;

  requirement def ZeroCondvarMultiWaiterEgressMailboxRequirement {
    doc /* REQ-NASPP-1: `server/scheduler-plane/serve-egress-mailbox.ss` eliminates
         * `r.ev-cv`, `g.mux-cv`, `%cv-wait-relock!`, and `%cv-broadcast!` by
         * converting `%ev-stream` to 128-byte cache-line-isolated inline MOP
         * atomic slots (`struct-atomic-*`) paired with a lock-free multi-waiter
         * broadcast `Completion` epoch gate (`wake-comp-slot` +
         * `%completion-wait-deadline!`), eliminating all mutex acquisitions on
         * push, pop, sleep, and wake while preserving linearizable Dekker
         * 2-phase close and exact-once reclaim ownership. */
  }

  requirement def LockFreeThreeStateSchedulerIngressGateRequirement {
    doc /* REQ-NASPP-2: `server/scheduler-plane/serve-ingress-lifecycle.ss` and
         * `server/scheduler-plane/scheduler-ingress-admit.ss` eliminate `s.q-cv`
         * and `%cv-wait-relock!` via 128-byte isolated inline MOP atomic slots
         * on `%server-ingress`, a lock-free 3-state `wake-comp-slot`
         * (`IDLE | WAKE_PENDING | SLEEPING(comp)`) with read-only busy fast-path
         * skip (`server-ingress-notify!`), and outside-lock idle/micro-coalescing
         * waiting (`server-ingress-wait!`) so `s.q-mutex` is never held while
         * sleeping and never acquired by wake signalers. */
  }

  requirement def ZeroCondvarAllServingPlanesConvergenceRequirement {
    doc /* REQ-NASPP-3: All remaining condition variable creators and signalers
         * across every serving plane (`serve-record-defs.ss`, `serve-types.ss`,
         * `semantic-repair-actor.ss`, `kv-tiering.ss`, `multi-choice.ss`,
         * `spec-prefix-admission.ss`, `kontinuum-serve.ss`, `metrics-routes.ss`)
         * converge onto `server-ingress-notify!` and `#f` legacy CV slots while
         * keeping `make-server-state`, `make-gen-req`, and `make-fanout-group`
         * 100% positional-ABI compatible, driving `SERVER_CONDVAR_CALLS = 0`
         * across 100% of `server/`. */
  }

  requirement def NativeActorEgressBrokerAndAdaptiveSpecTreeRequirement {
    doc /* REQ-NASPP-4: `runtime/residency/features/spec-egress-broker/broker.ss` and
         * `server/scheduler-plane/features/speculative-cascade/spec-tree-actors.ss` spawn native Gerbil-Actor
         * `spawn-actor` threads with eager `(actor-local-state)` adaptive spin
         * and hardware-adaptive worker pool sizing, replacing boxed frontier
         * counters with 128-byte isolated inline MOP atomic slots. */
  }

  requirement def ZeroThreadDirectReplySpecTreeGatherRequirement {
    doc /* REQ-NASPP-5: `build-spec-tree-parallel!` in
         * `server/scheduler-plane/features/speculative-cascade/spec-tree-actors.ss` dispatches sibling
         * speculative branches to `LocalActor` workers via `thread-send-fast!`
         * carrying a static `DirectReplyPeer` callback and a single shared
         * 128-byte isolated gather target with exact-once branch-settlement
         * bitmask and one `Completion`, eliminating per-branch caller
         * `actor-call-async` closures and mailbox round-trips. */
  }

  requirement def DualFormalVerificationAndZeroWarningServingPlaneRequirement {
    doc /* REQ-NASPP-6: Unbounded multi-waiter egress broadcast & Dekker close
         * conservation, 3-state scheduler ingress wake soundness with outside-lock
         * sleep, and exact-once `DirectReplyPeer` speculative tree gather &
         * topological causality are proven in Lean 4 on `tao3k/lean-poo`
         * (`ActorServingPlaneProtocolSafety.lean`), strictly separated from
         * bounded multi-Actor micro-step interleavings in Quint
         * (`actor-serving-plane/`); all converged modules remain
         * `< 800` lines and compile/test with zero warnings. */
  }

  part def NativeActorServingPlaneFabric {
    attribute serverCondvarCalls : Integer = 0;
    attribute runtimeConcurrencyCondvarCalls : Integer = 0;
    attribute actorProtocolCondvarCalls : Integer = 0;
    attribute rawMutexProductionTrees : Integer = 0;
    attribute cacheLinePadSlots : Integer = 16;

    part egressMailbox {
      attribute multiWaiterBroadcastGate : Boolean = true;
      attribute zeroMutexOnPushPopWake : Boolean = true;
      attribute inlineMopAtomics : Boolean = true;
    }

    part schedulerIngress {
      attribute threeStateLockFreeWakeSlot : Boolean = true;
      attribute outsideLockIdleAndCoalesceWait : Boolean = true;
      attribute readOnlyBusyFastSkip : Boolean = true;
    }

    part speculativeActorLanes {
      attribute nativeSpawnActorEagerState : Boolean = true;
      attribute directReplySpecTreeGather : Boolean = true;
      attribute hardwareAdaptivePoolSizing : Boolean = true;
    }
  }

  verification def VerifyActorServingPlaneProtocol {
    subject fabric : NativeActorServingPlaneFabric;
    objective {
      verify requirement : ZeroCondvarMultiWaiterEgressMailboxRequirement;
      verify requirement : LockFreeThreeStateSchedulerIngressGateRequirement;
      verify requirement : ZeroCondvarAllServingPlanesConvergenceRequirement;
      verify requirement : NativeActorEgressBrokerAndAdaptiveSpecTreeRequirement;
      verify requirement : ZeroThreadDirectReplySpecTreeGatherRequirement;
      verify requirement : DualFormalVerificationAndZeroWarningServingPlaneRequirement;
    }
  }
}
