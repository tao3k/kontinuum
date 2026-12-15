// Global exception-catcher fault accounting and cross-thread atomic box handoff safety
// with explicit red-team negative mutants.

module global_exception_catcher_accounting_and_cross_thread_box_handoff_safety_negative_mutants {
  var excCatcherFaults: int
  var excCatcherSilentSwallows: int
  var stage0CompletedTasks: int
  var stage0AtomicCount: int
  var workerPublishedEpoch: int
  var workerObservedEpoch: int
  var staleHandoffObserved: int
  var routerRunning: bool
  var routerThreadAttached: bool
  var danglingThreadAfterStop: int
  var faultAccountingDropped: int

  val InvSafe: bool = and {
    excCatcherFaults >= 0,
    excCatcherSilentSwallows == 0,
    stage0AtomicCount == stage0CompletedTasks,
    workerObservedEpoch <= workerPublishedEpoch,
    staleHandoffObserved == 0,
    not(routerRunning) implies not(routerThreadAttached),
    danglingThreadAfterStop == 0,
    faultAccountingDropped == 0,
  }

  action init: bool = all {
    excCatcherFaults' = 0,
    excCatcherSilentSwallows' = 0,
    stage0CompletedTasks' = 0,
    stage0AtomicCount' = 0,
    workerPublishedEpoch' = 0,
    workerObservedEpoch' = 0,
    staleHandoffObserved' = 0,
    routerRunning' = false,
    routerThreadAttached' = false,
    danglingThreadAfterStop' = 0,
    faultAccountingDropped' = 0,
  }

  action actRecordCaughtException: bool = all {
    excCatcherFaults' = excCatcherFaults + 1,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action actResetFaultCounter: bool = all {
    excCatcherFaults' = 0,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action actStage0WorkerComplete: bool = all {
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks + 1,
    stage0AtomicCount' = stage0AtomicCount + 1,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action actPublishWorkerHandoff: bool = all {
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch + 1,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action actObserveJoinedHandoff: bool = all {
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerPublishedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action actStartRouterLifecycle: bool = all {
    not(routerRunning),
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = true,
    routerThreadAttached' = true,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action actStopRouterLifecycle: bool = all {
    routerRunning,
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = false,
    routerThreadAttached' = false,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  action step: bool = any {
    actRecordCaughtException,
    actResetFaultCounter,
    actStage0WorkerComplete,
    actPublishWorkerHandoff,
    actObserveJoinedHandoff,
    actStartRouterLifecycle,
    actStopRouterLifecycle,
  }

  // Mutant 1: Silent exception-catcher swallows fault without incrementing atomic counter.
  action mutSilentExceptionSwallow: bool = all {
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows + 1,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  // Mutant 2: Non-atomic raw box increment drops a concurrent worker completion.
  action mutLostStage0Increment: bool = all {
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks + 1,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  // Mutant 3: Unsynchronized raw box handoff lets caller observe stale value after worker publish.
  action mutStaleCrossThreadHandoff: bool = all {
    workerPublishedEpoch > 0,
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved + 1,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped,
  }

  // Mutant 4: Non-atomic router stop leaves thread handle attached after running flag clears.
  action mutDanglingThreadAfterStop: bool = all {
    routerRunning,
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = false,
    routerThreadAttached' = true,
    danglingThreadAfterStop' = danglingThreadAfterStop + 1,
    faultAccountingDropped' = faultAccountingDropped,
  }

  // Mutant 5: Exception handler drops fault accounting under concurrent fallback return.
  action mutDroppedFaultAccounting: bool = all {
    excCatcherFaults' = excCatcherFaults,
    excCatcherSilentSwallows' = excCatcherSilentSwallows,
    stage0CompletedTasks' = stage0CompletedTasks,
    stage0AtomicCount' = stage0AtomicCount,
    workerPublishedEpoch' = workerPublishedEpoch,
    workerObservedEpoch' = workerObservedEpoch,
    staleHandoffObserved' = staleHandoffObserved,
    routerRunning' = routerRunning,
    routerThreadAttached' = routerThreadAttached,
    danglingThreadAfterStop' = danglingThreadAfterStop,
    faultAccountingDropped' = faultAccountingDropped + 1,
  }

  action stepMut1: bool = any { step, mutSilentExceptionSwallow }
  action stepMut2: bool = any { step, mutLostStage0Increment }
  action stepMut3: bool = any { step, mutStaleCrossThreadHandoff }
  action stepMut4: bool = any { step, mutDanglingThreadAfterStop }
  action stepMut5: bool = any { step, mutDroppedFaultAccounting }
}
