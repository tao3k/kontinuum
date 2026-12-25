// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Specification:
// HTTP-Plane & Scheduler-Plane Fault Accounting, Atomic State Visibility,
// and Eager POO Prototype/Factory Materialization.

package HttpAndSchedulerPlaneFaultAccountingAndAtomicState {
  private import ScalarValues::*;

  part def ResidencyBootstrapOrderedTeardown {
    attribute stage1PublishBeforeStage2Close : Boolean = true;
    attribute atomicTeardownFaultCounter : Boolean = true;
    attribute silentCatchFree : Boolean = true;
  }

  part def HttpRequestBoundaryFaultAccounting {
    attribute causalIrReleaseFaultCounter : Boolean = true;
    attribute quiescentTurnUnwindFaultCounter : Boolean = true;
    attribute httpDistillAndSseFaultCounters : Boolean = true;
    attribute peerCloseAndStarRootFaultCounters : Boolean = true;
  }

  part def SchedulerAndHttpAtomicStateAndPoo {
    attribute atomicCadenceConfigBoxes : Boolean = true;
    attribute atomicPeerTimeoutFlag : Boolean = true;
    attribute eagerHttpAndSchedulerPooMaterialization : Boolean = true;
  }

  requirement def <R_HTTP_SCHED_ZERO_SILENT> ZeroSilentCatchHttpAndSchedulerReq {
    doc /* Every cleanup, hook, SSE close, peer close, residency teardown, and
         * quiescent-turn unwind path across server/http-plane and
         * server/scheduler-plane MUST account faults atomically with zero
         * raw silent-catch blocks. */
  }

  requirement def <R_HTTP_SCHED_ATOMIC_BOX> AtomicHttpAndSchedulerStateBoxReq {
    doc /* Cross-thread cadence evolution configuration boxes and HTTP peer
         * timeout flags MUST use acquire/release atomic boxes rather than
         * non-atomic Scheme boxes. */
  }

  requirement def <R_HTTP_SCHED_EAGER_POO> EagerHttpAndSchedulerPooMatReq {
    doc /* Static POO prototypes and mutable/shared factory instances across
         * server/http-plane and server/scheduler-plane MUST be eagerly
         * materialized with force-object prior to concurrent request traffic. */
  }

  part def HttpAndSchedulerPlaneHardeningSubsystem {
    part residencyTeardown : ResidencyBootstrapOrderedTeardown;
    part httpFaultAccounting : HttpRequestBoundaryFaultAccounting;
    part atomicStateAndPoo : SchedulerAndHttpAtomicStateAndPoo;
  }
}
