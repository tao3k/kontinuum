// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ActorDataPlaneLifecycle
// Feature:   NativeActorDataPlaneLifecycleProtocol
//
// Bounded fine-grained multi-Actor concurrent interleaving model for
// `REQ-NADPLP-1..6` (strictly complementary to Lean 4 unbounded universal proofs):
//   - Track A: Concurrent senders/pinners racing packed `(closedBit | activeOps)`
//     Drain-Before-Unmap / Drain-Before-Purge with `Completion` drain barrier.
//   - Track B: Lock-free CAS shard-directory `GetOrCreate` / `Put` / `Take` /
//     `Purge` on `pd-slab-stage` (`0` shard mutexes, `0` lost live entries,
//     non-negative global live counter under concurrent put-vs-steal races).
//   - Track C: Lock-free CAS sliding-window fault handlers on
//     `adaptive-actor-supervisor` + `DirectReplyPeer` single-post `Completion`
//     engine RPC (`0` caller-mailbox mixup).

module native_actor_data_plane_lifecycle_spec {

  // Track A: Packed `(closedBit | activeOps)` Drain-Before-Unmap / Drain-Before-Purge
  val MAX_SENDERS: int = 3
  var dpClosedBit: int
  var dpActiveOps: int
  var dpDrainPosted: bool
  var dpCloseClaimed: int
  var dpUnmappedOrPurged: bool
  var dpUseAfterUnmap: int
  var dpPostCloseOrphan: int
  var dpSenderState: int -> str // "idle" | "in_flight" | "done"

  // Track B: Lock-free CAS shard directory + Treiber slab entry (`pd-slab-stage`)
  var stEntryPresent: bool
  var stEntryClosed: bool
  var stEntrySlabs: int
  var stLiveCounter: int
  var stReleasedCounter: int
  var stTotalPuts: int
  var stLatePutInFlight: bool

  // Track C: Lock-free CAS restart-window escalation & DirectReplyPeer Completion
  val MAX_RESTARTS: int = 2
  var supClock: int
  var supWindowLen: int
  var supEscalated: bool
  var supRestartCount: int
  var drpSent: bool
  var drpPostedCount: int
  var drpCallerMailboxCorrupted: int

  action init = all {
    dpClosedBit' = 0,
    dpActiveOps' = 0,
    dpDrainPosted' = false,
    dpCloseClaimed' = 0,
    dpUnmappedOrPurged' = false,
    dpUseAfterUnmap' = 0,
    dpPostCloseOrphan' = 0,
    dpSenderState' = Map(1 -> "idle", 2 -> "idle", 3 -> "idle"),

    stEntryPresent' = false,
    stEntryClosed' = false,
    stEntrySlabs' = 0,
    stLiveCounter' = 0,
    stReleasedCounter' = 0,
    stTotalPuts' = 0,
    stLatePutInFlight' = false,

    supClock' = 10,
    supWindowLen' = 0,
    supEscalated' = false,
    supRestartCount' = 0,
    drpSent' = false,
    drpPostedCount' = 0,
    drpCallerMailboxCorrupted' = 0,
  }

  // ---- Track A Actions ----

  action dpEnter(sid: int): bool = all {
    sid >= 1 and sid <= MAX_SENDERS,
    dpSenderState.get(sid) == "idle",
    if (dpClosedBit == 0) all {
      dpActiveOps' = dpActiveOps + 1,
      dpSenderState' = dpSenderState.set(sid, "in_flight"),
      dpUseAfterUnmap' = if (dpUnmappedOrPurged) dpUseAfterUnmap + 1 else dpUseAfterUnmap,
      dpPostCloseOrphan' = dpPostCloseOrphan,
    } else all {
      // Closed bit rejects fail-closed before touching ring/stage
      dpActiveOps' = dpActiveOps,
      dpSenderState' = dpSenderState.set(sid, "done"),
      dpUseAfterUnmap' = dpUseAfterUnmap,
      dpPostCloseOrphan' = dpPostCloseOrphan,
    },
    dpClosedBit' = dpClosedBit,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action dpExit(sid: int): bool = all {
    sid >= 1 and sid <= MAX_SENDERS,
    dpSenderState.get(sid) == "in_flight",
    dpActiveOps > 0,
    val nextAct = dpActiveOps - 1
    all {
      dpActiveOps' = nextAct,
      dpSenderState' = dpSenderState.set(sid, "done"),
      dpDrainPosted' = if (dpClosedBit == 1 and nextAct == 0) true else dpDrainPosted,
      dpPostCloseOrphan' = if (dpUnmappedOrPurged) dpPostCloseOrphan + 1 else dpPostCloseOrphan,
      dpUseAfterUnmap' = if (dpUnmappedOrPurged) dpUseAfterUnmap + 1 else dpUseAfterUnmap,
    },
    dpClosedBit' = dpClosedBit,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action dpBeginClose: bool = all {
    if (dpClosedBit == 0) all {
      dpClosedBit' = 1,
      dpCloseClaimed' = dpCloseClaimed + 1,
      dpDrainPosted' = if (dpActiveOps == 0) true else dpDrainPosted,
    } else all {
      // Idempotent duplicate close/abort
      dpClosedBit' = dpClosedBit,
      dpCloseClaimed' = dpCloseClaimed,
      dpDrainPosted' = dpDrainPosted,
    },
    dpActiveOps' = dpActiveOps,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action dpCompleteUnmapOrPurge: bool = all {
    dpClosedBit == 1,
    dpDrainPosted,
    not(dpUnmappedOrPurged),
    dpUnmappedOrPurged' = true,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  // ---- Track B Actions (Lock-Free Shard Directory + Treiber Entry) ----

  action stGetOrCreateAndBeginPut: bool = all {
    not(stLatePutInFlight),
    stTotalPuts < 4,
    stEntryPresent' = true,
    stEntryClosed' = if (stEntryPresent) stEntryClosed else false,
    stLiveCounter' = stLiveCounter + 1,
    stTotalPuts' = stTotalPuts + 1,
    stLatePutInFlight' = true,
    stEntrySlabs' = stEntrySlabs,
    stReleasedCounter' = stReleasedCounter,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action stFinishPutCas: bool = all {
    stLatePutInFlight,
    if (stEntryClosed) all {
      // Closed sentinel detected: roll back live counter and release immediately
      stLiveCounter' = stLiveCounter - 1,
      stReleasedCounter' = stReleasedCounter + 1,
      stEntrySlabs' = stEntrySlabs,
    } else all {
      stLiveCounter' = stLiveCounter,
      stReleasedCounter' = stReleasedCounter,
      stEntrySlabs' = stEntrySlabs + 1,
    },
    stLatePutInFlight' = false,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stTotalPuts' = stTotalPuts,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action stStealOrPurgeEntry: bool = all {
    stEntryPresent,
    not(stEntryClosed),
    val stolen = stEntrySlabs
    all {
      stEntryClosed' = true,
      stEntryPresent' = false,
      stEntrySlabs' = 0,
      stLiveCounter' = stLiveCounter - stolen,
      stReleasedCounter' = stReleasedCounter + stolen,
    },
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  // ---- Track C Actions (Lock-Free CAS Restart Window + DirectReplyPeer) ----

  action supCasFault: bool = all {
    if (supEscalated) all {
      supEscalated' = true,
      supWindowLen' = supWindowLen,
      supRestartCount' = supRestartCount,
    } else if (supWindowLen < MAX_RESTARTS) all {
      supEscalated' = false,
      supWindowLen' = supWindowLen + 1,
      supRestartCount' = supRestartCount + 1,
    } else all {
      supEscalated' = true,
      supWindowLen' = supWindowLen,
      supRestartCount' = supRestartCount,
    },
    supClock' = supClock + 1,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action supAdvanceWindowExpire: bool = all {
    supClock' = supClock + 100,
    supWindowLen' = 0,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    drpSent' = drpSent,
    drpPostedCount' = drpPostedCount,
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action drpSendAndReply: bool = all {
    if (not(drpSent)) all {
      drpSent' = true,
      drpPostedCount' = drpPostedCount,
    } else if (drpPostedCount == 0) all {
      drpSent' = drpSent,
      drpPostedCount' = 1,
    } else all {
      // Duplicate completion-try-post! is a safe no-op
      drpSent' = drpSent,
      drpPostedCount' = drpPostedCount,
    },
    drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
    dpClosedBit' = dpClosedBit,
    dpActiveOps' = dpActiveOps,
    dpDrainPosted' = dpDrainPosted,
    dpCloseClaimed' = dpCloseClaimed,
    dpUnmappedOrPurged' = dpUnmappedOrPurged,
    dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState,
    stEntryPresent' = stEntryPresent,
    stEntryClosed' = stEntryClosed,
    stEntrySlabs' = stEntrySlabs,
    stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts,
    stLatePutInFlight' = stLatePutInFlight,
    supClock' = supClock,
    supWindowLen' = supWindowLen,
    supEscalated' = supEscalated,
    supRestartCount' = supRestartCount,
  }

  action step = any {
    nondet sid = oneOf(Set(1, 2, 3))
    dpEnter(sid),
    nondet sid = oneOf(Set(1, 2, 3))
    dpExit(sid),
    dpBeginClose,
    dpCompleteUnmapOrPurge,
    stGetOrCreateAndBeginPut,
    stFinishPutCas,
    stStealOrPurgeEntry,
    supCasFault,
    supAdvanceWindowExpire,
    drpSendAndReply,
  }

  // ---- Safety Invariants ----

  val invZeroUseAfterUnmap: bool =
    dpUseAfterUnmap == 0 and (dpUnmappedOrPurged implies (dpClosedBit == 1 and dpActiveOps == 0))

  val invZeroPostCloseOrphanSlab: bool =
    dpPostCloseOrphan == 0 and dpCloseClaimed <= 1

  val invDrainPostedOnlyWhenDrained: bool =
    dpDrainPosted implies (dpClosedBit == 1 and dpActiveOps == 0)

  val invStageLiveConservation: bool =
    stLiveCounter >= 0 and
    (stLiveCounter + stReleasedCounter == stTotalPuts) and
    (not(stLatePutInFlight) implies stLiveCounter == stEntrySlabs)

  val invRestartWindowBounded: bool =
    supWindowLen <= MAX_RESTARTS

  val invDirectReplyExactlyOnce: bool =
    drpPostedCount <= 1 and drpCallerMailboxCorrupted == 0

  val invAll: bool = and {
    invZeroUseAfterUnmap,
    invZeroPostCloseOrphanSlab,
    invDrainPostedOnlyWhenDrained,
    invStageLiveConservation,
    invRestartWindowBounded,
    invDirectReplyExactlyOnce,
  }

  // ---- Adversarial Multi-Actor Interleaving Tests ----

  run testDrainBeforeUnmapConcurrentSenders =
    init
      .then(dpEnter(1))
      .then(dpEnter(2))
      .then(dpBeginClose)
      .then(dpEnter(3))          // late sender rejected fail-closed
      .then(dpExit(1))
      .then(dpExit(2))           // last active op triggers drain completion
      .then(dpCompleteUnmapOrPurge)
      .then(all {
        assert(invAll),
        assert(dpUnmappedOrPurged),
        assert(dpActiveOps == 0),
        assert(dpCloseClaimed == 1),
        dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps,
        dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed,
        dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
        dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState,
        stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed,
        stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter,
        stReleasedCounter' = stReleasedCounter, stTotalPuts' = stTotalPuts,
        stLatePutInFlight' = stLatePutInFlight, supClock' = supClock,
        supWindowLen' = supWindowLen, supEscalated' = supEscalated,
        supRestartCount' = supRestartCount, drpSent' = drpSent,
        drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
      })

  run testStageLatePutVsStealPurgeRace =
    init
      .then(stGetOrCreateAndBeginPut)
      .then(stFinishPutCas)
      .then(stGetOrCreateAndBeginPut) // second put begins before purge
      .then(stStealOrPurgeEntry)      // concurrent purge steals slab #1 & closes entry
      .then(stFinishPutCas)           // late put sees closed sentinel -> rolls back & releases!
      .then(all {
        assert(invAll),
        assert(stLiveCounter == 0),
        assert(stReleasedCounter == 2),
        dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps,
        dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed,
        dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
        dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState,
        stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed,
        stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter,
        stReleasedCounter' = stReleasedCounter, stTotalPuts' = stTotalPuts,
        stLatePutInFlight' = stLatePutInFlight, supClock' = supClock,
        supWindowLen' = supWindowLen, supEscalated' = supEscalated,
        supRestartCount' = supRestartCount, drpSent' = drpSent,
        drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
      })

  run testLockFreeRestartWindowEscalation =
    init
      .then(supCasFault)
      .then(supCasFault)
      .then(supCasFault) // 3rd fault in window > MAX_RESTARTS=2 -> escalates!
      .then(supAdvanceWindowExpire)
      .then(supCasFault) // remains escalated irreversibly
      .then(all {
        assert(invAll),
        assert(supEscalated),
        assert(supRestartCount == 2),
        dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps,
        dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed,
        dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
        dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState,
        stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed,
        stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter,
        stReleasedCounter' = stReleasedCounter, stTotalPuts' = stTotalPuts,
        stLatePutInFlight' = stLatePutInFlight, supClock' = supClock,
        supWindowLen' = supWindowLen, supEscalated' = supEscalated,
        supRestartCount' = supRestartCount, drpSent' = drpSent,
        drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
      })

  run testDirectReplyExactlyOnceAndDuplicateSafe =
    init
      .then(drpSendAndReply)
      .then(drpSendAndReply)
      .then(drpSendAndReply) // duplicate post is no-op
      .then(all {
        assert(invAll),
        assert(drpPostedCount == 1),
        dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps,
        dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed,
        dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
        dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState,
        stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed,
        stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter,
        stReleasedCounter' = stReleasedCounter, stTotalPuts' = stTotalPuts,
        stLatePutInFlight' = stLatePutInFlight, supClock' = supClock,
        supWindowLen' = supWindowLen, supEscalated' = supEscalated,
        supRestartCount' = supRestartCount, drpSent' = drpSent,
        drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
      })
}
