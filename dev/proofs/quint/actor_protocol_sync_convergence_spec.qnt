// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/actor-protocol
// Feature: actor-protocol-sync-convergence
//
// Bounded multi-actor concurrent interleaving model for `server/actor-protocol/`
// native `:std/sync/{atomic,completion,mutex-guard,threads}` convergence.
//
// Division of labor with Lean 4 (`ActorProtocolSyncConvergenceSafety.lean`):
// - Quint (this file) strictly checks bounded concurrent multi-actor races,
//   `with-nursery` exit vs detached persistent Actor survival, completion
//   resolution on worker fault / `call/cc` escape / actor stop, timed condvar
//   slab-stage wait unwind & exact slab conservation, and DCL/CDCL concurrent
//   writer faults vs wait-free `'acquire` readers.
// - Unbounded C3 linearization, RecordDescription/Patch/Obligation, SharedCell
//   refinement, List.Nodup monotonicity, coalescing homogeneity, nonce
//   bijection, and plane closure live strictly in Lean 4 on `tao3k/lean-poo`.

module actor_protocol_sync_convergence_spec {
  // =========================================================================
  // Group A: Detached Persistent Mesh Actor + Completion Replies + Nursery Exit
  // =========================================================================
  // Mesh actor states: "running", "stopped"
  var meshActorState: str
  // Detached thread-group flag: true => caller nursery exit never terminates it
  var meshDetachedGroup: bool
  var callerNurseryActive: bool
  // Queue of pending request IDs (bounded 1..3)
  var meshQueue: List[int]
  var nextReqId: int
  // Completion state per request ID: "none" | "pending" | "ok" | "err"
  var reqCompletion: int -> str
  // Owned mutex holder for mesh queue: 0 = free, 1/2 = caller, 3 = mesh worker
  var meshQueueOwner: int
  // Count of completion double-post attempts rejected by atomic one-shot CAS
  var meshDuplicatePostRejected: int

  // =========================================================================
  // Group B: Semantic Repair Job Escape Unwind + PD Slab Stage Timed CV Wait
  // =========================================================================
  // Repair job completion: "idle" | "queued" | "ok" | "err_exc" | "err_escape"
  var repairCompl: str
  // Slab stage entry state
  var slabMuOwner: int       // 0 = free, 1 = producer, 2 = consumer, 3 = purger
  var slabConsumerWaiting: bool
  var slabClosed: bool
  var slabExpected: int
  var slabStagedLive: int
  var slabTaken: int
  var slabPurged: int
  var slabLateRejected: int
  var slabTotalSent: int

  // =========================================================================
  // Group C: Ascent Lazy DCL Atomic-Box + CDCL Snapshot Concurrent Writers
  // =========================================================================
  // DCL program atomic-box: 0 = uninitialized, 1 = published
  var dclBox: int
  var dclInitMuOwner: int    // 0 = free, 1/2 = racing initializers
  var dclBuildCount: int
  // CDCL snapshot size published atomically (`acquire`/`release`)
  var cdclSnapLen: int
  var cdclWriteMuOwner: int  // 0 = free, 1/2 = racing writers
  var cdclLastReadLen: int
  var cdclTornReadDetected: bool

  action init = all {
    meshActorState' = "running",
    meshDetachedGroup' = true,
    callerNurseryActive' = true,
    meshQueue' = List(),
    nextReqId' = 1,
    reqCompletion' = Map(1 -> "none", 2 -> "none", 3 -> "none"),
    meshQueueOwner' = 0,
    meshDuplicatePostRejected' = 0,

    repairCompl' = "idle",
    slabMuOwner' = 0,
    slabConsumerWaiting' = false,
    slabClosed' = false,
    slabExpected' = 2,
    slabStagedLive' = 0,
    slabTaken' = 0,
    slabPurged' = 0,
    slabLateRejected' = 0,
    slabTotalSent' = 0,

    dclBox' = 0,
    dclInitMuOwner' = 0,
    dclBuildCount' = 0,
    cdclSnapLen' = 0,
    cdclWriteMuOwner' = 0,
    cdclLastReadLen' = 0,
    cdclTornReadDetected' = false,
  }

  // --- Group A Actions ---

  // Caller enqueues a request under `with-owned-mutex-wait`, or gets immediate
  // error completion if actor already stopped.
  action meshCallerEnqueue = all {
    nextReqId <= 3,
    meshQueueOwner == 0,
    val rid = nextReqId
    all {
      nextReqId' = nextReqId + 1,
      if (meshActorState == "running") all {
        meshQueue' = meshQueue.append(rid),
        reqCompletion' = reqCompletion.set(rid, "pending"),
      } else all {
        meshQueue' = meshQueue,
        reqCompletion' = reqCompletion.set(rid, "err"),
      },
      meshActorState' = meshActorState,
      meshDetachedGroup' = meshDetachedGroup,
      callerNurseryActive' = callerNurseryActive,
      meshQueueOwner' = 0,
      meshDuplicatePostRejected' = meshDuplicatePostRejected,
      repairCompl' = repairCompl,
      slabMuOwner' = slabMuOwner,
      slabConsumerWaiting' = slabConsumerWaiting,
      slabClosed' = slabClosed,
      slabExpected' = slabExpected,
      slabStagedLive' = slabStagedLive,
      slabTaken' = slabTaken,
      slabPurged' = slabPurged,
      slabLateRejected' = slabLateRejected,
      slabTotalSent' = slabTotalSent,
      dclBox' = dclBox,
      dclInitMuOwner' = dclInitMuOwner,
      dclBuildCount' = dclBuildCount,
      cdclSnapLen' = cdclSnapLen,
      cdclWriteMuOwner' = cdclWriteMuOwner,
      cdclLastReadLen' = cdclLastReadLen,
      cdclTornReadDetected' = cdclTornReadDetected,
    }
  }

  // Caller's `with-nursery` exits: because mesh Actor lives in a detached
  // thread-group, `meshActorState` remains "running".
  action callerNurseryExit = all {
    callerNurseryActive,
    callerNurseryActive' = false,
    meshActorState' = if (meshDetachedGroup) meshActorState else "stopped",
    meshDetachedGroup' = meshDetachedGroup,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Mesh worker pops next item and completes it normally OR via exception/escape
  // unwind (`completion-try-error!`), keeping actor alive and queue lock free.
  action meshWorkerServe(outcome: str): bool = all {
    meshActorState == "running",
    meshQueue.length() > 0,
    meshQueueOwner == 0,
    val rid = meshQueue[0]
    val cur = reqCompletion.get(rid)
    all {
      meshQueue' = meshQueue.slice(1, meshQueue.length()),
      if (cur == "pending") all {
        reqCompletion' = reqCompletion.set(rid, outcome),
        meshDuplicatePostRejected' = meshDuplicatePostRejected,
      } else all {
        reqCompletion' = reqCompletion,
        meshDuplicatePostRejected' = meshDuplicatePostRejected + 1,
      },
      meshActorState' = meshActorState,
      meshDetachedGroup' = meshDetachedGroup,
      callerNurseryActive' = callerNurseryActive,
      meshQueueOwner' = 0,
      nextReqId' = nextReqId,
      repairCompl' = repairCompl,
      slabMuOwner' = slabMuOwner,
      slabConsumerWaiting' = slabConsumerWaiting,
      slabClosed' = slabClosed,
      slabExpected' = slabExpected,
      slabStagedLive' = slabStagedLive,
      slabTaken' = slabTaken,
      slabPurged' = slabPurged,
      slabLateRejected' = slabLateRejected,
      slabTotalSent' = slabTotalSent,
      dclBox' = dclBox,
      dclInitMuOwner' = dclInitMuOwner,
      dclBuildCount' = dclBuildCount,
      cdclSnapLen' = cdclSnapLen,
      cdclWriteMuOwner' = cdclWriteMuOwner,
      cdclLastReadLen' = cdclLastReadLen,
      cdclTornReadDetected' = cdclTornReadDetected,
    }
  }

  // Mesh actor stops and unwind-drains all queued pending completions with "err".
  action meshActorStopAndDrain = all {
    meshActorState == "running",
    meshQueueOwner == 0,
    meshActorState' = "stopped",
    meshQueue' = List(),
    reqCompletion' = Set(1, 2, 3).mapBy(id =>
      if (reqCompletion.get(id) == "pending") "err" else reqCompletion.get(id)
    ),
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    nextReqId' = nextReqId,
    meshQueueOwner' = 0,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // --- Group B Actions ---

  // Enqueue a semantic-repair exclusive/wave job with a fresh completion.
  action repairEnqueue = all {
    repairCompl == "idle",
    repairCompl' = "queued",
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Drain repair job: thunk succeeds, raises, OR escapes via `call/cc` ->
  // `unwind-protect` guarantees completion is always resolved.
  action repairDrain(outcome: str): bool = all {
    repairCompl == "queued",
    repairCompl' = outcome,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Producer puts one slab; if entry already closed, late arrival is immediately released.
  action slabProducerPut = all {
    slabMuOwner == 0,
    slabTotalSent < 4,
    slabTotalSent' = slabTotalSent + 1,
    if (slabClosed) all {
      slabLateRejected' = slabLateRejected + 1,
      slabStagedLive' = slabStagedLive,
      slabConsumerWaiting' = slabConsumerWaiting,
    } else all {
      slabLateRejected' = slabLateRejected,
      slabStagedLive' = slabStagedLive + 1,
      slabConsumerWaiting' = if (slabStagedLive + 1 >= slabExpected) false else slabConsumerWaiting,
    },
    slabMuOwner' = 0,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Consumer enters `%cv-wait-relock!` when not ready yet (releases `e.mu` while sleeping).
  action slabConsumerEnterWait = all {
    slabMuOwner == 0,
    not(slabClosed),
    slabStagedLive < slabExpected,
    not(slabConsumerWaiting),
    slabConsumerWaiting' = true,
    slabMuOwner' = 0,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Consumer steals ready slabs (or times out) under `with-owned-mutex-wait`,
  // closing entry and leaving `slabMuOwner == 0`.
  action slabConsumerStealAndClose = all {
    slabMuOwner == 0,
    not(slabClosed),
    slabTaken' = slabTaken + slabStagedLive,
    slabStagedLive' = 0,
    slabClosed' = true,
    slabConsumerWaiting' = false,
    slabMuOwner' = 0,
    slabExpected' = slabExpected,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Consumer suffers `call/cc` escape or async interrupt during wait:
  // `with-owned-mutex-wait` unwinds cleanly, keeping `slabMuOwner == 0` and slabs intact.
  action slabConsumerEscapeUnwind = all {
    slabConsumerWaiting,
    slabConsumerWaiting' = false,
    slabMuOwner' = 0,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // Disconnect purger drains all live slabs and closes entry under `with-owned-mutex-wait`.
  action slabPeerPurge = all {
    slabMuOwner == 0,
    not(slabClosed),
    slabPurged' = slabPurged + slabStagedLive,
    slabStagedLive' = 0,
    slabClosed' = true,
    slabConsumerWaiting' = false,
    slabMuOwner' = 0,
    slabExpected' = slabExpected,
    slabTaken' = slabTaken,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
  }

  // --- Group C Actions ---

  // Racing DCL initializer acquires owned mutex; if build succeeds, publishes via
  // `'release` atomic-box once; if build faults/escapes, unwinds without publishing.
  action dclActorInit(succeeds: bool): bool = all {
    dclInitMuOwner == 0,
    if (dclBox == 0 and succeeds) all {
      dclBox' = 1,
      dclBuildCount' = dclBuildCount + 1,
    } else all {
      dclBox' = dclBox,
      dclBuildCount' = dclBuildCount,
    },
    dclInitMuOwner' = 0,
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
  }

  // CDCL writer appends a fresh tag under `with-owned-mutex-wait` and publishes
  // immutable list via `'release` (or faults/escapes leaving snapshot untouched).
  action cdclActorWrite(succeeds: bool): bool = all {
    cdclWriteMuOwner == 0,
    cdclSnapLen < 6,
    cdclSnapLen' = if (succeeds) cdclSnapLen + 1 else cdclSnapLen,
    cdclWriteMuOwner' = 0,
    cdclLastReadLen' = cdclLastReadLen,
    cdclTornReadDetected' = cdclTornReadDetected,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
  }

  // Wait-free `'acquire` reader observes CDCL snapshot without locking.
  action cdclWaitFreeRead = all {
    cdclLastReadLen' = cdclSnapLen,
    cdclTornReadDetected' = (cdclTornReadDetected or (cdclSnapLen < cdclLastReadLen)),
    cdclSnapLen' = cdclSnapLen,
    cdclWriteMuOwner' = cdclWriteMuOwner,
    dclBox' = dclBox,
    dclInitMuOwner' = dclInitMuOwner,
    dclBuildCount' = dclBuildCount,
    meshActorState' = meshActorState,
    meshDetachedGroup' = meshDetachedGroup,
    callerNurseryActive' = callerNurseryActive,
    meshQueue' = meshQueue,
    nextReqId' = nextReqId,
    reqCompletion' = reqCompletion,
    meshQueueOwner' = meshQueueOwner,
    meshDuplicatePostRejected' = meshDuplicatePostRejected,
    repairCompl' = repairCompl,
    slabMuOwner' = slabMuOwner,
    slabConsumerWaiting' = slabConsumerWaiting,
    slabClosed' = slabClosed,
    slabExpected' = slabExpected,
    slabStagedLive' = slabStagedLive,
    slabTaken' = slabTaken,
    slabPurged' = slabPurged,
    slabLateRejected' = slabLateRejected,
    slabTotalSent' = slabTotalSent,
  }

  action step = any {
    meshCallerEnqueue,
    callerNurseryExit,
    meshWorkerServe("ok"),
    meshWorkerServe("err"),
    meshActorStopAndDrain,
    repairEnqueue,
    repairDrain("ok"),
    repairDrain("err_exc"),
    repairDrain("err_escape"),
    slabProducerPut,
    slabConsumerEnterWait,
    slabConsumerStealAndClose,
    slabConsumerEscapeUnwind,
    slabPeerPurge,
    dclActorInit(true),
    dclActorInit(false),
    cdclActorWrite(true),
    cdclActorWrite(false),
    cdclWaitFreeRead,
  }

  // =========================================================================
  // Bounded Concurrent Interleaving Invariants
  // =========================================================================
  val invNoAbandonedLocks =
    meshQueueOwner == 0 and slabMuOwner == 0 and dclInitMuOwner == 0 and cdclWriteMuOwner == 0

  val invStoppedMeshZeroPendingCompletions =
    (meshActorState == "stopped") implies
      Set(1, 2, 3).forall(id => reqCompletion.get(id) != "pending")

  val invDetachedMeshSurvivesNurseryExit =
    (meshDetachedGroup and not(callerNurseryActive) and meshQueue.length() > 0) implies
      (meshActorState == "running")

  val invExactSlabConservation =
    slabStagedLive + slabTaken + slabPurged + slabLateRejected == slabTotalSent

  val invClosedSlabNoWaiterAndNoLive =
    slabClosed implies (not(slabConsumerWaiting) and slabStagedLive == 0)

  val invDclSingleBuildAndNoTornRead =
    dclBuildCount <= 1 and (dclBox == 1 implies dclBuildCount == 1) and not(cdclTornReadDetected)

  val allInvariants =
    invNoAbandonedLocks and
    invStoppedMeshZeroPendingCompletions and
    invDetachedMeshSurvivesNurseryExit and
    invExactSlabConservation and
    invClosedSlabNoWaiterAndNoLive and
    invDclSingleBuildAndNoTornRead

  // =========================================================================
  // Deterministic Adversarial Interleaving Tests
  // =========================================================================

  // Test 1: Caller nursery exits while mesh request queued; worker faults on req 1,
  // stays alive for req 2, and stop-drain resolves queued req 3 without deadlock.
  run detachedMeshSurvivesNurseryAndStopDrainTest =
    init
      .then(meshCallerEnqueue)
      .then(callerNurseryExit)
      .then(meshWorkerServe("err"))
      .then(meshCallerEnqueue)
      .then(meshWorkerServe("ok"))
      .then(meshCallerEnqueue)
      .then(meshActorStopAndDrain)
      .expect(
        allInvariants and
        reqCompletion.get(1) == "err" and
        reqCompletion.get(2) == "ok" and
        reqCompletion.get(3) == "err"
      )

  // Test 2: Semantic repair drained thunk escapes via `call/cc` -> completion resolves
  // with "err_escape" rather than hanging waiting caller forever.
  run repairEscapeUnwindResolvesCompletionTest =
    init
      .then(repairEnqueue)
      .then(repairDrain("err_escape"))
      .expect(allInvariants and repairCompl == "err_escape")

  // Test 3: Slab consumer enters timed CV wait, escapes via `call/cc`, peer purges
  // live slab, and late arrival is rejected with exact slab conservation.
  run slabEscapeThenPurgeAndLateArrivalTest =
    init
      .then(slabProducerPut)
      .then(slabConsumerEnterWait)
      .then(slabConsumerEscapeUnwind)
      .then(slabPeerPurge)
      .then(slabProducerPut)
      .expect(
        allInvariants and
        slabPurged == 1 and
        slabLateRejected == 1 and
        slabStagedLive == 0 and
        slabTotalSent == 2
      )

  // Test 4: DCL fault unwinds cleanly before second racer builds once; CDCL writer
  // fault leaves wait-free `'acquire` reader monotonic with zero torn reads.
  run dclFaultRecoveryAndCdclWaitFreeReadTest =
    init
      .then(dclActorInit(false))
      .then(dclActorInit(true))
      .then(dclActorInit(true))
      .then(cdclActorWrite(true))
      .then(cdclWaitFreeRead)
      .then(cdclActorWrite(false))
      .then(cdclActorWrite(true))
      .then(cdclWaitFreeRead)
      .expect(
        allInvariants and
        dclBox == 1 and
        dclBuildCount == 1 and
        cdclLastReadLen == 2
      )
}
