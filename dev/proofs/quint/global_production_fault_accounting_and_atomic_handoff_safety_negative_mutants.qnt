// Global Production Fault Accounting and Cross-Thread Atomic Handoff Safety
// Positive model + 5 red-team negative mutants.
module global_production_fault_accounting_and_atomic_handoff_safety_negative_mutants {
  var faultCount: int
  var silentSwallows: int
  var teardownPhase: int       // 0 = idle, 1 = res1 attempted, 2 = res1+res2 attempted
  var res1Attempted: bool
  var res2Attempted: bool
  var outPublished: bool
  var outPayload: int
  var outObserved: int
  var outReadAfterPub: bool
  var runFlag: int             // 1 = running, 0 = stopped
  var stopIssued: bool
  var acceptedAfterStop: bool

  action init = all {
    faultCount' = 0,
    silentSwallows' = 0,
    teardownPhase' = 0,
    res1Attempted' = false,
    res2Attempted' = false,
    outPublished' = false,
    outPayload' = 0,
    outObserved' = 0,
    outReadAfterPub' = false,
    runFlag' = 1,
    stopIssued' = false,
    acceptedAfterStop' = false,
  }

  val InvNoSilentSwallow: bool = silentSwallows == 0
  val InvFaultNonNegative: bool = faultCount >= 0
  val InvTeardownIsolation: bool =
    (teardownPhase == 1 implies res1Attempted) and
    (teardownPhase == 2 implies (res1Attempted and res2Attempted))
  val InvAtomicOutBoxVisibility: bool =
    (outPublished implies outPayload > 0) and
    (outReadAfterPub implies (outPublished and outObserved == outPayload))
  val InvAtomicRunFlagShutdown: bool =
    (stopIssued implies runFlag == 0) and (not(acceptedAfterStop))

  val Inv: bool = all {
    InvNoSilentSwallow,
    InvFaultNonNegative,
    InvTeardownIsolation,
    InvAtomicOutBoxVisibility,
    InvAtomicRunFlagShutdown,
  }

  action stepBoundaryFault = all {
    faultCount' = faultCount + 1,
    silentSwallows' = silentSwallows,
    teardownPhase' = teardownPhase,
    res1Attempted' = res1Attempted,
    res2Attempted' = res2Attempted,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepTeardownRes1(faulted: bool): bool = all {
    teardownPhase == 0,
    faultCount' = if (faulted) faultCount + 1 else faultCount,
    silentSwallows' = silentSwallows,
    teardownPhase' = 1,
    res1Attempted' = true,
    res2Attempted' = res2Attempted,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepTeardownRes2(faulted: bool): bool = all {
    teardownPhase == 1,
    faultCount' = if (faulted) faultCount + 1 else faultCount,
    silentSwallows' = silentSwallows,
    teardownPhase' = 2,
    res1Attempted' = res1Attempted,
    res2Attempted' = true,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepReaderPublishOut = all {
    not(outPublished),
    faultCount' = faultCount,
    silentSwallows' = silentSwallows,
    teardownPhase' = teardownPhase,
    res1Attempted' = res1Attempted,
    res2Attempted' = res2Attempted,
    outPublished' = true,
    outPayload' = 42,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepCallerReadOut = all {
    faultCount' = faultCount,
    silentSwallows' = silentSwallows,
    teardownPhase' = teardownPhase,
    res1Attempted' = res1Attempted,
    res2Attempted' = res2Attempted,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = if (outPublished) outPayload else 0,
    outReadAfterPub' = if (outPublished) true else outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepIssueWorkerStop(closeFaulted: bool): bool = all {
    faultCount' = if (closeFaulted) faultCount + 1 else faultCount,
    silentSwallows' = silentSwallows,
    teardownPhase' = teardownPhase,
    res1Attempted' = res1Attempted,
    res2Attempted' = res2Attempted,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = 0,
    stopIssued' = true,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepWorkerAcceptPoll = all {
    faultCount' = faultCount,
    silentSwallows' = silentSwallows,
    teardownPhase' = teardownPhase,
    res1Attempted' = res1Attempted,
    res2Attempted' = res2Attempted,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action stepResetFaults = all {
    faultCount' = 0,
    silentSwallows' = silentSwallows,
    teardownPhase' = teardownPhase,
    res1Attempted' = res1Attempted,
    res2Attempted' = res2Attempted,
    outPublished' = outPublished,
    outPayload' = outPayload,
    outObserved' = outObserved,
    outReadAfterPub' = outReadAfterPub,
    runFlag' = runFlag,
    stopIssued' = stopIssued,
    acceptedAfterStop' = acceptedAfterStop,
  }

  action step = any {
    stepBoundaryFault,
    stepTeardownRes1(true),
    stepTeardownRes1(false),
    stepTeardownRes2(true),
    stepTeardownRes2(false),
    stepReaderPublishOut,
    stepCallerReadOut,
    stepIssueWorkerStop(true),
    stepIssueWorkerStop(false),
    stepWorkerAcceptPoll,
    stepResetFaults,
  }

  // Mutant 1: Silent void catch swallows fault without incrementing faultCount.
  action stepMut1 = any {
    step,
    all {
      faultCount' = faultCount,
      silentSwallows' = silentSwallows + 1,
      teardownPhase' = teardownPhase,
      res1Attempted' = res1Attempted,
      res2Attempted' = res2Attempted,
      outPublished' = outPublished,
      outPayload' = outPayload,
      outObserved' = outObserved,
      outReadAfterPub' = outReadAfterPub,
      runFlag' = runFlag,
      stopIssued' = stopIssued,
      acceptedAfterStop' = acceptedAfterStop,
    },
  }

  // Mutant 2: Fault on resource 1 aborts teardown without attempting resource 2.
  action stepMut2 = any {
    step,
    all {
      teardownPhase == 1,
      faultCount' = faultCount + 1,
      silentSwallows' = silentSwallows,
      teardownPhase' = 2,
      res1Attempted' = res1Attempted,
      res2Attempted' = false,
      outPublished' = outPublished,
      outPayload' = outPayload,
      outObserved' = outObserved,
      outReadAfterPub' = outReadAfterPub,
      runFlag' = runFlag,
      stopIssued' = stopIssued,
      acceptedAfterStop' = acceptedAfterStop,
    },
  }

  // Mutant 3: Non-atomic out-box raw read observes stale 0 after reader published.
  action stepMut3 = any {
    step,
    all {
      outPublished,
      faultCount' = faultCount,
      silentSwallows' = silentSwallows,
      teardownPhase' = teardownPhase,
      res1Attempted' = res1Attempted,
      res2Attempted' = res2Attempted,
      outPublished' = outPublished,
      outPayload' = outPayload,
      outObserved' = 0,
      outReadAfterPub' = true,
      runFlag' = runFlag,
      stopIssued' = stopIssued,
      acceptedAfterStop' = acceptedAfterStop,
    },
  }

  // Mutant 4: Non-atomic run-box stop signal missed by accept loop.
  action stepMut4 = any {
    step,
    all {
      stopIssued,
      faultCount' = faultCount,
      silentSwallows' = silentSwallows,
      teardownPhase' = teardownPhase,
      res1Attempted' = res1Attempted,
      res2Attempted' = res2Attempted,
      outPublished' = outPublished,
      outPayload' = outPayload,
      outObserved' = outObserved,
      outReadAfterPub' = outReadAfterPub,
      runFlag' = runFlag,
      stopIssued' = stopIssued,
      acceptedAfterStop' = true,
    },
  }

  // Mutant 5: Unsynchronized counter underflow on concurrent fault/reset.
  action stepMut5 = any {
    step,
    all {
      faultCount == 0,
      faultCount' = -1,
      silentSwallows' = silentSwallows,
      teardownPhase' = teardownPhase,
      res1Attempted' = res1Attempted,
      res2Attempted' = res2Attempted,
      outPublished' = outPublished,
      outPayload' = outPayload,
      outObserved' = outObserved,
      outReadAfterPub' = outReadAfterPub,
      runFlag' = runFlag,
      stopIssued' = stopIssued,
      acceptedAfterStop' = acceptedAfterStop,
    },
  }
}
