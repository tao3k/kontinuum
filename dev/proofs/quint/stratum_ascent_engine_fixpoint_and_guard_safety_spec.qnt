// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/stratum-graph-kv/ascent-engine.ss`.

module stratum_ascent_engine_fixpoint_and_guard_safety_spec {
  var memoEpoch : int        // monotonic >= 0
  var memoEntries : int      // 0..64 bounded FIFO
  var activeNodes : int      // >= 0
  var invalidatedNodes : int // 0..activeNodes
  var picEligible : int      // 0..activeNodes
  var spineHash : int        // >= 0
  var unsafeObserved : bool

  val invAll : bool =
    and {
      memoEpoch >= 0,
      memoEntries >= 0,
      memoEntries <= 64,
      activeNodes >= 0,
      invalidatedNodes >= 0,
      invalidatedNodes <= activeNodes,
      picEligible >= 0,
      picEligible <= activeNodes - invalidatedNodes,
      spineHash >= 0,
      not(unsafeObserved),
    }

  action init = all {
    memoEpoch' = 0,
    memoEntries' = 0,
    activeNodes' = 0,
    invalidatedNodes' = 0,
    picEligible' = 0,
    spineHash' = 0,
    unsafeObserved' = false,
  }

  action analyzeValidTableStep(nNodes: int, nInv: int, nPic: int, sh: int): bool = all {
    nNodes >= 1,
    nNodes <= 8,
    nInv >= 0,
    nInv <= nNodes,
    nPic >= 0,
    nPic <= nNodes - nInv,
    sh >= 0,
    activeNodes' = nNodes,
    invalidatedNodes' = nInv,
    picEligible' = nPic,
    spineHash' = sh,
    memoEpoch' = memoEpoch,
    memoEntries' = if (memoEntries < 64) memoEntries + 1 else 64,
    unsafeObserved' = if (memoEpoch < 0) true else unsafeObserved,
  }

  action memoResetStep: bool = all {
    memoEpoch' = memoEpoch + 1,
    memoEntries' = 0,
    activeNodes' = activeNodes,
    invalidatedNodes' = invalidatedNodes,
    picEligible' = picEligible,
    spineHash' = spineHash,
    unsafeObserved' = false,
  }

  action step = any {
    nondet nNodes = oneOf(Set(2, 4, 6))
    nondet nInv = oneOf(Set(0, 1))
    nondet nPic = oneOf(Set(0, 1))
    nondet sh = oneOf(Set(0, 42, 99))
    analyzeValidTableStep(nNodes, nInv, nPic, sh),
    memoResetStep,
  }
}
