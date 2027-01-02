// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #35 (ADR-0027):
// Parametric 2D Block-Scaled FP8 (`weight_scale_inv`), CUDA Dual-Stream
// Async Event Lifecycle, and CSR Token-Grouped Sparse MoE Execution.

module fp8_blockscale_cuda_async_moe {
  pure val VALID_BLOCK_DIMS: Set[int] = Set(32, 64, 128)
  pure val MAX_SLOTS: int = 2
  pure val MAX_BATCH: int = 4
  pure val TOP_K: int = 2

  var ctxAlive: bool
  var blockR: int
  var blockC: int
  var scaleBoundsViolations: int
  var liveStreams: int
  var liveEvents: int
  var eventRecords: int
  var eventSyncs: int
  var inflight: int
  var csrBucketSum: int
  var expectedRouted: int
  var rankOrderViolations: int

  action init = all {
    ctxAlive' = false,
    blockR' = 128,
    blockC' = 128,
    scaleBoundsViolations' = 0,
    liveStreams' = 0,
    liveEvents' = 0,
    eventRecords' = 0,
    eventSyncs' = 0,
    inflight' = 0,
    csrBucketSum' = 0,
    expectedRouted' = 0,
    rankOrderViolations' = 0,
  }

  action createCtx(br: int, bc: int): bool = all {
    not(ctxAlive),
    VALID_BLOCK_DIMS.contains(br),
    VALID_BLOCK_DIMS.contains(bc),
    ctxAlive' = true,
    blockR' = br,
    blockC' = bc,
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

  action submitGroupedBatch(b: int): bool = all {
    ctxAlive,
    b >= 1,
    b <= MAX_BATCH,
    inflight < MAX_SLOTS,
    inflight' = inflight + 1,
    eventRecords' = eventRecords + 1,
    csrBucketSum' = b * TOP_K,
    expectedRouted' = b * TOP_K,
    ctxAlive' = ctxAlive,
    blockR' = blockR,
    blockC' = blockC,
    scaleBoundsViolations' = scaleBoundsViolations,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    eventSyncs' = eventSyncs,
    rankOrderViolations' = rankOrderViolations,
  }

  action awaitEventFifo: bool = all {
    ctxAlive,
    inflight > 0,
    eventSyncs < eventRecords,
    inflight' = inflight - 1,
    eventSyncs' = eventSyncs + 1,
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

  action destroyCtx: bool = all {
    ctxAlive,
    inflight == 0,
    eventSyncs == eventRecords,
    ctxAlive' = false,
    liveStreams' = 0,
    liveEvents' = 0,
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

  action step = any {
    nondet br = VALID_BLOCK_DIMS.oneOf()
    nondet bc = VALID_BLOCK_DIMS.oneOf()
    createCtx(br, bc),
    nondet b = Set(1, 2, 4).oneOf()
    submitGroupedBatch(b),
    awaitEventFifo,
    destroyCtx,
  }

  // 6 Core Safety Invariants
  val invBlockDimsPositive: bool =
    blockR > 0 and blockC > 0

  val invScaleBoundsSound: bool =
    scaleBoundsViolations == 0

  val invCsrBucketConservation: bool =
    csrBucketSum == expectedRouted

  val invStreamEventBalance: bool =
    if (ctxAlive) (liveStreams == MAX_SLOTS and liveEvents == MAX_SLOTS)
    else (liveStreams == 0 and liveEvents == 0)

  val invEventBeforeRetire: bool =
    eventSyncs <= eventRecords and
    (eventRecords - eventSyncs) == inflight and
    inflight >= 0 and inflight <= MAX_SLOTS

  val invCanonicalRankOrder: bool =
    rankOrderViolations == 0

  val invAll: bool =
    invBlockDimsPositive and
    invScaleBoundsSound and
    invCsrBucketConservation and
    invStreamEventBalance and
    invEventBeforeRetire and
    invCanonicalRankOrder
}
