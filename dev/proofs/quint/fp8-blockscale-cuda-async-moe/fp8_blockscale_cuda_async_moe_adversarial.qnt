// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #35 (ADR-0027):
// 1 positive control + 6 negative-control mutants proving every invariant catches its fault.

module fp8_blockscale_cuda_async_moe_adversarial {
  import fp8_blockscale_cuda_async_moe.* from "./fp8_blockscale_cuda_async_moe"

  // Mutant A: zero block size division-by-zero in FP8 config
  action mutantAZeroBlockDim: bool = all {
    not(ctxAlive),
    ctxAlive' = true,
    blockR' = 0,
    blockC' = 128,
    scaleBoundsViolations' = 0,
    liveStreams' = MAX_SLOTS,
    liveEvents' = MAX_SLOTS,
    eventRecords' = 0,
    eventSyncs' = 0,
    inflight' = 0,
    csrBucketSum' = 0,
    expectedRouted' = 0,
    rankOrderViolations' = 0,
  }

  // Mutant B: out-of-bounds scale_inv index lookup
  action mutantBScaleOob: bool = all {
    ctxAlive,
    scaleBoundsViolations' = 1,
    ctxAlive' = ctxAlive,
    blockR' = blockR,
    blockC' = blockC,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    eventRecords' = eventRecords,
    eventSyncs' = eventSyncs,
    inflight' = inflight,
    csrBucketSum' = csrBucketSum,
    expectedRouted' = expectedRouted,
    rankOrderViolations' = rankOrderViolations,
  }

  // Mutant C: CSR grouping drops a routed token assignment (sum_e counts[e] < B * K)
  action mutantCCsrDropAssignment: bool = all {
    ctxAlive,
    inflight < MAX_SLOTS,
    inflight' = inflight + 1,
    eventRecords' = eventRecords + 1,
    csrBucketSum' = 7,
    expectedRouted' = 8,
    ctxAlive' = ctxAlive,
    blockR' = blockR,
    blockC' = blockC,
    scaleBoundsViolations' = scaleBoundsViolations,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    eventSyncs' = eventSyncs,
    rankOrderViolations' = rankOrderViolations,
  }

  // Mutant D: destroy context leaks CUDA stream/event handles
  action mutantDStreamEventLeak: bool = all {
    ctxAlive,
    inflight == 0,
    ctxAlive' = false,
    liveStreams' = 1,
    liveEvents' = 1,
    blockR' = blockR,
    blockC' = blockC,
    scaleBoundsViolations' = scaleBoundsViolations,
    eventRecords' = eventRecords,
    eventSyncs' = eventSyncs,
    inflight' = 0,
    csrBucketSum' = 0,
    expectedRouted' = 0,
    rankOrderViolations' = rankOrderViolations,
  }

  // Mutant E: retire slot without synchronizing done_event
  action mutantERetireWithoutEventSync: bool = all {
    ctxAlive,
    inflight > 0,
    inflight' = inflight - 1,
    eventSyncs' = eventSyncs,
    ctxAlive' = ctxAlive,
    blockR' = blockR,
    blockC' = blockC,
    scaleBoundsViolations' = scaleBoundsViolations,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    eventRecords' = eventRecords,
    csrBucketSum' = csrBucketSum,
    expectedRouted' = expectedRouted,
    rankOrderViolations' = rankOrderViolations,
  }

  // Mutant F: grouped MoE reduces expert outputs in non-canonical atomic order
  action mutantFNonCanonicalReduceOrder: bool = all {
    ctxAlive,
    rankOrderViolations' = 1,
    ctxAlive' = ctxAlive,
    blockR' = blockR,
    blockC' = blockC,
    scaleBoundsViolations' = scaleBoundsViolations,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    eventRecords' = eventRecords,
    eventSyncs' = eventSyncs,
    inflight' = inflight,
    csrBucketSum' = csrBucketSum,
    expectedRouted' = expectedRouted,
  }

  run positiveControlFp8AsyncGroupedLifecycleTest =
    init
      .then(createCtx(64, 64))
      .then(submitGroupedBatch(1))
      .then(submitGroupedBatch(4))
      .then(awaitEventFifo)
      .then(awaitEventFifo)
      .then(destroyCtx)
      .expect(invAll)

  run mutantAZeroBlockDimCaughtTest =
    init
      .then(mutantAZeroBlockDim)
      .expect(not(invBlockDimsPositive))

  run mutantBScaleOobCaughtTest =
    init
      .then(createCtx(128, 128))
      .then(mutantBScaleOob)
      .expect(not(invScaleBoundsSound))

  run mutantCCsrDropAssignmentCaughtTest =
    init
      .then(createCtx(64, 128))
      .then(mutantCCsrDropAssignment)
      .expect(not(invCsrBucketConservation))

  run mutantDStreamEventLeakCaughtTest =
    init
      .then(createCtx(128, 128))
      .then(mutantDStreamEventLeak)
      .expect(not(invStreamEventBalance))

  run mutantERetireWithoutEventSyncCaughtTest =
    init
      .then(createCtx(64, 64))
      .then(submitGroupedBatch(2))
      .then(mutantERetireWithoutEventSync)
      .expect(not(invEventBeforeRetire))

  run mutantFNonCanonicalReduceOrderCaughtTest =
    init
      .then(createCtx(128, 128))
      .then(submitGroupedBatch(4))
      .then(mutantFNonCanonicalReduceOrder)
      .expect(not(invCanonicalRankOrder))
}
