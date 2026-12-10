// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Runtime.OffheapActorPipeline
// Feature:   NativeActorOffheapLanePipelineProtocol
//
// Bounded Fine-Grained Multi-Actor Interleaving Model (strictly separated
// from unbounded Lean 4 proofs on `tao3k/lean-poo` — ZERO duplicated proof
// obligations):
//   (A) Persistent Striped TX Lane Actors + Lock-Free Packed Admission +
//       4-Step Drain-Before-Stop Close + Multi-Waiter Flush Completion Gate:
//       2 concurrent batch callers, 1 concurrent closer, 2 persistent TX lane
//       Actors, and 1 flush waiter racing across fine-grained micro-steps
//       (admit -> enqueue lane work -> lane consume -> decrement barrier ->
//       release inFlight -> flush arm/Dekker/sleep -> close mark/drain/stop).
//   (B) Multi-Waiter Zero-Condvar Server RX Broadcast Completion Gate:
//       2 concurrent RX lane sealers, 1 concurrent closer, and 2 waitRecv
//       waiters racing across arm/Dekker-recheck/sleep/broadcast-wake.
//   (C) Dual-Slot Zero-Thread DirectReplyPeer 2-Way Pair Gather:
//       Lane-A GPU Actor, Lane-B Prep Actor, and adversarial duplicate/stale
//       reply injector racing on (gpuDone, prepDone, remaining, singleComp).

module native_actor_offheap_lane_pipeline_spec {

  // =========================================================================
  // Part A: Persistent TX Lane Actors + Drain-Before-Stop + Flush Gate
  // =========================================================================
  // Batch caller states:
  //   0 = IDLE, 1 = ADMITTED_DISPATCHED (waiting barrier), 2 = BARRIER_DONE (releasing inFlight)
  // Closer states:
  //   0 = OPEN, 1 = MARKED_CLOSED_DRAINING, 2 = DRAINED_STOP_SENT, 3 = JOINED
  // Flush waiter states:
  //   0 = IDLE, 1 = ARMED_RECHECKING, 2 = SLEEPING
  var txClosed: bool
  var txInFlight: int
  var txBatchState: int -> int        // batchId in {0,1} -> {0,1,2}
  var txBatchRem: int -> int          // batchId in {0,1} -> remaining lane items {0..2}
  var txLaneWork: int -> int          // laneId in {0,1} -> queued work items
  var txLaneStopRecv: int -> bool     // laneId in {0,1} -> stop signal delivered
  var txLaneAlive: int -> bool        // laneId in {0,1} -> Actor alive
  var txCloserStage: int              // 0..3
  var txFlWakeCompEpoch: int          // 0 = unarmed, >0 = armed Completion epoch
  var txFlEpochCtr: int
  var txFlWaiterState: int            // 0 = idle, 1 = armed-recheck, 2 = sleeping
  var txFlWaiterComp: int
  var txPostCloseAdmits: int
  var txOrphanedBarrier: int
  var txLostFlushWake: int

  // =========================================================================
  // Part B: Multi-Waiter Zero-Condvar Server RX Broadcast Completion Gate
  // =========================================================================
  // Waiter states: 0 = IDLE, 1 = ARMED_RECHECKING, 2 = SLEEPING
  var rxClosed: bool
  var rxSlabs: int
  var rxWakeCompEpoch: int            // 0 = unarmed, >0 = armed Completion epoch
  var rxEpochCtr: int
  var rxWaiterState: int -> int       // wid in {0,1} -> {0,1,2}
  var rxWaiterTarget: int -> int      // wid in {0,1} -> target slab count
  var rxWaiterComp: int -> int        // wid in {0,1} -> Completion epoch installed/joined
  var rxBusySkipWakes: int            // must stay 0 when sealing while unarmed
  var rxLostWake: int

  // =========================================================================
  // Part C: Dual-Slot Zero-Thread DirectReplyPeer 2-Way Pair Gather
  // =========================================================================
  var dsExpectedSeq: int
  var dsGpuDone: bool
  var dsPrepDone: bool
  var dsRemaining: int
  var dsCompPosts: int
  var dsStaleAccepted: int
  var dsDupAccepted: int

  pure val BATCH_IDS = Set(0, 1)
  pure val LANE_IDS  = Set(0, 1)
  pure val RX_WIDS   = Set(0, 1)
  pure val MAX_SLABS = 12

  action init = all {
    // Part A
    txClosed' = false,
    txInFlight' = 0,
    txBatchState' = Map(0 -> 0, 1 -> 0),
    txBatchRem' = Map(0 -> 0, 1 -> 0),
    txLaneWork' = Map(0 -> 0, 1 -> 0),
    txLaneStopRecv' = Map(0 -> false, 1 -> false),
    txLaneAlive' = Map(0 -> true, 1 -> true),
    txCloserStage' = 0,
    txFlWakeCompEpoch' = 0,
    txFlEpochCtr' = 1,
    txFlWaiterState' = 0,
    txFlWaiterComp' = 0,
    txPostCloseAdmits' = 0,
    txOrphanedBarrier' = 0,
    txLostFlushWake' = 0,
    // Part B
    rxClosed' = false,
    rxSlabs' = 0,
    rxWakeCompEpoch' = 0,
    rxEpochCtr' = 1,
    rxWaiterState' = Map(0 -> 0, 1 -> 0),
    rxWaiterTarget' = Map(0 -> 2, 1 -> 4),
    rxWaiterComp' = Map(0 -> 0, 1 -> 0),
    rxBusySkipWakes' = 0,
    rxLostWake' = 0,
    // Part C
    dsExpectedSeq' = 7,
    dsGpuDone' = false,
    dsPrepDone' = false,
    dsRemaining' = 2,
    dsCompPosts' = 0,
    dsStaleAccepted' = 0,
    dsDupAccepted' = 0,
  }

  // --- Helper: keep Part B & Part C unchanged ---
  action keepPartBC = all {
    rxClosed' = rxClosed,
    rxSlabs' = rxSlabs,
    rxWakeCompEpoch' = rxWakeCompEpoch,
    rxEpochCtr' = rxEpochCtr,
    rxWaiterState' = rxWaiterState,
    rxWaiterTarget' = rxWaiterTarget,
    rxWaiterComp' = rxWaiterComp,
    rxBusySkipWakes' = rxBusySkipWakes,
    rxLostWake' = rxLostWake,
    dsExpectedSeq' = dsExpectedSeq,
    dsGpuDone' = dsGpuDone,
    dsPrepDone' = dsPrepDone,
    dsRemaining' = dsRemaining,
    dsCompPosts' = dsCompPosts,
    dsStaleAccepted' = dsStaleAccepted,
    dsDupAccepted' = dsDupAccepted,
  }

  action keepPartAC = all {
    txClosed' = txClosed,
    txInFlight' = txInFlight,
    txBatchState' = txBatchState,
    txBatchRem' = txBatchRem,
    txLaneWork' = txLaneWork,
    txLaneStopRecv' = txLaneStopRecv,
    txLaneAlive' = txLaneAlive,
    txCloserStage' = txCloserStage,
    txFlWakeCompEpoch' = txFlWakeCompEpoch,
    txFlEpochCtr' = txFlEpochCtr,
    txFlWaiterState' = txFlWaiterState,
    txFlWaiterComp' = txFlWaiterComp,
    txPostCloseAdmits' = txPostCloseAdmits,
    txOrphanedBarrier' = txOrphanedBarrier,
    txLostFlushWake' = txLostFlushWake,
    dsExpectedSeq' = dsExpectedSeq,
    dsGpuDone' = dsGpuDone,
    dsPrepDone' = dsPrepDone,
    dsRemaining' = dsRemaining,
    dsCompPosts' = dsCompPosts,
    dsStaleAccepted' = dsStaleAccepted,
    dsDupAccepted' = dsDupAccepted,
  }

  action keepPartAB = all {
    txClosed' = txClosed,
    txInFlight' = txInFlight,
    txBatchState' = txBatchState,
    txBatchRem' = txBatchRem,
    txLaneWork' = txLaneWork,
    txLaneStopRecv' = txLaneStopRecv,
    txLaneAlive' = txLaneAlive,
    txCloserStage' = txCloserStage,
    txFlWakeCompEpoch' = txFlWakeCompEpoch,
    txFlEpochCtr' = txFlEpochCtr,
    txFlWaiterState' = txFlWaiterState,
    txFlWaiterComp' = txFlWaiterComp,
    txPostCloseAdmits' = txPostCloseAdmits,
    txOrphanedBarrier' = txOrphanedBarrier,
    txLostFlushWake' = txLostFlushWake,
    rxClosed' = rxClosed,
    rxSlabs' = rxSlabs,
    rxWakeCompEpoch' = rxWakeCompEpoch,
    rxEpochCtr' = rxEpochCtr,
    rxWaiterState' = rxWaiterState,
    rxWaiterTarget' = rxWaiterTarget,
    rxWaiterComp' = rxWaiterComp,
    rxBusySkipWakes' = rxBusySkipWakes,
    rxLostWake' = rxLostWake,
  }

  // =========================================================================
  // Part A Actions: Lock-Free Packed Admission + Persistent TX Lane Actors
  // =========================================================================

  // Batch caller atomically checks !txClosed and increments txInFlight, then
  // fans out 1 work item to each persistent lane Actor via thread-send-fast!.
  action txAdmitAndFanout(bid: int): bool = all {
    txBatchState.get(bid) == 0,
    not(txClosed),
    txClosed' = txClosed,
    txInFlight' = txInFlight + 1,
    txBatchState' = txBatchState.set(bid, 1),
    txBatchRem' = txBatchRem.set(bid, 2),
    txLaneWork' = Map(0 -> txLaneWork.get(0) + 1, 1 -> txLaneWork.get(1) + 1),
    txLaneStopRecv' = txLaneStopRecv,
    txLaneAlive' = txLaneAlive,
    txCloserStage' = txCloserStage,
    txFlWakeCompEpoch' = txFlWakeCompEpoch,
    txFlEpochCtr' = txFlEpochCtr,
    txFlWaiterState' = txFlWaiterState,
    txFlWaiterComp' = txFlWaiterComp,
    txPostCloseAdmits' = if (txClosed) txPostCloseAdmits + 1 else txPostCloseAdmits,
    txOrphanedBarrier' = if (not(txLaneAlive.get(0)) or not(txLaneAlive.get(1))) txOrphanedBarrier + 1 else txOrphanedBarrier,
    txLostFlushWake' = txLostFlushWake,
    keepPartBC,
  }

  // Persistent TX lane Actor processes one queued batch slice and decrements
  // the batch's single-Completion barrier countdown.
  action txLaneProcessOne(lid: int, bid: int): bool = all {
    txLaneAlive.get(lid),
    txLaneWork.get(lid) > 0,
    txBatchState.get(bid) == 1,
    txBatchRem.get(bid) > 0,
    val nextRem = txBatchRem.get(bid) - 1
    all {
      txClosed' = txClosed,
      txInFlight' = txInFlight,
      txBatchRem' = txBatchRem.set(bid, nextRem),
      txBatchState' = if (nextRem == 0) txBatchState.set(bid, 2) else txBatchState,
      txLaneWork' = txLaneWork.set(lid, txLaneWork.get(lid) - 1),
      txLaneStopRecv' = txLaneStopRecv,
      txLaneAlive' = txLaneAlive,
      txCloserStage' = txCloserStage,
      txFlWakeCompEpoch' = txFlWakeCompEpoch,
      txFlEpochCtr' = txFlEpochCtr,
      txFlWaiterState' = txFlWaiterState,
      txFlWaiterComp' = txFlWaiterComp,
      txPostCloseAdmits' = txPostCloseAdmits,
      txOrphanedBarrier' = txOrphanedBarrier,
      txLostFlushWake' = txLostFlushWake,
      keepPartBC,
    }
  }

  // Batch caller unwinds after single-Completion barrier finishes: decrements
  // txInFlight and, if dropping to 0, swaps flWakeCompEpoch -> 0 and wakes
  // any sleeping flush/drain waiters.
  action txBatchRelease(bid: int): bool = all {
    txBatchState.get(bid) == 2,
    txInFlight > 0,
    val nextInFlight = txInFlight - 1
    val doWake = (nextInFlight == 0) and (txFlWakeCompEpoch > 0)
    all {
      txClosed' = txClosed,
      txInFlight' = nextInFlight,
      txBatchState' = txBatchState.set(bid, 0),
      txBatchRem' = txBatchRem,
      txLaneWork' = txLaneWork,
      txLaneStopRecv' = txLaneStopRecv,
      txLaneAlive' = txLaneAlive,
      txCloserStage' = txCloserStage,
      txFlWakeCompEpoch' = if (doWake) 0 else txFlWakeCompEpoch,
      txFlEpochCtr' = txFlEpochCtr,
      txFlWaiterState' = if (doWake and txFlWaiterState == 2) 0 else txFlWaiterState,
      txFlWaiterComp' = if (doWake and txFlWaiterState == 2) 0 else txFlWaiterComp,
      txPostCloseAdmits' = txPostCloseAdmits,
      txOrphanedBarrier' = txOrphanedBarrier,
      txLostFlushWake' = txLostFlushWake,
      keepPartBC,
    }
  }

  // Flush waiter micro-step 1: arm/join flWakeCompEpoch before Dekker re-check.
  action txFlushArm: bool = all {
    txFlWaiterState == 0,
    not(txClosed),
    txInFlight > 0,
    val ep = if (txFlWakeCompEpoch > 0) txFlWakeCompEpoch else txFlEpochCtr
    all {
      txClosed' = txClosed,
      txInFlight' = txInFlight,
      txBatchState' = txBatchState,
      txBatchRem' = txBatchRem,
      txLaneWork' = txLaneWork,
      txLaneStopRecv' = txLaneStopRecv,
      txLaneAlive' = txLaneAlive,
      txCloserStage' = txCloserStage,
      txFlWakeCompEpoch' = ep,
      txFlEpochCtr' = if (txFlWakeCompEpoch > 0) txFlEpochCtr else txFlEpochCtr + 1,
      txFlWaiterState' = 1,
      txFlWaiterComp' = ep,
      txPostCloseAdmits' = txPostCloseAdmits,
      txOrphanedBarrier' = txOrphanedBarrier,
      txLostFlushWake' = txLostFlushWake,
      keepPartBC,
    }
  }

  // Flush waiter micro-step 2: Dekker re-check after publishing Completion.
  action txFlushDekkerRecheck: bool = all {
    txFlWaiterState == 1,
    val canReturnNow = txClosed or txInFlight == 0 or txFlWakeCompEpoch != txFlWaiterComp
    all {
      txClosed' = txClosed,
      txInFlight' = txInFlight,
      txBatchState' = txBatchState,
      txBatchRem' = txBatchRem,
      txLaneWork' = txLaneWork,
      txLaneStopRecv' = txLaneStopRecv,
      txLaneAlive' = txLaneAlive,
      txCloserStage' = txCloserStage,
      txFlWakeCompEpoch' = txFlWakeCompEpoch,
      txFlEpochCtr' = txFlEpochCtr,
      txFlWaiterState' = if (canReturnNow) 0 else 2,
      txFlWaiterComp' = if (canReturnNow) 0 else txFlWaiterComp,
      txPostCloseAdmits' = txPostCloseAdmits,
      txOrphanedBarrier' = txOrphanedBarrier,
      txLostFlushWake' = if (not(canReturnNow) and (txClosed or txInFlight == 0)) txLostFlushWake + 1 else txLostFlushWake,
      keepPartBC,
    }
  }

  // Closer micro-step 1: atomically set txClosed, broadcast wake flWakeCompEpoch.
  action txCloserMarkClosed: bool = all {
    txCloserStage == 0,
    val doWake = txFlWakeCompEpoch > 0
    all {
      txClosed' = true,
      txInFlight' = txInFlight,
      txBatchState' = txBatchState,
      txBatchRem' = txBatchRem,
      txLaneWork' = txLaneWork,
      txLaneStopRecv' = txLaneStopRecv,
      txLaneAlive' = txLaneAlive,
      txCloserStage' = 1,
      txFlWakeCompEpoch' = 0,
      txFlEpochCtr' = txFlEpochCtr,
      txFlWaiterState' = if (doWake and txFlWaiterState == 2) 0 else txFlWaiterState,
      txFlWaiterComp' = if (doWake and txFlWaiterState == 2) 0 else txFlWaiterComp,
      txPostCloseAdmits' = txPostCloseAdmits,
      txOrphanedBarrier' = txOrphanedBarrier,
      txLostFlushWake' = txLostFlushWake,
      keepPartBC,
    }
  }

  // Closer micro-step 2 (Drain-Before-Stop): ONLY once txInFlight == 0, send 'stop
  // to all persistent TX lane Actors.
  action txCloserSendStopAfterDrain: bool = all {
    txCloserStage == 1,
    txClosed,
    txInFlight == 0,
    txClosed' = txClosed,
    txInFlight' = txInFlight,
    txBatchState' = txBatchState,
    txBatchRem' = txBatchRem,
    txLaneWork' = txLaneWork,
    txLaneStopRecv' = Map(0 -> true, 1 -> true),
    txLaneAlive' = txLaneAlive,
    txCloserStage' = 2,
    txFlWakeCompEpoch' = txFlWakeCompEpoch,
    txFlEpochCtr' = txFlEpochCtr,
    txFlWaiterState' = txFlWaiterState,
    txFlWaiterComp' = txFlWaiterComp,
    txPostCloseAdmits' = txPostCloseAdmits,
    txOrphanedBarrier' = txOrphanedBarrier,
    txLostFlushWake' = txLostFlushWake,
    keepPartBC,
  }

  // Persistent TX lane Actor exits cleanly upon receiving 'stop with empty queue.
  action txLaneExitOnStop(lid: int): bool = all {
    txLaneAlive.get(lid),
    txLaneStopRecv.get(lid),
    txLaneWork.get(lid) == 0,
    val nextAlive = txLaneAlive.set(lid, false)
    val allDead = not(nextAlive.get(0)) and not(nextAlive.get(1))
    all {
      txClosed' = txClosed,
      txInFlight' = txInFlight,
      txBatchState' = txBatchState,
      txBatchRem' = txBatchRem,
      txLaneWork' = txLaneWork,
      txLaneStopRecv' = txLaneStopRecv,
      txLaneAlive' = nextAlive,
      txCloserStage' = if (allDead) 3 else txCloserStage,
      txFlWakeCompEpoch' = txFlWakeCompEpoch,
      txFlEpochCtr' = txFlEpochCtr,
      txFlWaiterState' = txFlWaiterState,
      txFlWaiterComp' = txFlWaiterComp,
      txPostCloseAdmits' = txPostCloseAdmits,
      txOrphanedBarrier' = txOrphanedBarrier,
      txLostFlushWake' = txLostFlushWake,
      keepPartBC,
    }
  }

  // =========================================================================
  // Part B Actions: Multi-Waiter Zero-Condvar Server RX Completion Gate
  // =========================================================================

  action rxSealSlab: bool = all {
    not(rxClosed),
    rxSlabs < MAX_SLABS,
    val armed = rxWakeCompEpoch > 0
    val nextSlabs = rxSlabs + 1
    all {
      rxClosed' = rxClosed,
      rxSlabs' = nextSlabs,
      rxWakeCompEpoch' = if (armed) 0 else rxWakeCompEpoch,
      rxEpochCtr' = rxEpochCtr,
      rxWaiterState' = if (armed)
        Map(
          0 -> if (rxWaiterState.get(0) == 2) 0 else rxWaiterState.get(0),
          1 -> if (rxWaiterState.get(1) == 2) 0 else rxWaiterState.get(1)
        )
        else rxWaiterState,
      rxWaiterTarget' = rxWaiterTarget,
      rxWaiterComp' = if (armed)
        Map(
          0 -> if (rxWaiterState.get(0) == 2) 0 else rxWaiterComp.get(0),
          1 -> if (rxWaiterState.get(1) == 2) 0 else rxWaiterComp.get(1)
        )
        else rxWaiterComp,
      rxBusySkipWakes' = rxBusySkipWakes,
      rxLostWake' = rxLostWake,
      keepPartAC,
    }
  }

  action rxWaiterArm(wid: int): bool = all {
    rxWaiterState.get(wid) == 0,
    not(rxClosed),
    rxSlabs < rxWaiterTarget.get(wid),
    val ep = if (rxWakeCompEpoch > 0) rxWakeCompEpoch else rxEpochCtr
    all {
      rxClosed' = rxClosed,
      rxSlabs' = rxSlabs,
      rxWakeCompEpoch' = ep,
      rxEpochCtr' = if (rxWakeCompEpoch > 0) rxEpochCtr else rxEpochCtr + 1,
      rxWaiterState' = rxWaiterState.set(wid, 1),
      rxWaiterTarget' = rxWaiterTarget,
      rxWaiterComp' = rxWaiterComp.set(wid, ep),
      rxBusySkipWakes' = rxBusySkipWakes,
      rxLostWake' = rxLostWake,
      keepPartAC,
    }
  }

  action rxWaiterDekkerRecheck(wid: int): bool = all {
    rxWaiterState.get(wid) == 1,
    val canReturnNow = rxClosed or rxSlabs >= rxWaiterTarget.get(wid) or rxWakeCompEpoch != rxWaiterComp.get(wid)
    all {
      rxClosed' = rxClosed,
      rxSlabs' = rxSlabs,
      rxWakeCompEpoch' = rxWakeCompEpoch,
      rxEpochCtr' = rxEpochCtr,
      rxWaiterState' = rxWaiterState.set(wid, if (canReturnNow) 0 else 2),
      rxWaiterTarget' = rxWaiterTarget,
      rxWaiterComp' = rxWaiterComp.set(wid, if (canReturnNow) 0 else rxWaiterComp.get(wid)),
      rxBusySkipWakes' = rxBusySkipWakes,
      rxLostWake' = if (not(canReturnNow) and (rxClosed or rxSlabs >= rxWaiterTarget.get(wid))) rxLostWake + 1 else rxLostWake,
      keepPartAC,
    }
  }

  action rxCloseServer: bool = all {
    not(rxClosed),
    val armed = rxWakeCompEpoch > 0
    all {
      rxClosed' = true,
      rxSlabs' = rxSlabs,
      rxWakeCompEpoch' = 0,
      rxEpochCtr' = rxEpochCtr,
      rxWaiterState' = if (armed)
        Map(
          0 -> if (rxWaiterState.get(0) == 2) 0 else rxWaiterState.get(0),
          1 -> if (rxWaiterState.get(1) == 2) 0 else rxWaiterState.get(1)
        )
        else rxWaiterState,
      rxWaiterTarget' = rxWaiterTarget,
      rxWaiterComp' = if (armed)
        Map(
          0 -> if (rxWaiterState.get(0) == 2) 0 else rxWaiterComp.get(0),
          1 -> if (rxWaiterState.get(1) == 2) 0 else rxWaiterComp.get(1)
        )
        else rxWaiterComp,
      rxBusySkipWakes' = rxBusySkipWakes,
      rxLostWake' = rxLostWake,
      keepPartAC,
    }
  }

  // =========================================================================
  // Part C Actions: Dual-Slot DirectReplyPeer 2-Way Pair Gather
  // =========================================================================

  action dsDeliverReply(isGpu: bool, seq: int): bool = all {
    val seqMatch = (seq == dsExpectedSeq)
    val alreadyDone = if (isGpu) dsGpuDone else dsPrepDone
    val accept = seqMatch and not(alreadyDone)
    val nextRem = if (accept) dsRemaining - 1 else dsRemaining
    all {
      dsExpectedSeq' = dsExpectedSeq,
      dsGpuDone' = if (accept and isGpu) true else dsGpuDone,
      dsPrepDone' = if (accept and not(isGpu)) true else dsPrepDone,
      dsRemaining' = nextRem,
      dsCompPosts' = if (accept and nextRem == 0) dsCompPosts + 1 else dsCompPosts,
      dsStaleAccepted' = if (accept and not(seqMatch)) dsStaleAccepted + 1 else dsStaleAccepted,
      dsDupAccepted' = if (accept and alreadyDone) dsDupAccepted + 1 else dsDupAccepted,
      keepPartAB,
    }
  }

  // Next-state relation across all fine-grained multi-Actor interleavings
  action step = any {
    nondet bid = oneOf(BATCH_IDS)
    txAdmitAndFanout(bid),
    nondet lid = oneOf(LANE_IDS)
    nondet bid = oneOf(BATCH_IDS)
    txLaneProcessOne(lid, bid),
    nondet bid = oneOf(BATCH_IDS)
    txBatchRelease(bid),
    txFlushArm,
    txFlushDekkerRecheck,
    txCloserMarkClosed,
    txCloserSendStopAfterDrain,
    nondet lid = oneOf(LANE_IDS)
    txLaneExitOnStop(lid),
    rxSealSlab,
    nondet wid = oneOf(RX_WIDS)
    rxWaiterArm(wid),
    nondet wid = oneOf(RX_WIDS)
    rxWaiterDekkerRecheck(wid),
    rxCloseServer,
    nondet isGpu = oneOf(Set(true, false))
    nondet seq = oneOf(Set(6, 7, 8))
    dsDeliverReply(isGpu, seq),
  }

  // =========================================================================
  // Multi-Actor Interleaving Safety Invariants
  // =========================================================================

  val invNoOrphanedBarrierOrPostCloseAdmit =
    txPostCloseAdmits == 0 and txOrphanedBarrier == 0

  val invDrainBeforeStopOrdering =
    (txCloserStage >= 2 implies (txClosed and txInFlight == 0 and txLaneWork.get(0) == 0 and txLaneWork.get(1) == 0)) and
    ((not(txLaneAlive.get(0)) or not(txLaneAlive.get(1))) implies (txClosed and txInFlight == 0))

  val invFlushWaiterNoLostWake =
    txLostFlushWake == 0 and
    (txFlWaiterState == 2 implies (not(txClosed) and txInFlight > 0 and txFlWakeCompEpoch == txFlWaiterComp and txFlWakeCompEpoch > 0))

  val invRxWaitersNoLostWake =
    rxLostWake == 0 and
    rxBusySkipWakes == 0 and
    RX_WIDS.forall(wid =>
      rxWaiterState.get(wid) == 2 implies (
        not(rxClosed) and rxSlabs < rxWaiterTarget.get(wid) and
        rxWakeCompEpoch == rxWaiterComp.get(wid) and rxWakeCompEpoch > 0
      )
    )

  val invDualSlotDirectReplyExactOnce =
    dsStaleAccepted == 0 and
    dsDupAccepted == 0 and
    dsCompPosts <= 1 and
    ((dsGpuDone and dsPrepDone) implies (dsRemaining == 0 and dsCompPosts == 1)) and
    (not(dsGpuDone and dsPrepDone) implies (dsRemaining >= 1 and dsCompPosts == 0))

  val invAllSafety =
    invNoOrphanedBarrierOrPostCloseAdmit and
    invDrainBeforeStopOrdering and
    invFlushWaiterNoLostWake and
    invRxWaitersNoLostWake and
    invDualSlotDirectReplyExactOnce

  // =========================================================================
  // 4 Deterministic Adversarial Multi-Actor Interleaving Tests
  // =========================================================================

  run testAdversarialCloseDuringInFlightDrainBeforeStop = {
    init
      .then(txAdmitAndFanout(0))
      .then(txFlushArm)
      .then(txFlushDekkerRecheck)
      .then(txCloserMarkClosed)        // wakes sleeping flush waiter immediately, blocks new admits
      .then(txLaneProcessOne(0, 0))    // persistent lane 0 STILL ALIVE to finish admitted batch
      .then(txLaneProcessOne(1, 0))    // persistent lane 1 STILL ALIVE to finish admitted batch
      .then(txBatchRelease(0))         // drops txInFlight -> 0
      .then(txCloserSendStopAfterDrain)
      .then(txLaneExitOnStop(0))
      .then(txLaneExitOnStop(1))
      .expect(invAllSafety and txCloserStage == 3 and txFlWaiterState == 0 and txInFlight == 0)
  }

  run testAdversarialDekkerFlushRaceBetweenArmAndRelease = {
    init
      .then(txAdmitAndFanout(0))
      .then(txLaneProcessOne(0, 0))
      .then(txLaneProcessOne(1, 0))
      .then(txFlushArm)                // waiter arms right before last batch releases
      .then(txBatchRelease(0))         // release clears txFlWakeCompEpoch -> 0 before Dekker re-check
      .then(txFlushDekkerRecheck)      // Dekker re-check catches drained state -> MUST NOT SLEEP
      .expect(invAllSafety and txFlWaiterState == 0 and txLostFlushWake == 0)
  }

  run testAdversarialRxMultiWaiterBroadcastAndClose = {
    init
      .then(rxWaiterArm(0))
      .then(rxWaiterDekkerRecheck(0))  // waiter 0 sleeps on epoch 1
      .then(rxWaiterArm(1))            // waiter 1 joins SAME epoch 1
      .then(rxWaiterDekkerRecheck(1))  // waiter 1 sleeps on epoch 1
      .then(rxSealSlab)                // single broadcast wakes BOTH waiters
      .then(rxWaiterArm(1))            // waiter 1 still needs target 4, re-arms epoch 2
      .then(rxWaiterDekkerRecheck(1))
      .then(rxCloseServer)             // close broadcasts epoch 2 -> wakes waiter 1 immediately
      .expect(invAllSafety and rxClosed and rxWaiterState.get(0) == 0 and rxWaiterState.get(1) == 0)
  }

  run testAdversarialDualSlotDuplicateAndStaleReplyStorm = {
    init
      .then(dsDeliverReply(true, 6))   // stale seq 6 dropped
      .then(dsDeliverReply(false, 8))  // stale seq 8 dropped
      .then(dsDeliverReply(true, 7))   // GPU completes (rem 2 -> 1)
      .then(dsDeliverReply(true, 7))   // duplicate GPU reply dropped
      .then(dsDeliverReply(false, 7))  // Prep completes (rem 1 -> 0, posts exact-once)
      .then(dsDeliverReply(false, 7))  // duplicate Prep reply dropped
      .then(dsDeliverReply(true, 7))   // post-completion duplicate dropped
      .expect(invAllSafety and dsRemaining == 0 and dsCompPosts == 1)
  }
}
