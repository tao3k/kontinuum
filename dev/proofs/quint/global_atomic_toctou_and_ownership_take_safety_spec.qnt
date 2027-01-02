// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint specification for global elimination of unlocked
// check-then-set atomic-box / atomic-fxbox TOCTOU races across all production
// planes via Tier-1 wait-free/lock-free primitives:
//   - `atomic-box-take!` (exact-once native handle ownership transfer)
//   - `atomic-box-try-set-once!` (single-winner one-shot latch)
//   - `atomic-box-max!` / `atomic-fxbox-max!` / `atomic-fxbox-min!`
//   - `atomic-fxbox-take-flag!` (zero lost-invalidation signal consume)
//   - `atomic-fxbox-try-transition!` (CAS state-machine transition)
//   - `LoweredSnapshotMixin.` `.lowered` CAS publish-once cache

module global_atomic_toctou_and_ownership_take_safety_spec {

  var handlePresent: bool
  var closeCount: int
  var takeNoops: int
  var latchSet: bool
  var latchWinners: int
  var highWater: int
  var lowWater: int
  var flagBit: int
  var flagConsumes: int
  var fsmState: int
  var fsmCommits: int
  var snapCached: bool
  var snapInvalidations: int
  var lastOp: str

  action init = all {
    handlePresent'     = true,
    closeCount'        = 0,
    takeNoops'         = 0,
    latchSet'          = false,
    latchWinners'      = 0,
    highWater'         = 0,
    lowWater'          = 100,
    flagBit'           = 0,
    flagConsumes'      = 0,
    fsmState'          = 0,
    fsmCommits'        = 0,
    snapCached'        = false,
    snapInvalidations' = 0,
    lastOp'            = "init",
  }

  action handleTakeClose = all {
    handlePresent,
    handlePresent'     = false,
    closeCount'        = closeCount + 1,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "handle-take-close",
  }

  action handleTakeNoop = all {
    not(handlePresent),
    handlePresent'     = false,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops + 1,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "handle-take-noop",
  }

  action latchTryWin = all {
    not(latchSet),
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = true,
    latchWinners'      = latchWinners + 1,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "latch-try-win",
  }

  action latchTryLose = all {
    latchSet,
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = true,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "latch-try-lose",
  }

  action watermarkHighRaise = all {
    highWater < 12,
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater + 3,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "watermark-high-raise",
  }

  action watermarkHighStale = all {
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "watermark-high-stale",
  }

  action watermarkLowDrop = all {
    lowWater > 10,
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater - 15,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "watermark-low-drop",
  }

  action flagRaise = all {
    flagBit == 0,
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = 1,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "flag-raise",
  }

  action flagTakeConsume = all {
    flagBit == 1,
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = 0,
    flagConsumes'      = flagConsumes + 1,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "flag-take-consume",
  }

  action fsmAdvance = all {
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = if (fsmState == 0) 1 else if (fsmState == 1) 2 else 0,
    fsmCommits'        = fsmCommits + 1,
    snapCached'        = snapCached,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "fsm-advance",
  }

  action snapLowerCache = all {
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = true,
    snapInvalidations' = snapInvalidations,
    lastOp'            = "snap-lower-cache",
  }

  action snapInvalidate = all {
    snapCached,
    handlePresent'     = handlePresent,
    closeCount'        = closeCount,
    takeNoops'         = takeNoops,
    latchSet'          = latchSet,
    latchWinners'      = latchWinners,
    highWater'         = highWater,
    lowWater'          = lowWater,
    flagBit'           = flagBit,
    flagConsumes'      = flagConsumes,
    fsmState'          = fsmState,
    fsmCommits'        = fsmCommits,
    snapCached'        = false,
    snapInvalidations' = snapInvalidations + 1,
    lastOp'            = "snap-invalidate",
  }

  action step = any {
    handleTakeClose,
    handleTakeNoop,
    latchTryWin,
    latchTryLose,
    watermarkHighRaise,
    watermarkHighStale,
    watermarkLowDrop,
    flagRaise,
    flagTakeConsume,
    fsmAdvance,
    snapLowerCache,
    snapInvalidate,
  }

  val invHandleExactOnce =
    (handlePresent and closeCount == 0) or (not(handlePresent) and closeCount == 1)

  val invLatchSingleWinner =
    (not(latchSet) and latchWinners == 0) or (latchSet and latchWinners == 1)

  val invWatermarksBounded =
    highWater >= 0 and highWater <= 12 and lowWater >= 10 and lowWater <= 100

  val invFlagAndFsmValid =
    (flagBit == 0 or flagBit == 1) and flagConsumes >= 0 and
    fsmState >= 0 and fsmState <= 2 and fsmCommits >= 0 and snapInvalidations >= 0

  val invAll =
    invHandleExactOnce and invLatchSingleWinner and invWatermarksBounded and invFlagAndFsmValid
}
