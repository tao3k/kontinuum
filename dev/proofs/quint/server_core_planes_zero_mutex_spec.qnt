// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: dev/proofs/quint/server_core_planes_zero_mutex_spec
// Feature:   ServerCorePlanesZeroMutexClosure
//
// Bounded fine-grained multi-Actor concurrent CAS interleaving model across
// four core server planes (`continuation-plane`, `emmu-kv-tiering-plane`,
// `speculative-plane`, `delimited-control`):
//   Track A (`continuation-plane`): 3 Actors racing single-CAS coalescer
//     submit / retire / abort (zero double-flush, zero stranded waiters).
//   Track B (`emmu-kv-tiering-plane`): 2 Actors racing `concurrent-table-update!`
//     duplicate hydrate insert-once and `moe-strata-cache` CAS lease bind vs shutdown.
//   Track C (`speculative-plane` + `serve-egress-mailbox`): 2 Actors racing
//     one-shot CAS egress stream init (`%ev-stream`) and CAS pool resize vs shutdown.
//   Track D (`delimited-control`): 2 Actors racing FIFO Actor admission gate
//     (`maxInFlight <= 1`) and optimistic CAS `session-timeline-store` commit vs close.
//
// Unbounded algebraic & `tao3k/lean-poo` theorems live strictly in
// `ServerCorePlanesZeroMutexClosureSafety.lean` (zero duplicated obligations).

module server_core_planes_zero_mutex_spec {

  // --- Track A: Single-CAS Coalescing Barrier (3 actors, expected = 2) ---
  var barExpected: int
  var barParked: int
  var barClosed: bool
  var barSubmitted: int
  var barFlushed: int
  var barFlushCalls: int
  var barActorDone: int -> bool

  // --- Track B: KV-Tiering Atomic Insert-Once & MoE Lease CAS vs Shutdown ---
  var hydPresent: bool
  var hydWinners: int
  var moeClosed: bool
  var moeLeaseHeld: bool
  var moeLeasesAcquired: int
  var moeLeasesReleased: int

  // --- Track C: One-Shot Egress CAS Init & Watched-Fact CAS Coalesce ---
  var evInitWinner: int        // 0=none, 1 or 2
  var evInitCount: int
  var factPending: int
  var factConsumed: int

  // --- Track D: FIFO Actor Admission Gate & Timeline CAS vs Close ---
  var gateActive: int          // 0 or 1
  var gateWaiters: int         // count of waiting actors
  var gateActorState: int -> int // 0=idle, 1=waiting, 2=holding, 3=done
  var gateMaxObserved: int
  var tlClosed: bool
  var tlRev: int
  var tlCommitsAfterClose: int

  action init = all {
    barExpected' = 2,
    barParked' = 0,
    barClosed' = false,
    barSubmitted' = 0,
    barFlushed' = 0,
    barFlushCalls' = 0,
    barActorDone' = Map(1 -> false, 2 -> false, 3 -> false),

    hydPresent' = false,
    hydWinners' = 0,
    moeClosed' = false,
    moeLeaseHeld' = false,
    moeLeasesAcquired' = 0,
    moeLeasesReleased' = 0,

    evInitWinner' = 0,
    evInitCount' = 0,
    factPending' = 0,
    factConsumed' = 0,

    gateActive' = 0,
    gateWaiters' = 0,
    gateActorState' = Map(1 -> 0, 2 -> 0),
    gateMaxObserved' = 0,
    tlClosed' = false,
    tlRev' = 0,
    tlCommitsAfterClose' = 0,
  }

  // --- Track A actions ---
  action barSubmit(aid: int): bool = all {
    not(barActorDone.get(aid)),
    barActorDone' = barActorDone.set(aid, true),
    barSubmitted' = barSubmitted + 1,
    if (barClosed) all {
      barExpected' = barExpected,
      barParked' = barParked,
      barClosed' = true,
      barFlushed' = barFlushed + 1,
      barFlushCalls' = barFlushCalls + 1,
    } else if (barParked + 1 >= barExpected) all {
      barExpected' = barExpected,
      barParked' = 0,
      barClosed' = true,
      barFlushed' = barFlushed + barParked + 1,
      barFlushCalls' = barFlushCalls + 1,
    } else all {
      barExpected' = barExpected,
      barParked' = barParked + 1,
      barClosed' = false,
      barFlushed' = barFlushed,
      barFlushCalls' = barFlushCalls,
    },
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  action barRetire: bool = all {
    not(barClosed),
    barExpected > 0,
    if (barParked > 0 and barParked >= barExpected - 1) all {
      barExpected' = barExpected - 1,
      barParked' = 0,
      barClosed' = true,
      barFlushed' = barFlushed + barParked,
      barFlushCalls' = barFlushCalls + 1,
    } else all {
      barExpected' = barExpected - 1,
      barParked' = barParked,
      barClosed' = false,
      barFlushed' = barFlushed,
      barFlushCalls' = barFlushCalls,
    },
    barSubmitted' = barSubmitted, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  action barAbortAll: bool = all {
    not(barClosed),
    barClosed' = true,
    barParked' = 0,
    barFlushed' = barFlushed + barParked,
    barFlushCalls' = if (barParked > 0) barFlushCalls + 1 else barFlushCalls,
    barExpected' = barExpected, barSubmitted' = barSubmitted, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  // --- Track B actions ---
  action hydTryInsertOnce: bool = all {
    if (not(hydPresent)) all {
      hydPresent' = true,
      hydWinners' = hydWinners + 1,
    } else all {
      hydPresent' = true,
      hydWinners' = hydWinners,
    },
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  action moeBindLease: bool = all {
    not(moeLeaseHeld),
    if (not(moeClosed)) all {
      moeLeaseHeld' = true,
      moeLeasesAcquired' = moeLeasesAcquired + 1,
      moeLeasesReleased' = moeLeasesReleased,
    } else all {
      // Closed concurrently: rollback release immediately
      moeLeaseHeld' = false,
      moeLeasesAcquired' = moeLeasesAcquired + 1,
      moeLeasesReleased' = moeLeasesReleased + 1,
    },
    moeClosed' = moeClosed,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  action moeEndWaveOrShutdown(isShutdown: bool): bool = all {
    moeClosed' = if (isShutdown) true else moeClosed,
    if (moeLeaseHeld) all {
      moeLeaseHeld' = false,
      moeLeasesReleased' = moeLeasesReleased + 1,
    } else all {
      moeLeaseHeld' = false,
      moeLeasesReleased' = moeLeasesReleased,
    },
    moeLeasesAcquired' = moeLeasesAcquired,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  // --- Track C actions ---
  action evTryInitCas(aid: int): bool = all {
    if (evInitWinner == 0) all {
      evInitWinner' = aid,
      evInitCount' = evInitCount + 1,
    } else all {
      evInitWinner' = evInitWinner,
      evInitCount' = evInitCount,
    },
    factPending' = factPending, factConsumed' = factConsumed,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  action factRecordOrConsume(isRecord: bool): bool = all {
    if (isRecord) all {
      factPending' = if (factPending < 4) factPending + 1 else factPending,
      factConsumed' = factConsumed,
    } else all {
      factPending' = 0,
      factConsumed' = factConsumed + factPending,
    },
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
  }

  // --- Track D actions ---
  action gateEnter(aid: int): bool = all {
    gateActorState.get(aid) == 0,
    if (gateActive == 0) all {
      gateActive' = 1,
      gateWaiters' = gateWaiters,
      gateActorState' = gateActorState.set(aid, 2),
      gateMaxObserved' = if (gateMaxObserved < 1) 1 else gateMaxObserved,
    } else all {
      gateActive' = gateActive,
      gateWaiters' = gateWaiters + 1,
      gateActorState' = gateActorState.set(aid, 1),
      gateMaxObserved' = gateMaxObserved,
    },
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
  }

  action gateLeave(aid: int): bool = all {
    gateActorState.get(aid) == 2,
    val other = if (aid == 1) 2 else 1
    if (gateWaiters > 0 and gateActorState.get(other) == 1) all {
      gateActive' = 1,
      gateWaiters' = gateWaiters - 1,
      gateActorState' = gateActorState.set(aid, 3).set(other, 2),
    } else all {
      gateActive' = 0,
      gateWaiters' = gateWaiters,
      gateActorState' = gateActorState.set(aid, 3),
    },
    gateMaxObserved' = gateMaxObserved,
    tlClosed' = tlClosed, tlRev' = tlRev, tlCommitsAfterClose' = tlCommitsAfterClose,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
  }

  action timelineCommitOrClose(isClose: bool): bool = all {
    if (isClose) all {
      tlClosed' = true,
      tlRev' = tlRev,
      tlCommitsAfterClose' = tlCommitsAfterClose,
    } else if (not(tlClosed)) all {
      tlClosed' = false,
      tlRev' = tlRev + 1,
      tlCommitsAfterClose' = tlCommitsAfterClose,
    } else all {
      tlClosed' = true,
      tlRev' = tlRev,
      tlCommitsAfterClose' = tlCommitsAfterClose,
    },
    gateActive' = gateActive, gateWaiters' = gateWaiters,
    gateActorState' = gateActorState, gateMaxObserved' = gateMaxObserved,
    barExpected' = barExpected, barParked' = barParked, barClosed' = barClosed,
    barSubmitted' = barSubmitted, barFlushed' = barFlushed, barFlushCalls' = barFlushCalls, barActorDone' = barActorDone,
    hydPresent' = hydPresent, hydWinners' = hydWinners,
    moeClosed' = moeClosed, moeLeaseHeld' = moeLeaseHeld,
    moeLeasesAcquired' = moeLeasesAcquired, moeLeasesReleased' = moeLeasesReleased,
    evInitWinner' = evInitWinner, evInitCount' = evInitCount,
    factPending' = factPending, factConsumed' = factConsumed,
  }

  action step = any {
    nondet aid = Set(1, 2, 3).oneOf()
    barSubmit(aid),
    barRetire,
    barAbortAll,
    hydTryInsertOnce,
    moeBindLease,
    nondet sh = Set(true, false).oneOf()
    moeEndWaveOrShutdown(sh),
    nondet eid = Set(1, 2).oneOf()
    evTryInitCas(eid),
    nondet rec = Set(true, false).oneOf()
    factRecordOrConsume(rec),
    nondet gid = Set(1, 2).oneOf()
    gateEnter(gid),
    nondet lid = Set(1, 2).oneOf()
    gateLeave(lid),
    nondet cl = Set(true, false).oneOf()
    timelineCommitOrClose(cl),
  }

  // --- Bounded Interleaving Invariants ---
  val invBarrierConservation: bool =
    barParked + barFlushed == barSubmitted and
    (barClosed implies barParked == 0)

  val invKvTieringExactAccounting: bool =
    hydWinners <= 1 and
    moeLeasesReleased <= moeLeasesAcquired and
    (not(moeLeaseHeld) implies moeLeasesReleased == moeLeasesAcquired)

  val invEgressSingleWinner: bool =
    evInitCount <= 1 and factPending >= 0 and factPending <= 4

  val invDelimitedControlSafety: bool =
    gateActive <= 1 and
    gateMaxObserved <= 1 and
    tlCommitsAfterClose == 0

  val invAllCorePlanesInterleavings: bool =
    invBarrierConservation and
    invKvTieringExactAccounting and
    invEgressSingleWinner and
    invDelimitedControlSafety

  // --- Adversarial Interleaving Tests ---
  run testBarrierRetireTriggersExactFlush =
    init
      .then(barSubmit(1))
      .then(barRetire)
      .then(barSubmit(2))
      .expect(barClosed and barParked == 0 and barFlushed == 2 and invAllCorePlanesInterleavings)

  run testKvHydrateInsertOnceAndMoeCloseRollback =
    init
      .then(hydTryInsertOnce)
      .then(hydTryInsertOnce)
      .then(moeBindLease)
      .then(moeEndWaveOrShutdown(true))
      .then(moeBindLease)
      .expect(hydWinners == 1 and moeClosed and not(moeLeaseHeld) and moeLeasesReleased == moeLeasesAcquired and invAllCorePlanesInterleavings)

  run testEgressOneShotCasWinner =
    init
      .then(evTryInitCas(1))
      .then(evTryInitCas(2))
      .then(factRecordOrConsume(true))
      .then(factRecordOrConsume(false))
      .expect(evInitCount == 1 and factPending == 0 and factConsumed == 1 and invAllCorePlanesInterleavings)

  run testFifoAdmissionHandoffAndTimelineClose =
    init
      .then(gateEnter(1))
      .then(gateEnter(2))
      .then(gateLeave(1))
      .then(gateLeave(2))
      .then(timelineCommitOrClose(false))
      .then(timelineCommitOrClose(true))
      .then(timelineCommitOrClose(false))
      .expect(gateActive == 0 and gateMaxObserved == 1 and tlRev == 1 and tlClosed and invAllCorePlanesInterleavings)
}
