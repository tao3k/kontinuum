// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint specification of Kontinuum's online multi-branch tree
// orchestrator (`POST /v1/tree/generate`), lock-free first-accept cancellation,
// and concurrency-safe `kont_radix_release` teardown.
//
// Mirrors:
//   - server/http-gateway/tree-orchestrator.ss (`execute-tree-generate!`)
//   - server/http-gateway/scheduler-loop.ss (`sweep-expired-sessions!`)
//   - csrc/kontinuum_scheduler.c (`kont_radix_release`)

module tree_cancel_radix_release {
  type SessionId = str
  type BranchId = str
  type BranchStatus = str // "IDLE" | "ACTIVE" | "ACCEPTED" | "CANCELLED" | "DONE_CANCELLED"

  pure val SESSIONS: Set[SessionId] = Set("S1", "S2")
  pure val S1_BRANCHES: Set[BranchId] = Set("b0", "b1", "b2", "b3")
  pure val S2_BRANCHES: Set[BranchId] = Set("c0", "c1")
  pure val ALL_BRANCHES: Set[BranchId] = S1_BRANCHES.union(S2_BRANCHES)

  pure def branchOwner(b: BranchId): SessionId =
    if (S1_BRANCHES.contains(b)) "S1" else "S2"

  // Arena & Radix-TTL shared prefix block 0 state (all sessions share one phash)
  var radixOccupied: bool
  var prefixRefcount: int
  var privateSlabs: int

  // Per-session pinned-session table (`s.session-seqs`)
  var sessionPinned: SessionId -> bool
  var sessionReleased: SessionId -> bool

  // Per-tree lock-free first-accept CAS gate (`accepted-atomic`, `cancel-triggered`)
  var cancelTriggered: SessionId -> bool
  var cancelTriggerCount: SessionId -> int

  // Per-branch lifecycle (`ACTIVE` holds +1 prefixRefcount and +1 privateSlab)
  var branchStatus: BranchId -> BranchStatus
  var branchHoldsPrivateSlab: BranchId -> bool

  // Safety fault latches
  var doubleFreeFault: bool
  var prematureRadixEvictFault: bool

  action init = all {
    radixOccupied' = false,
    prefixRefcount' = 0,
    privateSlabs' = 0,
    sessionPinned' = SESSIONS.mapBy(_ => false),
    sessionReleased' = SESSIONS.mapBy(_ => false),
    cancelTriggered' = SESSIONS.mapBy(_ => false),
    cancelTriggerCount' = SESSIONS.mapBy(_ => 0),
    branchStatus' = ALL_BRANCHES.mapBy(_ => "IDLE"),
    branchHoldsPrivateSlab' = ALL_BRANCHES.mapBy(_ => false),
    doubleFreeFault' = false,
    prematureRadixEvictFault' = false,
  }

  // Phase 1: Prefill & pin shared prefix once into C11 COW Radix-TTL + session-seqs.
  action pinSession(s: SessionId): bool = all {
    not(sessionPinned.get(s)),
    not(sessionReleased.get(s)),
    sessionPinned' = sessionPinned.set(s, true),
    radixOccupied' = true,
    // Radix holds +1 only on first insert; each pinned session holds +1 seq ref.
    prefixRefcount' = prefixRefcount + (if (radixOccupied) 1 else 2),
    privateSlabs' = privateSlabs,
    sessionReleased' = sessionReleased,
    cancelTriggered' = cancelTriggered,
    cancelTriggerCount' = cancelTriggerCount,
    branchStatus' = branchStatus,
    branchHoldsPrivateSlab' = branchHoldsPrivateSlab,
    doubleFreeFault' = doubleFreeFault,
    prematureRadixEvictFault' = prematureRadixEvictFault,
  }

  // Phase 2: O(1) COW fork a branch from its pinned session and allocate 1 private slab.
  action forkBranch(b: BranchId): bool = {
    val s = branchOwner(b)
    all {
      sessionPinned.get(s),
      branchStatus.get(b) == "IDLE",
      branchStatus' = branchStatus.set(b, "ACTIVE"),
      branchHoldsPrivateSlab' = branchHoldsPrivateSlab.set(b, true),
      prefixRefcount' = prefixRefcount + 1,
      privateSlabs' = privateSlabs + 1,
      radixOccupied' = radixOccupied,
      sessionPinned' = sessionPinned,
      sessionReleased' = sessionReleased,
      cancelTriggered' = cancelTriggered,
      cancelTriggerCount' = cancelTriggerCount,
      doubleFreeFault' = doubleFreeFault,
      prematureRadixEvictFault' = prematureRadixEvictFault,
    }
  }

  // Winner branch finishes ACCEPTED, releases its own refs, and executes lock-free
  // CAS(cancelTriggered[s]: false -> true) to mark all ACTIVE siblings CANCELLED.
  action acceptAndTriggerCancel(b: BranchId): bool = {
    val s = branchOwner(b)
    val casWins = not(cancelTriggered.get(s))
    val nextStatus = ALL_BRANCHES.mapBy(x =>
      if (x == b) "ACCEPTED"
      else if (casWins and branchOwner(x) == s and branchStatus.get(x) == "ACTIVE") "CANCELLED"
      else branchStatus.get(x)
    )
    all {
      branchStatus.get(b) == "ACTIVE",
      branchStatus' = nextStatus,
      branchHoldsPrivateSlab' = branchHoldsPrivateSlab.set(b, false),
      prefixRefcount' = prefixRefcount - 1,
      privateSlabs' = privateSlabs - 1,
      cancelTriggered' = if (casWins) cancelTriggered.set(s, true) else cancelTriggered,
      cancelTriggerCount' = if (casWins)
                              cancelTriggerCount.set(s, cancelTriggerCount.get(s) + 1)
                            else cancelTriggerCount,
      doubleFreeFault' = (doubleFreeFault or prefixRefcount <= 0 or privateSlabs <= 0),
      radixOccupied' = radixOccupied,
      sessionPinned' = sessionPinned,
      sessionReleased' = sessionReleased,
      prematureRadixEvictFault' = prematureRadixEvictFault,
    }
  }

  // Scheduler loop observes `req-cancelled-now?` on next Metal step and reclaims branch slabs.
  action finishCancelledBranch(b: BranchId): bool = all {
    branchStatus.get(b) == "CANCELLED",
    branchStatus' = branchStatus.set(b, "DONE_CANCELLED"),
    branchHoldsPrivateSlab' = branchHoldsPrivateSlab.set(b, false),
    prefixRefcount' = prefixRefcount - 1,
    privateSlabs' = privateSlabs - 1,
    doubleFreeFault' = (doubleFreeFault or prefixRefcount <= 0 or privateSlabs <= 0),
    radixOccupied' = radixOccupied,
    sessionPinned' = sessionPinned,
    sessionReleased' = sessionReleased,
    cancelTriggered' = cancelTriggered,
    cancelTriggerCount' = cancelTriggerCount,
    prematureRadixEvictFault' = prematureRadixEvictFault,
  }

  // Guarded `sweep-expired-sessions!` + `kont_radix_release`:
  // Reclaims session seq ref, and calls `kont_radix_release` ONLY when no other
  // pinned session shares the same phash.
  action releaseSessionGuarded(s: SessionId): bool = {
    val allBranchesDone = ALL_BRANCHES.forall(b =>
      branchOwner(b) != s or
      (branchStatus.get(b) != "ACTIVE" and branchStatus.get(b) != "CANCELLED")
    )
    val peerStillPinned = SESSIONS.exists(other => other != s and sessionPinned.get(other))
    val dropRadix = radixOccupied and not(peerStillPinned)
    val refDrop = 1 + (if (dropRadix) 1 else 0)
    all {
      sessionPinned.get(s),
      allBranchesDone,
      sessionPinned' = sessionPinned.set(s, false),
      sessionReleased' = sessionReleased.set(s, true),
      radixOccupied' = if (dropRadix) false else radixOccupied,
      prefixRefcount' = prefixRefcount - refDrop,
      doubleFreeFault' = (doubleFreeFault or prefixRefcount < refDrop),
      prematureRadixEvictFault' = (prematureRadixEvictFault or (dropRadix and peerStillPinned)),
      privateSlabs' = privateSlabs,
      cancelTriggered' = cancelTriggered,
      cancelTriggerCount' = cancelTriggerCount,
      branchStatus' = branchStatus,
      branchHoldsPrivateSlab' = branchHoldsPrivateSlab,
    }
  }

  // Adversarial unguarded release (BUG model): calls `kont_radix_release` without checking
  // whether another active session shares the same prefix hash.
  action releaseSessionUnguardedBug(s: SessionId): bool = {
    val allBranchesDone = ALL_BRANCHES.forall(b =>
      branchOwner(b) != s or
      (branchStatus.get(b) != "ACTIVE" and branchStatus.get(b) != "CANCELLED")
    )
    val peerStillPinned = SESSIONS.exists(other => other != s and sessionPinned.get(other))
    val dropRadix = radixOccupied
    val refDrop = 1 + (if (dropRadix) 1 else 0)
    all {
      sessionPinned.get(s),
      allBranchesDone,
      sessionPinned' = sessionPinned.set(s, false),
      sessionReleased' = sessionReleased.set(s, true),
      radixOccupied' = false,
      prefixRefcount' = prefixRefcount - refDrop,
      doubleFreeFault' = (doubleFreeFault or prefixRefcount < refDrop),
      prematureRadixEvictFault' = (prematureRadixEvictFault or (dropRadix and peerStillPinned)),
      privateSlabs' = privateSlabs,
      cancelTriggered' = cancelTriggered,
      cancelTriggerCount' = cancelTriggerCount,
      branchStatus' = branchStatus,
      branchHoldsPrivateSlab' = branchHoldsPrivateSlab,
    }
  }

  action step = any {
    nondet s = SESSIONS.oneOf()
    pinSession(s),
    nondet b = ALL_BRANCHES.oneOf()
    forkBranch(b),
    nondet b = ALL_BRANCHES.oneOf()
    acceptAndTriggerCancel(b),
    nondet b = ALL_BRANCHES.oneOf()
    finishCancelledBranch(b),
    nondet s = SESSIONS.oneOf()
    releaseSessionGuarded(s),
  }

  pure def liveSlabsOf(prefRef: int, priv: int): int =
    (if (prefRef > 0) 1 else 0) + priv

  val invNoDoubleFree: bool = not(doubleFreeFault)
  val invNoPrematureRadixEvict: bool = not(prematureRadixEvictFault)
  val invSingleWinnerTrigger: bool =
    SESSIONS.forall(s => cancelTriggerCount.get(s) <= 1)

  val invExactRefcountConservation: bool = {
    val radixRef = if (radixOccupied) 1 else 0
    val sessRefs = SESSIONS.filter(s => sessionPinned.get(s)).size()
    val brRefs = ALL_BRANCHES.filter(b =>
      branchStatus.get(b) == "ACTIVE" or branchStatus.get(b) == "CANCELLED"
    ).size()
    val privRefs = ALL_BRANCHES.filter(b => branchHoldsPrivateSlab.get(b)).size()
    prefixRefcount == radixRef + sessRefs + brRefs and privateSlabs == privRefs
  }

  val invPeerRadixAvailability: bool =
    SESSIONS.forall(s => not(sessionPinned.get(s)) or radixOccupied)

  val invZeroLeakWhenQuiescent: bool = {
    val quiescent = SESSIONS.forall(s => not(sessionPinned.get(s))) and
                    ALL_BRANCHES.forall(b =>
                      branchStatus.get(b) != "ACTIVE" and branchStatus.get(b) != "CANCELLED")
    not(quiescent) or liveSlabsOf(prefixRefcount, privateSlabs) == 0
  }

  val invAll: bool = all {
    invNoDoubleFree,
    invNoPrematureRadixEvict,
    invSingleWinnerTrigger,
    invExactRefcountConservation,
    invPeerRadixAvailability,
    invZeroLeakWhenQuiescent,
  }

  // Test 1: Single tree pins shared prefix, forks 4 branches, b0 accepts first,
  // CAS cancels b1..b3, scheduler reclaims slabs, guarded release reaches liveSlabs == 0.
  run treeEarlyCancelZeroLeakTest =
    init
      .then(pinSession("S1"))
      .then(forkBranch("b0"))
      .then(forkBranch("b1"))
      .then(forkBranch("b2"))
      .then(forkBranch("b3"))
      .then(acceptAndTriggerCancel("b0"))
      .then(finishCancelledBranch("b1"))
      .then(finishCancelledBranch("b2"))
      .then(finishCancelledBranch("b3"))
      .then(releaseSessionGuarded("S1"))
      .expect(and {
        invAll,
        cancelTriggerCount.get("S1") == 1,
        liveSlabsOf(prefixRefcount, privateSlabs) == 0,
        not(radixOccupied),
      })

  // Test 2: Two concurrent trees S1 and S2 share identical prefix hash.
  // S1 finishes and runs guarded release while S2 is still pinned -> radix stays live for S2,
  // then S2 finishes and guarded release brings liveSlabs cleanly to 0.
  run concurrentSharedPrefixGuardTest =
    init
      .then(pinSession("S1"))
      .then(pinSession("S2"))
      .then(forkBranch("b0"))
      .then(forkBranch("b1"))
      .then(forkBranch("c0"))
      .then(acceptAndTriggerCancel("b0"))
      .then(finishCancelledBranch("b1"))
      .then(releaseSessionGuarded("S1"))
      .expect(and {
        invAll,
        radixOccupied,
        sessionPinned.get("S2"),
      })
      .then(acceptAndTriggerCancel("c0"))
      .then(releaseSessionGuarded("S2"))
      .expect(and {
        invAll,
        not(radixOccupied),
        liveSlabsOf(prefixRefcount, privateSlabs) == 0,
      })

  // Test 3: Counterexample witnessing why the `shared?` guard around `kont_radix_release`
  // is strictly necessary when two concurrent trees share a prefix hash.
  run unguardedRadixReleaseCounterexampleTest =
    init
      .then(pinSession("S1"))
      .then(pinSession("S2"))
      .then(forkBranch("b0"))
      .then(acceptAndTriggerCancel("b0"))
      .then(releaseSessionUnguardedBug("S1"))
      .expect(and {
        prematureRadixEvictFault,
        not(invPeerRadixAvailability),
      })
}
