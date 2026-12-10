// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: actor_lockfree_coordination_spec
// Feature:   ActorLockFreeCoordinationProtocol
//
// Bounded fine-grained multi-actor concurrent interleaving model for:
//   Track A: 3 concurrent actors racing CAS page-buffer alloc and double-free
//            CAS pop (`read -> casPop -> closeArena`), proving zero double-unmap.
//   Track B: 3 concurrent actors racing CAS lazy once-program installation AND
//            concurrent CAS deduplicating CDCL conflict-clause insertion.
//   Track C: Concurrent actors racing monotonic race-epoch CAS retries,
//            active-coalescer register/unregister vs. DRed abort snapshot,
//            first-writer-wins turn abort-reason latch, and DirectReplyPeer
//            single-post vs. timeout-abandon resolution.
//
// Unbounded universal theorems (C3 precedence, RecordDescription, arbitrary
// epoch/clause/directory/ring sizes) live exclusively in
// `dev/proofs/lean/ActorLockFreeCoordinationProtocolSafety.lean` (zero
// duplicated proof obligations).

module actor_lockfree_coordination_spec {
  pure val ACTORS = Set(0, 1, 2)
  pure val ADDRS  = Set(1, 2)
  pure val TAGS   = Set(10, 20, 30)

  // --- Track A: Linearizable CAS Page-Buffer Directory ---
  // Each address is either absent (-1) or mapped with size > 0.
  var pageDir: int -> int
  var pageVersion: int
  // Per-actor observed snapshot before CAS pop: -1 means idle, >=0 means observed version
  var freeTarget: int -> int
  var freeSnapVer: int -> int
  var freePopped: int -> bool
  // Count of arena close calls per address (must stay <= 1 per allocation generation!)
  var arenaCloseCount: int -> int
  var arenaAllocGen: int -> int

  // --- Track B: CAS Once-Program Cache + Linearizable CDCL Clause Store ---
  var onceProg: int          // 0 = uninitialized, >0 = winning actor's program id
  var onceObserved: int -> int
  var cdclStore: Set[int]
  var cdclVer: int
  var cdclSnapVer: int -> int
  var cdclPendingTag: int -> int
  var cdclCommitted: Set[int]

  // --- Track C: Monotonic Race-Epoch CAS + Coalescer/DRed + Turn Latch + DirectReply ---
  var raceEpoch: int
  var epochMaxObserved: int
  var epochSnap: int -> int
  var activeCoalescers: Set[int]
  var abortedCoalescers: Set[int]
  var turnAbortReason: int   // 0 = none, >0 = latched first reason
  var firstLatchedReason: int
  var directReplyState: int  // 0 = pending, 1 = replied, 2 = abandoned
  var directReplyPosts: int

  action init = all {
    pageDir'            = ADDRS.mapBy(_ => -1),
    pageVersion'        = 0,
    freeTarget'         = ACTORS.mapBy(_ => -1),
    freeSnapVer'        = ACTORS.mapBy(_ => -1),
    freePopped'         = ACTORS.mapBy(_ => false),
    arenaCloseCount'    = ADDRS.mapBy(_ => 0),
    arenaAllocGen'      = ADDRS.mapBy(_ => 0),

    onceProg'           = 0,
    onceObserved'       = ACTORS.mapBy(_ => 0),
    cdclStore'          = Set(),
    cdclVer'            = 0,
    cdclSnapVer'        = ACTORS.mapBy(_ => -1),
    cdclPendingTag'     = ACTORS.mapBy(_ => -1),
    cdclCommitted'      = Set(),

    raceEpoch'          = 0,
    epochMaxObserved'   = 0,
    epochSnap'          = ACTORS.mapBy(_ => -1),
    activeCoalescers'   = Set(),
    abortedCoalescers'  = Set(),
    turnAbortReason'    = 0,
    firstLatchedReason' = 0,
    directReplyState'   = 0,
    directReplyPosts'   = 0,
  }

  // Track A1: Allocate an address if currently absent and no stale close pending
  action allocPage(addr: int): bool = all {
    addr.in(ADDRS),
    pageDir.get(addr) == -1,
    ACTORS.forall(a => not(freePopped.get(a) and freeTarget.get(a) == addr)),
    pageDir'         = pageDir.set(addr, 4096),
    pageVersion'     = pageVersion + 1,
    arenaAllocGen'   = arenaAllocGen.set(addr, arenaAllocGen.get(addr) + 1),
    arenaCloseCount' = arenaCloseCount.set(addr, 0),
    freeTarget'      = freeTarget,
    freeSnapVer'     = freeSnapVer,
    freePopped'      = freePopped,
    onceProg' = onceProg, onceObserved' = onceObserved,
    cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
    raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
    activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  // Track A2: Actor begins concurrent free(addr) by reading bucket snapshot
  action beginFreeRead(actor: int, addr: int): bool = all {
    actor.in(ACTORS),
    addr.in(ADDRS),
    freeSnapVer.get(actor) == -1,
    not(freePopped.get(actor)),
    freeTarget'  = freeTarget.set(actor, addr),
    freeSnapVer' = freeSnapVer.set(actor, pageVersion),
    freePopped'  = freePopped,
    pageDir' = pageDir, pageVersion' = pageVersion,
    arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
    onceProg' = onceProg, onceObserved' = onceObserved,
    cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
    raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
    activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  // Track A3: Actor attempts CAS pop on pageDir
  action attemptFreeCasPop(actor: int): bool = all {
    actor.in(ACTORS),
    freeSnapVer.get(actor) != -1,
    not(freePopped.get(actor)),
    val addr = freeTarget.get(actor)
    val casOk = freeSnapVer.get(actor) == pageVersion and pageDir.get(addr) != -1
    all {
      if (casOk) all {
        pageDir'     = pageDir.set(addr, -1),
        pageVersion' = pageVersion + 1,
        freePopped'  = freePopped.set(actor, true),
        freeSnapVer' = freeSnapVer.set(actor, -1),
        freeTarget'  = freeTarget,
      } else all {
        // CAS retry or absent -> release read snapshot without popping
        pageDir'     = pageDir,
        pageVersion' = pageVersion,
        freePopped'  = freePopped,
        freeSnapVer' = freeSnapVer.set(actor, -1),
        freeTarget'  = freeTarget.set(actor, -1),
      },
      arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
      onceProg' = onceProg, onceObserved' = onceObserved,
      cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
      cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
      raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
      directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
    }
  }

  // Track A4: Winning pop actor invokes still-arena-close
  action completeArenaClose(actor: int): bool = all {
    actor.in(ACTORS),
    freePopped.get(actor),
    val addr = freeTarget.get(actor)
    all {
      arenaCloseCount' = arenaCloseCount.set(addr, arenaCloseCount.get(addr) + 1),
      freePopped'      = freePopped.set(actor, false),
      freeTarget'      = freeTarget.set(actor, -1),
      freeSnapVer'     = freeSnapVer,
      pageDir' = pageDir, pageVersion' = pageVersion, arenaAllocGen' = arenaAllocGen,
      onceProg' = onceProg, onceObserved' = onceObserved,
      cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
      cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
      raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
      directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
    }
  }

  // Track B1: Concurrent CAS once-program installation (first winner sticks forever)
  action raceOnceInstall(actor: int): bool = all {
    actor.in(ACTORS),
    val candId = actor + 1
    val winner = if (onceProg == 0) candId else onceProg
    all {
      onceProg'     = winner,
      onceObserved' = onceObserved.set(actor, winner),
      pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
      freeSnapVer' = freeSnapVer, freePopped' = freePopped,
      arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
      cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
      cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
      raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
      directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
    }
  }

  // Track B2: Concurrent CAS CDCL learn read phase
  action beginCdclLearn(actor: int, tag: int): bool = all {
    actor.in(ACTORS),
    tag.in(TAGS),
    cdclSnapVer.get(actor) == -1,
    cdclSnapVer'    = cdclSnapVer.set(actor, cdclVer),
    cdclPendingTag' = cdclPendingTag.set(actor, tag),
    cdclStore' = cdclStore, cdclVer' = cdclVer, cdclCommitted' = cdclCommitted,
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
    freeSnapVer' = freeSnapVer, freePopped' = freePopped,
    arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
    onceProg' = onceProg, onceObserved' = onceObserved,
    raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
    activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  // Track B3: Concurrent CAS CDCL learn commit/retry phase
  action commitCdclLearn(actor: int): bool = all {
    actor.in(ACTORS),
    cdclSnapVer.get(actor) != -1,
    val tag = cdclPendingTag.get(actor)
    val casOk = cdclSnapVer.get(actor) == cdclVer
    all {
      if (casOk) all {
        cdclStore'      = cdclStore.union(Set(tag)),
        cdclVer'        = cdclVer + 1,
        cdclCommitted'  = cdclCommitted.union(Set(tag)),
        cdclSnapVer'    = cdclSnapVer.set(actor, -1),
        cdclPendingTag' = cdclPendingTag.set(actor, -1),
      } else all {
        // Stale snapshot: CAS fails and retries cleanly with fresh version
        cdclStore'      = cdclStore,
        cdclVer'        = cdclVer,
        cdclCommitted'  = cdclCommitted,
        cdclSnapVer'    = cdclSnapVer.set(actor, cdclVer),
        cdclPendingTag' = cdclPendingTag,
      },
      pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
      freeSnapVer' = freeSnapVer, freePopped' = freePopped,
      arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
      onceProg' = onceProg, onceObserved' = onceObserved,
      raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
      directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
    }
  }

  // Track C1: Concurrent monotonic race-epoch CAS read & advance
  action beginEpochCas(actor: int): bool = all {
    actor.in(ACTORS),
    epochSnap' = epochSnap.set(actor, raceEpoch),
    raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved,
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
    freeSnapVer' = freeSnapVer, freePopped' = freePopped,
    arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
    onceProg' = onceProg, onceObserved' = onceObserved,
    cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
    activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action commitEpochCas(actor: int, cand: int): bool = all {
    actor.in(ACTORS),
    cand.in(Set(1, 2, 3, 4)),
    epochSnap.get(actor) != -1,
    val snap = epochSnap.get(actor)
    val casOk = snap == raceEpoch and cand > snap
    val nextEp = if (casOk) cand else raceEpoch
    all {
      raceEpoch'        = nextEp,
      epochMaxObserved' = if (nextEp > epochMaxObserved) nextEp else epochMaxObserved,
      epochSnap'        = epochSnap.set(actor, -1),
      pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
      freeSnapVer' = freeSnapVer, freePopped' = freePopped,
      arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
      onceProg' = onceProg, onceObserved' = onceObserved,
      cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
      cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
      directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
    }
  }

  // Track C2: Active-coalescer lock-free register / unregister / DRed snapshot abort
  action toggleCoalescer(actor: int): bool = all {
    actor.in(ACTORS),
    activeCoalescers' = if (actor.in(activeCoalescers)) activeCoalescers.exclude(Set(actor))
                        else activeCoalescers.union(Set(actor)),
    abortedCoalescers' = abortedCoalescers,
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
    freeSnapVer' = freeSnapVer, freePopped' = freePopped,
    arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
    onceProg' = onceProg, onceObserved' = onceObserved,
    cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
    raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action triggerDredAbortSnapshot: bool = all {
    abortedCoalescers' = abortedCoalescers.union(activeCoalescers),
    activeCoalescers'  = activeCoalescers,
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
    freeSnapVer' = freeSnapVer, freePopped' = freePopped,
    arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
    onceProg' = onceProg, onceObserved' = onceObserved,
    cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
    raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  // Track C3: First-writer-wins turn abort-reason CAS latch
  action raceTurnAbortReason(reason: int): bool = all {
    reason.in(Set(1, 2, 3)),
    val nextR = if (turnAbortReason == 0) reason else turnAbortReason
    all {
      turnAbortReason'    = nextR,
      firstLatchedReason' = if (firstLatchedReason == 0) nextR else firstLatchedReason,
      pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
      freeSnapVer' = freeSnapVer, freePopped' = freePopped,
      arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
      onceProg' = onceProg, onceObserved' = onceObserved,
      cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
      cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
      raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
    }
  }

  // Track C4: DirectReplyPeer single-post vs. timeout-abandon race
  action raceDirectReply(isTimeout: bool): bool = all {
    val canResolve = directReplyState == 0
    all {
      directReplyState' = if (canResolve) (if (isTimeout) 2 else 1) else directReplyState,
      directReplyPosts' = if (canResolve) directReplyPosts + 1 else directReplyPosts,
      pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget,
      freeSnapVer' = freeSnapVer, freePopped' = freePopped,
      arenaCloseCount' = arenaCloseCount, arenaAllocGen' = arenaAllocGen,
      onceProg' = onceProg, onceObserved' = onceObserved,
      cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
      cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted,
      raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap,
      activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
      turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason,
    }
  }

  action step = any {
    nondet addr = oneOf(ADDRS)
    allocPage(addr),
    nondet a = oneOf(ACTORS)
    nondet addr = oneOf(ADDRS)
    beginFreeRead(a, addr),
    nondet a = oneOf(ACTORS)
    attemptFreeCasPop(a),
    nondet a = oneOf(ACTORS)
    completeArenaClose(a),
    nondet a = oneOf(ACTORS)
    raceOnceInstall(a),
    nondet a = oneOf(ACTORS)
    nondet t = oneOf(TAGS)
    beginCdclLearn(a, t),
    nondet a = oneOf(ACTORS)
    commitCdclLearn(a),
    nondet a = oneOf(ACTORS)
    beginEpochCas(a),
    nondet a = oneOf(ACTORS)
    nondet c = oneOf(Set(1, 2, 3, 4))
    commitEpochCas(a, c),
    nondet a = oneOf(ACTORS)
    toggleCoalescer(a),
    triggerDredAbortSnapshot,
    nondet r = oneOf(Set(1, 2, 3))
    raceTurnAbortReason(r),
    nondet tmo = oneOf(Set(true, false))
    raceDirectReply(tmo),
  }

  // --- Bounded Concurrent Interleaving Invariants ---

  // Zero double-unmap: at most one arena close per address allocation generation,
  // and at most one actor holds an unclosed popped ownership token for an address.
  val inv_zero_double_unmap: bool =
    ADDRS.forall(addr =>
      arenaCloseCount.get(addr) <= 1 and
      ACTORS.filter(a => freePopped.get(a) and freeTarget.get(a) == addr).size() <= 1 and
      (pageDir.get(addr) != -1 implies
        ACTORS.forall(a => not(freePopped.get(a) and freeTarget.get(a) == addr)))
    )

  // Once-cache single winner: every actor that observed a published program saw
  // the exact single winning program ID.
  val inv_once_single_winner_published: bool =
    ACTORS.forall(a => onceObserved.get(a) == 0 or onceObserved.get(a) == onceProg)

  // CDCL clause store: every committed learn is permanently retained (zero lost writes).
  val inv_cdcl_zero_lost_writes: bool =
    cdclCommitted.subseteq(cdclStore)

  // Monotonic race-epoch: current epoch never regresses below max observed epoch.
  val inv_epoch_never_regresses: bool =
    raceEpoch >= epochMaxObserved

  // First-writer-wins turn abort latch: once latched, never overwritten.
  val inv_turn_abort_first_writer_wins: bool =
    turnAbortReason == firstLatchedReason

  // DirectReplyPeer Completion single resolution: reply and timeout-abandon resolve at most once.
  val inv_direct_reply_single_resolution: bool =
    directReplyPosts <= 1 and
    (directReplyState == 0 implies directReplyPosts == 0) and
    (directReplyState != 0 implies directReplyPosts == 1)

  val inv_all: bool = all {
    inv_zero_double_unmap,
    inv_once_single_winner_published,
    inv_cdcl_zero_lost_writes,
    inv_epoch_never_regresses,
    inv_turn_abort_first_writer_wins,
    inv_direct_reply_single_resolution,
  }

  // --- Targeted Adversarial Multi-Actor Interleaving Tests ---

  run doubleFreeRaceZeroDoubleUnmapTest = {
    init
      .then(allocPage(1))
      .then(beginFreeRead(0, 1))
      .then(beginFreeRead(1, 1))
      .then(attemptFreeCasPop(0))
      .then(attemptFreeCasPop(1))
      .then(completeArenaClose(0))
      .expect(inv_all and arenaCloseCount.get(1) == 1 and pageDir.get(1) == -1)
  }

  run onceAndCdclConcurrentRaceTest = {
    init
      .then(raceOnceInstall(2))
      .then(raceOnceInstall(0))
      .then(raceOnceInstall(1))
      .then(beginCdclLearn(0, 10))
      .then(beginCdclLearn(1, 20))
      .then(commitCdclLearn(0))
      .then(commitCdclLearn(1))
      .then(commitCdclLearn(1))
      .expect(inv_all and onceProg == 3 and cdclStore == Set(10, 20))
  }

  run epochCasAndTurnLatchRaceTest = {
    init
      .then(beginEpochCas(0))
      .then(beginEpochCas(1))
      .then(commitEpochCas(1, 4))
      .then(commitEpochCas(0, 2))
      .then(raceTurnAbortReason(2))
      .then(raceTurnAbortReason(1))
      .expect(inv_all and raceEpoch == 4 and turnAbortReason == 2)
  }

  run directReplyVsTimeoutAndDredAbortTest = {
    init
      .then(toggleCoalescer(0))
      .then(toggleCoalescer(1))
      .then(triggerDredAbortSnapshot)
      .then(toggleCoalescer(0))
      .then(raceDirectReply(false))
      .then(raceDirectReply(true))
      .expect(inv_all and directReplyState == 1 and directReplyPosts == 1 and
                   abortedCoalescers == Set(0, 1))
  }
}
