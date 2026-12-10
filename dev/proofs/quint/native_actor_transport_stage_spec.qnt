// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ActorProtocol
// Feature:   NativeActorTransportStageProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Model for
// Native Gerbil-SMP Zero-Condvar Transport & Staging Actor Protocol
// (`pd-slab-stage`, `ensemble-peer-tx`, `engine-fast-lanes`).
//
// Strict Verification Division (zero duplicated obligations with Lean 4):
//   - Lean 4 proves unbounded / universal invariants (C3 precedence, RecordDescription
//     cold-slot framing, unbounded Treiber slab-stage exact conservation, and
//     unbounded TX pre-close inflight fence & exact-once drain).
//   - Quint models bounded fine-grained multi-Actor interleavings:
//     (A) Per-Peer TX Writer Actor vs. 3 Concurrent Producers + 2 Concurrent Closers:
//         single-winner Dekker `txSleeping` (1->0 CAS) wakeup into buffered Actor
//         mailbox (`txWakeTokens`), `txQ` enqueue/drain, `inflightDone` Completion
//         rendezvous, and double-close graceful flush queue preservation.
//     (B) Lock-Free Treiber Slab Stage: 3 Concurrent Slab Producers vs. Consumer
//         `take!` + Purger `purge!`: `slabsSlot` CAS vs. `countSlot++` vs.
//         Dekker `expectedSlot`/`readyCompl` wakeup and zero negative live-count dip.

module native_actor_transport_stage_spec {
  // ---- Part A: Per-Peer Native TX Actor + 3 Producers + 2 Closers ----
  type TxProdId = int
  type TxCloserId = int

  // Producer PC:
  //   "idle" | "entered" | "obs_open" | "enqueued" | "need_wake_cas" |
  //   "need_send_wake" | "exiting" | "done"
  // TX Actor PC:
  //   "active" | "set_sleep" | "rechecked_empty" | "parked" | "exited"
  // Closer PC:
  //   "idle" | "swapped_close" | "waiting_inflight" | "waiting_tx_done" |
  //   "drained" | "second_done"

  pure val TX_PRODS: Set[TxProdId] = Set(1, 2, 3)
  pure val TX_CLOSERS: Set[TxCloserId] = Set(1, 2)

  var txClosed: bool
  var txAbort: bool
  var txSleeping: int           // 0 = active/claimed, 1 = sleeping (Dekker SeqCst)
  var txWakeTokens: int         // buffered 'tx-wake tokens in native Actor mailbox
  var txQCount: int             // live items in LFQueue
  var txFlushedCount: int       // flushed items written by TX Actor
  var txRecycledCount: int      // recycled items on close/abort/post-close drain
  var txInflight: int           // inline atomic tx-inflight-slot
  var txInflightDone: bool      // native Completion c.inflight-done posted
  var txDone: bool              // native Completion c.tx-done posted
  var txActorPc: str
  var txProdPc: TxProdId -> str
  var txCloserPc: TxCloserId -> str
  var txCloserWinner: int       // 0 = none, 1/2 = winning first closer
  var txDrainCount: int         // number of closer final drains executed
  var txTotalEnqueued: int      // total items pushed to LFQueue
  var txLateEnqueueAfterInflightDone: bool
  var txDoubleCloseStoleQueue: bool

  // ---- Part B: Zero-Condvar Inline-Atomic Slab Stage ----
  // 3 Producers vs. 1 Consumer `take!` + 1 Purger `purge!`
  // Slab Producer PC: "idle" | "inc_live" | "cas_pushed" | "inc_count" | "done"
  // Consumer PC:      "idle" | "set_exp" | "checked_cnt" | "waiting" | "stolen"
  pure val SLAB_PRODS: Set[int] = Set(1, 2, 3)
  pure val SLAB_EXPECTED: int = 2

  var slabClosed: bool
  var slabStaged: int           // slabs linked in slabsSlot Treiber stack
  var slabCountSlot: int        // inline countSlot incremented after CAS push
  var slabExpectedSlot: int     // inline expectedSlot set by consumer take!
  var slabReadyPosted: bool     // native Completion e.ready-compl posted
  var slabLiveCount: int        // global live-count (must NEVER dip < 0!)
  var slabStolen: int
  var slabReleased: int
  var slabStealWinners: int
  var slabProdPc: int -> str
  var slabConsPc: str
  var slabPurgeDone: bool
  var slabMinLiveSeen: int

  action init = all {
    txClosed' = false,
    txAbort' = false,
    txSleeping' = 0,
    txWakeTokens' = 0,
    txQCount' = 0,
    txFlushedCount' = 0,
    txRecycledCount' = 0,
    txInflight' = 0,
    txInflightDone' = false,
    txDone' = false,
    txActorPc' = "active",
    txProdPc' = TX_PRODS.mapBy(_ => "idle"),
    txCloserPc' = TX_CLOSERS.mapBy(_ => "idle"),
    txCloserWinner' = 0,
    txDrainCount' = 0,
    txTotalEnqueued' = 0,
    txLateEnqueueAfterInflightDone' = false,
    txDoubleCloseStoleQueue' = false,

    slabClosed' = false,
    slabStaged' = 0,
    slabCountSlot' = 0,
    slabExpectedSlot' = 0,
    slabReadyPosted' = false,
    slabLiveCount' = 0,
    slabStolen' = 0,
    slabReleased' = 0,
    slabStealWinners' = 0,
    slabProdPc' = SLAB_PRODS.mapBy(_ => "idle"),
    slabConsPc' = "idle",
    slabPurgeDone' = false,
    slabMinLiveSeen' = 0,
  }

  // Keep Part B unchanged helper
  action keepSlab = all {
    slabClosed' = slabClosed,
    slabStaged' = slabStaged,
    slabCountSlot' = slabCountSlot,
    slabExpectedSlot' = slabExpectedSlot,
    slabReadyPosted' = slabReadyPosted,
    slabLiveCount' = slabLiveCount,
    slabStolen' = slabStolen,
    slabReleased' = slabReleased,
    slabStealWinners' = slabStealWinners,
    slabProdPc' = slabProdPc,
    slabConsPc' = slabConsPc,
    slabPurgeDone' = slabPurgeDone,
    slabMinLiveSeen' = slabMinLiveSeen,
  }

  // Keep Part A unchanged helper
  action keepTx = all {
    txClosed' = txClosed,
    txAbort' = txAbort,
    txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens,
    txQCount' = txQCount,
    txFlushedCount' = txFlushedCount,
    txRecycledCount' = txRecycledCount,
    txInflight' = txInflight,
    txInflightDone' = txInflightDone,
    txDone' = txDone,
    txActorPc' = txActorPc,
    txProdPc' = txProdPc,
    txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
  }

  // ---- Part A Actions: TX Producer ----

  action txProdEnter(p: TxProdId): bool = all {
    txProdPc.get(p) == "idle",
    txInflight' = txInflight + 1,
    txProdPc' = txProdPc.set(p, "entered"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txQCount' = txQCount,
    txFlushedCount' = txFlushedCount, txRecycledCount' = txRecycledCount,
    txInflightDone' = txInflightDone, txDone' = txDone, txActorPc' = txActorPc,
    txCloserPc' = txCloserPc, txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txProdCheckClosed(p: TxProdId): bool = all {
    txProdPc.get(p) == "entered",
    txProdPc' = txProdPc.set(p, if (txClosed) "exiting" else "obs_open"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txQCount' = txQCount,
    txFlushedCount' = txFlushedCount, txRecycledCount' = txRecycledCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txActorPc' = txActorPc, txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txProdEnqueue(p: TxProdId): bool = all {
    txProdPc.get(p) == "obs_open",
    txQCount' = txQCount + 1,
    txTotalEnqueued' = txTotalEnqueued + 1,
    txLateEnqueueAfterInflightDone' = (txLateEnqueueAfterInflightDone or txInflightDone),
    txProdPc' = txProdPc.set(p, "enqueued"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txFlushedCount' = txFlushedCount,
    txRecycledCount' = txRecycledCount, txInflight' = txInflight,
    txInflightDone' = txInflightDone, txDone' = txDone, txActorPc' = txActorPc,
    txCloserPc' = txCloserPc, txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount, txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // Post-enqueue closed recheck (SeqCst)
  action txProdPostCheck(p: TxProdId): bool = all {
    txProdPc.get(p) == "enqueued",
    if (txClosed) all {
      // Closed concurrently: wake TX actor (or let graceful closer drain) & exit
      // Note: only recycle immediately if aborting; on graceful close let TX actor flush!
      txRecycledCount' = if (txAbort) txRecycledCount + txQCount else txRecycledCount,
      txQCount' = if (txAbort) 0 else txQCount,
      txProdPc' = txProdPc.set(p, "need_wake_cas"),
    } else all {
      txRecycledCount' = txRecycledCount,
      txQCount' = txQCount,
      txProdPc' = txProdPc.set(p, "need_wake_cas"),
    },
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txFlushedCount' = txFlushedCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txActorPc' = txActorPc, txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // Single-winner CAS on txSleeping: 1 -> 0 (only winner sends 'tx-wake!)
  action txProdWakeCas(p: TxProdId): bool = all {
    txProdPc.get(p) == "need_wake_cas",
    if (txSleeping == 1) all {
      txSleeping' = 0,
      txProdPc' = txProdPc.set(p, "need_send_wake"),
    } else all {
      txSleeping' = txSleeping,
      txProdPc' = txProdPc.set(p, "exiting"),
    },
    txClosed' = txClosed, txAbort' = txAbort, txWakeTokens' = txWakeTokens,
    txQCount' = txQCount, txFlushedCount' = txFlushedCount,
    txRecycledCount' = txRecycledCount, txInflight' = txInflight,
    txInflightDone' = txInflightDone, txDone' = txDone, txActorPc' = txActorPc,
    txCloserPc' = txCloserPc, txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // Winning producer posts 'tx-wake token into native Actor mailbox
  action txProdSendWake(p: TxProdId): bool = all {
    txProdPc.get(p) == "need_send_wake",
    txWakeTokens' = txWakeTokens + 1,
    txProdPc' = txProdPc.set(p, "exiting"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txQCount' = txQCount, txFlushedCount' = txFlushedCount,
    txRecycledCount' = txRecycledCount, txInflight' = txInflight,
    txInflightDone' = txInflightDone, txDone' = txDone, txActorPc' = txActorPc,
    txCloserPc' = txCloserPc, txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // unwind-protect cleanup: txInflight-- (SeqCst), post inflightDone if prev==1 && closed
  action txProdExit(p: TxProdId): bool = all {
    txProdPc.get(p) == "exiting",
    txInflight' = txInflight - 1,
    txInflightDone' = (txInflightDone or (txClosed and txInflight == 1)),
    txProdPc' = txProdPc.set(p, "done"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txQCount' = txQCount,
    txFlushedCount' = txFlushedCount, txRecycledCount' = txRecycledCount,
    txDone' = txDone, txActorPc' = txActorPc, txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // ---- Part A Actions: Native TX Writer Actor ----

  action txActorFlushOne: bool = all {
    txActorPc == "active",
    not(txAbort),
    txQCount > 0,
    txQCount' = txQCount - 1,
    txFlushedCount' = txFlushedCount + 1,
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txRecycledCount' = txRecycledCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txActorPc' = txActorPc, txProdPc' = txProdPc,
    txCloserPc' = txCloserPc, txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txActorPrepareSleep: bool = all {
    txActorPc == "active",
    not(txAbort),
    txQCount == 0,
    not(txClosed),
    txSleeping' = 1,
    txActorPc' = "set_sleep",
    txClosed' = txClosed, txAbort' = txAbort, txWakeTokens' = txWakeTokens,
    txQCount' = txQCount, txFlushedCount' = txFlushedCount,
    txRecycledCount' = txRecycledCount, txInflight' = txInflight,
    txInflightDone' = txInflightDone, txDone' = txDone, txProdPc' = txProdPc,
    txCloserPc' = txCloserPc, txCloserWinner' = txCloserWinner,
    txDrainCount' = txDrainCount, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txActorDekkerRecheck: bool = all {
    txActorPc == "set_sleep",
    if (txQCount == 0 and not(txClosed) and not(txAbort)) all {
      txActorPc' = "parked",
      txSleeping' = txSleeping,
      txWakeTokens' = txWakeTokens,
    } else all {
      txActorPc' = "active",
      txSleeping' = 0,
      txWakeTokens' = 0,
    },
    txClosed' = txClosed, txAbort' = txAbort, txQCount' = txQCount,
    txFlushedCount' = txFlushedCount, txRecycledCount' = txRecycledCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txProdPc' = txProdPc, txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // Native Actor mailbox-take-deadline! consumes a buffered 'tx-wake token
  action txActorWakeFromMailbox: bool = all {
    txActorPc == "parked",
    txWakeTokens > 0,
    txWakeTokens' = 0,
    txSleeping' = 0,
    txActorPc' = "active",
    txClosed' = txClosed, txAbort' = txAbort, txQCount' = txQCount,
    txFlushedCount' = txFlushedCount, txRecycledCount' = txRecycledCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txProdPc' = txProdPc, txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txActorExit: bool = all {
    txActorPc == "active",
    txAbort or (txClosed and txQCount == 0),
    txRecycledCount' = txRecycledCount + txQCount,
    txQCount' = 0,
    txDone' = true,
    txActorPc' = "exited",
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = 0,
    txWakeTokens' = 0, txFlushedCount' = txFlushedCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txProdPc' = txProdPc, txCloserPc' = txCloserPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  // ---- Part A Actions: Concurrent Closers (Graceful vs. Abortive + Double-Close) ----

  action txCloserSwapClose(c: TxCloserId, isAbort: bool): bool = all {
    txCloserPc.get(c) == "idle",
    txAbort' = (txAbort or isAbort),
    txClosed' = true,
    // Always wake sleeping TX actor (single-winner CAS 1->0)
    if (txSleeping == 1) all {
      txSleeping' = 0,
      txWakeTokens' = txWakeTokens + 1,
    } else all {
      txSleeping' = txSleeping,
      txWakeTokens' = txWakeTokens,
    },
    if (not(txClosed)) all {
      txCloserWinner' = c,
      txCloserPc' = txCloserPc.set(c, "swapped_close"),
      txInflightDone' = (txInflightDone or (txInflight == 0)),
    } else all {
      // Second closer MUST NOT steal graceful queue!
      txCloserWinner' = txCloserWinner,
      txCloserPc' = txCloserPc.set(c, "second_done"),
      txInflightDone' = txInflightDone,
    },
    txQCount' = txQCount, txFlushedCount' = txFlushedCount,
    txRecycledCount' = txRecycledCount, txInflight' = txInflight,
    txDone' = txDone, txActorPc' = txActorPc, txProdPc' = txProdPc,
    txDrainCount' = txDrainCount, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txCloserAwaitInflight(c: TxCloserId): bool = all {
    txCloserPc.get(c) == "swapped_close",
    txInflightDone,
    txCloserPc' = txCloserPc.set(c, "waiting_tx_done"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txQCount' = txQCount,
    txFlushedCount' = txFlushedCount, txRecycledCount' = txRecycledCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txActorPc' = txActorPc, txProdPc' = txProdPc,
    txCloserWinner' = txCloserWinner, txDrainCount' = txDrainCount,
    txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    txDoubleCloseStoleQueue' = txDoubleCloseStoleQueue,
    keepSlab,
  }

  action txCloserFinalDrain(c: TxCloserId): bool = all {
    txCloserPc.get(c) == "waiting_tx_done",
    txAbort or txDone,
    txDoubleCloseStoleQueue' = (txDoubleCloseStoleQueue or (not(txAbort) and not(txDone) and txQCount > 0)),
    txRecycledCount' = txRecycledCount + txQCount,
    txQCount' = 0,
    txDrainCount' = txDrainCount + 1,
    txCloserPc' = txCloserPc.set(c, "drained"),
    txClosed' = txClosed, txAbort' = txAbort, txSleeping' = txSleeping,
    txWakeTokens' = txWakeTokens, txFlushedCount' = txFlushedCount,
    txInflight' = txInflight, txInflightDone' = txInflightDone,
    txDone' = txDone, txActorPc' = txActorPc, txProdPc' = txProdPc,
    txCloserWinner' = txCloserWinner, txTotalEnqueued' = txTotalEnqueued,
    txLateEnqueueAfterInflightDone' = txLateEnqueueAfterInflightDone,
    keepSlab,
  }

  // ---- Part B Actions: Zero-Condvar Inline-Atomic Slab Stage ----

  action slabProdEnter(p: int): bool = all {
    slabProdPc.get(p) == "idle",
    slabLiveCount' = slabLiveCount + 1,
    slabMinLiveSeen' = if (slabLiveCount + 1 < slabMinLiveSeen) slabLiveCount + 1 else slabMinLiveSeen,
    slabProdPc' = slabProdPc.set(p, "inc_live"),
    slabClosed' = slabClosed, slabStaged' = slabStaged,
    slabCountSlot' = slabCountSlot, slabExpectedSlot' = slabExpectedSlot,
    slabReadyPosted' = slabReadyPosted, slabStolen' = slabStolen,
    slabReleased' = slabReleased, slabStealWinners' = slabStealWinners,
    slabConsPc' = slabConsPc, slabPurgeDone' = slabPurgeDone,
    keepTx,
  }

  action slabProdCasPush(p: int): bool = all {
    slabProdPc.get(p) == "inc_live",
    if (slabClosed) all {
      // Closed! Roll back liveCount & immediately release slab (0 leaks!)
      slabLiveCount' = slabLiveCount - 1,
      slabMinLiveSeen' = if (slabLiveCount - 1 < slabMinLiveSeen) slabLiveCount - 1 else slabMinLiveSeen,
      slabReleased' = slabReleased + 1,
      slabStaged' = slabStaged,
      slabProdPc' = slabProdPc.set(p, "done"),
    } else all {
      slabLiveCount' = slabLiveCount,
      slabMinLiveSeen' = slabMinLiveSeen,
      slabReleased' = slabReleased,
      slabStaged' = slabStaged + 1,
      slabProdPc' = slabProdPc.set(p, "cas_pushed"),
    },
    slabClosed' = slabClosed, slabCountSlot' = slabCountSlot,
    slabExpectedSlot' = slabExpectedSlot, slabReadyPosted' = slabReadyPosted,
    slabStolen' = slabStolen, slabStealWinners' = slabStealWinners,
    slabConsPc' = slabConsPc, slabPurgeDone' = slabPurgeDone,
    keepTx,
  }

  action slabProdIncCountAndSignal(p: int): bool = all {
    slabProdPc.get(p) == "cas_pushed",
    slabCountSlot' = slabCountSlot + 1,
    slabReadyPosted' = (slabReadyPosted or (slabExpectedSlot > 0 and slabCountSlot + 1 >= slabExpectedSlot)),
    slabProdPc' = slabProdPc.set(p, "done"),
    slabClosed' = slabClosed, slabStaged' = slabStaged,
    slabExpectedSlot' = slabExpectedSlot, slabLiveCount' = slabLiveCount,
    slabStolen' = slabStolen, slabReleased' = slabReleased,
    slabStealWinners' = slabStealWinners, slabConsPc' = slabConsPc,
    slabPurgeDone' = slabPurgeDone, slabMinLiveSeen' = slabMinLiveSeen,
    keepTx,
  }

  action slabConsSetExpected: bool = all {
    slabConsPc == "idle",
    slabExpectedSlot' = SLAB_EXPECTED,
    slabConsPc' = "set_exp",
    slabClosed' = slabClosed, slabStaged' = slabStaged,
    slabCountSlot' = slabCountSlot, slabReadyPosted' = slabReadyPosted,
    slabLiveCount' = slabLiveCount, slabStolen' = slabStolen,
    slabReleased' = slabReleased, slabStealWinners' = slabStealWinners,
    slabProdPc' = slabProdPc, slabPurgeDone' = slabPurgeDone,
    slabMinLiveSeen' = slabMinLiveSeen,
    keepTx,
  }

  action slabConsDekkerCheck: bool = all {
    slabConsPc == "set_exp",
    slabConsPc' = if (slabClosed or slabCountSlot >= SLAB_EXPECTED) "ready_to_steal" else "waiting",
    slabClosed' = slabClosed, slabStaged' = slabStaged,
    slabCountSlot' = slabCountSlot, slabExpectedSlot' = slabExpectedSlot,
    slabReadyPosted' = slabReadyPosted, slabLiveCount' = slabLiveCount,
    slabStolen' = slabStolen, slabReleased' = slabReleased,
    slabStealWinners' = slabStealWinners, slabProdPc' = slabProdPc,
    slabPurgeDone' = slabPurgeDone, slabMinLiveSeen' = slabMinLiveSeen,
    keepTx,
  }

  action slabConsWakeOrTimeout: bool = all {
    slabConsPc == "waiting",
    // Wakes on readyPosted OR on bounded deadline timeout
    slabConsPc' = "ready_to_steal",
    slabClosed' = slabClosed, slabStaged' = slabStaged,
    slabCountSlot' = slabCountSlot, slabExpectedSlot' = slabExpectedSlot,
    slabReadyPosted' = slabReadyPosted, slabLiveCount' = slabLiveCount,
    slabStolen' = slabStolen, slabReleased' = slabReleased,
    slabStealWinners' = slabStealWinners, slabProdPc' = slabProdPc,
    slabPurgeDone' = slabPurgeDone, slabMinLiveSeen' = slabMinLiveSeen,
    keepTx,
  }

  action slabConsSteal: bool = all {
    slabConsPc == "ready_to_steal",
    if (not(slabClosed)) all {
      slabClosed' = true,
      slabStolen' = slabStolen + slabStaged,
      slabLiveCount' = slabLiveCount - slabStaged,
      slabMinLiveSeen' = if (slabLiveCount - slabStaged < slabMinLiveSeen) slabLiveCount - slabStaged else slabMinLiveSeen,
      slabStaged' = 0,
      slabStealWinners' = slabStealWinners + 1,
      slabReadyPosted' = true,
    } else all {
      slabClosed' = slabClosed,
      slabStolen' = slabStolen,
      slabLiveCount' = slabLiveCount,
      slabMinLiveSeen' = slabMinLiveSeen,
      slabStaged' = slabStaged,
      slabStealWinners' = slabStealWinners,
      slabReadyPosted' = true,
    },
    slabConsPc' = "stolen",
    slabReleased' = slabReleased,
    slabCountSlot' = slabCountSlot, slabExpectedSlot' = slabExpectedSlot,
    slabProdPc' = slabProdPc, slabPurgeDone' = slabPurgeDone,
    keepTx,
  }

  action slabPurge: bool = all {
    not(slabPurgeDone),
    slabPurgeDone' = true,
    if (not(slabClosed)) all {
      slabClosed' = true,
      slabReleased' = slabReleased + slabStaged,
      slabLiveCount' = slabLiveCount - slabStaged,
      slabMinLiveSeen' = if (slabLiveCount - slabStaged < slabMinLiveSeen) slabLiveCount - slabStaged else slabMinLiveSeen,
      slabStaged' = 0,
      slabStealWinners' = slabStealWinners + 1,
      slabReadyPosted' = true,
    } else all {
      slabClosed' = slabClosed,
      slabReleased' = slabReleased,
      slabLiveCount' = slabLiveCount,
      slabMinLiveSeen' = slabMinLiveSeen,
      slabStaged' = slabStaged,
      slabStealWinners' = slabStealWinners,
      slabReadyPosted' = true,
    },
    slabCountSlot' = slabCountSlot, slabExpectedSlot' = slabExpectedSlot,
    slabStolen' = slabStolen, slabProdPc' = slabProdPc, slabConsPc' = slabConsPc,
    keepTx,
  }

  action stutter = all { keepTx, keepSlab }

  action step = any {
    nondet p = oneOf(TX_PRODS)
    any {
      txProdEnter(p),
      txProdCheckClosed(p),
      txProdEnqueue(p),
      txProdPostCheck(p),
      txProdWakeCas(p),
      txProdSendWake(p),
      txProdExit(p),
    },
    txActorFlushOne,
    txActorPrepareSleep,
    txActorDekkerRecheck,
    txActorWakeFromMailbox,
    txActorExit,
    nondet c = oneOf(TX_CLOSERS)
    nondet ab = oneOf(Set(false, true))
    any {
      txCloserSwapClose(c, ab),
      txCloserAwaitInflight(c),
      txCloserFinalDrain(c),
    },
    nondet sp = oneOf(SLAB_PRODS)
    any {
      slabProdEnter(sp),
      slabProdCasPush(sp),
      slabProdIncCountAndSignal(sp),
    },
    slabConsSetExpected,
    slabConsDekkerCheck,
    slabConsWakeOrTimeout,
    slabConsSteal,
    slabPurge,
    stutter,
  }

  // ---- Concurrent Interleaving Invariants ----

  // 1. No lost TX wakeup: if TX Actor is parked AND queue is non-empty (or closed),
  //    either a 'tx-wake token is already in the mailbox, OR a producer/closer is on its way
  //    to check/send a wake token!
  val NoLostTxWakeup: bool =
    (txActorPc == "parked" and (txQCount > 0 or txClosed)) implies (
      txWakeTokens > 0 or
      TX_PRODS.exists(p => txProdPc.get(p).in(Set("enqueued", "need_wake_cas", "need_send_wake")))
    )

  // 2. No wake storm: buffered Actor mailbox tokens stay strictly bounded by 1 + in-flight wake winners
  val BoundedWakeTokens: bool =
    txWakeTokens <= 2

  // 3. Pre-close inflight fence: no producer ever calls lf-queue-enqueue! after inflightDone is posted
  val NoLateEnqueueAfterInflightDone: bool =
    not(txLateEnqueueAfterInflightDone)

  // 4. Exact-once closer drain & zero double-close queue theft (RT-26)
  val ExactOnceDrainNoQueueTheft: bool =
    txDrainCount <= 1 and not(txDoubleCloseStoleQueue)

  // 5. TX item conservation: enqueued == queued + flushed + recycled
  val TxItemConservation: bool =
    txTotalEnqueued == txQCount + txFlushedCount + txRecycledCount

  // 6. Slab-stage liveCount NEVER dips negative at ANY interleaving
  val NoNegativeSlabLiveCount: bool =
    slabLiveCount >= 0 and slabMinLiveSeen >= 0

  // 7. Single-winner atomic Treiber steal/purge
  val SingleWinnerSlabSteal: bool =
    slabStealWinners <= 1

  // 8. No lost slab ready wakeup: if consumer is waiting AND >= SLAB_EXPECTED slabs have
  //    completed countSlot++, readyPosted MUST already be true!
  val NoLostSlabReadyWakeup: bool =
    (slabConsPc == "waiting" and slabCountSlot >= SLAB_EXPECTED) implies slabReadyPosted

  val Safety: bool = all {
    NoLostTxWakeup,
    BoundedWakeTokens,
    NoLateEnqueueAfterInflightDone,
    ExactOnceDrainNoQueueTheft,
    TxItemConservation,
    NoNegativeSlabLiveCount,
    SingleWinnerSlabSteal,
    NoLostSlabReadyWakeup,
  }

  // ---- 4 Deterministic Adversarial Interleaving Tests ----

  // Test 1: Producer enqueues right between TX Actor's `set_sleep` and `DekkerRecheck`
  // -> single-winner CAS claims 1->0 and delivers token; zero lost wakeup, TX actor flushes item!
  run dekkerSleepVsProducerRaceTest = {
    init
      .then(txActorPrepareSleep)
      .then(txProdEnter(1))
      .then(txProdCheckClosed(1))
      .then(txProdEnqueue(1))
      .then(txProdPostCheck(1))
      .then(txProdWakeCas(1))
      .then(txProdSendWake(1))
      .then(txProdExit(1))
      .then(txActorDekkerRecheck)
      .then(txActorFlushOne)
      .then(all { assert(txFlushedCount == 1), assert(txQCount == 0), assert(Safety), stutter })
  }

  // Test 2: Double graceful close (`RT-26`) while 2 items are queued
  // -> second closer exits without stealing queue; TX Actor flushes both items; first closer drains cleanly!
  run doubleGracefulClosePreservesQueueTest = {
    init
      .then(txProdEnter(1))
      .then(txProdCheckClosed(1))
      .then(txProdEnqueue(1))
      .then(txProdPostCheck(1))
      .then(txProdWakeCas(1))
      .then(txProdExit(1))
      .then(txProdEnter(2))
      .then(txProdCheckClosed(2))
      .then(txProdEnqueue(2))
      .then(txProdPostCheck(2))
      .then(txProdWakeCas(2))
      .then(txProdExit(2))
      .then(txCloserSwapClose(1, false))
      .then(txCloserSwapClose(2, false))
      .then(txCloserAwaitInflight(1))
      .then(txActorFlushOne)
      .then(txActorFlushOne)
      .then(txActorExit)
      .then(txCloserFinalDrain(1))
      .then(all {
        assert(txFlushedCount == 2),
        assert(txRecycledCount == 0),
        assert(txDrainCount == 1),
        assert(Safety),
        stutter,
      })
  }

  // Test 3: Producer observes open before close, then closer swaps closed while producer is in flight
  // -> closer waits on inflightDone until producer finishes enqueue+exit; late producer after close rejects cleanly!
  run closeVsInflightProducerAndLateRejectTest = {
    init
      .then(txProdEnter(1))
      .then(txProdCheckClosed(1))
      .then(txCloserSwapClose(1, true))
      .then(txProdEnter(2))
      .then(txProdCheckClosed(2))
      .then(txProdExit(2))
      .then(txProdEnqueue(1))
      .then(txProdPostCheck(1))
      .then(txProdWakeCas(1))
      .then(txProdExit(1))
      .then(txCloserAwaitInflight(1))
      .then(txCloserFinalDrain(1))
      .then(all {
        assert(txInflight == 0),
        assert(txInflightDone),
        assert(txQCount == 0),
        assert(txRecycledCount == 1),
        assert(Safety),
        stutter,
      })
  }

  // Test 4: Slab stage consumer `take!` races against 2 concurrent producers + 1 late producer + purger
  // -> Dekker ready wakeup fires, consumer wins single steal, late producer rolls back liveCount with zero dip & zero leak!
  run slabStageDekkerWakeAndLateArrivalReleaseTest = {
    init
      .then(slabProdEnter(1))
      .then(slabProdCasPush(1))
      .then(slabConsSetExpected)
      .then(slabConsDekkerCheck)
      .then(slabProdIncCountAndSignal(1))
      .then(slabProdEnter(2))
      .then(slabProdCasPush(2))
      .then(slabProdEnter(3))
      .then(slabProdIncCountAndSignal(2))
      .then(slabConsWakeOrTimeout)
      .then(slabConsSteal)
      .then(slabPurge)
      .then(slabProdCasPush(3))
      .then(all {
        assert(slabReadyPosted),
        assert(slabStolen == 2),
        assert(slabReleased == 1),
        assert(slabLiveCount == 0),
        assert(slabMinLiveSeen == 0),
        assert(slabStealWinners == 1),
        assert(Safety),
        stutter,
      })
  }
}
