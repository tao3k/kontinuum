// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Std.SyncChannelConvergence
// Feature:   StdSyncChannelConvergence
//
// Strictly BOUNDED FINE-GRAINED MULTI-ACTOR CONCURRENT INTERLEAVING model
// complementary to `dev/proofs/lean/StdSyncChannelConvergenceSafety.lean`
// (zero duplicated algebraic or unbounded universal obligations):
//   - Actor Group A (Overlap Actor `:std/sync/channel` + `:std/sync/completion`):
//       Two racing launcher Actors pipelining requests, one persistent worker
//       Actor whose `propose` can succeed, raise an exception, OR escape via
//       `call/cc`, one closer Actor shutting down the channel while work is
//       queued/in-flight, and per-handle joiners awaiting one-shot completions.
//   - Actor Group B (`Std.Contracts` Atomic Snapshot Bundle Registry +
//       Packstore Directory `with-owned-mutex-wait` Guard):
//       Two racing bundle-activator Actors (with exception / `call/cc` escape
//       mid-composition), one wait-free `'acquire` snapshot reader Actor, and
//       two store-directory writers racing under escape-safe owned-mutex guards.

module std_sync_channel_convergence_spec {

  // =========================================================================
  // 1. Bounded Actor Identifiers & Protocol States
  // =========================================================================

  pure val LAUNCHERS: Set[int] = Set(1, 2)
  pure val ACTIVATORS: Set[int] = Set(1, 2)
  pure val DIR_WRITERS: Set[int] = Set(1, 2)
  pure val MAX_REQS: int = 4

  // Lifecycle / write guard ownership: 0 = unlocked, >0 = owning Actor ID
  // Completion state per handle:
  //   0 = PENDING, 1 = POSTED_OK, 2 = POSTED_ERROR
  // Activator PC:
  //   0 = IDLE, 1 = HOLDING_GUARD, 2 = COMPOSING, 3 = DONE
  // Worker PC:
  //   0 = NOT_SPAWNED, 1 = WAITING_ON_CHANNEL, 2 = EXECUTING_PROPOSE, 3 = EXITED
  // Dir-writer PC:
  //   0 = IDLE, 1 = HOLDING_DIR_GUARD, 2 = DONE

  // --- Group A: Overlap Channel + One-Shot Completion State ---
  var ovGuardOwner: int
  var ovWorkerPc: int
  var ovWorkerSpawns: int
  var ovChannelClosed: bool
  var ovNextSeq: int
  var ovQueue: List[int]              // FIFO queue of reqSeq IDs
  var ovActiveReq: int                // 0 if worker idle, else active reqSeq
  var ovCompState: int -> int         // reqSeq -> 0 PENDING | 1 OK | 2 ERR
  var ovCompPayload: int -> int       // reqSeq -> tagged reqSeq if resolved, else 0
  var ovJoinerDeadlocks: int          // counter of stuck joins after worker exit
  var ovAliasViolations: int          // counter of cross-request result mismatches
  var ovLifecycleGuardLeaks: int

  // --- Group B: Protocol Bundle Snapshot + Store-Dir Guard State ---
  var bundleGuardOwner: int
  var bundleComposedCount: int        // exact count of successful compositions for bundle #1
  var bundlePublished: bool           // atomic-box `'release` snapshot visibility
  var bundleActivatorPc: int -> int
  var bundleReaderObserved: bool      // last `'acquire` read value
  var bundleTornReads: int
  var bundleGuardLeaks: int

  var dirGuardOwner: int
  var dirWriterPc: int -> int
  var dirGuardLeaks: int
  var dirCompletedWrites: int

  // =========================================================================
  // 2. Initialization
  // =========================================================================

  action init = all {
    ovGuardOwner' = 0,
    ovWorkerPc' = 0,
    ovWorkerSpawns' = 0,
    ovChannelClosed' = false,
    ovNextSeq' = 1,
    ovQueue' = List(),
    ovActiveReq' = 0,
    ovCompState' = Map(),
    ovCompPayload' = Map(),
    ovJoinerDeadlocks' = 0,
    ovAliasViolations' = 0,
    ovLifecycleGuardLeaks' = 0,

    bundleGuardOwner' = 0,
    bundleComposedCount' = 0,
    bundlePublished' = false,
    bundleActivatorPc' = ACTIVATORS.mapBy(_ => 0),
    bundleReaderObserved' = false,
    bundleTornReads' = 0,
    bundleGuardLeaks' = 0,

    dirGuardOwner' = 0,
    dirWriterPc' = DIR_WRITERS.mapBy(_ => 0),
    dirGuardLeaks' = 0,
    dirCompletedWrites' = 0,
  }

  // =========================================================================
  // 3. Group A Actions: Overlap Channel + One-Shot Completion Interleavings
  // =========================================================================

  // Atomic lifecycle guard acquire + lazy single-spawn + FIFO channel enqueue
  // (models `(with-owned-mutex-wait mu (%ensure-overlap-actor! st) (channel-put ch req))`).
  action launchOverlap(actorId: int): bool = all {
    actorId.in(LAUNCHERS),
    ovGuardOwner == 0,
    ovNextSeq <= MAX_REQS,
    not(ovChannelClosed),
    val seq = ovNextSeq
    val needSpawn = (ovWorkerPc == 0)
    all {
      // Lifecycle guard is acquired and released within `with-owned-mutex-wait`
      ovGuardOwner' = 0,
      ovWorkerPc' = if (needSpawn) 1 else ovWorkerPc,
      ovWorkerSpawns' = if (needSpawn) ovWorkerSpawns + 1 else ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = seq + 1,
      ovQueue' = ovQueue.append(seq),
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState.put(seq, 0),
      ovCompPayload' = ovCompPayload.put(seq, 0),
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Worker dequeues head of FIFO `:std/sync/channel` (even after close, draining queued items).
  action workerDequeue: bool = all {
    ovWorkerPc == 1,
    ovQueue.length() > 0,
    val seq = ovQueue.head()
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = 2,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue.tail(),
      ovActiveReq' = seq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Worker finishes `latent-propagator-propose` normally and posts value to request's Completion.
  action workerCompleteOk: bool = all {
    ovWorkerPc == 2,
    ovActiveReq > 0,
    val seq = ovActiveReq
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = 1,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = 0,
      ovCompState' = ovCompState.put(seq, 1),
      ovCompPayload' = ovCompPayload.put(seq, seq),
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Worker encounters exception OR `call/cc` escape inside `propose`:
  // `with-catch` + `unwind-protect` posts `completion-try-error!` to wake joiner
  // and keeps the persistent worker alive for remaining queued items!
  action workerCompleteFaultOrEscape: bool = all {
    ovWorkerPc == 2,
    ovActiveReq > 0,
    val seq = ovActiveReq
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = 1,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = 0,
      ovCompState' = ovCompState.put(seq, 2),
      ovCompPayload' = ovCompPayload.put(seq, seq),
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Closer Actor invokes `latent-propagator-close-overlap!`: closes the channel
  // under `with-owned-mutex-wait` without discarding queued handles.
  action closeOverlapChannel: bool = all {
    ovGuardOwner == 0,
    not(ovChannelClosed),
    ovWorkerPc != 0,
    all {
      ovGuardOwner' = 0,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = true,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Worker observes `#!eof` ONLY once channel is closed AND FIFO queue is completely drained.
  action workerExitOnEof: bool = all {
    ovWorkerPc == 1,
    ovChannelClosed,
    ovQueue.length() == 0,
    val anyPending = ovCompState.keys().exists(k => ovCompState.get(k) == 0)
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = 3,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = if (anyPending) ovJoinerDeadlocks + 1 else ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Joiner observes resolved completion and verifies exact payload == reqSeq.
  action joinVerifyHandle(seq: int): bool = all {
    seq.in(ovCompState.keys()),
    ovCompState.get(seq) != 0,
    val mismatched = (ovCompPayload.get(seq) != seq)
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = if (mismatched) ovAliasViolations + 1 else ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // =========================================================================
  // 4. Group B Actions: Atomic Bundle Snapshot Registry & Store-Dir Guard
  // =========================================================================

  // Wait-free fast-path short-circuit when bundle is already published in atomic snapshot.
  action activatorWaitFreeFastPath(aid: int): bool = all {
    aid.in(ACTIVATORS),
    bundleActivatorPc.get(aid) == 0,
    bundlePublished,
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc.put(aid, 3),
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Slow path: acquire `with-owned-mutex-wait %bundle-registry-mu`.
  action activatorAcquireGuard(aid: int): bool = all {
    aid.in(ACTIVATORS),
    bundleActivatorPc.get(aid) == 0,
    not(bundlePublished),
    bundleGuardOwner == 0,
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = aid,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc.put(aid, 1),
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Under guard: re-check atomic snapshot; if already published by a racing
  // peer, exit cleanly without composing again.
  action activatorRecheckAlreadyPublished(aid: int): bool = all {
    aid.in(ACTIVATORS),
    bundleActivatorPc.get(aid) == 1,
    bundleGuardOwner == aid,
    bundlePublished,
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = 0,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc.put(aid, 3),
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Under guard: compose method bundle and publish via `(memory-order release)`.
  action activatorComposeAndRelease(aid: int): bool = all {
    aid.in(ACTIVATORS),
    bundleActivatorPc.get(aid) == 1,
    bundleGuardOwner == aid,
    not(bundlePublished),
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = 0,
      bundleComposedCount' = bundleComposedCount + 1,
      bundlePublished' = true,
      bundleActivatorPc' = bundleActivatorPc.put(aid, 3),
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Under guard: `clos-compose-method-bundle` throws OR escapes via `call/cc`.
  // `with-owned-mutex-wait` unconditionally releases `bundleGuardOwner`,
  // leaving `bundlePublished` false so a retry or peer can succeed.
  action activatorComposeFailOrEscape(aid: int): bool = all {
    aid.in(ACTIVATORS),
    bundleActivatorPc.get(aid) == 1,
    bundleGuardOwner == aid,
    not(bundlePublished),
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = 0,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = false,
      bundleActivatorPc' = bundleActivatorPc.put(aid, 0),
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Wait-free `'acquire` snapshot reader: executes at any time WITHOUT locking
  // `bundleGuardOwner` (even while an activator holds the write guard!).
  action bundleWaitFreeAcquireRead: bool = all {
    val obs = bundlePublished
    val torn = (obs and bundleComposedCount == 0) or (bundleReaderObserved and not(obs))
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = obs,
      bundleTornReads' = if (torn) bundleTornReads + 1 else bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = dirGuardOwner,
      dirWriterPc' = dirWriterPc,
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Store-directory writer acquires `with-owned-mutex-wait`.
  action dirWriterAcquire(wid: int): bool = all {
    wid.in(DIR_WRITERS),
    dirWriterPc.get(wid) == 0,
    dirGuardOwner == 0,
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = wid,
      dirWriterPc' = dirWriterPc.put(wid, 1),
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = dirCompletedWrites,
    }
  }

  // Store-directory writer commits or escapes via `call/cc`/exception;
  // `with-owned-mutex-wait` unconditionally releases `dirGuardOwner`.
  action dirWriterCommitOrEscape(wid: int, escaped: bool): bool = all {
    wid.in(DIR_WRITERS),
    dirWriterPc.get(wid) == 1,
    dirGuardOwner == wid,
    all {
      ovGuardOwner' = ovGuardOwner,
      ovWorkerPc' = ovWorkerPc,
      ovWorkerSpawns' = ovWorkerSpawns,
      ovChannelClosed' = ovChannelClosed,
      ovNextSeq' = ovNextSeq,
      ovQueue' = ovQueue,
      ovActiveReq' = ovActiveReq,
      ovCompState' = ovCompState,
      ovCompPayload' = ovCompPayload,
      ovJoinerDeadlocks' = ovJoinerDeadlocks,
      ovAliasViolations' = ovAliasViolations,
      ovLifecycleGuardLeaks' = ovLifecycleGuardLeaks,

      bundleGuardOwner' = bundleGuardOwner,
      bundleComposedCount' = bundleComposedCount,
      bundlePublished' = bundlePublished,
      bundleActivatorPc' = bundleActivatorPc,
      bundleReaderObserved' = bundleReaderObserved,
      bundleTornReads' = bundleTornReads,
      bundleGuardLeaks' = bundleGuardLeaks,
      dirGuardOwner' = 0,
      dirWriterPc' = dirWriterPc.put(wid, if (escaped) 0 else 2),
      dirGuardLeaks' = dirGuardLeaks,
      dirCompletedWrites' = if (escaped) dirCompletedWrites else dirCompletedWrites + 1,
    }
  }

  // =========================================================================
  // 5. Combined Multi-Actor Nondeterministic Interleaving Step
  // =========================================================================

  action step = any {
    nondet l = LAUNCHERS.oneOf()
    launchOverlap(l),
    workerDequeue,
    workerCompleteOk,
    workerCompleteFaultOrEscape,
    closeOverlapChannel,
    workerExitOnEof,
    nondet s = Set(1, 2, 3, 4).oneOf()
    joinVerifyHandle(s),
    nondet a = ACTIVATORS.oneOf()
    any {
      activatorWaitFreeFastPath(a),
      activatorAcquireGuard(a),
      activatorRecheckAlreadyPublished(a),
      activatorComposeAndRelease(a),
      activatorComposeFailOrEscape(a),
    },
    bundleWaitFreeAcquireRead,
    nondet w = DIR_WRITERS.oneOf()
    any {
      dirWriterAcquire(w),
      dirWriterCommitOrEscape(w, false),
      dirWriterCommitOrEscape(w, true),
    },
  }

  // =========================================================================
  // 6. Interleaving Safety Invariants
  // =========================================================================

  // Worker spawned at most once during an open session even under concurrent launchers.
  val invSingleSpawnWhileOpen: bool = ovWorkerSpawns <= 1

  // Worker exit on EOF never strands a PENDING handle (no deadlocked joiners).
  val invNoDeadlockedJoinAfterFaultOrClose: bool = ovJoinerDeadlocks == 0

  // Every resolved one-shot completion matches its own reqSeq (zero pipeline aliasing).
  val invNoResultAliasingAcrossPipeline: bool =
    ovAliasViolations == 0 and
    ovCompState.keys().forall(k =>
      ovCompState.get(k) == 0 or ovCompPayload.get(k) == k
    )

  // Under concurrent racing activators + faults, bundle is composed at most once.
  val invBundleComposedAtMostOnceUnderRace: bool = bundleComposedCount <= 1

  // Failed/escaped activation never makes an uncomposed bundle visible.
  val invFailedOrEscapedBundleNeverVisible: bool =
    not(bundlePublished) or bundleComposedCount == 1

  // Wait-free `'acquire` snapshot reads are never torn and never regress.
  val invWaitFreeSnapshotNeverTornOrStale: bool = bundleTornReads == 0

  // Guard ownership matches active holder PC (zero leaked guards on escape).
  val invGuardsNeverLeakedOnEscape: bool =
    ovLifecycleGuardLeaks == 0 and
    bundleGuardLeaks == 0 and
    dirGuardLeaks == 0 and
    (bundleGuardOwner == 0 or bundleActivatorPc.get(bundleGuardOwner) == 1) and
    (dirGuardOwner == 0 or dirWriterPc.get(dirGuardOwner) == 1)

  val invAll: bool =
    invSingleSpawnWhileOpen and
    invNoDeadlockedJoinAfterFaultOrClose and
    invNoResultAliasingAcrossPipeline and
    invBundleComposedAtMostOnceUnderRace and
    invFailedOrEscapedBundleNeverVisible and
    invWaitFreeSnapshotNeverTornOrStale and
    invGuardsNeverLeakedOnEscape

  // =========================================================================
  // 7. Deterministic Adversarial Interleaving Tests
  // =========================================================================

  // Test 1: Pipelined launchers enqueue req #1 and req #2; req #1 faults/escapes,
  // worker survives, completes req #2, channel closes, worker exits on EOF ->
  // zero deadlocked joiners, zero aliasing, single spawn.
  run testPipelinedFaultEscapeAndDrain = {
    init
      .then(launchOverlap(1))
      .then(launchOverlap(2))
      .then(workerDequeue)
      .then(workerCompleteFaultOrEscape)
      .then(closeOverlapChannel)
      .then(workerDequeue)
      .then(workerCompleteOk)
      .then(workerExitOnEof)
      .then(joinVerifyHandle(1))
      .then(joinVerifyHandle(2))
      .expect(invAll and ovCompState.get(1) == 2 and ovCompState.get(2) == 1 and ovWorkerPc == 3)
  }

  // Test 2: Activator 1 fails/escapes mid-composition, wait-free reader observes
  // false (unpoisoned), Activator 2 succeeds and releases snapshot, Activator 1
  // takes wait-free fast path without re-composing.
  run testBundleEscapeUnwindAndRaceRetry = {
    init
      .then(activatorAcquireGuard(1))
      .then(bundleWaitFreeAcquireRead)
      .then(activatorComposeFailOrEscape(1))
      .then(bundleWaitFreeAcquireRead)
      .then(activatorAcquireGuard(2))
      .then(activatorComposeAndRelease(2))
      .then(bundleWaitFreeAcquireRead)
      .then(activatorWaitFreeFastPath(1))
      .expect(invAll and bundlePublished and bundleComposedCount == 1 and bundleReaderObserved)
  }

  // Test 3: Two activators race before publication; Activator 1 wins guard,
  // publishes; Activator 2 acquires/rechecks or fast-paths -> count stays 1.
  run testConcurrentBundleActivatorsSingleCompose = {
    init
      .then(activatorAcquireGuard(1))
      .then(activatorComposeAndRelease(1))
      .then(activatorWaitFreeFastPath(2))
      .then(bundleWaitFreeAcquireRead)
      .expect(invAll and bundleComposedCount == 1 and bundleGuardOwner == 0)
  }

  // Test 4: Store-directory writer 1 escapes mid-guard (`call/cc`), guard unwinds
  // cleanly, writer 2 immediately acquires and commits without deadlock.
  run testStoreDirGuardEscapeUnwindAndPeerCommit = {
    init
      .then(dirWriterAcquire(1))
      .then(dirWriterCommitOrEscape(1, true))
      .then(dirWriterAcquire(2))
      .then(dirWriterCommitOrEscape(2, false))
      .expect(invAll and dirGuardOwner == 0 and dirCompletedWrites == 1)
  }
}
