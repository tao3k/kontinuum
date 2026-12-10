// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: SysML.Compiler.StructuralContext.NativeActorDataPlaneLifecycleProtocol
// Feature:   NativeActorDataPlaneLifecycleProtocol

package KontinuumNativeActorDataPlaneLifecycleProtocol {
  private import ScalarValues::*;

  requirement <'REQ-NADPLP-1'> PackedDrainBeforeUnmapAndPurge {
    doc /* pd-delta-stream, shm-slab-ring, and branch-lease-table enforce packed
         * 128B-isolated inline struct-atomic (closed-bit | active-ops) admission
         * with lock-free Completion Drain-Before-Unmap / Drain-Before-Purge so
         * zero use-after-unmap and zero post-abort orphan slabs occur. */
  }

  requirement <'REQ-NADPLP-2'> LockFreeSlabStageShardDirectory {
    doc /* pd-slab-stage eliminates all 16 raw shard mutexes and 9 heap-boxed
         * global atomic counters via a 16-shard lock-free 128B-padded inline
         * struct-atomic CAS persistent directory paired with ConcurrentTable
         * hot lookup and an inline-atomic telemetry struct. */
  }

  requirement <'REQ-NADPLP-3'> LockFreeAdaptiveSupervisorRestartWindow {
    doc /* adaptive-actor-supervisor eliminates its remaining raw restart-window
         * mutex via an inline struct-atomic CAS sliding timestamp list with
         * irreversible escalation when restarts exceed max-restarts. */
  }

  requirement <'REQ-NADPLP-4'> ZeroThreadDirectReplyEngineCall {
    doc /* engine-actor-call and engine-actor-call-async fast-path alive
         * LocalActor peers via static zero-closure DirectReplyPeer + Completion
         * + thread-send-fast! with zero caller-mailbox pollution and remote
         * Handle fallback. */
  }

  requirement <'REQ-NADPLP-5'> HardwareAdaptiveDataPlaneWorkers {
    doc /* shm-slab-lane derives default parallel batch worker bounds from live
         * hardware topology via POO NativeDataPlaneLifecyclePolicy and
         * probe-adaptive-actor-hardware with zero hardcoded worker caps. */
  }

  requirement <'REQ-NADPLP-6'> FullActorProtocolModularityUnderSixFiftyLines {
    doc /* Every module in server/actor-protocol stays at or below 650 lines by
         * splitting branch-lease-lane.ss out of shm-slab-lane.ss and
         * pd-delta-stream.ss out of pd-handoff.ss while preserving 100% public
         * ABI compatibility and zero warnings. */
  }

  part def NativeActorDataPlaneLifecycleContract {
    attribute rawMutexCountInConvergedModules : Integer = 0;
    attribute maxActorProtocolModuleLines     : Integer = 650;
    attribute postCloseOrphanSlabCount        : Integer = 0;
    attribute useAfterUnmapCount              : Integer = 0;
    attribute boxedDataPlaneCounterCount      : Integer = 0;
    attribute hardcodedWorkerCapCount         : Integer = 0;
    attribute serverRawSpawnCount             : Integer = 0;
    attribute serverLegacyThreadReceiveCount  : Integer = 0;
    attribute repoProductionCondvarCount      : Integer = 0;
  }

  part nativeActorDataPlaneLifecycle : NativeActorDataPlaneLifecycleContract;

  satisfy PackedDrainBeforeUnmapAndPurge by nativeActorDataPlaneLifecycle;
  satisfy LockFreeSlabStageShardDirectory by nativeActorDataPlaneLifecycle;
  satisfy LockFreeAdaptiveSupervisorRestartWindow by nativeActorDataPlaneLifecycle;
  satisfy ZeroThreadDirectReplyEngineCall by nativeActorDataPlaneLifecycle;
  satisfy HardwareAdaptiveDataPlaneWorkers by nativeActorDataPlaneLifecycle;
  satisfy FullActorProtocolModularityUnderSixFiftyLines by nativeActorDataPlaneLifecycle;
}
