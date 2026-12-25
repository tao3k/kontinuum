/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: KontinuumStandardServingProtocolSyncLifecycle
 * Feature: Standard Serving Protocol Convergence Native Sync, Tear-Free Packed
 *          Sleep State, Exact-Once Concurrency Permits, Bounded FIFO Response
 *          Store, Defense-in-Depth Admin Guard & Fail-Closed Request Firewall
 */

package KontinuumStandardServingProtocolSyncLifecycle {
    private import ScalarValues::*;

    part def StandardServingCodecModule {
        doc /* Pure path parsing, RFC 8594 deprecation headers, OpenAI response
             * serialization, and fail-closed request/identifier firewall. */
        attribute maxOutputTokensBound : Integer;
        attribute maxPromptBytesBound : Integer;
        attribute maxResponseIdLength : Integer;
    }

    part def StandardServingStateController {
        doc /* Native :std/sync/atomic packed sleep word, monotonic sleep epoch,
             * exact-once CAS concurrency permits, and bounded FIFO response store
             * synchronized strictly via :std/sync/mutex-guard. */
        attribute packedSleepWord : Integer;
        attribute sleepEpoch : Integer;
        attribute maxResponsesCapacity : Integer;
        attribute rawMutexLockSites : Integer;
    }

    part def StandardServingRoutesDispatcher {
        doc /* OpenAI Responses CRUD, vLLM/SGLang control-plane routes, and
             * defense-in-depth admin authorization guard. */
        attribute defenseInDepthAdminGuard : Boolean;
        attribute zeroRawMutexLocks : Boolean;
    }

    part def StandardServingProtocolFacade {
        doc /* Backwards-compatible modular facade exposing eagerly materialized
             * POO object, tracked CLOS-MOP engine, telemetry collector, and
             * declarative Std.Pipelines stages. */
        part codec : StandardServingCodecModule;
        part controller : StandardServingStateController;
        part routes : StandardServingRoutesDispatcher;
    }

    requirement def <'REQ-SSPP-1'> NativeSyncZeroRawMutexGuard {
        doc /* All mutex critical sections across standard-serving-protocol
             * submodules must converge onto Gerbil native :std/sync/mutex-guard
             * and :std/sync/atomic with zero raw mutex-lock! calls. */
    }

    requirement def <'REQ-SSPP-2'> TearFreePackedAtomicSleepState {
        doc /* Sleep status and sleep level must derive from one atomic packed
             * sleep word (0 = awake, 1 = level one, 2 = level two) with a
             * monotonic sleep epoch updated under serialized checkpoint/rehydrate
             * locking so torn (sleeping=true, level=0) states cannot occur. */
    }

    requirement def <'REQ-SSPP-3'> ExactOnceTenantConcurrencyPermits {
        doc /* Every acquired per-tenant concurrency permit must carry an atomic
             * exact-once release gate (CAS 0 -> 1) so duplicate or concurrent
             * release calls never steal another active actor's slot. */
    }

    requirement def <'REQ-SSPP-4'> BoundedFifoResponseStoreEviction {
        doc /* Persistent /v1/responses storage must enforce a configurable upper
             * capacity bound with deterministic amortized-O(1) FIFO eviction of
             * the oldest live response ID. */
    }

    requirement def <'REQ-SSPP-5'> DefenseInDepthControlPlaneAdminGuard {
        doc /* Control-plane and admin routes (/sleep, /wake_up, /flush_cache,
             * /reset_prefix_cache, /admin/tenants) must enforce admin authority
             * fail-closed whenever an authentication policy is active. */
    }

    requirement def <'REQ-SSPP-6'> FailClosedPayloadAndResponseIdFirewall {
        doc /* Request dispatch must validate max_output_tokens bounds, prompt
             * length bounds, and printable control-char-free response IDs before
             * mutating state or emitting X-Request-ID headers. */
    }

    verification def VerifyStandardServingProtocolSyncLifecycle {
        doc /* Four-gate verification across Lean 4, Quint, SysML v2, and
             * Actor-Fanout Gerbil PBT + nursery stress suites. */
        subject facade : StandardServingProtocolFacade;
        objective {
            verify requirement : NativeSyncZeroRawMutexGuard;
            verify requirement : TearFreePackedAtomicSleepState;
            verify requirement : ExactOnceTenantConcurrencyPermits;
            verify requirement : BoundedFifoResponseStoreEviction;
            verify requirement : DefenseInDepthControlPlaneAdminGuard;
            verify requirement : FailClosedPayloadAndResponseIdFirewall;
        }
    }
}
