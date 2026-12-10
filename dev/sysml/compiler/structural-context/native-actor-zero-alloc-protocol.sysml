/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: SysML.Server.ActorProtocol
 * Feature:   NativeActorZeroAllocProtocol
 */

package NativeActorZeroAllocProtocol {
  private import ScalarValues::*;

  requirement def InlineAtomicStructLayoutRequirement {
    doc /* REQ-NAZAP-1: Supervised shard and supervisor structures and typed protocol
         * call messages use compile-time inline MOP atomic struct slots
         * (`struct-atomic-ref`, `struct-atomic-cas!`, `struct-atomic-fx-set!`)
         * with a 2-bit inline atomic credit/reply state word, eliminating
         * per-RPC AtomicFxBox and closure allocations. */
  }

  requirement def ReleaseBeforeReplyLinearizabilityRequirement {
    doc /* REQ-NAZAP-2: On zero-hop DirectReplyPeer delivery, shard workers release
         * shard depth and pool-wide inflight credit strictly BEFORE invoking
         * `send-reply!` so callers waking on another CPU core never observe
         * stale inflight counts. */
  }

  requirement def ZeroCaptureFastPathAndShardCapabilityRequirement {
    doc /* REQ-NAZAP-3: Uncontended shard admission executes via direct wait-free
         * Power-of-Two-Choices inline CAS with zero continuation capture;
         * suspending `fx-actor-backpressure` activates only on actual saturation.
         * Long-lived shard Actors install tail-resumptive effect handlers once
         * per epoch and expose an O(1) lexical reduction capability (`perform-cap`). */
  }

  requirement def PipelinedDirectReplyAsyncBatchRequirement {
    doc /* REQ-NAZAP-4: Expose native zero-hop pipelined async dispatch
         * (`adaptive-actor-dispatch-call-async!`) and bounded scatter-gather
         * (`adaptive-actor-dispatch-batch!`) directly over `:std/actor`
         * `actor-call-async` and lock-free `Completion` without spawning extra
         * caller threads. */
  }

  requirement def NativeSelectiveMailboxCoalescingRequirement {
    doc /* REQ-NAZAP-5: Converge `server/actor-protocol/idwr-mesh-actor.ss` onto
         * native `:std/actor` (`LocalActor`, `DirectReplyPeer` `actor-call`, and
         * non-blocking selective `<- ... (else ...)` mailbox coalescing),
         * removing the legacy external mutex/condvar/append-list queue while
         * preserving strict same-tenant/same-scope isolation and 1:1 replies. */
  }

  requirement def DualFormalVerificationAndThroughputLeapRequirement {
    doc /* REQ-NAZAP-6: Unbounded algebraic and state-machine linearizability
         * invariants are mechanized in Lean 4 on `tao3k/lean-poo`; bounded
         * fine-grained multi-Actor concurrent interleavings are verified in
         * Quint with zero duplicated proof obligations; 12-core SMP benchmarks
         * confirm measurable throughput gain and allocation reduction with
         * zero raw mutex primitives across all 19 trees. */
  }

  part def AdaptiveActorSupervisorZeroAlloc {
    doc /* Sealed inline-atomic `:std/actor` supervisor & shard runtime
         * (`server/actor-protocol/adaptive-actor-supervisor.ss`). */
  }

  part def IdwrNativeSelectiveCoalescingActor {
    doc /* Native `:std/actor` selective-mailbox coalescing mesh actor
         * (`server/actor-protocol/idwr-mesh-actor.ss`). */
  }

  part def NativeActorZeroAllocSystem {
    part supervisor : AdaptiveActorSupervisorZeroAlloc;
    part meshActor  : IdwrNativeSelectiveCoalescingActor;

    requirement reqNazapInlineAtomic     : InlineAtomicStructLayoutRequirement;
    requirement reqNazapReleaseBeforeRep : ReleaseBeforeReplyLinearizabilityRequirement;
    requirement reqNazapZeroCaptureFast  : ZeroCaptureFastPathAndShardCapabilityRequirement;
    requirement reqNazapPipelinedBatch   : PipelinedDirectReplyAsyncBatchRequirement;
    requirement reqNazapSelectiveMesh    : NativeSelectiveMailboxCoalescingRequirement;
    requirement reqNazapDualFormalBench  : DualFormalVerificationAndThroughputLeapRequirement;

    satisfy reqNazapInlineAtomic     by supervisor;
    satisfy reqNazapReleaseBeforeRep by supervisor;
    satisfy reqNazapZeroCaptureFast  by supervisor;
    satisfy reqNazapPipelinedBatch   by supervisor;
    satisfy reqNazapSelectiveMesh    by meshActor;
    satisfy reqNazapDualFormalBench  by supervisor;
  }
}
