// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum::StructuralContext::ClusterRouterEppSyncLifecycle
// Feature:   Modular Multi-Node EMMU Cluster Router EPP converged onto native
//            Gerbil `:std/sync/atomic` & `:std/sync/mutex-guard`, exact-once
//            CAS start/stop lifecycle, torn-free immutable policy snapshots,
//            bounded FIFO owner-map, constant-time admin auth, and tracked
//            POO/CLOS-MOP engine & pipeline composition.

package ClusterRouterEppSyncLifecycle {

  requirement def <'REQ-CREP-1'> NativeSyncWaitFreeCountersAndGuardedMutations {
    doc /* All hot-path cluster router counters, round-robin cursor, health
         * gauges, and lifecycle state MUST use native Gerbil `:std/sync/atomic`
         * (`atomic-fxbox`) with zero coarse-mutex serialization; compound
         * mutations (`owner-map` and `cluster-router-reload-policy!`) MUST use
         * native `:std/sync/mutex-guard` (`with-owned-mutex-wait`) with zero
         * raw `mutex-lock!` sites across all router modules. */
  }

  requirement def <'REQ-CREP-2'> ExactOnceCasLifecycleAndEagerPooInit {
    doc /* `cluster-router-start!` and `cluster-router-stop!` MUST transition a
         * four-state atomic lifecycle (`Stopped -> Starting -> Running ->
         * Stopping -> Stopped`) via CAS (`acquire-release`), preventing double
         * bind/listener leaks and duplicate shutdown hooks, while
         * `make-cluster-router-epp` eagerly materializes all POO slots for
         * Actor-Fanout `GAMBOPT=p4` safety. */
  }

  requirement def <'REQ-CREP-3'> TornFreeImmutablePolicySnapshot {
    doc /* Policy reload MUST publish an immutable `(policy . policy-version)`
         * snapshot atomically under `:std/sync/mutex-guard` while keeping
         * backwards-compatible boxes synchronized so concurrent HTTP readers
         * never observe torn policy/version pairs. */
  }

  requirement def <'REQ-CREP-4'> BoundedFifoOwnerMapCapacity {
    doc /* Tenant response-ownership mappings in `owner-map` MUST enforce a
         * bounded capacity with deterministic FIFO eviction and atomic eviction
         * accounting so long-running cluster routers cannot grow unboundedly. */
  }

  requirement def <'REQ-CREP-5'> ConstantTimeFailClosedAdminAuth {
    doc /* Admin bearer token verification MUST reject missing or empty
         * configured tokens fail-closed and compare UTF-8 token bytes in
         * constant time without short-circuiting on content mismatch. */
  }

  requirement def <'REQ-CREP-6'> ModularFourFileSplitAndTrackedEngine {
    doc /* `server/http-plane/features/cluster-gateway/cluster-router-epp.ss` MUST be decomposed into
         * focused `< 600L` modules (`cluster-router-epp-scoring.ss`,
         * `cluster-router-epp-state.ss`, `cluster-router-epp-http.ss`, and
         * facade `cluster-router-epp.ss`) with Zero-Any, Zero-FFI, zero
         * direct `:clan/poo/mop` imports in `cluster-router-epp.ss`, and
         * tracked `ClusterRouterEppEngine.` / `ClusterRouterEppPipeline.`. */
  }

  part def ClusterRouterEppScoringModule {
    doc /* Pure probe scoring, deterministic tie-breaking sort, decision
         * taxonomy, constant-time bearer comparison, owner key formatting,
         * and health counting (`server/http-plane/features/cluster-gateway/cluster-router-epp-scoring.ss`). */
  }

  part def ClusterRouterEppStateModule {
    doc /* Native `:std/sync/atomic` counters & RR cursor, 4-state CAS
         * lifecycle, immutable policy snapshot, bounded FIFO owner-map under
         * `:std/sync/mutex-guard`, and eager POO constructor
         * (`server/http-plane/features/cluster-gateway/cluster-router-epp-state.ss`). */
  }

  part def ClusterRouterEppHttpModule {
    doc /* Backend probing, sleeping-state migration, SSE/JSON proxy, HTTP/admin
         * routing, metrics formatting, and CAS-guarded start/stop TCP listener
         * (`server/http-plane/features/cluster-gateway/cluster-router-epp-http.ss`). */
  }

  part def ClusterRouterEppFacadeModule {
    doc /* Backwards-compatible public facade, contract admission predicate,
         * tracked `ClusterRouterEppEngine.`, `ClusterRouterEppTelemetryCollector.`,
         * and `ClusterRouterEppPipeline.` (`server/http-plane/features/cluster-gateway/cluster-router-epp.ss`). */
  }

  part def ClusterRouterEppArchitecture {
    part scoring : ClusterRouterEppScoringModule;
    part routerState : ClusterRouterEppStateModule;
    part http    : ClusterRouterEppHttpModule;
    part facade  : ClusterRouterEppFacadeModule;
  }

  verification def ClusterRouterEppVerification {
    doc /* Closed-loop verification combining Lean 4 proofs, Quint bounded
         * traces and simulation, SysML v2 strict validation, native `gxc -O`
         * compilation, declarative `Std.Testing` PBT/complexity/bench suite,
         * `GAMBOPT=p4` Actor-Fanout `:std/sync/nursery` stress, and live cluster
         * router integration suites. */
    subject router : ClusterRouterEppArchitecture;
  }
}
