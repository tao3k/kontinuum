/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: :tao3k/kontinuum/sysml/compiler/structural-context/serve-types-records-sync-lifecycle
 * Feature:   Structural and verification architecture for modular scheduler-plane
 *            serve-types-records converged onto native Gerbil :std/sync/atomic and
 *            :std/sync/mutex-guard, multi-waiter atomic egress wakeup, exact-once
 *            CAS close and resource reclamation, coalescing bounded fact invalidation,
 *            and bounded FIFO server ingress registry with fail-closed shutdown gate.
 */

package ServeTypesRecordsSyncLifecycle {
  private import ScalarValues::*;

  part def ServeRecordDefinitions {
    doc /* Pure typed serving record layouts and helper primitives (zero mutexes, zero global mutable state). */
  }

  part def ServeEgressMailbox {
    doc /* Lock-free LFQueue paired with native :std/sync/atomic waiter counter, exact-once CAS close, and :std/sync/mutex-guard condvar wait. */
  }

  part def ServeIngressLifecycle {
    doc /* Native :std/sync/atomic and :std/sync/mutex-guard bounded FIFO ingress registry and fail-closed shutdown admission gate. */
  }

  part def ServeRequestLifecycle {
    doc /* Exact-once CAS resource reclamation, transactional SSE buffer, and coalescing bounded fact-invalidation dependency binding. */
  }

  part def ServeTypesRecordsFacade {
    doc /* Backwards-compatible modular facade exposing POO protocol, tracked CLOS-MOP engine, telemetry collector, and declarative Std.Pipelines. */
    part recordDefs : ServeRecordDefinitions;
    part egressMailbox : ServeEgressMailbox;
    part ingressLifecycle : ServeIngressLifecycle;
    part reqLifecycle : ServeRequestLifecycle;
  }

  requirement def <'REQ-STRS-1'> NativeStdSyncConvergence {
    doc /* All scheduler serving record, mailbox, ingress, and fact-invalidation synchronization shall converge directly onto native Gerbil :std/sync/atomic and :std/sync/mutex-guard with zero raw mutex-lock! calls and zero custom fan-out counter wrappers. */
  }

  requirement def <'REQ-STRS-2'> MultiWaiterAtomicEgressWakeup {
    doc /* Egress mailbox waits shall track active waiters via a sequentially-consistent atomic waiter counter with unwind-guaranteed decrement and broadcast whenever waiter count exceeds zero, eliminating multi-waiter lost wakeups. */
  }

  requirement def <'REQ-STRS-3'> ExactOnceCloseAndPostCloseRejection {
    doc /* Terminal request egress closure shall transition via an exact-once 0-to-1 atomic CAS, and any subsequent push after closure shall be rejected without mutating the queue. */
  }

  requirement def <'REQ-STRS-4'> ExactOnceResourceReclamation {
    doc /* Request resource reclamation shall be gated by an exact-once 0-to-1 atomic CAS scoped to the request lifecycle, eliminating concurrent double-free under Actor-Fanout actors. */
  }

  requirement def <'REQ-STRS-5'> CoalescingBoundedFactInvalidation {
    doc /* Concurrent watched-fact invalidations on a request shall coalesce distinct offending ban identifiers up to a configured capacity bound under :std/sync/mutex-guard instead of overwriting prior unconsumed bans. */
  }

  requirement def <'REQ-STRS-6'> BoundedIngressRegistryAndShutdownGate {
    doc /* The global server ingress registry shall enforce a bounded FIFO entry capacity with explicit detach support, and enqueue-request! shall fail closed once server shutdown is requested. */
  }

  verification def VerifyServeTypesRecordsSyncLifecycle {
    doc /* Closed-loop verification combining Lean 4 proofs, Quint state-machine simulation, zero-GPU Std.Testing PBT/complexity/bench, and GAMBOPT=p4 Actor-Fanout nursery stress. */
    objective {
      verify requirement : NativeStdSyncConvergence;
      verify requirement : MultiWaiterAtomicEgressWakeup;
      verify requirement : ExactOnceCloseAndPostCloseRejection;
      verify requirement : ExactOnceResourceReclamation;
      verify requirement : CoalescingBoundedFactInvalidation;
      verify requirement : BoundedIngressRegistryAndShutdownGate;
    }
  }
}
