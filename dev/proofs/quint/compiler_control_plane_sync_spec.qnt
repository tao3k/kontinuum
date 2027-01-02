// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: compiler/server-control-planes
// Feature:   compiler-control-plane-sync-convergence
//
// Bounded multi-actor concurrent interleaving model for Kontinuum's five-tree
// zero-raw-mutex convergence (`compiler/`, `server/scheduler-plane/features/continuation-session/`,
// `server/http-plane/features/delimited-gateway/`, `server/actor-protocol/features/epistemic-control/`, `server/scheduler-plane/`).
//
// Strictly complementary to `dev/proofs/lean/CompilerControlPlaneSyncSafety.lean`:
//   - Group A: Live-evolution `admit-candidate-envelope!` with exception/escape
//     unwind under `with-owned-mutex-wait`, handle-before-epoch release ordering,
//     and concurrent wait-free `'acquire` reader snapshots.
//   - Group B: Continuation-plane & delimited-control racing lazy DCL Actors
//     where an initializer escapes via delimited continuation mid-compile
//     (proving lock unwind prevents permanent deadlock and preserves single build).
//   - Group C: Concurrent symbolic fast-weight CAS-OR cone invalidators
//     (fine-grained read -> CAS -> retry interleaving), serialized mode-selector
//     hash-table mutations, and condvar/completion release-barrier wakeups.

module compiler_control_plane_sync_spec {

  pure val TOTAL_CELLS: int = 16
  pure val PEER_B_RESERVE: int = 4

  // --- Group A: Live-Evolution Epoch Publication + Escape Unwind + Reader ---
  var evoLockHolder: int           // -1 = free, 0..1 = admission Actor, 2 = recreator
  var evoHealthy: bool
  var evoEpochCounter: int         // atomic epoch counter
  var evoPublishedHandleEp: int    // atomic-box published EpochHandle epoch
  var evoFreeCells: int
  var evoActorPhase: int -> str    // "idle" | "solving" | "handle_published"
  var evoReaderStaleObserved: bool
  var evoLockLeakDetected: bool

  // --- Group B: Continuation-Plane Delimited Escape & Racing Lazy DCL ---
  var dclLockHolder: int           // -1 = free, 0..1 = racing Actor
  var dclPublished: bool           // atomic-box (acquire/release) published program
  var dclBuildCount: int
  var dclActorPhase: int -> str    // "idle" | "compiling" | "escaped" | "done"
  var dclTornReadDetected: bool

  // --- Group C: Symbolic Fast-Weight CAS-OR Invalidation + Mode Table + Condvar ---
  var fwInvMask: int               // bit 0 (1) and bit 1 (2) atomic-fxbox mask
  var fwObserved: int -> int       // per-invalidator (0..1) loaded snapshot before CAS
  var fwPhase: int -> str          // "idle" | "loaded" | "committed"
  var fwDesiredBit: int -> int     // 0 -> 1, 1 -> 2

  var modeLockHolder: int          // -1 = free, 0..1 = Actor
  var modeActiveWriters: int
  var modeTableRaceDetected: bool

  var releaseWaiters: int
  var releaseCompleted: int
  var releaseSweepFlag: bool
  var releaseLockHolder: int       // -1 = free, 0 = caller, 1 = server loop

  action init: bool = all {
    evoLockHolder' = -1,
    evoHealthy' = true,
    evoEpochCounter' = 1,
    evoPublishedHandleEp' = 1,
    evoFreeCells' = TOTAL_CELLS,
    evoActorPhase' = Map(0 -> "idle", 1 -> "idle"),
    evoReaderStaleObserved' = false,
    evoLockLeakDetected' = false,

    dclLockHolder' = -1,
    dclPublished' = false,
    dclBuildCount' = 0,
    dclActorPhase' = Map(0 -> "idle", 1 -> "idle"),
    dclTornReadDetected' = false,

    fwInvMask' = 0,
    fwObserved' = Map(0 -> 0, 1 -> 0),
    fwPhase' = Map(0 -> "idle", 1 -> "idle"),
    fwDesiredBit' = Map(0 -> 1, 1 -> 2),

    modeLockHolder' = -1,
    modeActiveWriters' = 0,
    modeTableRaceDetected' = false,

    releaseWaiters' = 0,
    releaseCompleted' = 0,
    releaseSweepFlag' = false,
    releaseLockHolder' = -1,
  }

  // ==================== Group A Actions ====================

  action evoAcquireSolve(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    evoLockHolder == -1,
    evoActorPhase.get(actorId) == "idle",
    evoLockHolder' = actorId,
    evoActorPhase' = evoActorPhase.set(actorId, "solving"),
    evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter,
    evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells,
    evoReaderStaleObserved' = evoReaderStaleObserved,
    evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Exception or call/cc escape inside dusa-solve-evolution-routes:
  // with-owned-mutex-wait deterministically releases evoLockHolder!
  action evoSolveEscapeUnwind(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    evoLockHolder == actorId,
    evoActorPhase.get(actorId) == "solving",
    evoLockHolder' = -1,
    evoActorPhase' = evoActorPhase.set(actorId, "idle"),
    evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter,
    evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells,
    evoReaderStaleObserved' = evoReaderStaleObserved,
    evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Step 1 of publication: release-store immutable EpochHandle BEFORE advancing counter
  action evoPublishHandleRelease(actorId: int, extraWs: int): bool = all {
    actorId == 0 or actorId == 1,
    extraWs == 2,
    evoLockHolder == actorId,
    evoActorPhase.get(actorId) == "solving",
    evoHealthy,
    evoFreeCells - extraWs >= PEER_B_RESERVE,
    evoPublishedHandleEp' = evoEpochCounter + 1,
    evoFreeCells' = evoFreeCells - extraWs,
    evoActorPhase' = evoActorPhase.set(actorId, "handle_published"),
    evoLockHolder' = evoLockHolder,
    evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter,
    evoReaderStaleObserved' = evoReaderStaleObserved,
    evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Step 2 of publication: advance atomic epoch counter and release owned mutex
  action evoAdvanceCounterAndUnlock(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    evoLockHolder == actorId,
    evoActorPhase.get(actorId) == "handle_published",
    evoEpochCounter' = evoPublishedHandleEp,
    evoLockHolder' = -1,
    evoActorPhase' = evoActorPhase.set(actorId, "idle"),
    evoHealthy' = evoHealthy,
    evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells,
    evoReaderStaleObserved' = evoReaderStaleObserved,
    evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Wait-free reader executes concurrently at ANY interleaving point
  action evoWaitFreeReaderProbe: bool = all {
    // Because handle is release-stored before counter advances, a wait-free
    // acquire reader NEVER observes counter > publishedHandleEp.
    evoReaderStaleObserved' = (evoReaderStaleObserved or (evoEpochCounter > evoPublishedHandleEp)),
    evoLockHolder' = evoLockHolder,
    evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter,
    evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells,
    evoActorPhase' = evoActorPhase,
    evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // ==================== Group B Actions ====================

  action dclAcquireCompile(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    dclLockHolder == -1,
    not(dclPublished),
    dclActorPhase.get(actorId) == "idle",
    dclLockHolder' = actorId,
    dclActorPhase' = dclActorPhase.set(actorId, "compiling"),
    dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount,
    dclTornReadDetected' = dclTornReadDetected,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Delimited shift / call/cc escape mid-compile:
  // with-owned-mutex-wait unwinds lock cleanly (unlike old with-catch!)
  action dclContinuationEscapeUnwind(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    dclLockHolder == actorId,
    dclActorPhase.get(actorId) == "compiling",
    dclLockHolder' = -1,
    dclActorPhase' = dclActorPhase.set(actorId, "escaped"),
    dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount,
    dclTornReadDetected' = dclTornReadDetected,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  action dclPublishAndUnlock(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    dclLockHolder == actorId,
    dclActorPhase.get(actorId) == "compiling",
    dclBuildCount' = if (dclPublished) dclBuildCount else dclBuildCount + 1,
    dclPublished' = true,
    dclLockHolder' = -1,
    dclActorPhase' = dclActorPhase.set(actorId, "done"),
    dclTornReadDetected' = dclTornReadDetected,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  action dclWaitFreeAcquireRead: bool = all {
    dclPublished,
    dclTornReadDetected' = (dclTornReadDetected or (dclBuildCount != 1)),
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // ==================== Group C Actions ====================

  // Pure bitwise-OR helper over 2-bit domain {0, 1, 2, 3}
  pure def bitOrTwo(a: int, b: int): int =
    if (a == 3 or b == 3) 3
    else if (a == 0) b
    else if (b == 0) a
    else if (a == b) a
    else 3

  // Step 1 of CAS-OR loop: load current atomic-fxbox mask
  action fwLoadMask(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    fwPhase.get(actorId) == "idle",
    fwObserved' = fwObserved.set(actorId, fwInvMask),
    fwPhase' = fwPhase.set(actorId, "loaded"),
    fwInvMask' = fwInvMask,
    fwDesiredBit' = fwDesiredBit,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Step 2 of CAS-OR loop: CAS succeeds iff fwInvMask == observed; else retries!
  action fwCasCommitOrRetry(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    fwPhase.get(actorId) == "loaded",
    val obs = fwObserved.get(actorId)
    val bit = fwDesiredBit.get(actorId)
    val nextMask = bitOrTwo(obs, bit)
    if (fwInvMask == obs) all {
      fwInvMask' = nextMask,
      fwPhase' = fwPhase.set(actorId, "committed"),
      fwObserved' = fwObserved,
    } else all {
      // CAS contention detected -> reload current mask and retry (ZERO lost bits!)
      fwInvMask' = fwInvMask,
      fwObserved' = fwObserved.set(actorId, fwInvMask),
      fwPhase' = fwPhase,
    },
    fwDesiredBit' = fwDesiredBit,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Serialized mode-selector table access under with-owned-mutex-wait
  action modeTableEnter(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    modeLockHolder == -1,
    modeLockHolder' = actorId,
    modeActiveWriters' = modeActiveWriters + 1,
    modeTableRaceDetected' = (modeTableRaceDetected or (modeActiveWriters >= 1)),
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  action modeTableLeave(actorId: int): bool = all {
    actorId == 0 or actorId == 1,
    modeLockHolder == actorId,
    modeLockHolder' = -1,
    modeActiveWriters' = modeActiveWriters - 1,
    modeTableRaceDetected' = modeTableRaceDetected,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    releaseWaiters' = releaseWaiters, releaseCompleted' = releaseCompleted,
    releaseSweepFlag' = releaseSweepFlag, releaseLockHolder' = releaseLockHolder,
  }

  // Enqueue session release waiter + %cv-broadcast! under with-owned-mutex-wait
  action releaseEnqueueAndBroadcast: bool = all {
    releaseLockHolder == -1,
    releaseWaiters < 4,
    releaseWaiters' = releaseWaiters + 1,
    releaseSweepFlag' = true,
    releaseLockHolder' = -1,
    releaseCompleted' = releaseCompleted,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
  }

  // Server loop drains pending release waiters and posts their :std/sync/completion
  action releaseDrainCompletions: bool = all {
    releaseLockHolder == -1,
    releaseSweepFlag,
    releaseWaiters > 0,
    releaseCompleted' = releaseCompleted + releaseWaiters,
    releaseWaiters' = 0,
    releaseSweepFlag' = false,
    releaseLockHolder' = -1,
    evoLockHolder' = evoLockHolder, evoHealthy' = evoHealthy,
    evoEpochCounter' = evoEpochCounter, evoPublishedHandleEp' = evoPublishedHandleEp,
    evoFreeCells' = evoFreeCells, evoActorPhase' = evoActorPhase,
    evoReaderStaleObserved' = evoReaderStaleObserved, evoLockLeakDetected' = evoLockLeakDetected,
    dclLockHolder' = dclLockHolder, dclPublished' = dclPublished,
    dclBuildCount' = dclBuildCount, dclActorPhase' = dclActorPhase,
    dclTornReadDetected' = dclTornReadDetected,
    fwInvMask' = fwInvMask, fwObserved' = fwObserved, fwPhase' = fwPhase, fwDesiredBit' = fwDesiredBit,
    modeLockHolder' = modeLockHolder, modeActiveWriters' = modeActiveWriters,
    modeTableRaceDetected' = modeTableRaceDetected,
  }

  action step: bool = any {
    nondet a = oneOf(Set(0, 1))
    any {
      evoAcquireSolve(a),
      evoSolveEscapeUnwind(a),
      evoPublishHandleRelease(a, 2),
      evoAdvanceCounterAndUnlock(a),
      dclAcquireCompile(a),
      dclContinuationEscapeUnwind(a),
      dclPublishAndUnlock(a),
      fwLoadMask(a),
      fwCasCommitOrRetry(a),
      modeTableEnter(a),
      modeTableLeave(a),
    },
    evoWaitFreeReaderProbe,
    dclWaitFreeAcquireRead,
    releaseEnqueueAndBroadcast,
    releaseDrainCompletions,
  }

  // ==================== Invariants ====================

  val invEvoNoStaleReader: bool =
    not(evoReaderStaleObserved) and (evoEpochCounter <= evoPublishedHandleEp)

  val invEvoReservePreserved: bool =
    evoFreeCells >= PEER_B_RESERVE

  val invDclSingleBuildNoTornRead: bool =
    (dclBuildCount <= 1) and not(dclTornReadDetected) and
    (dclPublished implies dclBuildCount == 1)

  val invFwCasOrZeroLostBits: bool =
    ((fwPhase.get(0) == "committed") implies (fwInvMask == 1 or fwInvMask == 3)) and
    ((fwPhase.get(1) == "committed") implies (fwInvMask == 2 or fwInvMask == 3)) and
    ((fwPhase.get(0) == "committed" and fwPhase.get(1) == "committed") implies (fwInvMask == 3))

  val invModeTableMutualExclusion: bool =
    not(modeTableRaceDetected) and (modeActiveWriters <= 1) and (modeActiveWriters >= 0)

  val invReleaseCompletionConsistent: bool =
    (releaseWaiters >= 0) and (releaseCompleted >= 0) and (releaseLockHolder == -1)

  val safetyInvariant: bool =
    invEvoNoStaleReader and
    invEvoReservePreserved and
    invDclSingleBuildNoTornRead and
    invFwCasOrZeroLostBits and
    invModeTableMutualExclusion and
    invReleaseCompletionConsistent

  // ==================== Deterministic Adversarial Tests ====================

  // Test 1: Live-evolution solver exception unwinds lock, peer Actor publishes
  // handle-before-counter, and concurrent wait-free reader sees zero stale handle.
  run evoEscapeUnwindAndReaderSafetyTest =
    init
      .then(evoAcquireSolve(0))
      .then(evoSolveEscapeUnwind(0))
      .expect(evoLockHolder == -1)
      .then(evoAcquireSolve(1))
      .then(evoPublishHandleRelease(1, 2))
      .then(evoWaitFreeReaderProbe)
      .expect(not(evoReaderStaleObserved) and evoPublishedHandleEp == 2 and evoEpochCounter == 1)
      .then(evoAdvanceCounterAndUnlock(1))
      .then(evoWaitFreeReaderProbe)
      .expect(evoLockHolder == -1 and evoEpochCounter == 2 and evoPublishedHandleEp == 2 and safetyInvariant)

  // Test 2: Continuation-plane Actor 0 escapes via delimited shift mid-compile;
  // with-owned-mutex-wait unlocks cleanly so Actor 1 finishes exact-once DCL build.
  run dclContinuationEscapeRecoversTest =
    init
      .then(dclAcquireCompile(0))
      .then(dclContinuationEscapeUnwind(0))
      .expect(dclLockHolder == -1 and not(dclPublished) and dclBuildCount == 0)
      .then(dclAcquireCompile(1))
      .then(dclPublishAndUnlock(1))
      .then(dclWaitFreeAcquireRead)
      .expect(dclPublished and dclBuildCount == 1 and not(dclTornReadDetected) and safetyInvariant)

  // Test 3: Two concurrent symbolic fast-weight cone invalidators BOTH load mask=0;
  // Actor 0 commits mask=1, Actor 1's stale CAS retries and commits mask=3 (zero lost bits!).
  run fwCasOrContentionZeroLostBitsTest =
    init
      .then(fwLoadMask(0))
      .then(fwLoadMask(1))
      .then(fwCasCommitOrRetry(0))
      .expect(fwInvMask == 1 and fwPhase.get(0) == "committed")
      .then(fwCasCommitOrRetry(1))
      .expect(fwPhase.get(1) == "loaded" and fwObserved.get(1) == 1)
      .then(fwCasCommitOrRetry(1))
      .expect(fwInvMask == 3 and fwPhase.get(1) == "committed" and safetyInvariant)

  // Test 4: Mode-selector table serialization + release-sessions completion barrier drain.
  run modeTableAndReleaseCompletionTest =
    init
      .then(modeTableEnter(0))
      .expect(modeActiveWriters == 1 and not(modeTableRaceDetected))
      .then(modeTableLeave(0))
      .then(modeTableEnter(1))
      .then(modeTableLeave(1))
      .then(releaseEnqueueAndBroadcast)
      .then(releaseEnqueueAndBroadcast)
      .expect(releaseWaiters == 2 and releaseSweepFlag)
      .then(releaseDrainCompletions)
      .expect(releaseWaiters == 0 and releaseCompleted == 2 and not(releaseSweepFlag) and safetyInvariant)
}
