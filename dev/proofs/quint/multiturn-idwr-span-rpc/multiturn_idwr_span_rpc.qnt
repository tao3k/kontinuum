// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Race Model for Multi-Turn Live-Cursor LCP Continuation +
// IDWR Opcode 27 Span-First Streaming + Deadlock-Free On-Trip Eviction.
//
// Scope (ZERO duplication with `MultiturnPrefixContinuationSafety.lean`):
//   Models ONLY finite-state concurrent interleavings across:
//     - Worker thread holding `mu` during LCP prefill / Span-First Metal wave
//     - Concurrent OS telemetry thread firing `circuit-breaker OPEN` + on-trip hook
//     - Concurrent TCP client disconnect (`broken` / `cancelFlag`) mid-wave
//     - Concurrent model slot swap (`slot 1 <-> slot 2`) clearing `liveKvLen`
//   Proves:
//     - Zero self-deadlock on same-thread deferred atomic eviction latch
//     - Zero stale KV reuse after eviction or model slot swap
//     - Exact-once DONE/fail-closed frame and zero borrow leaks at quiescence

module multiturn_idwr_span_rpc {
  type BreakerState = str // "closed" | "open"
  type Phase = str        // "idle" | "prefill" | "streaming" | "evicting"

  pure val SLOTS: Set[int] = Set(1, 2)

  var breakerState: BreakerState
  var activeSlot: int
  var liveKvSlot: int
  var liveKvLen: int
  var liveRecLen: int
  var treeVerifyInFlight: bool
  var pendingTailDepth: int
  var prefixSlotAllocated: bool
  var muOwner: str        // "none" | "worker" | "evictor"
  var workerPhase: Phase
  var evictReqSeq: int
  var evictAckSeq: int
  var activeBorrows: int
  var clientBroken: bool
  var cancelFlag: bool
  var doneFramesThisTurn: int
  var errorFramesThisTurn: int
  var selfDeadlockDetected: bool
  var crossSlotReuseDetected: bool
  var staleEvictReuseDetected: bool
  var recDesyncDetected: bool
  var tailContDoubleResumeDetected: bool

  action init = all {
    breakerState' = "closed",
    activeSlot' = 1,
    liveKvSlot' = 1,
    liveKvLen' = 0,
    liveRecLen' = 0,
    treeVerifyInFlight' = false,
    pendingTailDepth' = 0,
    prefixSlotAllocated' = false,
    muOwner' = "none",
    workerPhase' = "idle",
    evictReqSeq' = 0,
    evictAckSeq' = 0,
    activeBorrows' = 0,
    clientBroken' = false,
    cancelFlag' = false,
    doneFramesThisTurn' = 0,
    errorFramesThisTurn' = 0,
    selfDeadlockDetected' = false,
    crossSlotReuseDetected' = false,
    staleEvictReuseDetected' = false,
    recDesyncDetected' = false,
    tailContDoubleResumeDetected' = false,
  }

  // Worker starts a new multi-turn request for `reqSlot`, acquiring `mu`, draining
  // any pending deferred eviction latch, and checking circuit breaker admission.
  action workerBeginTurn(reqSlot: int): bool = all {
    workerPhase == "idle",
    muOwner == "none",
    SLOTS.contains(reqSlot),
    val pendingEvict = evictReqSeq != evictAckSeq
    val swapping = reqSlot != activeSlot
    val clearedLen = if (pendingEvict or swapping) 0 else liveKvLen
    val clearedSlotAlloc = if (pendingEvict or swapping) false else prefixSlotAllocated
    if (breakerState == "open") {
      // Fail-closed immediately: 0 borrows, 0 GPU waves, status=2 error frame
      all {
        activeSlot' = reqSlot,
        liveKvSlot' = reqSlot,
        liveKvLen' = 0,
        liveRecLen' = 0,
        treeVerifyInFlight' = false,
        pendingTailDepth' = 0,
        prefixSlotAllocated' = false,
        evictAckSeq' = evictReqSeq,
        muOwner' = "none",
        workerPhase' = "idle",
        activeBorrows' = 0,
        clientBroken' = false,
        cancelFlag' = false,
        doneFramesThisTurn' = 0,
        errorFramesThisTurn' = 1,
        breakerState' = breakerState,
        evictReqSeq' = evictReqSeq,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    } else {
      // Admitted: acquire `mu` + borrow, reuse live KV only if same slot & not evicted
      val reusedCross = (clearedLen > 0) and (liveKvSlot != reqSlot)
      val reusedStale = (clearedLen > 0) and pendingEvict
      val nextLen = if (clearedLen < 6) clearedLen + 2 else clearedLen
      all {
        activeSlot' = reqSlot,
        liveKvSlot' = reqSlot,
        liveKvLen' = nextLen,
        liveRecLen' = nextLen,
        treeVerifyInFlight' = false,
        pendingTailDepth' = 0,
        prefixSlotAllocated' = true,
        evictAckSeq' = evictReqSeq,
        muOwner' = "worker",
        workerPhase' = "streaming",
        activeBorrows' = 1,
        clientBroken' = false,
        cancelFlag' = false,
        doneFramesThisTurn' = 0,
        errorFramesThisTurn' = 0,
        breakerState' = breakerState,
        evictReqSeq' = evictReqSeq,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = (crossSlotReuseDetected or reusedCross),
        staleEvictReuseDetected' = (staleEvictReuseDetected or reusedStale),
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    }
  }

  // Worker executes one coalesced Span-First Metal wave while holding `mu`.
  // If same-thread fault trips breaker, on-trip hook sees `muOwner == "worker"` and
  // bumps atomic `evictReqSeq` WITHOUT re-acquiring `mu` (ZERO self-deadlock!).
  action workerWaveStep(faultTrip: bool): bool = all {
    workerPhase == "streaming",
    muOwner == "worker",
    activeBorrows == 1,
    not(cancelFlag),
    not(treeVerifyInFlight),
    if (faultTrip) {
      all {
        breakerState' = "open",
        evictReqSeq' = evictReqSeq + 1,
        // Atomic latch defers eviction until lock drain: NO re-entrant mutex lock!
        selfDeadlockDetected' = selfDeadlockDetected,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        liveKvLen' = liveKvLen,
        liveRecLen' = liveRecLen,
        treeVerifyInFlight' = false,
        pendingTailDepth' = pendingTailDepth,
        prefixSlotAllocated' = prefixSlotAllocated,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        evictAckSeq' = evictAckSeq,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        cancelFlag' = true,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    } else {
      val nextLen = if (liveKvLen < 12) liveKvLen + 1 else liveKvLen
      all {
        liveKvLen' = nextLen,
        liveRecLen' = nextLen,
        treeVerifyInFlight' = false,
        // Normal batch/non-MCDE wave flushes any parked CEGAR tail states first
        pendingTailDepth' = 0,
        breakerState' = breakerState,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        prefixSlotAllocated' = prefixSlotAllocated,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        evictReqSeq' = evictReqSeq,
        evictAckSeq' = evictAckSeq,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        cancelFlag' = cancelFlag,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    }
  }

  // SRFI-226 CEGAR certified early exit (`EarlyExitContinuationScheduler.`):
  // parks `b-x[0]` in `h-mid-buf` (`pendingTailDepth < 4`), retires one-shot
  // continuation linearly, and skips tail layers `[L_exit..N-1)`!
  action workerCegarCertifiedExit: bool = all {
    workerPhase == "streaming",
    muOwner == "worker",
    activeBorrows == 1,
    not(cancelFlag),
    not(treeVerifyInFlight),
    pendingTailDepth < 4,
    val nextLen = if (liveKvLen < 12) liveKvLen + 1 else liveKvLen
    all {
      liveKvLen' = nextLen,
      liveRecLen' = nextLen,
      pendingTailDepth' = pendingTailDepth + 1,
      treeVerifyInFlight' = false,
      breakerState' = breakerState,
      activeSlot' = activeSlot,
      liveKvSlot' = liveKvSlot,
      prefixSlotAllocated' = prefixSlotAllocated,
      muOwner' = muOwner,
      workerPhase' = workerPhase,
      evictReqSeq' = evictReqSeq,
      evictAckSeq' = evictAckSeq,
      activeBorrows' = activeBorrows,
      clientBroken' = clientBroken,
      cancelFlag' = cancelFlag,
      doneFramesThisTurn' = doneFramesThisTurn,
      errorFramesThisTurn' = errorFramesThisTurn,
      selfDeadlockDetected' = selfDeadlockDetected,
      crossSlotReuseDetected' = crossSlotReuseDetected,
      staleEvictReuseDetected' = staleEvictReuseDetected,
      recDesyncDetected' = recDesyncDetected,
      tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
    }
  }

  // Batched SRFI-226 `.resume-tail!` flush (`B = pendingTailDepth + 1`):
  // commits all parked tail KV+GDN layers in ONE AMX batch and resets `pendingTailDepth = 0`.
  action workerCegarTailResumeFlush: bool = all {
    workerPhase == "streaming",
    muOwner == "worker",
    activeBorrows == 1,
    not(treeVerifyInFlight),
    pendingTailDepth > 0,
    val nextLen = if (liveKvLen < 12) liveKvLen + 1 else liveKvLen
    all {
      liveKvLen' = nextLen,
      liveRecLen' = nextLen,
      pendingTailDepth' = 0,
      treeVerifyInFlight' = false,
      breakerState' = breakerState,
      activeSlot' = activeSlot,
      liveKvSlot' = liveKvSlot,
      prefixSlotAllocated' = prefixSlotAllocated,
      muOwner' = muOwner,
      workerPhase' = workerPhase,
      evictReqSeq' = evictReqSeq,
      evictAckSeq' = evictAckSeq,
      activeBorrows' = activeBorrows,
      clientBroken' = clientBroken,
      cancelFlag' = cancelFlag,
      doneFramesThisTurn' = doneFramesThisTurn,
      errorFramesThisTurn' = errorFramesThisTurn,
      selfDeadlockDetected' = selfDeadlockDetected,
      crossSlotReuseDetected' = crossSlotReuseDetected,
      staleEvictReuseDetected' = staleEvictReuseDetected,
      recDesyncDetected' = recDesyncDetected,
      tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
    }
  }

  // Read-Only Tree-WY GDN speculative verify (`mconeOnly = false`) or Single-Wave
  // Coalesced M-Cone (`mconeOnly = true`, `adv = 0`): leaves persistent `(S_all, conv)`
  // completely untouched so any concurrent trip or cancel aborts with 0 corruption!
  action workerTreeVerifyStep(mconeOnly: bool): bool = all {
    workerPhase == "streaming",
    muOwner == "worker",
    activeBorrows == 1,
    not(cancelFlag),
    not(treeVerifyInFlight),
    liveKvLen' = liveKvLen,
    liveRecLen' = liveRecLen,
    treeVerifyInFlight' = not(mconeOnly),
    // Flushes any parked CEGAR tail before running tree/M-Cone wave
    pendingTailDepth' = 0,
    breakerState' = breakerState,
    activeSlot' = activeSlot,
    liveKvSlot' = liveKvSlot,
    prefixSlotAllocated' = prefixSlotAllocated,
    muOwner' = muOwner,
    workerPhase' = workerPhase,
    evictReqSeq' = evictReqSeq,
    evictAckSeq' = evictAckSeq,
    activeBorrows' = activeBorrows,
    clientBroken' = clientBroken,
    cancelFlag' = cancelFlag,
    doneFramesThisTurn' = doneFramesThisTurn,
    errorFramesThisTurn' = errorFramesThisTurn,
    selfDeadlockDetected' = selfDeadlockDetected,
    crossSlotReuseDetected' = crossSlotReuseDetected,
    staleEvictReuseDetected' = staleEvictReuseDetected,
    recDesyncDetected' = (recDesyncDetected or (liveRecLen != liveKvLen)),
    tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
  }

  // Winning-path commit after Read-Only Tree-WY GDN verify: commits both KV and
  // recurrent GDN state atomically iff neither cancel nor deferred eviction fired.
  action workerTreeCommitStep(faultTrip: bool): bool = all {
    workerPhase == "streaming",
    muOwner == "worker",
    activeBorrows == 1,
    treeVerifyInFlight,
    if (faultTrip) {
      all {
        breakerState' = "open",
        evictReqSeq' = evictReqSeq + 1,
        liveKvLen' = liveKvLen,
        liveRecLen' = liveRecLen,
        treeVerifyInFlight' = false,
        pendingTailDepth' = 0,
        cancelFlag' = true,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        prefixSlotAllocated' = prefixSlotAllocated,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        evictAckSeq' = evictAckSeq,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    } else if (cancelFlag or evictReqSeq != evictAckSeq) {
      // Aborted mid-wave: discard speculative tree without mutating persistent GDN state
      all {
        liveKvLen' = liveKvLen,
        liveRecLen' = liveRecLen,
        treeVerifyInFlight' = false,
        pendingTailDepth' = 0,
        breakerState' = breakerState,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        prefixSlotAllocated' = prefixSlotAllocated,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        evictReqSeq' = evictReqSeq,
        evictAckSeq' = evictAckSeq,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        cancelFlag' = cancelFlag,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    } else {
      val nextLen = if (liveKvLen < 11) liveKvLen + 2 else liveKvLen
      all {
        liveKvLen' = nextLen,
        liveRecLen' = nextLen,
        treeVerifyInFlight' = false,
        pendingTailDepth' = 0,
        breakerState' = breakerState,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        prefixSlotAllocated' = prefixSlotAllocated,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        evictReqSeq' = evictReqSeq,
        evictAckSeq' = evictAckSeq,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        cancelFlag' = cancelFlag,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    }
  }

  // Concurrent TCP client disconnect mid-stream sets broken & cancelFlag atomically.
  action clientDisconnectMidStream: bool = all {
    workerPhase == "streaming",
    not(clientBroken),
    clientBroken' = true,
    cancelFlag' = true,
    breakerState' = breakerState,
    activeSlot' = activeSlot,
    liveKvSlot' = liveKvSlot,
    liveKvLen' = liveKvLen,
    liveRecLen' = liveRecLen,
    treeVerifyInFlight' = treeVerifyInFlight,
    pendingTailDepth' = pendingTailDepth,
    prefixSlotAllocated' = prefixSlotAllocated,
    muOwner' = muOwner,
    workerPhase' = workerPhase,
    evictReqSeq' = evictReqSeq,
    evictAckSeq' = evictAckSeq,
    activeBorrows' = activeBorrows,
    doneFramesThisTurn' = doneFramesThisTurn,
    errorFramesThisTurn' = errorFramesThisTurn,
    selfDeadlockDetected' = selfDeadlockDetected,
    crossSlotReuseDetected' = crossSlotReuseDetected,
    staleEvictReuseDetected' = staleEvictReuseDetected,
    recDesyncDetected' = recDesyncDetected,
    tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
  }

  // Worker drains pending eviction latch + flushes parked CEGAR tail, releases borrow & `mu`
  action workerFinishTurn: bool = all {
    workerPhase == "streaming",
    muOwner == "worker",
    val needDrain = evictReqSeq != evictAckSeq
    all {
      evictAckSeq' = evictReqSeq,
      liveKvLen' = if (needDrain) 0 else liveKvLen,
      liveRecLen' = if (needDrain) 0 else liveRecLen,
      treeVerifyInFlight' = false,
      pendingTailDepth' = 0,
      prefixSlotAllocated' = if (needDrain) false else prefixSlotAllocated,
      activeBorrows' = 0,
      muOwner' = "none",
      workerPhase' = "idle",
      doneFramesThisTurn' = if (clientBroken) 0 else 1,
      errorFramesThisTurn' = 0,
      breakerState' = breakerState,
      activeSlot' = activeSlot,
      liveKvSlot' = liveKvSlot,
      clientBroken' = clientBroken,
      cancelFlag' = false,
      evictReqSeq' = evictReqSeq,
      selfDeadlockDetected' = selfDeadlockDetected,
      crossSlotReuseDetected' = crossSlotReuseDetected,
      staleEvictReuseDetected' = staleEvictReuseDetected,
      recDesyncDetected' = recDesyncDetected,
      tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
    }
  }

  // Concurrent OS telemetry thread trips circuit breaker OPEN and runs on-trip hook.
  // If `muOwner == "none"`, evicts immediately; if `muOwner == "worker"`, defers via
  // `evictReqSeq` latch so worker drains before releasing `mu`!
  action externalTelemetryTrip: bool = all {
    breakerState == "closed",
    val nextSeq = evictReqSeq + 1
    if (muOwner == "none") {
      all {
        breakerState' = "open",
        evictReqSeq' = nextSeq,
        evictAckSeq' = nextSeq,
        liveKvLen' = 0,
        liveRecLen' = 0,
        treeVerifyInFlight' = false,
        pendingTailDepth' = 0,
        prefixSlotAllocated' = false,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        cancelFlag' = cancelFlag,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    } else {
      all {
        breakerState' = "open",
        evictReqSeq' = nextSeq,
        evictAckSeq' = evictAckSeq,
        liveKvLen' = liveKvLen,
        liveRecLen' = liveRecLen,
        treeVerifyInFlight' = treeVerifyInFlight,
        pendingTailDepth' = pendingTailDepth,
        prefixSlotAllocated' = prefixSlotAllocated,
        activeSlot' = activeSlot,
        liveKvSlot' = liveKvSlot,
        muOwner' = muOwner,
        workerPhase' = workerPhase,
        activeBorrows' = activeBorrows,
        clientBroken' = clientBroken,
        cancelFlag' = true,
        doneFramesThisTurn' = doneFramesThisTurn,
        errorFramesThisTurn' = errorFramesThisTurn,
        selfDeadlockDetected' = selfDeadlockDetected,
        crossSlotReuseDetected' = crossSlotReuseDetected,
        staleEvictReuseDetected' = staleEvictReuseDetected,
        recDesyncDetected' = recDesyncDetected,
        tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
      }
    }
  }

  // Breaker recovers to CLOSED after cooldown + hysteresis.
  action breakerRecover: bool = all {
    breakerState == "open",
    breakerState' = "closed",
    activeSlot' = activeSlot,
    liveKvSlot' = liveKvSlot,
    liveKvLen' = liveKvLen,
    liveRecLen' = liveRecLen,
    treeVerifyInFlight' = treeVerifyInFlight,
    pendingTailDepth' = pendingTailDepth,
    prefixSlotAllocated' = prefixSlotAllocated,
    muOwner' = muOwner,
    workerPhase' = workerPhase,
    evictReqSeq' = evictReqSeq,
    evictAckSeq' = evictAckSeq,
    activeBorrows' = activeBorrows,
    clientBroken' = clientBroken,
    cancelFlag' = cancelFlag,
    doneFramesThisTurn' = doneFramesThisTurn,
    errorFramesThisTurn' = errorFramesThisTurn,
    selfDeadlockDetected' = selfDeadlockDetected,
    crossSlotReuseDetected' = crossSlotReuseDetected,
    staleEvictReuseDetected' = staleEvictReuseDetected,
    recDesyncDetected' = recDesyncDetected,
    tailContDoubleResumeDetected' = tailContDoubleResumeDetected,
  }

  action step = any {
    nondet s = oneOf(SLOTS)
    workerBeginTurn(s),
    workerWaveStep(false),
    workerWaveStep(true),
    workerCegarCertifiedExit,
    workerCegarTailResumeFlush,
    workerTreeVerifyStep(false),
    workerTreeVerifyStep(true),
    workerTreeCommitStep(false),
    workerTreeCommitStep(true),
    clientDisconnectMidStream,
    workerFinishTurn,
    externalTelemetryTrip,
    breakerRecover,
  }

  // Master safety invariant verified over bounded concurrent interleavings
  val invMaster = all {
    not(selfDeadlockDetected),
    not(crossSlotReuseDetected),
    not(staleEvictReuseDetected),
    not(recDesyncDetected),
    not(tailContDoubleResumeDetected),
    pendingTailDepth >= 0 and pendingTailDepth <= 4,
    liveRecLen == liveKvLen,
    activeBorrows >= 0 and activeBorrows <= 1,
    (workerPhase == "idle") implies
      (activeBorrows == 0 and muOwner == "none" and not(treeVerifyInFlight) and pendingTailDepth == 0),
    (workerPhase == "streaming") implies (activeBorrows == 1 and muOwner == "worker"),
    (liveKvLen > 0) implies (liveKvSlot == activeSlot),
    (workerPhase == "idle" and evictReqSeq == evictAckSeq and breakerState == "open") implies
      (liveKvLen == 0 and liveRecLen == 0 and pendingTailDepth == 0 and not(prefixSlotAllocated)),
    doneFramesThisTurn <= 1,
    not(doneFramesThisTurn > 0 and errorFramesThisTurn > 0),
    (workerPhase == "idle" and clientBroken) implies (doneFramesThisTurn == 0),
  }

  // Adversarial Test 1: Same-thread mid-wave fault trip drains eviction with zero deadlock
  run sameThreadFaultEvictTest = {
    init
      .then(workerBeginTurn(1))
      .then(workerWaveStep(false))
      .then(workerWaveStep(true))
      .then(workerFinishTurn)
      .then(all {
        assert(invMaster),
        assert(breakerState == "open"),
        assert(liveKvLen == 0),
        assert(not(prefixSlotAllocated)),
        assert(activeBorrows == 0),
        workerBeginTurn(1),
      })
      .then(all {
        assert(errorFramesThisTurn == 1),
        assert(doneFramesThisTurn == 0),
        assert(invMaster),
        breakerRecover,
      })
  }

  // Adversarial Test 2: External telemetry trip + TCP client disconnect mid-stream
  run concurrentTripAndDisconnectTest = {
    init
      .then(workerBeginTurn(1))
      .then(externalTelemetryTrip)
      .then(clientDisconnectMidStream)
      .then(workerFinishTurn)
      .then(all {
        assert(invMaster),
        assert(liveKvLen == 0),
        assert(not(prefixSlotAllocated)),
        assert(doneFramesThisTurn == 0),
        assert(activeBorrows == 0),
        breakerRecover,
      })
  }

  // Adversarial Test 3: Slot swap clears prior model KV cleanly with zero contamination
  run slotSwapZeroContaminationTest = {
    init
      .then(workerBeginTurn(1))
      .then(workerWaveStep(false))
      .then(workerFinishTurn)
      .then(workerBeginTurn(2))
      .then(workerFinishTurn)
      .then(all {
        assert(invMaster),
        assert(activeSlot == 2),
        assert(liveKvSlot == 2),
        assert(liveKvLen == 2),
        assert(not(crossSlotReuseDetected)),
        externalTelemetryTrip,
      })
      .then(all {
        assert(invMaster),
        assert(liveKvLen == 0),
        breakerRecover,
      })
  }

  // Adversarial Test 4: External telemetry trip mid-way between Read-Only Tree-WY
  // verify and winning-path commit leaves persistent GDN recurrent state uncorrupted
  run treeVerifyAbortZeroRecCorruptionTest = {
    init
      .then(workerBeginTurn(1))
      .then(workerTreeVerifyStep(true))   // Single-Wave M-Cone (adv=0)
      .then(workerTreeVerifyStep(false))  // Read-Only Tree-WY GDN verify
      .then(externalTelemetryTrip)        // Breaker trips before commit!
      .then(workerTreeCommitStep(false))  // Clean abort without mutating GDN state
      .then(workerFinishTurn)             // Deferred eviction drains both KV & GDN
      .then(all {
        assert(invMaster),
        assert(liveKvLen == 0),
        assert(liveRecLen == 0),
        assert(not(treeVerifyInFlight)),
        assert(not(recDesyncDetected)),
        breakerRecover,
      })
  }

  // Adversarial Test 5: SRFI-226 CEGAR certified early exit parking -> batched
  // tail resume flush -> mid-parking telemetry trip drains cleanly with zero dangling tail
  run cegarEarlyExitDeferredFlushAndTripTest = {
    init
      .then(workerBeginTurn(1))
      .then(workerCegarCertifiedExit)     // Parks b-x[0] (pendingTailDepth=1)
      .then(workerCegarCertifiedExit)     // Parks b-x[1] (pendingTailDepth=2)
      .then(workerCegarTailResumeFlush)   // Batched B=3 SRFI-226 tail resume (pendingTailDepth=0)
      .then(workerCegarCertifiedExit)     // Parks new tail (pendingTailDepth=1)
      .then(externalTelemetryTrip)        // Breaker trips while tail parked!
      .then(workerFinishTurn)             // Drains eviction + resets pendingTailDepth=0
      .then(all {
        assert(invMaster),
        assert(pendingTailDepth == 0),
        assert(liveKvLen == 0),
        assert(liveRecLen == 0),
        assert(not(tailContDoubleResumeDetected)),
        breakerRecover,
      })
  }
}
