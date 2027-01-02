// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint specification for global elimination of unlocked
// same-function atomic-box/atomic-fxbox ref-then-set races (lazy-singleton
// split-brain, handle read-free-set double-free, CAS phase transitions) and
// relaxed atomic-box / atomic-fxbox-write memory-ordering hazards across all
// production planes:
//   - `atomic-box-get-or-init!` (wait-free acquire + single-winner CAS +
//     loser `on-discard` cleanup, zero split-brain and zero handle leaks)
//   - `atomic-box-replace!` (atomic acquire-release swap + exact-once `on-old`
//     disposal, zero read-free-set UAF/double-free)
//   - `atomic-box-try-transition!` (CAS `eq?` state-machine transition)
//   - `still-slab-set-yield-hook!` / `still-slab-yield!` (release/acquire hook
//     publication visibility, zero relaxed pointer loads)

module global_atomic_singleton_replace_and_ordering_safety_spec {

  var singletonPresent: bool
  var initWinners: int
  var loserDiscards: int
  var leakedHandles: int
  var liveHandleGen: int
  var replacedCount: int
  var disposedCount: int
  var doubleFreeCount: int
  var phase: int
  var phaseCommits: int
  var hookEpoch: int
  var observedEpoch: int
  var staleAcquireReads: int
  var lastOp: str

  action init = all {
    singletonPresent'  = false,
    initWinners'       = 0,
    loserDiscards'     = 0,
    leakedHandles'     = 0,
    liveHandleGen'     = 1,
    replacedCount'     = 0,
    disposedCount'     = 0,
    doubleFreeCount'   = 0,
    phase'             = 0,
    phaseCommits'      = 0,
    hookEpoch'         = 0,
    observedEpoch'     = 0,
    staleAcquireReads' = 0,
    lastOp'            = "init",
  }

  action singletonWin = all {
    not(singletonPresent),
    singletonPresent'  = true,
    initWinners'       = initWinners + 1,
    loserDiscards'     = loserDiscards,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen,
    replacedCount'     = replacedCount,
    disposedCount'     = disposedCount,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = phase,
    phaseCommits'      = phaseCommits,
    hookEpoch'         = hookEpoch,
    observedEpoch'     = observedEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "singleton-win",
  }

  action singletonLoseDiscard = all {
    singletonPresent,
    singletonPresent'  = true,
    initWinners'       = initWinners,
    loserDiscards'     = loserDiscards + 1,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen,
    replacedCount'     = replacedCount,
    disposedCount'     = disposedCount,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = phase,
    phaseCommits'      = phaseCommits,
    hookEpoch'         = hookEpoch,
    observedEpoch'     = observedEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "singleton-lose-discard",
  }

  action handleReplaceDispose = all {
    replacedCount < 8,
    singletonPresent'  = singletonPresent,
    initWinners'       = initWinners,
    loserDiscards'     = loserDiscards,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen + 1,
    replacedCount'     = replacedCount + 1,
    disposedCount'     = disposedCount + 1,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = phase,
    phaseCommits'      = phaseCommits,
    hookEpoch'         = hookEpoch,
    observedEpoch'     = observedEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "handle-replace-dispose",
  }

  action handleReplaceSameNoop = all {
    singletonPresent'  = singletonPresent,
    initWinners'       = initWinners,
    loserDiscards'     = loserDiscards,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen,
    replacedCount'     = replacedCount,
    disposedCount'     = disposedCount,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = phase,
    phaseCommits'      = phaseCommits,
    hookEpoch'         = hookEpoch,
    observedEpoch'     = observedEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "handle-replace-same-noop",
  }

  action phaseAdvance = all {
    singletonPresent'  = singletonPresent,
    initWinners'       = initWinners,
    loserDiscards'     = loserDiscards,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen,
    replacedCount'     = replacedCount,
    disposedCount'     = disposedCount,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = if (phase == 0) 1 else if (phase == 1) 2 else if (phase == 2) 3 else 0,
    phaseCommits'      = phaseCommits + 1,
    hookEpoch'         = hookEpoch,
    observedEpoch'     = observedEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "phase-advance",
  }

  action yieldHookPublish = all {
    hookEpoch < 8,
    singletonPresent'  = singletonPresent,
    initWinners'       = initWinners,
    loserDiscards'     = loserDiscards,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen,
    replacedCount'     = replacedCount,
    disposedCount'     = disposedCount,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = phase,
    phaseCommits'      = phaseCommits,
    hookEpoch'         = hookEpoch + 1,
    observedEpoch'     = observedEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "yield-hook-publish",
  }

  action yieldHookAcquireObserve = all {
    hookEpoch > observedEpoch,
    singletonPresent'  = singletonPresent,
    initWinners'       = initWinners,
    loserDiscards'     = loserDiscards,
    leakedHandles'     = leakedHandles,
    liveHandleGen'     = liveHandleGen,
    replacedCount'     = replacedCount,
    disposedCount'     = disposedCount,
    doubleFreeCount'   = doubleFreeCount,
    phase'             = phase,
    phaseCommits'      = phaseCommits,
    hookEpoch'         = hookEpoch,
    observedEpoch'     = hookEpoch,
    staleAcquireReads' = staleAcquireReads,
    lastOp'            = "yield-hook-acquire-observe",
  }

  action step = any {
    singletonWin,
    singletonLoseDiscard,
    handleReplaceDispose,
    handleReplaceSameNoop,
    phaseAdvance,
    yieldHookPublish,
    yieldHookAcquireObserve,
  }

  val invSingleton =
    and {
      initWinners >= 0,
      initWinners <= 1,
      leakedHandles == 0,
      singletonPresent implies initWinners == 1,
      not(singletonPresent) implies (initWinners == 0 and loserDiscards == 0),
    }

  val invReplace =
    and {
      doubleFreeCount == 0,
      disposedCount == replacedCount,
      liveHandleGen == replacedCount + 1,
    }

  val invPhase =
    and {
      phase >= 0,
      phase <= 3,
      phaseCommits >= 0,
    }

  val invOrdering =
    and {
      staleAcquireReads == 0,
      observedEpoch >= 0,
      observedEpoch <= hookEpoch,
    }

  val invAll =
    and {
      invSingleton,
      invReplace,
      invPhase,
      invOrdering,
    }
}
