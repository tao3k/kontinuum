// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.ActorFullServerConvergenceProtocol
// Feature:   ActorFullServerConvergenceProtocol
//
// Structural contract for achieving zero raw spawn/name or bare spawn calls
// and zero legacy thread-receive calls across 100 percent of server/,
// including three-state gateway adaptive-pool admission, four-step gateway
// Drain-Before-Stop shutdown, CAS single-start dynamic-config actor
// publication, Completion-backed burst-draining PLAS wavefront actor
// modularization (<= 650 lines), and structured nursery / native spawn-actor
// mesh scheduling.

package KontinuumActorFullServerConvergenceProtocol {
  private import ScalarValues::*;

  part def ActorFullServerConvergenceContract {
    attribute serverRawSpawnBudget : Integer = 0;
    attribute serverLegacyThreadReceiveBudget : Integer = 0;
    attribute repoProductionCondvarBudget : Integer = 0;
    attribute rawMutexBudget : Integer = 0;
    attribute maxConvergedModuleLines : Integer = 650;
    attribute postCloseRogueClientBudget : Integer = 0;
  }

  requirement def <'REQ-NAFSCP-1'> ZeroRawSpawnAndZeroLegacyThreadReceiveAcrossAllServer {
    doc /* Every module across all serving planes of server/ eliminates bare spawn, spawn/name, and legacy thread-receive calls, converging onto native spawn-actor with detached thread-groups and eager actor-local-state, Completion-backed replies, thread-send-fast!, and structured :std/sync/nursery while preserving zero production condition variables and zero new raw mutexes. */
  }

  requirement def <'REQ-NAFSCP-2'> ThreeStateGatewayPoolAdmissionAndDrainBeforeStop {
    doc /* server/http-plane/features/delimited-gateway/gateway-dynamic-config.ss models adaptive-pool-atomic with three states (unstarted, active supervisor, closed sentinel) so stopping the pool transitions atomically to closed and rejects post-close client dispatches fail-closed with zero rogue threads, while server/http-plane/features/delimited-gateway/http-sse.ss spawns its TCP accept Actor via native spawn-actor with a startup Completion barrier and enforces four-step Drain-Before-Stop shutdown (stop flag, close listener, join accept Actor, stop adaptive pool and config Actor). */
  }

  requirement def <'REQ-NAFSCP-3'> CasSingleStartDelimitedGatewayConfigActor {
    doc /* start-delimited-gateway-config-actor! spawns the typed proto:/kontinuum-delimited-gateway-config Actor via native spawn-actor with detached thread-group and eager actor-local-state, publishing it via atomic-box-compare-and-swap! so concurrent callers resolve to one live Actor and deterministically stop any losing candidate. */
  }

  requirement def <'REQ-NAFSCP-4'> CompletionBackedBurstDrainPlasWavefrontModularization {
    doc /* runtime/emmu-kv/features/plas-epistemic-wavefront/actor.ss extracts expert affinity sketches, spatial coalescing, Gray-code wave sequencing, hardware-aware UCT, and the Completion-backed burst-draining PLAS wavefront Actor (keeping runtime/emmu-kv/features/plas-epistemic-wavefront/wavefront.ss below 650 lines while preserving 100 percent public ABI); submit uses wait-free thread-send-fast! with atomic post-close rejection, flush and stop isolate replies via per-call Completions with zero caller-mailbox corruption, and stop drains buffered items idempotently. */
  }

  requirement def <'REQ-NAFSCP-5'> StructuredNurseryEpistemicSearchAndHierarchicalTree {
    doc /* plas-run-delimited-epistemic-search! and scheme-hds-decide-hier replace bare spawn + thread-join! fan-outs with hardware-adaptive :std/sync/nursery parallel-map bounded by NativeServerConvergencePolicy. and probe-adaptive-actor-hardware, preserving exact SRFI-226 prompt/mark semantics, candidate ordering, and structured fault cancellation. */
  }

  requirement def <'REQ-NAFSCP-6'> NativeSpawnActorCompletionPingPongAndPredictivePrefetch {
    doc /* server/http-plane/features/cluster-gateway/scheme-pingpong-lfu.ss and server/http-plane/features/cluster-gateway/predictive-pager.ss converge their double-buffered producer and lookahead prefetch Actors onto native spawn-actor with detached thread-groups, eager actor-local-state, mailbox-take-deadline!, thread-send-fast!, and Completion settlement with guaranteed finally drain and stop on fault unwind. */
  }

  part contractInstance : ActorFullServerConvergenceContract;
}
