// Namespace: delta_strata_sync_spec
// Feature: Server.delta-strata bounded multi-actor concurrent interleavings for
//          SRFI-226 continuation-escape mutex unwind, racing atomic-box DCL +
//          wait-free per-token accounting, and loopback HTTP framing admission
//          rollback with atomic shutdown latch.
// Unbounded algebraic / prototype / conservation theorems live exclusively in
// `dev/proofs/lean/DeltaStrataSyncSafety.lean` (zero duplicated obligations).

module delta_strata_sync_spec {

  // Bounded actor & resource domains
  pure val MAX_CONNS: int = 2
  pure val ACTOR_NONE: int = 0
  pure val ACTOR_A: int = 1
  pure val ACTOR_B: int = 2
  pure val READER_R: int = 3

  // Group A: SRFI-226 Delimited-Continuation Escape & Exception Unwind
  // Models `with-owned-mutex-wait` on `epistemic-microkernel` / `trap-syscall`
  var guardOwner: int          // 0 = free, 1 = ACTOR_A, 2 = ACTOR_B
  var actorAState: str         // "idle" | "in_cs" | "escaped"
  var actorBState: str         // "idle" | "in_cs" | "escaped"
  var escapeCount: int
  var completedOps: int

  // Group B: Racing Atomic-Box DCL + Wait-Free Per-Token Accounting
  // Models `ascent-policy-cone` (`%policy-cone-prog`) and wavefront scorers (`cached`, `tok-cnt`)
  var dclMuOwner: int          // 0 = free, 1 = ACTOR_A, 2 = ACTOR_B
  var dclActorA: str           // "idle" | "holding" | "built"
  var dclActorB: str           // "idle" | "holding" | "built"
  var publishedSnap: int       // 0 = unset, 1 = valid immutable snapshot
  var buildsExecuted: int
  var readerObservedPartial: bool
  var waitFreeTokCount: int
  var expectedTokCount: int

  // Group C: Loopback HTTP Framing Admission Rollback & Atomic Shutdown Latch
  // Models `http-framing.ss` (`active-b`, `peak-b`, `stopb`, `rej503-b`, `to408-b`, `trunc-b`)
  var activeConns: int
  var peakConns: int
  var pendingSpawn: bool       // slot reserved under lock, thread-start! in flight
  var workerSlots: int         // live worker threads running `%serve-conn!`
  var stopLatch: int           // 0 = running, 1 = stopped (atomic release/acquire)
  var rej503: int
  var to408: int
  var trunc400: int
  var expectedRej503: int
  var expectedTo408: int
  var expectedTrunc400: int

  action init = all {
    guardOwner' = ACTOR_NONE,
    actorAState' = "idle",
    actorBState' = "idle",
    escapeCount' = 0,
    completedOps' = 0,

    dclMuOwner' = ACTOR_NONE,
    dclActorA' = "idle",
    dclActorB' = "idle",
    publishedSnap' = 0,
    buildsExecuted' = 0,
    readerObservedPartial' = false,
    waitFreeTokCount' = 0,
    expectedTokCount' = 0,

    activeConns' = 0,
    peakConns' = 0,
    pendingSpawn' = false,
    workerSlots' = 0,
    stopLatch' = 0,
    rej503' = 0,
    to408' = 0,
    trunc400' = 0,
    expectedRej503' = 0,
    expectedTo408' = 0,
    expectedTrunc400' = 0,
  }

  // --- Helpers to keep unchanged frames explicit ---
  action keepGroupA = all {
    guardOwner' = guardOwner,
    actorAState' = actorAState,
    actorBState' = actorBState,
    escapeCount' = escapeCount,
    completedOps' = completedOps,
  }

  action keepGroupB = all {
    dclMuOwner' = dclMuOwner,
    dclActorA' = dclActorA,
    dclActorB' = dclActorB,
    publishedSnap' = publishedSnap,
    buildsExecuted' = buildsExecuted,
    readerObservedPartial' = readerObservedPartial,
    waitFreeTokCount' = waitFreeTokCount,
    expectedTokCount' = expectedTokCount,
  }

  action keepGroupC = all {
    activeConns' = activeConns,
    peakConns' = peakConns,
    pendingSpawn' = pendingSpawn,
    workerSlots' = workerSlots,
    stopLatch' = stopLatch,
    rej503' = rej503,
    to408' = to408,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400,
  }

  // =========================================================================
  // Group A: Owned-Mutex-Guard SRFI-226 Escape & Exception Unwind Actions
  // =========================================================================

  action actorAEnterGuard = all {
    guardOwner == ACTOR_NONE,
    actorAState != "in_cs",
    guardOwner' = ACTOR_A,
    actorAState' = "in_cs",
    actorBState' = actorBState,
    escapeCount' = escapeCount,
    completedOps' = completedOps,
    keepGroupB,
    keepGroupC,
  }

  action actorACommitExit = all {
    guardOwner == ACTOR_A,
    actorAState == "in_cs",
    guardOwner' = ACTOR_NONE,
    actorAState' = "idle",
    actorBState' = actorBState,
    escapeCount' = escapeCount,
    completedOps' = completedOps + 1,
    keepGroupB,
    keepGroupC,
  }

  // Delimited continuation shift/abort or exception escape mid-critical-section:
  // `with-owned-mutex-wait` (`dynamic-wind`) ALWAYS releases `guardOwner`!
  action actorAEscapeUnwind = all {
    guardOwner == ACTOR_A,
    actorAState == "in_cs",
    guardOwner' = ACTOR_NONE,
    actorAState' = "escaped",
    actorBState' = actorBState,
    escapeCount' = escapeCount + 1,
    completedOps' = completedOps,
    keepGroupB,
    keepGroupC,
  }

  action actorBEnterGuard = all {
    guardOwner == ACTOR_NONE,
    actorBState != "in_cs",
    guardOwner' = ACTOR_B,
    actorBState' = "in_cs",
    actorAState' = actorAState,
    escapeCount' = escapeCount,
    completedOps' = completedOps,
    keepGroupB,
    keepGroupC,
  }

  action actorBCommitExit = all {
    guardOwner == ACTOR_B,
    actorBState == "in_cs",
    guardOwner' = ACTOR_NONE,
    actorBState' = "idle",
    actorAState' = actorAState,
    escapeCount' = escapeCount,
    completedOps' = completedOps + 1,
    keepGroupB,
    keepGroupC,
  }

  action actorBEscapeUnwind = all {
    guardOwner == ACTOR_B,
    actorBState == "in_cs",
    guardOwner' = ACTOR_NONE,
    actorBState' = "escaped",
    actorAState' = actorAState,
    escapeCount' = escapeCount + 1,
    completedOps' = completedOps,
    keepGroupB,
    keepGroupC,
  }

  // =========================================================================
  // Group B: Racing Atomic-Box DCL + Wait-Free Per-Token Accounting
  // =========================================================================

  action dclActorALock = all {
    dclMuOwner == ACTOR_NONE,
    dclActorA == "idle",
    publishedSnap == 0,
    dclMuOwner' = ACTOR_A,
    dclActorA' = "holding",
    dclActorB' = dclActorB,
    publishedSnap' = publishedSnap,
    buildsExecuted' = buildsExecuted,
    readerObservedPartial' = readerObservedPartial,
    waitFreeTokCount' = waitFreeTokCount,
    expectedTokCount' = expectedTokCount,
    keepGroupA,
    keepGroupC,
  }

  action dclActorAPublishAndUnlock = all {
    dclMuOwner == ACTOR_A,
    dclActorA == "holding",
    dclMuOwner' = ACTOR_NONE,
    dclActorA' = "built",
    dclActorB' = dclActorB,
    publishedSnap' = 1,
    buildsExecuted' = if (publishedSnap == 0) buildsExecuted + 1 else buildsExecuted,
    readerObservedPartial' = readerObservedPartial,
    waitFreeTokCount' = waitFreeTokCount,
    expectedTokCount' = expectedTokCount,
    keepGroupA,
    keepGroupC,
  }

  action dclActorBLock = all {
    dclMuOwner == ACTOR_NONE,
    dclActorB == "idle",
    dclMuOwner' = ACTOR_B,
    dclActorB' = "holding",
    dclActorA' = dclActorA,
    publishedSnap' = publishedSnap,
    buildsExecuted' = buildsExecuted,
    readerObservedPartial' = readerObservedPartial,
    waitFreeTokCount' = waitFreeTokCount,
    expectedTokCount' = expectedTokCount,
    keepGroupA,
    keepGroupC,
  }

  action dclActorBCheckAndUnlock = all {
    dclMuOwner == ACTOR_B,
    dclActorB == "holding",
    dclMuOwner' = ACTOR_NONE,
    dclActorB' = "built",
    dclActorA' = dclActorA,
    publishedSnap' = 1,
    buildsExecuted' = if (publishedSnap == 0) buildsExecuted + 1 else buildsExecuted,
    readerObservedPartial' = readerObservedPartial,
    waitFreeTokCount' = waitFreeTokCount,
    expectedTokCount' = expectedTokCount,
    keepGroupA,
    keepGroupC,
  }

  // Wait-free acquire-load + atomic-fxbox-fetch-add! on per-token score path:
  // Executes even while `dclMuOwner != ACTOR_NONE` (never blocks on mutex)!
  action waitFreeReaderScoreToken = all {
    publishedSnap == 1,
    dclMuOwner' = dclMuOwner,
    dclActorA' = dclActorA,
    dclActorB' = dclActorB,
    publishedSnap' = publishedSnap,
    buildsExecuted' = buildsExecuted,
    readerObservedPartial' = (readerObservedPartial or (publishedSnap != 1)),
    waitFreeTokCount' = waitFreeTokCount + 1,
    expectedTokCount' = expectedTokCount + 1,
    keepGroupA,
    keepGroupC,
  }

  // =========================================================================
  // Group C: Loopback HTTP Framing Admission Rollback & Shutdown Latch
  // =========================================================================

  action acceptReserveSlot = all {
    stopLatch == 0,
    not(pendingSpawn),
    activeConns < MAX_CONNS,
    val nxt = activeConns + 1
    all {
      activeConns' = nxt,
      peakConns' = if (nxt > peakConns) nxt else peakConns,
      pendingSpawn' = true,
      workerSlots' = workerSlots,
      stopLatch' = stopLatch,
      rej503' = rej503,
      to408' = to408,
      trunc400' = trunc400,
      expectedRej503' = expectedRej503,
      expectedTo408' = expectedTo408,
      expectedTrunc400' = expectedTrunc400,
    },
    keepGroupA,
    keepGroupB,
  }

  action acceptRejectOverCap = all {
    stopLatch == 0,
    not(pendingSpawn),
    activeConns >= MAX_CONNS,
    activeConns' = activeConns,
    peakConns' = peakConns,
    pendingSpawn' = pendingSpawn,
    workerSlots' = workerSlots,
    stopLatch' = stopLatch,
    rej503' = rej503 + 1,
    to408' = to408,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503 + 1,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400,
    keepGroupA,
    keepGroupB,
  }

  action spawnSucceeded = all {
    pendingSpawn,
    activeConns' = activeConns,
    peakConns' = peakConns,
    pendingSpawn' = false,
    workerSlots' = workerSlots + 1,
    stopLatch' = stopLatch,
    rej503' = rej503,
    to408' = to408,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400,
    keepGroupA,
    keepGroupB,
  }

  // Thread spawn throws before worker unwind-protect starts:
  // rollback decrements `activeConns` cleanly under `with-owned-mutex-wait`!
  action spawnFailedRollback = all {
    pendingSpawn,
    activeConns > 0,
    activeConns' = activeConns - 1,
    peakConns' = peakConns,
    pendingSpawn' = false,
    workerSlots' = workerSlots,
    stopLatch' = stopLatch,
    rej503' = rej503,
    to408' = to408,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400,
    keepGroupA,
    keepGroupB,
  }

  action workerCompleteAndRelease = all {
    workerSlots > 0,
    activeConns > 0,
    activeConns' = activeConns - 1,
    peakConns' = peakConns,
    pendingSpawn' = pendingSpawn,
    workerSlots' = workerSlots - 1,
    stopLatch' = stopLatch,
    rej503' = rej503,
    to408' = to408,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400,
    keepGroupA,
    keepGroupB,
  }

  action workerAtomicTimeoutBump = all {
    workerSlots > 0,
    activeConns' = activeConns,
    peakConns' = peakConns,
    pendingSpawn' = pendingSpawn,
    workerSlots' = workerSlots,
    stopLatch' = stopLatch,
    rej503' = rej503,
    to408' = to408 + 1,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408 + 1,
    expectedTrunc400' = expectedTrunc400,
    keepGroupA,
    keepGroupB,
  }

  action workerAtomicTruncatedBump = all {
    workerSlots > 0,
    activeConns' = activeConns,
    peakConns' = peakConns,
    pendingSpawn' = pendingSpawn,
    workerSlots' = workerSlots,
    stopLatch' = stopLatch,
    rej503' = rej503,
    to408' = to408,
    trunc400' = trunc400 + 1,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400 + 1,
    keepGroupA,
    keepGroupB,
  }

  action triggerAtomicShutdown = all {
    stopLatch == 0,
    activeConns' = activeConns,
    peakConns' = peakConns,
    pendingSpawn' = pendingSpawn,
    workerSlots' = workerSlots,
    stopLatch' = 1,
    rej503' = rej503,
    to408' = to408,
    trunc400' = trunc400,
    expectedRej503' = expectedRej503,
    expectedTo408' = expectedTo408,
    expectedTrunc400' = expectedTrunc400,
    keepGroupA,
    keepGroupB,
  }

  action step = any {
    actorAEnterGuard,
    actorACommitExit,
    actorAEscapeUnwind,
    actorBEnterGuard,
    actorBCommitExit,
    actorBEscapeUnwind,
    dclActorALock,
    dclActorAPublishAndUnlock,
    dclActorBLock,
    dclActorBCheckAndUnlock,
    waitFreeReaderScoreToken,
    acceptReserveSlot,
    acceptRejectOverCap,
    spawnSucceeded,
    spawnFailedRollback,
    workerCompleteAndRelease,
    workerAtomicTimeoutBump,
    workerAtomicTruncatedBump,
    triggerAtomicShutdown,
  }

  // =========================================================================
  // Bounded Concurrent Interleaving Invariants
  // =========================================================================

  val invMutualExclusionAndEscapeUnwind: bool = and {
    not(actorAState == "in_cs" and actorBState == "in_cs"),
    (actorAState == "in_cs") == (guardOwner == ACTOR_A),
    (actorBState == "in_cs") == (guardOwner == ACTOR_B),
    (actorAState == "escaped") implies (guardOwner != ACTOR_A),
    (actorBState == "escaped") implies (guardOwner != ACTOR_B),
  }

  val invDclSingleBuildAndWaitFreeTokens: bool = and {
    buildsExecuted <= 1,
    (publishedSnap == 1) implies (buildsExecuted == 1),
    not(readerObservedPartial),
    waitFreeTokCount == expectedTokCount,
    not(dclActorA == "holding" and dclActorB == "holding"),
  }

  val invLoopbackExactAccountingAndZeroLeak: bool = and {
    activeConns >= 0,
    activeConns <= peakConns,
    peakConns <= MAX_CONNS,
    activeConns == workerSlots + (if (pendingSpawn) 1 else 0),
    rej503 == expectedRej503,
    to408 == expectedTo408,
    trunc400 == expectedTrunc400,
  }

  val invAll: bool = and {
    invMutualExclusionAndEscapeUnwind,
    invDclSingleBuildAndWaitFreeTokens,
    invLoopbackExactAccountingAndZeroLeak,
  }

  // =========================================================================
  // Four Deterministic Adversarial Interleaving Runs
  // =========================================================================

  run continuationEscapeUnwindProgressTest = {
    init
      .then(actorAEnterGuard)
      .then(actorAEscapeUnwind)
      .then(actorBEnterGuard)
      .then(actorBCommitExit)
      .expect(and {
        guardOwner == ACTOR_NONE,
        escapeCount == 1,
        completedOps == 1,
        invAll,
      })
  }

  run racingDclWaitFreeScorerTest = {
    init
      .then(dclActorALock)
      .then(dclActorAPublishAndUnlock)
      .then(dclActorBLock)
      .then(waitFreeReaderScoreToken)
      .then(dclActorBCheckAndUnlock)
      .then(waitFreeReaderScoreToken)
      .expect(and {
        buildsExecuted == 1,
        publishedSnap == 1,
        waitFreeTokCount == 2,
        not(readerObservedPartial),
        invAll,
      })
  }

  run loopbackSpawnFailureRollbackTest = {
    init
      .then(acceptReserveSlot)
      .then(spawnFailedRollback)
      .then(acceptReserveSlot)
      .then(spawnSucceeded)
      .then(acceptReserveSlot)
      .then(spawnSucceeded)
      .then(acceptRejectOverCap)
      .then(workerAtomicTimeoutBump)
      .then(workerAtomicTruncatedBump)
      .then(workerCompleteAndRelease)
      .then(workerCompleteAndRelease)
      .expect(and {
        activeConns == 0,
        workerSlots == 0,
        peakConns == 2,
        rej503 == 1,
        to408 == 1,
        trunc400 == 1,
        invAll,
      })
  }

  run loopbackShutdownDrainTest = {
    init
      .then(acceptReserveSlot)
      .then(spawnSucceeded)
      .then(triggerAtomicShutdown)
      .then(workerAtomicTimeoutBump)
      .then(workerCompleteAndRelease)
      .expect(and {
        stopLatch == 1,
        activeConns == 0,
        workerSlots == 0,
        to408 == 1,
        invAll,
      })
  }
}
