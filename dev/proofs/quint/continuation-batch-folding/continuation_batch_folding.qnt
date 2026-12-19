// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0151:
//   Continuation-Driven Scheme Batch Folding, Live GPU Early-Exit Resumption,
//   Unbiased Stochastic Speculative Sampling (temp > 0), GPU ADR-0094 GDN
//   Zero-Rollback commit=k, and 32 GiB UMA Zero-Page-Fault Budgeting.

module continuation_batch_folding {
  // ── Core Wave & Continuation State ──
  var phase: str                 // "idle" | "drafting" | "inflight" | "verifying" | "aborted"
  var waveEpoch: int             // monotonically increases on commit/abort/rollback
  var losslessMode: bool         // true = 0-ULP / 0-KL exact; false = opt-in turbo-adaptive
  var requiredStreams: int       // 1 (standard residual) or 4 (Hyper-Connections h4)

  // ── SRFI-226 Delimited Continuation Handle ──
  var contState: str             // "none" | "captured" | "consumed" | "aborted"
  var contEpoch: int
  var contStreams: int
  var contPrefixExact: bool
  var contResumeCount: int       // MUST stay <= 1 per captured continuation!
  var slabLeaked: int            // MUST stay == 0

  // ── Non-Zero Temperature Unbiased Stochastic Sampling ──
  var tempMilli: int             // e.g. 0 (greedy) or 1000 (temp=1.0)
  var stochSpecEnabled: bool     // MUST remain true when maxGamma > 0, even if tempMilli > 0!
  var maxGamma: int
  var probScale: int             // S = 1000
  var sumAccMass: int            // ∑ min(p, q)
  var sumResMass: int            // ∑ (p - q)_+
  var klDriftMilli: int          // MUST stay == 0 in losslessMode

  // ── Dual-Tier Verify Pruning Guard ──
  var verifyDynKActive: bool     // MUST be false when losslessMode == true!
  var tailResumedAfterInexact: bool

  // ── GPU ADR-0094 GDN Zero-Rollback commit=k ──
  var kvPos: int
  var gdnCommittedPos: int       // MUST equal kvPos when phase == "idle"
  var gdnMissingSteps: int       // MUST stay == 0 (no silent dropped recurrent updates!)
  var gdnSnapshotBlitBytes: int  // MUST stay == 0 (read-only WY eval + rank-k commit=k!)
  var batchSize: int
  var acceptedLen: int

  // ── 32 GiB UMA Zero-Page-Fault Memory Budget ──
  var umaBudgetMb: int           // 32768 MiB
  var modelMb: int               // 14336 (Gemma4) or 30000 (resident working set)
  var runtimeMb: int
  var draftMb: int
  var residentNgramMb: int       // capped <= 256 MiB
  var diskQueryNoCache: bool     // true = F_NOCACHE async pread + Bloom filter
  var syncMmapFaults: int        // MUST stay == 0

  // ── Scheme Fiber vs. C Actuator Boundary ──
  var inflightTicket: bool
  var fiberOverlapCount: int
  var cBlockingBatchLoopCalls: int // MUST stay == 0
  var cBatchPolicyLeaks: int       // MUST stay == 0

  action init: bool = all {
    phase' = "idle",
    waveEpoch' = 1,
    losslessMode' = true,
    requiredStreams' = 4,

    contState' = "none",
    contEpoch' = 0,
    contStreams' = 0,
    contPrefixExact' = false,
    contResumeCount' = 0,
    slabLeaked' = 0,

    tempMilli' = 1000,
    stochSpecEnabled' = true,
    maxGamma' = 16,
    probScale' = 1000,
    sumAccMass' = 1000,
    sumResMass' = 0,
    klDriftMilli' = 0,

    verifyDynKActive' = false,
    tailResumedAfterInexact' = false,

    kvPos' = 16,
    gdnCommittedPos' = 16,
    gdnMissingSteps' = 0,
    gdnSnapshotBlitBytes' = 0,
    batchSize' = 1,
    acceptedLen' = 0,

    umaBudgetMb' = 32768,
    modelMb' = 14336,
    runtimeMb' = 4096,
    draftMb' = 1126,
    residentNgramMb' = 256,
    diskQueryNoCache' = true,
    syncMmapFaults' = 0,

    inflightTicket' = false,
    fiberOverlapCount' = 0,
    cBlockingBatchLoopCalls' = 0,
    cBatchPolicyLeaks' = 0,
  }

  // Configure Qwen4 32 GiB profile with zero-extra-RAM native blk.40 MTP
  action selectZeroRamMtpProfile: bool = all {
    phase == "idle",
    modelMb' = 30720,
    runtimeMb' = 1792,
    draftMb' = 0,
    residentNgramMb' = 128,
    requiredStreams' = 4,
    phase' = phase, waveEpoch' = waveEpoch, losslessMode' = losslessMode,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Toggle opt-in turbo-adaptive mode cleanly (never leaks DynK into lossless)
  action toggleTurboMode(enableTurbo: bool): bool = all {
    phase == "idle",
    losslessMode' = not(enableTurbo),
    verifyDynKActive' = enableTurbo,
    klDriftMilli' = if (enableTurbo) 12 else 0,
    phase' = phase, waveEpoch' = waveEpoch, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Step 1: Begin draft & capture exact 8L/CB delimited continuation (full Sigma_exit streams)
  action captureExactPrefixContinuation(b: int): bool = all {
    phase == "idle",
    b >= 2, b <= 16,
    phase' = "drafting",
    batchSize' = b,
    contState' = "captured",
    contEpoch' = waveEpoch,
    contStreams' = requiredStreams,
    contPrefixExact' = true,
    contResumeCount' = 0,
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    slabLeaked' = slabLeaked, tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled,
    maxGamma' = maxGamma, probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    klDriftMilli' = klDriftMilli, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Step 2: Submit async non-blocking tail CB & yield Scheme fiber (overlaps F_NOCACHE N-gram / SSE)
  action resumeTailAsyncAndYieldFiber: bool = all {
    phase == "drafting",
    contState == "captured",
    contEpoch == waveEpoch,
    contStreams == requiredStreams,
    contResumeCount == 0,
    not(losslessMode) or contPrefixExact,
    phase' = "inflight",
    contState' = "consumed",
    contResumeCount' = contResumeCount + 1,
    inflightTicket' = true,
    fiberOverlapCount' = fiberOverlapCount + 1,
    diskQueryNoCache' = true,
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contEpoch' = contEpoch, contStreams' = contStreams, contPrefixExact' = contPrefixExact,
    slabLeaked' = slabLeaked, tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled,
    maxGamma' = maxGamma, probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    klDriftMilli' = klDriftMilli, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, syncMmapFaults' = syncMmapFaults,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Step 3: Poll ticket completion & perform exact Leviathan-Chen rejection sampling
  action completeTicketAndVerifyStochastic(accMass: int, kAcc: int): bool = all {
    phase == "inflight",
    inflightTicket == true,
    accMass >= 0, accMass <= probScale,
    kAcc >= 1, kAcc <= batchSize,
    phase' = "verifying",
    inflightTicket' = false,
    sumAccMass' = accMass,
    sumResMass' = probScale - accMass,
    acceptedLen' = kAcc,
    klDriftMilli' = if (losslessMode) 0 else klDriftMilli,
    waveEpoch' = waveEpoch, losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contState' = contState, contEpoch' = contEpoch, contStreams' = contStreams,
    contPrefixExact' = contPrefixExact, contResumeCount' = contResumeCount, slabLeaked' = slabLeaked,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Step 4: GPU ADR-0094 zero-rollback rank-k commit (0 snapshot blit bytes, kvPos == gdnCommittedPos)
  action commitGdnPrefixZeroRollback: bool = all {
    phase == "verifying",
    acceptedLen >= 1, acceptedLen <= batchSize,
    phase' = "idle",
    kvPos' = kvPos + acceptedLen,
    gdnCommittedPos' = gdnCommittedPos + acceptedLen,
    gdnMissingSteps' = 0,
    gdnSnapshotBlitBytes' = 0,
    waveEpoch' = waveEpoch + 1,
    contState' = "none",
    contResumeCount' = 0,
    losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contEpoch' = contEpoch, contStreams' = contStreams, contPrefixExact' = contPrefixExact,
    slabLeaked' = slabLeaked, tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled,
    maxGamma' = maxGamma, probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass,
    klDriftMilli' = klDriftMilli, verifyDynKActive' = verifyDynKActive,
    tailResumedAfterInexact' = tailResumedAfterInexact,
    batchSize' = batchSize, acceptedLen' = acceptedLen,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    inflightTicket' = inflightTicket, fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  // Clean SRFI-226 abort-current-continuation on NaN, client disconnect, or pruned branch
  action abortWaveCleanly: bool = all {
    phase == "drafting" or phase == "inflight",
    phase' = "idle",
    contState' = "aborted",
    contResumeCount' = 0,
    inflightTicket' = false,
    slabLeaked' = 0,
    waveEpoch' = waveEpoch + 1,
    losslessMode' = losslessMode, requiredStreams' = requiredStreams,
    contEpoch' = contEpoch, contStreams' = contStreams, contPrefixExact' = contPrefixExact,
    tempMilli' = tempMilli, stochSpecEnabled' = stochSpecEnabled, maxGamma' = maxGamma,
    probScale' = probScale, sumAccMass' = sumAccMass, sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
    verifyDynKActive' = verifyDynKActive, tailResumedAfterInexact' = tailResumedAfterInexact,
    kvPos' = kvPos, gdnCommittedPos' = gdnCommittedPos, gdnMissingSteps' = gdnMissingSteps,
    gdnSnapshotBlitBytes' = gdnSnapshotBlitBytes, batchSize' = batchSize, acceptedLen' = 0,
    umaBudgetMb' = umaBudgetMb, modelMb' = modelMb, runtimeMb' = runtimeMb, draftMb' = draftMb,
    residentNgramMb' = residentNgramMb, diskQueryNoCache' = diskQueryNoCache, syncMmapFaults' = syncMmapFaults,
    fiberOverlapCount' = fiberOverlapCount,
    cBlockingBatchLoopCalls' = cBlockingBatchLoopCalls, cBatchPolicyLeaks' = cBatchPolicyLeaks,
  }

  action step: bool = any {
    selectZeroRamMtpProfile,
    nondet t = oneOf(Set(true, false))
    toggleTurboMode(t),
    nondet b = oneOf(Set(2, 4, 8, 16))
    captureExactPrefixContinuation(b),
    resumeTailAsyncAndYieldFiber,
    nondet am = oneOf(Set(0, 450, 750, 1000))
    nondet ka = oneOf(Set(1, 2, 4, 8, 16))
    completeTicketAndVerifyStochastic(am, ka),
    commitGdnPrefixZeroRollback,
    abortWaveCleanly,
  }

  // ── 14 Safety Invariants ──
  // INV-1: Non-zero temperature MUST NOT disable speculative decoding when maxGamma > 0
  val invStochSpecNeverDisabled: bool =
    (tempMilli > 0 and maxGamma > 0) implies stochSpecEnabled

  // INV-2: Leviathan-Chen probability mass conservation (`sumAcc + sumRes == probScale`)
  val invRejectionMassConserved: bool =
    sumAccMass >= 0 and sumResMass >= 0 and (sumAccMass + sumResMass == probScale)

  // INV-3: Zero KL drift whenever losslessMode is active
  val invLosslessZeroKlDrift: bool =
    losslessMode implies (klDriftMilli == 0)

  // INV-4: Lossless mode forbids resuming a tail continuation from a reduced-K / inexact prefix
  val invNoInexactPrefixReuseLossless: bool =
    losslessMode implies (
      not(tailResumedAfterInexact) and
      ((contState == "captured" or contState == "consumed") implies contPrefixExact)
    )

  // INV-5: Captured residual boundary Sigma_exit preserves ALL required streams (e.g. 4 for HC)
  val invFullResidualStreamsCaptured: bool =
    (contState == "captured" or contState == "consumed") implies (contStreams == requiredStreams)

  // INV-6: Zero silently dropped GDN recurrent state steps on early exit
  val invGdnNoMissingSteps: bool =
    gdnMissingSteps == 0

  // INV-7: One-shot SRFI-226 continuation linearity (no double-resume)
  val invContinuationOneShotLinear: bool =
    contResumeCount <= 1

  // INV-8: Epoch fencing — active captured/consumed continuation must match current waveEpoch
  val invContinuationEpochFenced: bool =
    (contState == "captured" or contState == "consumed") implies (contEpoch == waveEpoch)

  // INV-9: GPU ADR-0094 zero-rollback commit=k (zero 60 MiB snapshot blit bytes)
  val invGdnZeroSnapshotBlit: bool =
    gdnSnapshotBlitBytes == 0

  // INV-10: Committed GDN position matches committed KV spine position whenever idle
  val invGdnKvPosSynchronized: bool =
    (phase == "idle") implies (gdnCommittedPos == kvPos)

  // INV-11: Strict 32 GiB UMA resident memory budget & capped hot N-gram index (<= 256 MiB)
  val invUmaZeroPageFaultBudget: bool =
    (modelMb + runtimeMb + draftMb + residentNgramMb <= umaBudgetMb) and
    (residentNgramMb <= 256) and
    (syncMmapFaults == 0)

  // INV-12: Cold 20B disk N-gram lookups MUST use F_NOCACHE async pread (zero page-cache eviction)
  val invDiskNgramNoCacheOnly: bool =
    diskQueryNoCache == true

  // INV-13: Opt-in Turbo DynK verify pruning NEVER leaks into lossless mode
  val invDualTierModeIsolated: bool =
    losslessMode implies not(verifyDynKActive)

  // INV-14: Zero blocking monolithic C batch loops, zero C policy leaks, zero slab leaks on abort
  val invSchemeFiberActuatorBoundary: bool =
    cBlockingBatchLoopCalls == 0 and cBatchPolicyLeaks == 0 and slabLeaked == 0 and
    ((phase == "idle") implies (not(inflightTicket) and contState != "captured"))

  val invAll: bool = all {
    invStochSpecNeverDisabled,
    invRejectionMassConserved,
    invLosslessZeroKlDrift,
    invNoInexactPrefixReuseLossless,
    invFullResidualStreamsCaptured,
    invGdnNoMissingSteps,
    invContinuationOneShotLinear,
    invContinuationEpochFenced,
    invGdnZeroSnapshotBlit,
    invGdnKvPosSynchronized,
    invUmaZeroPageFaultBudget,
    invDiskNgramNoCacheOnly,
    invDualTierModeIsolated,
    invSchemeFiberActuatorBoundary,
  }
}
