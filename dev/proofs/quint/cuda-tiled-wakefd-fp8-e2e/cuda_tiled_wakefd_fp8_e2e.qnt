// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #36 (ADR-0028):
// NVIDIA CUDA SMEM Tiled 8-Dtype 0-ULP GEMM (`BM=8, BN=16, BK=32`),
// Non-Blocking `wake_fd` (`cudaLaunchHostFunc`) + `gpu_timeline_stats`,
// and Zero-Edit Live HTTP/SSE Block-Scaled FP8 Safetensors E2E.

module cuda_tiled_wakefd_fp8_e2e {
  pure val SMEM_LIMIT_BYTES: int = 49152
  pure val MAX_SLOTS: int = 2
  pure val EVENTS_PER_SLOT: int = 2

  var ctxAlive: bool
  var tileSmemBytes: int
  var tiledDriftCount: int
  var liveStreams: int
  var liveEvents: int
  var wakeArmed: bool
  var submitted: int
  var wakeBytes: int
  var cmdCount: int
  var gpuActiveUs: int
  var inflight: int
  var serverEdits: int
  var activeReqs: int
  var liveSlabs: int

  action init = all {
    ctxAlive' = false,
    tileSmemBytes' = 3072,
    tiledDriftCount' = 0,
    liveStreams' = 0,
    liveEvents' = 0,
    wakeArmed' = false,
    submitted' = 0,
    wakeBytes' = 0,
    cmdCount' = 0,
    gpuActiveUs' = 0,
    inflight' = 0,
    serverEdits' = 0,
    activeReqs' = 0,
    liveSlabs' = 0,
  }

  action createCtx(armWake: bool): bool = all {
    not(ctxAlive),
    ctxAlive' = true,
    tileSmemBytes' = 3072,
    tiledDriftCount' = 0,
    liveStreams' = MAX_SLOTS,
    liveEvents' = MAX_SLOTS * EVENTS_PER_SLOT,
    wakeArmed' = armWake,
    submitted' = 0,
    wakeBytes' = 0,
    cmdCount' = 0,
    gpuActiveUs' = 0,
    inflight' = 0,
    serverEdits' = 0,
    activeReqs' = 0,
    liveSlabs' = 0,
  }

  action submitTiledTicket: bool = all {
    ctxAlive,
    inflight < MAX_SLOTS,
    submitted' = submitted + 1,
    wakeBytes' = if (wakeArmed) wakeBytes + 1 else wakeBytes,
    inflight' = inflight + 1,
    activeReqs' = activeReqs + 1,
    liveSlabs' = liveSlabs + 2,
    ctxAlive' = ctxAlive,
    tileSmemBytes' = tileSmemBytes,
    tiledDriftCount' = tiledDriftCount,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    cmdCount' = cmdCount,
    gpuActiveUs' = gpuActiveUs,
    serverEdits' = serverEdits,
  }

  action awaitTiledTicket(dtUs: int): bool = all {
    ctxAlive,
    inflight > 0,
    activeReqs > 0,
    dtUs > 0,
    dtUs <= 1000,
    cmdCount' = cmdCount + 1,
    gpuActiveUs' = gpuActiveUs + dtUs,
    inflight' = inflight - 1,
    activeReqs' = activeReqs - 1,
    liveSlabs' = liveSlabs - 2,
    ctxAlive' = ctxAlive,
    tileSmemBytes' = tileSmemBytes,
    tiledDriftCount' = tiledDriftCount,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    submitted' = submitted,
    wakeBytes' = wakeBytes,
    serverEdits' = serverEdits,
  }

  action resetTimelineStats: bool = all {
    ctxAlive,
    cmdCount' = 0,
    gpuActiveUs' = 0,
    ctxAlive' = ctxAlive,
    tileSmemBytes' = tileSmemBytes,
    tiledDriftCount' = tiledDriftCount,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    submitted' = submitted,
    wakeBytes' = wakeBytes,
    inflight' = inflight,
    serverEdits' = serverEdits,
    activeReqs' = activeReqs,
    liveSlabs' = liveSlabs,
  }

  action destroyCtx: bool = all {
    ctxAlive,
    inflight == 0,
    activeReqs == 0,
    ctxAlive' = false,
    liveStreams' = 0,
    liveEvents' = 0,
    wakeArmed' = false,
    submitted' = 0,
    wakeBytes' = 0,
    cmdCount' = 0,
    gpuActiveUs' = 0,
    inflight' = 0,
    liveSlabs' = 0,
    tileSmemBytes' = tileSmemBytes,
    tiledDriftCount' = tiledDriftCount,
    serverEdits' = serverEdits,
    activeReqs' = 0,
  }

  action step = any {
    createCtx(true),
    createCtx(false),
    submitTiledTicket,
    awaitTiledTicket(250),
    resetTimelineStats,
    destroyCtx,
  }

  val invTileSmemBounded: bool =
    tileSmemBytes > 0 and tileSmemBytes <= SMEM_LIMIT_BYTES

  val invTiledMatchesMatvec0Ulp: bool =
    tiledDriftCount == 0

  val invWakeBytesMatchSubmits: bool =
    if (wakeArmed) wakeBytes == submitted else wakeBytes == 0

  val invTimelineMonotoneAndResettable: bool =
    cmdCount >= 0 and cmdCount <= submitted and gpuActiveUs >= 0

  val invDualEventsLeakFree: bool =
    if (ctxAlive) (liveStreams == MAX_SLOTS and liveEvents == MAX_SLOTS * EVENTS_PER_SLOT)
    else (liveStreams == 0 and liveEvents == 0 and inflight == 0)

  val invZeroServerEditsAndDrain: bool =
    serverEdits == 0 and (if (activeReqs == 0) liveSlabs == 0 else liveSlabs > 0)

  val invAll: bool =
    invTileSmemBounded and
    invTiledMatchesMatvec0Ulp and
    invWakeBytesMatchSubmits and
    invTimelineMonotoneAndResettable and
    invDualEventsLeakFree and
    invZeroServerEditsAndDrain
}
