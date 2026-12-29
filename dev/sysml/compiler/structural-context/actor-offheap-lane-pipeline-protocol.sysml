// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.ActorOffheapLanePipelineProtocol
// Feature:   ActorOffheapLanePipelineProtocol
//
// Structural contract for repo-wide zero-condvar closure in
// `runtime/emmu-kv/offheap-tcp-wire.ss` & `runtime/emmu-kv/offheap-tcp-lane.ss`
// and native `:std/actor` serving-plane upgrades in
// `server/scheduler-plane/dual-slot-pipeline.ss`,
// `server/scheduler-plane/pareto-kdt-governor.ss`,
// `runtime/emmu-kv/features/kv-tiering-projection/moe-strata-cache.ss`, and
// `server/scheduler-plane/features/speculative-cascade/self-spec.ss`.

package KontinuumActorOffheapLanePipelineProtocol {
  private import ScalarValues::*;

  part def ActorOffheapLanePipelineProtocolContract {
    attribute repoProductionCondvarBudget : Integer = 0;
    attribute rawMutexBudget : Integer = 0;
    attribute perBatchSpawnBudget : Integer = 0;
    attribute perLaneTxMutexBudget : Integer = 0;
    attribute cacheLinePadSlots : Integer = 16;
    attribute maxModuleLines : Integer = 650;
  }

  requirement def <'REQ-NAOLP-1'> RepoWideZeroCondvarProductionClosure {
    doc /* Production source trees across server/, runtime/, kernel/, and std/ must contain zero condition-variable primitives; offheap-tcp-lane replaces rx-cv and fl-cv with 128B-isolated inline MOP atomic Completion broadcast gates. */
  }

  requirement def <'REQ-NAOLP-2'> LockFreePackedAdmissionAndDrainBeforeStop {
    doc /* Striped TCP client packs (closed-bit | in-flight) into one inline atomic slot, rejects all post-close batch admissions without a mutex, and enforces Drain-Before-Stop so persistent TX lane Actors remain alive until in-flight reaches zero. */
  }

  requirement def <'REQ-NAOLP-3'> PersistentNativeActorStripedLanes {
    doc /* Both offheap TCP RX and TX lanes run as persistent native spawn-actor threads with eager ActorState, eliminating per-batch thread spawn/join storms and per-write lane mutexes via single-owner mailbox sequencing and single-Completion batch barriers. */
  }

  requirement def <'REQ-NAOLP-4'> NativeServingPlaneActorConvergence {
    doc /* Dual-slot pipeline, Pareto-KDT governor, MoE lookahead prefetcher, and speculative worker Actors spawn via native spawn-actor with eager ActorState; dual-slot overlap uses cached-Completion actor-call and a zero-thread DirectReplyPeer 2-way pair gather barrier. */
  }

  requirement def <'REQ-NAOLP-5'> StrictModularLineBudgetAndAbiCompatibility {
    doc /* Offheap TCP transport modularizes cleanly into offheap-tcp-wire.ss and offheap-tcp-lane.ss (each under 650 lines) while preserving full public API and test-fixture compatibility and zero compiler or runtime warnings. */
  }

  requirement def <'REQ-NAOLP-6'> StrictLeanQuintVerificationDivision {
    doc /* Lean 4 on tao3k/lean-poo mechanizes unbounded C3 precedence, typed RecordDescription cold-slot framing, Patch/Obligation stability, SharedCellRefinement, ComponentPublication, packed admission bijection, Drain-Before-Stop conservation, and dual-slot gather exact-once soundness; Quint independently model-checks bounded fine-grained multi-Actor interleavings with zero duplicated obligations. */
  }

  part contractInstance : ActorOffheapLanePipelineProtocolContract;
}
