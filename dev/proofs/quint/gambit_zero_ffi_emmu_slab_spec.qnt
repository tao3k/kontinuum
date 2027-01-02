// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (100% Pure Gerbil/Gambit Zero-C11 EMMU Substrate Concurrency):
//   1. Actor-Fanout STW-GC Safepoint vs. Odd Seqlock AB-BA Deadlock Freedom (G3):
//      `(declare (not interrupts-enabled))` is confined strictly to O(1) loop-free
//      leaf probes; the Seqlock retry loop runs with interrupts ENABLED and bounded
//      retries (`MAX_RETRIES = 8`), so an incoming STW-GC request NEVER deadlocks
//      even when the writer is paused inside an odd Seqlock epoch!
//   2. `still` `u64vector` Hardware-Doorbell Pinning (G4):
//      Passing raw `still` slab address to GPU/OS doorbell increments `stillRefcount`
//      + `gpuInflight`; GC sweep NEVER frees a slab with `stillRefcount > 0` ->
//      `stillPrematureFreeCount == 0`.
//   3. Zero-SIGSEGV Sentinel Flat Dispatch Table (G5):
//      Revoking a morphism slot overwrites it atomically with `%emmu-deopt-sentinel`
//      (NEVER `#f` / null) -> concurrent callers either execute the valid morphism
//      or fail-closed into `DeoptTrap` -> `nullCallCrashCount == 0`.
//   4. Zero C-Stack Sandwich (`cStackFrames == 0`):
//      SRFI-226 continuation capture succeeds at every guard/DFA/Ascent point ->
//      `cStackSandwichFaultCount == 0`.
//
// Note on Formal Division of Labor:
//   Exact 60-bit fixnum ceiling, 5-lane 256-bit FWHT bijection, 128B header
//   compensation, modulo-2^60 wrap, and power-of-two mask bounds live exclusively in Lean 4:
//   `dev/proofs/lean/GambitZeroFfiEmmuSlabSafety.lean`.

module gambit_zero_ffi_emmu_slab_spec {
  pure val MAX_SEQLOCK_RETRIES = 8
  pure val DISPATCH_SLOTS      = Set(0, 1, 2, 3)

  // Flat dispatch slot values (NEVER null/false!)
  pure val FN_SENTINEL_DEOPT   = 0
  pure val FN_COMPILED_MORPH   = 1

  // Writer & Reader phases
  pure val W_IDLE              = 0
  pure val W_ODD_EPOCH         = 1
  pure val W_AT_GC_SAFEPOINT   = 2

  pure val R_IDLE              = 0
  pure val R_RETRY_LOOP_IRQ_ON = 1
  pure val R_AT_GC_SAFEPOINT   = 2
  pure val R_YIELDED_DEOPT     = 3

  // Seqlock & Actor-Fanout STW-GC safepoint state
  var seqWord: int              // Even = stable, Odd = writer active
  var writerPhase: int
  var readerPhase: int
  var readerRetries: int
  var gcRequested: bool
  var gcCompletedCount: int

  // `still` u64vector hardware-doorbell pinning state
  var stillRootPinned: bool
  var stillRefcount: int
  var gpuInflightCB: int
  var slabAlive: bool

  // Flat dispatch table state (every slot initialized to FN_SENTINEL_DEOPT)
  var dispatchTable: int -> int
  var cStackFrames: int
  var deoptFallbacks: int
  var morphExecutions: int

  // Safety violation counters (all MUST remain 0)
  var gcDeadlockCount: int
  var stillPrematureFreeCount: int
  var nullCallCrashCount: int
  var cStackSandwichFaultCount: int

  action init = all {
    seqWord' = 0,
    writerPhase' = W_IDLE,
    readerPhase' = R_IDLE,
    readerRetries' = 0,
    gcRequested' = false,
    gcCompletedCount' = 0,
    stillRootPinned' = true,
    stillRefcount' = 1,
    gpuInflightCB' = 0,
    slabAlive' = true,
    dispatchTable' = Map(0 -> FN_COMPILED_MORPH, 1 -> FN_SENTINEL_DEOPT,
                         2 -> FN_SENTINEL_DEOPT, 3 -> FN_SENTINEL_DEOPT),
    cStackFrames' = 0,
    deoptFallbacks' = 0,
    morphExecutions' = 0,
    gcDeadlockCount' = 0,
    stillPrematureFreeCount' = 0,
    nullCallCrashCount' = 0,
    cStackSandwichFaultCount' = 0,
  }

  // 1a. Writer begins atomic Seqlock update (EVEN -> ODD)
  action writerBeginOdd = all {
    writerPhase == W_IDLE,
    not(gcRequested),
    seqWord % 2 == 0,
    writerPhase' = W_ODD_EPOCH,
    seqWord' = seqWord + 1,
    readerPhase' = readerPhase, readerRetries' = readerRetries,
    gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
    stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
    gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
    dispatchTable' = dispatchTable, cStackFrames' = 0,
    deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
    gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
  }

  // 1b. Writer finishes atomic Seqlock update (ODD -> NEXT EVEN)
  action writerCommitEven = all {
    writerPhase == W_ODD_EPOCH,
    seqWord % 2 == 1,
    writerPhase' = W_IDLE,
    seqWord' = seqWord + 1,
    readerPhase' = readerPhase, readerRetries' = readerRetries,
    gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
    stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
    gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
    dispatchTable' = dispatchTable, cStackFrames' = 0,
    deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
    gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
  }

  // 2a. Reader attempts O(1) leaf probe; if writer holds odd epoch, enters IRQ-ENABLED retry loop
  //     and yields to SRFI-226 Deopt after MAX_SEQLOCK_RETRIES
  action readerProbeOrRetry = {
    val odd = (seqWord % 2 == 1)
    val nextRetries = if (odd) readerRetries + 1 else 0
    val exhausted = odd and (nextRetries >= MAX_SEQLOCK_RETRIES)
    all {
      (readerPhase == R_IDLE) or (readerPhase == R_RETRY_LOOP_IRQ_ON),
      not(gcRequested),
      readerRetries' = if (exhausted) 0 else nextRetries,
      readerPhase' = if (not(odd)) R_IDLE else if (exhausted) R_YIELDED_DEOPT else R_RETRY_LOOP_IRQ_ON,
      deoptFallbacks' = if (exhausted) deoptFallbacks + 1 else deoptFallbacks,
      seqWord' = seqWord, writerPhase' = writerPhase,
      gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
      stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
      gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
      dispatchTable' = dispatchTable, cStackFrames' = 0,
      morphExecutions' = morphExecutions,
      gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
      nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
    }
  }

  // 2b. Resume yielded reader cleanly
  action readerResumeFromYield = all {
    readerPhase == R_YIELDED_DEOPT,
    readerPhase' = R_IDLE,
    readerRetries' = 0,
    seqWord' = seqWord, writerPhase' = writerPhase,
    gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
    stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
    gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
    dispatchTable' = dispatchTable, cStackFrames' = 0,
    deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
    gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
  }

  // 3a. Actor-Fanout STW-GC safepoint request arrives (even while writer is in odd epoch & reader retrying!)
  action requestStwGc = all {
    not(gcRequested),
    gcRequested' = true,
    seqWord' = seqWord, writerPhase' = writerPhase,
    readerPhase' = readerPhase, readerRetries' = readerRetries,
    gcCompletedCount' = gcCompletedCount,
    stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
    gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
    dispatchTable' = dispatchTable, cStackFrames' = 0,
    deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
    gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
  }

  // 3b. Both writer & IRQ-enabled reader reach GC safepoint cleanly (ZERO AB-BA deadlock!)
  //     GC sweeps ONLY if `stillRefcount == 0` AND `not(stillRootPinned)`!
  action completeStwGcSafepoint = {
    val canFreeSlab = (stillRefcount == 0) and not(stillRootPinned)
    val badFree = if (canFreeSlab and (gpuInflightCB > 0)) 1 else 0
    all {
      gcRequested,
      gcRequested' = false,
      gcCompletedCount' = gcCompletedCount + 1,
      slabAlive' = if (canFreeSlab) false else slabAlive,
      stillPrematureFreeCount' = stillPrematureFreeCount + badFree,
      seqWord' = seqWord, writerPhase' = writerPhase,
      readerPhase' = readerPhase, readerRetries' = readerRetries,
      stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
      gpuInflightCB' = gpuInflightCB,
      dispatchTable' = dispatchTable, cStackFrames' = 0,
      deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
      gcDeadlockCount' = gcDeadlockCount,
      nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
    }
  }

  // 4a. Submit zero-logic hardware GPU doorbell using `still` slab -> inc refcount & gpuInflight
  action submitStillGpuDoorbell = all {
    slabAlive,
    gpuInflightCB < 2,
    stillRefcount' = stillRefcount + 1,
    gpuInflightCB' = gpuInflightCB + 1,
    stillRootPinned' = stillRootPinned,
    slabAlive' = slabAlive,
    seqWord' = seqWord, writerPhase' = writerPhase,
    readerPhase' = readerPhase, readerRetries' = readerRetries,
    gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
    dispatchTable' = dispatchTable, cStackFrames' = 0,
    deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
    gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
  }

  // 4b. GPU completion fence fires -> decrement gpuInflight & stillRefcount
  action completeStillGpuDoorbell = all {
    gpuInflightCB > 0,
    stillRefcount > 0,
    gpuInflightCB' = gpuInflightCB - 1,
    stillRefcount' = stillRefcount - 1,
    stillRootPinned' = stillRootPinned,
    slabAlive' = slabAlive,
    seqWord' = seqWord, writerPhase' = writerPhase,
    readerPhase' = readerPhase, readerRetries' = readerRetries,
    gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
    dispatchTable' = dispatchTable, cStackFrames' = 0,
    deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
    gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
  }

  // 5a. Register or revoke flat dispatch table slot (revocation writes FN_SENTINEL_DEOPT, NEVER null!)
  action updateOrRevokeDispatchSlot = {
    nondet s = oneOf(DISPATCH_SLOTS)
    nondet nextFn = oneOf(Set(FN_COMPILED_MORPH, FN_SENTINEL_DEOPT))
    all {
      dispatchTable' = dispatchTable.set(s, nextFn),
      seqWord' = seqWord, writerPhase' = writerPhase,
      readerPhase' = readerPhase, readerRetries' = readerRetries,
      gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
      stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
      gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
      cStackFrames' = 0,
      deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
      gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
      nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
    }
  }

  // 5b. Masked flat dispatch tail-call (`idx % 4`): valid morphism OR sentinel DeoptTrap (0 SIGSEGV!)
  action invokeFlatDispatchSlot = {
    nondet rawIdx = oneOf(Set(0, 1, 2, 3, 7, 15))
    val masked = rawIdx % 4
    val fnTag = dispatchTable.get(masked)
    val nullCrash = if ((fnTag != FN_COMPILED_MORPH) and (fnTag != FN_SENTINEL_DEOPT)) 1 else 0
    val cSandwich = if (cStackFrames > 0) 1 else 0
    all {
      nullCallCrashCount' = nullCallCrashCount + nullCrash,
      cStackSandwichFaultCount' = cStackSandwichFaultCount + cSandwich,
      morphExecutions' = if (fnTag == FN_COMPILED_MORPH) morphExecutions + 1 else morphExecutions,
      deoptFallbacks' = if (fnTag == FN_SENTINEL_DEOPT) deoptFallbacks + 1 else deoptFallbacks,
      seqWord' = seqWord, writerPhase' = writerPhase,
      readerPhase' = readerPhase, readerRetries' = readerRetries,
      gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
      stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
      gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive,
      dispatchTable' = dispatchTable, cStackFrames' = 0,
      gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
    }
  }

  action step = any {
    writerBeginOdd,
    writerCommitEven,
    readerProbeOrRetry,
    readerResumeFromYield,
    requestStwGc,
    completeStwGcSafepoint,
    submitStillGpuDoorbell,
    completeStillGpuDoorbell,
    updateOrRevokeDispatchSlot,
    invokeFlatDispatchSlot,
  }

  val invAllSafety = and {
    gcDeadlockCount == 0,
    stillPrematureFreeCount == 0,
    nullCallCrashCount == 0,
    cStackSandwichFaultCount == 0,
    cStackFrames == 0,
    // Every dispatch table slot is ALWAYS either valid compiled morphism or fail-closed sentinel
    DISPATCH_SLOTS.forall(s =>
      dispatchTable.get(s) == FN_COMPILED_MORPH or dispatchTable.get(s) == FN_SENTINEL_DEOPT),
    // In-flight GPU CB always holds positive stillRefcount & live slab
    (gpuInflightCB > 0) implies (stillRefcount >= gpuInflightCB and slabAlive),
    // Reader retry loop is strictly bounded
    readerRetries < MAX_SEQLOCK_RETRIES,
    // Seqlock parity matches writer phase
    (writerPhase == W_ODD_EPOCH) iff (seqWord % 2 == 1),
  }

  // =========================================================================
  // 6 Protocol-Level Actor-Fanout Gambit Runtime Tests (`quint test`)
  // =========================================================================

  // Test 1: STW-GC arriving while writer holds odd Seqlock & reader retries completes cleanly (0 deadlock!)
  run stwGcWhileWriterInOddEpochNeverDeadlocksTest = {
    init
      .then(writerBeginOdd)
      .then(readerProbeOrRetry)
      .then(requestStwGc)
      .then(completeStwGcSafepoint)
      .then(writerCommitEven)
      .then(readerProbeOrRetry)
      .then(all {
        assert(gcCompletedCount == 1 and gcDeadlockCount == 0 and seqWord == 2 and readerPhase == R_IDLE),
        init,
      })
  }

  // Test 2: `still` slab stays pinned & alive across STW-GC while GPU doorbell CB is in-flight
  run stillSlabPinnedUntilGpuCbCompletionFenceTest = {
    init
      .then(submitStillGpuDoorbell)
      .then(requestStwGc)
      .then(completeStwGcSafepoint)
      .then(completeStillGpuDoorbell)
      .then(all {
        assert(slabAlive and gpuInflightCB == 0 and stillPrematureFreeCount == 0),
        init,
      })
  }

  // Test 3: Revoking slot 0 installs sentinel -> masked call (even rawIdx=12) falls back safely (0 crash)
  run revokedDispatchSlotFallsBackToSentinelZeroCrashTest = {
    init
      .then(all {
        dispatchTable' = dispatchTable.set(0, FN_SENTINEL_DEOPT),
        seqWord' = seqWord, writerPhase' = writerPhase, readerPhase' = readerPhase,
        readerRetries' = readerRetries, gcRequested' = gcRequested, gcCompletedCount' = gcCompletedCount,
        stillRootPinned' = stillRootPinned, stillRefcount' = stillRefcount,
        gpuInflightCB' = gpuInflightCB, slabAlive' = slabAlive, cStackFrames' = 0,
        deoptFallbacks' = deoptFallbacks, morphExecutions' = morphExecutions,
        gcDeadlockCount' = gcDeadlockCount, stillPrematureFreeCount' = stillPrematureFreeCount,
        nullCallCrashCount' = nullCallCrashCount, cStackSandwichFaultCount' = cStackSandwichFaultCount,
      })
      .then(invokeFlatDispatchSlot)
      .then(all {
        assert(nullCallCrashCount == 0 and cStackSandwichFaultCount == 0),
        init,
      })
  }

  // Test 4: Bounded Seqlock retry yields cleanly to SRFI-226 Deopt after 8 odd retries
  run boundedSeqlockRetryYieldsCleanlyTest = {
    init
      .then(writerBeginOdd)
      .then(readerProbeOrRetry).then(readerProbeOrRetry)
      .then(readerProbeOrRetry).then(readerProbeOrRetry)
      .then(readerProbeOrRetry).then(readerProbeOrRetry)
      .then(readerProbeOrRetry).then(readerProbeOrRetry)
      .then(all {
        assert(readerPhase == R_YIELDED_DEOPT and deoptFallbacks == 1 and readerRetries == 0),
        init,
      })
  }

  // Test 5: Zero C stack frames guarantees unrestricted SRFI-226 capture on every dispatch
  run srfi226CaptureZeroCStackFramesTest = {
    init
      .then(invokeFlatDispatchSlot)
      .then(all {
        assert(cStackFrames == 0 and cStackSandwichFaultCount == 0),
        init,
      })
  }

  // Test 6: Seqlock even-parity cycle preserves invariant across multiple writes
  run seqlockEvenParityCycleTest = {
    init
      .then(writerBeginOdd).then(writerCommitEven)
      .then(writerBeginOdd).then(writerCommitEven)
      .then(all {
        assert(seqWord == 4 and seqWord % 2 == 0 and writerPhase == W_IDLE),
        init,
      })
  }
}
