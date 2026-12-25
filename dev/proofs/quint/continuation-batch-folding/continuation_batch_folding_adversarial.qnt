// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Red-Team Mutant Suite for `continuation_batch_folding.qnt` (ADR-0151):
//   14 targeted negative-control mutants proving every single safety invariant
//   actively catches a real speculative-decoding / continuation / memory failure,
//   plus 2 clean end-to-end witness traces.

module continuation_batch_folding_adversarial {
  import continuation_batch_folding.* from "./continuation_batch_folding"

  // Mutant 1: Disabling speculative decoding whenever temp > 0 (reproduces engine.ss:413 bug!)
  action buggyDisableSpecOnTempPositive: bool = all {
    tempMilli > 0,
    stochSpecEnabled' = false,
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, maxGamma' = maxGamma, probScale' = probScale,
    sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 2: Unnormalized rejection residual breaks probability conservation (`sumAcc + sumRes != S`)
  action buggyUnnormalizedRejectionResidual: bool = all {
    phase == "inflight",
    sumAccMass' = 650,
    sumResMass' = 300, // BUG: dropped 50 milli of probability mass!
    klDriftMilli' = 50,
    phase' = "verifying", inflightTicket' = false,
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = 1,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 3: Resuming layer-L_exit tail continuation in lossless mode after reduced-K draft
  action buggyResumeAfterReducedKDraftLossless: bool = all {
    losslessMode == true,
    contState' = "consumed",
    contEpoch' = waveEpoch,
    contStreams' = requiredStreams,
    contPrefixExact' = false, // BUG: prefix used reduced-K routing!
    tailResumedAfterInexact' = true,
    phase' = "inflight",
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contResumeCount' = 1, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = true, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 4: Capturing only 1 residual stream instead of 4 Hyper-Connection streams (Qwen4 h4)
  action buggyHcTruncateToSingleStream: bool = all {
    requiredStreams == 4,
    contState' = "captured",
    contEpoch' = waveEpoch,
    contStreams' = 1, // BUG: dropped streams 1..3 of h4!
    contPrefixExact' = true,
    phase' = "drafting",
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contResumeCount' = 0, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = 4, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 5: Direct early exit at L_exit omits tail GDN recurrent state update
  action buggyDirectEarlyExitDropsGdnStep: bool = all {
    gdnMissingSteps' = gdnMissingSteps + 1, // BUG: tail GDN layers skipped recurrent decay/update!
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 6: Double-resuming a one-shot SRFI-226 GPU delimited continuation
  action buggyDoubleResumeContinuation: bool = all {
    contState == "consumed",
    contResumeCount' = contResumeCount + 1, // BUG: second resume mutates live GPU slab twice!
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 7: Resuming a stale GPU continuation captured in a previous waveEpoch (post-abort/rollback)
  action buggyStaleEpochContinuationResume: bool = all {
    contState' = "consumed",
    contEpoch' = waveEpoch - 1, // BUG: stale epoch use-after-rollback!
    contStreams' = requiredStreams,
    contPrefixExact' = true,
    contResumeCount' = 1,
    phase' = "inflight",
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    slabLeaked' = slabLeaked, tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled,
    maxGamma' = maxGamma, probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    klDriftMilli' = klDriftMilli, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = true, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 8: Falling back to 60 MiB GDN snapshot blit instead of ADR-0094 rank-k commit=k
  action buggyGdnFullSnapshotBlit: bool = all {
    gdnSnapshotBlitBytes' = 62914560, // BUG: 60 MiB snapshot copy on every wave!
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 9: Committing KV spine without advancing GDN state to matching acceptedLen
  action buggyGdnCommitMismatchKvPos: bool = all {
    phase == "verifying",
    phase' = "idle",
    kvPos' = kvPos + acceptedLen,
    gdnCommittedPos' = gdnCommittedPos + batchSize, // BUG: committed rejected tokens into GDN!
    waveEpoch' = waveEpoch + 1,
    contState' = "none", contResumeCount' = 0,
    losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contEpoch' = contEpoch, contStreams' = contStreams, contPrefixExact' = contPrefixExact,
    slabLeaked' = slabLeaked, tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled,
    maxGamma' = maxGamma, probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    klDriftMilli' = klDriftMilli, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    gdnMissingSteps' = gdnMissingSteps, gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes,
    batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 10: Naively mmap-ing a 4 GiB 20B-corpus N-gram table alongside 31 GiB Qwen4 on 32 GiB UMA
  action buggyNaiveMmapExceeds32GbUma: bool = all {
    modelMb' = 31744,
    residentNgramMb' = 4096, // BUG: overflows 32768 MiB & evicts model weights!
    syncMmapFaults' = 128,
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    diskQueryNoCache' = diskQueryNoCache,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 11: Reading cold 20B disk N-gram index through OS page cache instead of F_NOCACHE
  action buggySyncDiskReadWithoutNoCache: bool = all {
    diskQueryNoCache' = false, // BUG: pollutes OS unified-memory page cache!
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 12: Leaking lossy DynK verify pruning into default lossless mode
  action buggyTurboDynKInLosslessMode: bool = all {
    losslessMode == true,
    verifyDynKActive' = true, // BUG: silently pruning experts in lossless verify!
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 13: Calling monolithic blocking C batch loop instead of Scheme fiber-yielded async CBs
  action buggyBlockingCBatchLoop: bool = all {
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls + 1,
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Mutant 14: Abort-current-continuation returns to idle while leaking continuation slab
  action buggyAbortLeaksContinuationSlab: bool = all {
    phase == "drafting",
    phase' = "idle",
    slabLeaked' = 1, // BUG: GPU continuation buffer not released on abort!
    contState' = "captured",
    waveEpoch' = waveEpoch + 1,
    losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contEpoch' = contEpoch, contStreams' = contStreams, contPrefixExact' = contPrefixExact,
    contResumeCount' = contResumeCount, tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled,
    maxGamma' = maxGamma, probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    klDriftMilli' = klDriftMilli, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = false, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // ── 2 Clean End-to-End Witness Traces ──
  run cleanLosslessStochasticWaveTraceTest =
    init
      .then(selectZeroRamMtpProfile)
      .then(captureExactPrefixContinuation(8))
      .then(resumeTailAsyncAndYieldFiber)
      .then(completeTicketAndVerifyStochastic(780, 5))
      .then(commitGdnPrefixZeroRollback)
      .expect(invAll and kvPos == 21 and gdnCommittedPos == 21 and fiberOverlapCount == 1 and waveEpoch == 2)

  run cleanAbortAndEpochAdvanceTraceTest =
    init
      .then(captureExactPrefixContinuation(4))
      .then(abortWaveCleanly)
      .then(toggleTurboMode(true))
      .then(captureExactPrefixContinuation(16))
      .then(resumeTailAsyncAndYieldFiber)
      .then(completeTicketAndVerifyStochastic(850, 12))
      .then(commitGdnPrefixZeroRollback)
      .expect(invAll and kvPos == 28 and gdnCommittedPos == 28 and waveEpoch == 3)

  // ── 14 Adversarial Red-Team Negative-Control Mutant Tests ──
  run mutant01DisableSpecOnTempPositiveCaughtTest =
    init.then(buggyDisableSpecOnTempPositive)
      .expect(not(invStochSpecNeverDisabled) and not(invAll))

  run mutant02UnnormalizedRejectionResidualCaughtTest =
    init.then(captureExactPrefixContinuation(4))
      .then(resumeTailAsyncAndYieldFiber)
      .then(buggyUnnormalizedRejectionResidual)
      .expect(not(invRejectionMassConserved) and not(invLosslessZeroKlDrift) and not(invAll))

  run mutant03ResumeAfterReducedKDraftLosslessCaughtTest =
    init.then(buggyResumeAfterReducedKDraftLossless)
      .expect(not(invNoInexactPrefixReuseLossless) and not(invAll))

  run mutant04HcTruncateToSingleStreamCaughtTest =
    init.then(buggyHcTruncateToSingleStream)
      .expect(not(invFullResidualStreamsCaptured) and not(invAll))

  run mutant05DirectEarlyExitDropsGdnStepCaughtTest =
    init.then(buggyDirectEarlyExitDropsGdnStep)
      .expect(not(invGdnNoMissingSteps) and not(invAll))

  run mutant06DoubleResumeContinuationCaughtTest =
    init.then(captureExactPrefixContinuation(4))
      .then(resumeTailAsyncAndYieldFiber)
      .then(buggyDoubleResumeContinuation)
      .expect(not(invContinuationOneShotLinear) and not(invAll))

  run mutant07StaleEpochContinuationResumeCaughtTest =
    init.then(buggyStaleEpochContinuationResume)
      .expect(not(invContinuationEpochFenced) and not(invAll))

  run mutant08GdnFullSnapshotBlitCaughtTest =
    init.then(buggyGdnFullSnapshotBlit)
      .expect(not(invGdnZeroSnapshotBlit) and not(invAll))

  run mutant09GdnCommitMismatchKvPosCaughtTest =
    init.then(captureExactPrefixContinuation(8))
      .then(resumeTailAsyncAndYieldFiber)
      .then(completeTicketAndVerifyStochastic(600, 3))
      .then(buggyGdnCommitMismatchKvPos)
      .expect(not(invGdnKvPosSynchronized) and not(invAll))

  run mutant10NaiveMmapExceeds32GbUmaCaughtTest =
    init.then(buggyNaiveMmapExceeds32GbUma)
      .expect(not(invUmaZeroPageFaultBudget) and not(invAll))

  run mutant11SyncDiskReadWithoutNoCacheCaughtTest =
    init.then(buggySyncDiskReadWithoutNoCache)
      .expect(not(invDiskNgramNoCacheOnly) and not(invAll))

  run mutant12TurboDynKInLosslessModeCaughtTest =
    init.then(buggyTurboDynKInLosslessMode)
      .expect(not(invDualTierModeIsolated) and not(invAll))

  run mutant13BlockingCBatchLoopCaughtTest =
    init.then(buggyBlockingCBatchLoop)
      .expect(not(invSchemeFiberActuatorBoundary) and not(invAll))

  run mutant14AbortLeaksContinuationSlabCaughtTest =
    init.then(captureExactPrefixContinuation(4))
      .then(buggyAbortLeaksContinuationSlab)
      .expect(not(invSchemeFiberActuatorBoundary) and not(invAll))
}
