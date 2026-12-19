// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.SysML.Compiler.StructuralContext.SchedulerCoreSyncVsyncLifecycle
// Feature:   SysML v2 structural and requirement contract for modular
//            `Server.scheduler-plane` native `:std/sync/mutex-guard` queue
//            synchronization, unwind-guaranteed `:std/sync/completion` waiter
//            posting, rollback-safe conserved credit admission, bounds-checked
//            decode staging, and unified 120Hz VSync micro-quantum admission.

package SchedulerCoreSyncVsyncLifecycle {
  private import ScalarValues::*;

  requirement def ReqNativeMutexGuardAndSleepingUnwind {
    doc /* REQ-SCSV-1: Queue critical sections and idle/micro-coalesce waits
         * converge directly onto Gerbil native `:std/sync/mutex-guard`
         * (`with-owned-mutex-wait`, `%cv-wait-relock!`) with `with-unwind-protect`
         * resetting `sleeping?` and running exclusive/VM-quantum drains outside
         * the queue mutex. */
  }

  requirement def ReqUnwindGuaranteedCompletionWaiters {
    doc /* REQ-SCSV-2: Popped `:std/sync/completion` release-session waiters are
         * unconditionally posted via `with-unwind-protect` even if session sweep
         * throws, and abnormal scheduler teardown drains orphaned active/pending
         * requests and waiters without hanging callers. */
  }

  requirement def ReqCreditConservedAdmissionRollback {
    doc /* REQ-SCSV-3: Pending request admission runs in O(N) list order and
         * immediately releases conserved 4D `Std.Lease` credit and finishes the
         * request if `admit-req-single-flight!` raises an exception. */
  }

  requirement def ReqDecodeStepBoundsFirewall {
    doc /* REQ-SCSV-4: Decode wave staging verifies `0 < plen <= pvecLen`,
         * `0 <= pos < maxSeqLen`, and `0 <= inTok < vocabSize` before reading
         * prompt vectors or pushing GPU batch rows, failing closed on violation. */
  }

  requirement def ReqUnifiedVsyncParetoWaveAdmission {
    doc /* REQ-SCSV-5: Both the general continuous-batching decode lane and the
         * plain-decode fast lane estimate and clamp wave slices to `[800, 1500] us`
         * (`smooth-roofline`), track `lastWaveSliceUs` for jitter yielding, and
         * honor `FrameQuantumBank` 120Hz foreground caps before GPU submission. */
  }

  part def SchedulerIngressAdmitModule {
    attribute maxLines : Integer = 450;
    attribute usesNativeMutexGuard : Boolean = true;
    attribute runsExclusiveOutsideLock : Boolean = true;
    attribute guaranteesWaiterCompletion : Boolean = true;
    attribute rollsBackCreditOnError : Boolean = true;
  }

  part def SchedulerWaveExecModule {
    attribute maxLines : Integer = 450;
    attribute enforcesDecodeBoundsGuard : Boolean = true;
    attribute minVsyncSliceUs : Integer = 800;
    attribute maxVsyncSliceUs : Integer = 1500;
    attribute enforcesPlainAndGeneralVsync : Boolean = true;
  }

  part def SchedulerCoreFacadeModule {
    attribute maxLines : Integer = 550;
    attribute exposesTrackedClosMop : Boolean = true;
    attribute exposesStdTelemetry : Boolean = true;
    attribute exposesStdPipelines : Boolean = true;
  }

  part def ModularSchedulerCoreSystem {
    requirement reqSync : ReqNativeMutexGuardAndSleepingUnwind;
    requirement reqWaiters : ReqUnwindGuaranteedCompletionWaiters;
    requirement reqCredit : ReqCreditConservedAdmissionRollback;
    requirement reqBounds : ReqDecodeStepBoundsFirewall;
    requirement reqVsync : ReqUnifiedVsyncParetoWaveAdmission;

    part ingressAdmit : SchedulerIngressAdmitModule;
    part waveExec : SchedulerWaveExecModule;
    part coreFacade : SchedulerCoreFacadeModule;

    satisfy reqSync by ingressAdmit;
    satisfy reqWaiters by ingressAdmit;
    satisfy reqCredit by ingressAdmit;
    satisfy reqBounds by waveExec;
    satisfy reqVsync by waveExec;
  }
}
