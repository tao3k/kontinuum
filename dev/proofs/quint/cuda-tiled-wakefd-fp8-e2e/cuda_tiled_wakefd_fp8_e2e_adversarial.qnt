// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #36 (ADR-0028):
// 1 positive control + 6 negative-control mutants proving every invariant catches its fault.

module cuda_tiled_wakefd_fp8_e2e_adversarial {
  import cuda_tiled_wakefd_fp8_e2e.* from "./cuda_tiled_wakefd_fp8_e2e"

  // Mutant A: CTA shared memory exceeds 48 KB static hardware cap
  action mutantASmemOverflow: bool = all {
    ctxAlive,
    tileSmemBytes' = 65536,
    ctxAlive' = ctxAlive,
    tiledDriftCount' = tiledDriftCount,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    submitted' = submitted,
    wakeBytes' = wakeBytes,
    cmdCount' = cmdCount,
    gpuActiveUs' = gpuActiveUs,
    inflight' = inflight,
    serverEdits' = serverEdits,
    activeReqs' = activeReqs,
    liveSlabs' = liveSlabs,
  }

  // Mutant B: tiled GEMM reorders K reduction causing >0 ULP drift vs matvec
  action mutantBTiledDrift: bool = all {
    ctxAlive,
    tiledDriftCount' = 1,
    ctxAlive' = ctxAlive,
    tileSmemBytes' = tileSmemBytes,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    submitted' = submitted,
    wakeBytes' = wakeBytes,
    cmdCount' = cmdCount,
    gpuActiveUs' = gpuActiveUs,
    inflight' = inflight,
    serverEdits' = serverEdits,
    activeReqs' = activeReqs,
    liveSlabs' = liveSlabs,
  }

  // Mutant C: submit forgets to enqueue cudaLaunchHostFunc wake callback
  action mutantCMissingWakeByte: bool = all {
    ctxAlive,
    wakeArmed,
    inflight < MAX_SLOTS,
    submitted' = submitted + 1,
    wakeBytes' = wakeBytes, // BUG: missing wake write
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

  // Mutant D: timeline double-counts cmdCount past submitted tickets
  action mutantDTimelineOvercount: bool = all {
    ctxAlive,
    cmdCount' = submitted + 1,
    ctxAlive' = ctxAlive,
    tileSmemBytes' = tileSmemBytes,
    tiledDriftCount' = tiledDriftCount,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    submitted' = submitted,
    wakeBytes' = wakeBytes,
    gpuActiveUs' = gpuActiveUs,
    inflight' = inflight,
    serverEdits' = serverEdits,
    activeReqs' = activeReqs,
    liveSlabs' = liveSlabs,
  }

  // Mutant E: destroyCtx forgets to destroy start_event handles (leaks 2 events)
  action mutantELeakStartEvents: bool = all {
    ctxAlive,
    inflight == 0,
    activeReqs == 0,
    ctxAlive' = false,
    liveStreams' = 0,
    liveEvents' = 2, // BUG: leaked start_event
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

  // Mutant F: FP8 E2E leaks slabs after all requests drain
  action mutantFSlabLeakOnDrain: bool = all {
    ctxAlive,
    activeReqs == 0,
    liveSlabs' = 2, // BUG: leaked slab after drain
    ctxAlive' = ctxAlive,
    tileSmemBytes' = tileSmemBytes,
    tiledDriftCount' = tiledDriftCount,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    wakeArmed' = wakeArmed,
    submitted' = submitted,
    wakeBytes' = wakeBytes,
    cmdCount' = cmdCount,
    gpuActiveUs' = gpuActiveUs,
    inflight' = inflight,
    serverEdits' = serverEdits,
    activeReqs' = activeReqs,
  }

  run positiveControlCudaTiledWakeFdTest =
    init
      .then(createCtx(true))
      .then(submitTiledTicket)
      .then(submitTiledTicket)
      .then(awaitTiledTicket(250))
      .then(awaitTiledTicket(300))
      .then(resetTimelineStats)
      .then(destroyCtx)
      .expect(invAll)

  run mutantASmemOverflowCaughtTest =
    init.then(createCtx(true)).then(mutantASmemOverflow).expect(not(invTileSmemBounded))

  run mutantBTiledDriftCaughtTest =
    init.then(createCtx(true)).then(mutantBTiledDrift).expect(not(invTiledMatchesMatvec0Ulp))

  run mutantCMissingWakeByteCaughtTest =
    init.then(createCtx(true)).then(mutantCMissingWakeByte).expect(not(invWakeBytesMatchSubmits))

  run mutantDTimelineOvercountCaughtTest =
    init.then(createCtx(true)).then(mutantDTimelineOvercount).expect(not(invTimelineMonotoneAndResettable))

  run mutantELeakStartEventsCaughtTest =
    init.then(createCtx(true)).then(mutantELeakStartEvents).expect(not(invDualEventsLeakFree))

  run mutantFSlabLeakOnDrainCaughtTest =
    init.then(createCtx(true)).then(mutantFSlabLeakOnDrain).expect(not(invZeroServerEditsAndDrain))
}
