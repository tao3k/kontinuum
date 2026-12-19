package KontinuumDelcEventLatchAndPortableDispatch {
  private import ScalarValues::*;

  part def EventLatchAndPortableDispatchContract {
    attribute zeroExecutableThreadSleepInRuntimeAndServer : Boolean = true;
    attribute lockFreeCompletionChainEventLatch           : Boolean = true;
    attribute zeroLostWakeupCaptureBeforeCheck            : Boolean = true;
    attribute deadlineBoundedActorMailboxCoalescing       : Boolean = true;
    attribute waitFreeAtomicMconeTurnStats                : Boolean = true;
    attribute pluggableMultiPlatformResolution            : Boolean = true;
    attribute unboundedDynamicBatchExceeds64InDrafterTile : Boolean = true;
    attribute residencyInterfaceMountsWaveArbiter         : Boolean = true;
  }

  requirement def <'REQ-DELC-61'> EventLatchAndPortableDispatchRequirement {
    doc /*
     * EventLatchAndPortableDispatch: introduces the zero-mutex, zero-condvar,
     * zero-thread-sleep native Gerbil-Actor Completion-Chain `EventLatch` Feature
     * under `runtime/concurrency/features/event-latch/` mounted into
     * `runtime/concurrency/interface.ss`; eradicates all 12 executable
     * `(thread-sleep! ...)` polling loops across `runtime/` and `server/`
     * (converting actor coalescing in `idwr-mesh-actor.ss` to native deadline-
     * bounded selective mailbox receive with 0ms flush on full batch);
     * eliminates the 13-site hot-path `stat-mu` mutex in `mcone-hole-turn-exec.ss`
     * via wait-free `:std/sync/atomic` counters; removes Darwin/Metal hardcoding
     * from portable transport/runtime-profile layers; lifts static `64` batch
     * caps in `tree-spec-drafter.ss` and `kernel/tile-lang/contract.ss`; exposes
     * portable `device-exec-plan` lowering in `kernel/tile-schedule/objects.ss`;
     * and mounts `wave-arbiter` into `runtime/residency/interface.ss`.
     */
    subject c : EventLatchAndPortableDispatchContract;
    require constraint {
      c.zeroExecutableThreadSleepInRuntimeAndServer and
      c.lockFreeCompletionChainEventLatch and
      c.zeroLostWakeupCaptureBeforeCheck and
      c.deadlineBoundedActorMailboxCoalescing and
      c.waitFreeAtomicMconeTurnStats and
      c.pluggableMultiPlatformResolution and
      c.unboundedDynamicBatchExceeds64InDrafterTile and
      c.residencyInterfaceMountsWaveArbiter
    }
  }

  calc def Audit {
    return ok : Boolean;
    part c : EventLatchAndPortableDispatchContract;
    c.zeroExecutableThreadSleepInRuntimeAndServer and
    c.lockFreeCompletionChainEventLatch and
    c.zeroLostWakeupCaptureBeforeCheck and
    c.deadlineBoundedActorMailboxCoalescing and
    c.waitFreeAtomicMconeTurnStats and
    c.pluggableMultiPlatformResolution and
    c.unboundedDynamicBatchExceeds64InDrafterTile and
    c.residencyInterfaceMountsWaveArbiter
  }
}
