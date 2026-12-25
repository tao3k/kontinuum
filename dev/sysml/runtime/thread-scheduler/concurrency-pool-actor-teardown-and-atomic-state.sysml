// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Specification:
// Concurrency Pool, Fiber Lane, and Actor-Protocol Teardown Fault Accounting
// with Exact-Once Atomic Swap Teardown and Cross-Thread Atomic Visibility.

package ConcurrencyPoolActorTeardownAndAtomicState {
  private import ScalarValues::*;

  part def ConcurrencyPoolTeardownAccounting {
    attribute actorWorkerPoolSilentCatchFree : Boolean = true;
    attribute wsStealPoolSilentCatchFree : Boolean = true;
    attribute atomicTeardownFaultCounters : Boolean = true;
  }

  part def FlightTakeoverWaiterAccounting {
    attribute separateWakeupOkAndFaultCounters : Boolean = true;
    attribute wakeupConservationEnforced : Boolean = true;
  }

  part def FiberCloneRollbackAccounting {
    attribute rollbackDropFaultTelemetrySlot : Integer = 10;
    attribute headerAlwaysRestoredPending : Boolean = true;
  }

  part def ActorProtocolAtomicStateAndTeardown {
    attribute exactOnceAtomicSwapClose : Boolean = true;
    attribute acquireReleaseCrossThreadBoxes : Boolean = true;
    attribute actorProtocolSilentCatchFree : Boolean = true;
  }

  requirement def <R_ZERO_SILENT_CONCURRENCY_ACTOR> ZeroSilentCatchConcurrencyAndActorReq {
    doc /* Concurrency pools, takeover waiter notifications, fiber clone rollback,
         * and actor-protocol teardown paths MUST account every cleanup fault in
         * atomic telemetry counters with zero raw silent-catch blocks. */
  }

  requirement def <R_EXACT_ONCE_SWAP_CLOSE> ExactOnceAtomicSwapCloseReq {
    doc /* Actuator and sliding-window scheduler handle boxes MUST clear and claim
         * native handles via atomic-box-swap! so concurrent close calls never
         * double-close underlying resources. */
  }

  requirement def <R_CROSS_THREAD_ATOMIC_BOX> CrossThreadAtomicVisibilityReq {
    doc /* Cross-thread bridge stop flags, actor handle publication, race winner
         * slots, disconnect hooks, and predictor telemetry MUST use acquire/release
         * atomic boxes rather than non-atomic Scheme boxes. */
  }

  part def ConcurrencyPoolAndActorHardeningSubsystem {
    part poolTeardown : ConcurrencyPoolTeardownAccounting;
    part takeoverWake : FlightTakeoverWaiterAccounting;
    part fiberRollback : FiberCloneRollbackAccounting;
    part actorAtomic : ActorProtocolAtomicStateAndTeardown;
  }
}
