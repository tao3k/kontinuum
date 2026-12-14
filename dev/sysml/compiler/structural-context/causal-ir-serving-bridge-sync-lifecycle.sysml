// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum::StructuralContext::CausalIrServingBridgeSyncLifecycle
// Feature:   Modular Bi-Temporal Causal IR Live Serving Bridge converged onto
//            native Gerbil `:std/sync/atomic` & `:std/sync/mutex-guard`,
//            exact-once three-state CAS lifecycle & Metal prefix-cache slot
//            release, bounded FIFO runtime registry, fail-closed request
//            bounds & bi-temporal interval firewall, unwind-safe SSE streams,
//            and tracked POO/CLOS-MOP engine & pipeline composition.

package CausalIrServingBridgeSyncLifecycle {

  requirement def <'REQ-CIRB-1'> NativeSyncRegistryAndRuntimeMutexGuard {
    doc /* Global runtime registry operations and all per-runtime Metal
         * micro-operator locks (Lifter, Residual Scorer, Abduction Ping-Pong,
         * Hybrid Renderer) MUST converge directly onto native Gerbil
         * `:std/sync/mutex-guard` (`with-owned-mutex-wait`) with zero raw
         * `mutex-lock!` / `mutex-unlock!` calls, guaranteeing unwind-safe
         * lock release on any fault under Actor-Fanout `GAMBOPT=p4`. */
  }

  requirement def <'REQ-CIRB-2'> ExactOnceThreeStateLifecycleAndSlotRelease {
    doc /* Each per-runtime Causal IR entry MUST maintain an atomic three-state
         * lifecycle (`Active -> Closing -> Closed`) and an atomic exact-once
         * slot-release CAS (`0 -> 1`) via `:std/sync/atomic` (`atomic-fxbox`),
         * ensuring concurrent `causal-ir-shutdown-runtime!` calls never
         * double-release residual prefix caches or GDN root slots and never
         * allow post-shutdown use of released Metal slots. */
  }

  requirement def <'REQ-CIRB-3'> BoundedFifoRuntimeRegistryEviction {
    doc /* The runtime world and Metal prefix-cache registry MUST enforce a
         * bounded capacity with deterministic amortized-O(1) FIFO eviction
         * and atomic eviction counters, releasing evicted prefix caches
         * cleanly outside the registry mutex. */
  }

  requirement def <'REQ-CIRB-4'> FailClosedPayloadBoundsAndIntervalFirewall {
    doc /* `try-serve-causal-ir-request!` MUST validate payload list sizes
         * (`facts`, `retractions`, `derivation_rules`, `diff_constraints`,
         * `actions`, `belief_worlds`, `safety_floor`), `user-prose` length,
         * finite non-negative `egress_cap`, and monotonic bi-temporal
         * intervals (`vt_start <= vt_end`) fail-closed before mutating world
         * state or invoking Metal operators. */
  }

  requirement def <'REQ-CIRB-5'> WaitFreeAtomicTelemetryAndUnwindSafeSse {
    doc /* Bridge telemetry counters (`requests-served`, `gpu-invocations`,
         * `lifter-short-circuits`, `resource-spoofs-blocked`, `payload-rejects`,
         * `registry-evictions`, `shutdown-cleanups`, `root-hits`, `root-saved`)
         * MUST update wait-free via `:std/sync/atomic`, and SSE streaming
         * responses MUST terminate cleanly even if rendering throws. */
  }

  requirement def <'REQ-CIRB-6'> ModularFourFileSplitAndTrackedEngine {
    doc /* `server/http-plane/causal-ir-serving-bridge.ss` MUST be decomposed
         * into four focused `< 450L` modules (`causal-ir-serving-codec.ss`,
         * `causal-ir-serving-state.ss`, `causal-ir-serving-executor.ss`, and
         * facade `causal-ir-serving-bridge.ss`) registered in
         * `server/http-plane/build.ss` & `objects.ss`, with Zero-Any,
         * Zero-FFI, eager POO slot materialization, zero direct
         * `:clan/poo/mop` imports in the facade, and tracked
         * `CausalIrServingBridgeEngine.` / `CausalIrServingPipeline.`. */
  }

  part def CausalIrServingCodecModule {
    doc /* Pure JSON/Causal-IR parsing, fail-closed bounds & interval
         * validation, string/KV extraction, world mutation application, and
         * proof digest formatting (`server/http-plane/causal-ir-serving-codec.ss`). */
  }

  part def CausalIrServingStateModule {
    doc /* Native `:std/sync/mutex-guard` bounded FIFO runtime registry,
         * exact-once atomic three-state lifecycle & slot-release CAS, and
         * wait-free telemetry (`server/http-plane/causal-ir-serving-state.ss`). */
  }

  part def CausalIrServingExecutorModule {
    doc /* Guarded prefix-anchored device micro-operators (Lifter, Residual
         * Scorer, Abduction Ping-Pong, Hybrid Renderer) and unwind-safe
         * HTTP/SSE serving entrypoint (`server/http-plane/causal-ir-serving-executor.ss`). */
  }

  part def CausalIrServingFacadeModule {
    doc /* Backwards-compatible public facade, eagerly materialized sealed
         * POO contract, tracked `CausalIrServingBridgeEngine.`,
         * `CausalIrServingTelemetryCollector.`, and `CausalIrServingPipeline.`
         * (`server/http-plane/causal-ir-serving-bridge.ss`). */
  }

  part def CausalIrServingBridgeArchitecture {
    part codec       : CausalIrServingCodecModule;
    part bridgeState : CausalIrServingStateModule;
    part executor    : CausalIrServingExecutorModule;
    part facade      : CausalIrServingFacadeModule;
  }

  verification def VerifyCausalIrServingBridgeSyncLifecycle {
    subject bridge : CausalIrServingBridgeArchitecture;
    objective {
      verify requirement : NativeSyncRegistryAndRuntimeMutexGuard;
      verify requirement : ExactOnceThreeStateLifecycleAndSlotRelease;
      verify requirement : BoundedFifoRuntimeRegistryEviction;
      verify requirement : FailClosedPayloadBoundsAndIntervalFirewall;
      verify requirement : WaitFreeAtomicTelemetryAndUnwindSafeSse;
      verify requirement : ModularFourFileSplitAndTrackedEngine;
    }
  }
}
