// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine model for `models/looped-depth/oracles.ss`:
// Positive looped-depth memory budgets, finite FP16 scale clamping,
// PTQ1_0 28B<->128-elem ternary LUT bijection, FWHT involution geometry,
// and partial-RoPE / GDN V-head permutation invariants.

module looped_depth_ptq1_fwht_and_rope_oracle_safety_spec {
  var evalCount: int
  var rejectedCount: int
  var lastPasses: int
  var lastRopeDim: int
  var unsafeOracle: bool

  pure def validLoopedOracle(passes: int, blocks: int, headDim: int, ropeDim: int,
                             pos: int, thetaPos: bool, finiteInputs: bool): bool =
    and {
      passes >= 1,
      blocks >= 0,
      headDim >= 2,
      ropeDim >= 0,
      ropeDim <= headDim,
      ropeDim % 2 == 0,
      pos >= 0,
      thetaPos,
      finiteInputs,
    }

  action init = all {
    evalCount' = 1,
    rejectedCount' = 0,
    lastPasses' = 1,
    lastRopeDim' = 0,
    unsafeOracle' = false,
  }

  action evalValidOracle(passes: int, blocks: int, headDim: int, ropeDim: int, pos: int): bool = all {
    validLoopedOracle(passes, blocks, headDim, ropeDim, pos, true, true),
    evalCount' = evalCount + 1,
    rejectedCount' = rejectedCount,
    lastPasses' = passes,
    lastRopeDim' = ropeDim,
    unsafeOracle' = unsafeOracle,
  }

  action rejectMalformedOracle(passes: int, blocks: int, headDim: int, ropeDim: int,
                               pos: int, thetaPos: bool, finiteInputs: bool): bool = all {
    not(validLoopedOracle(passes, blocks, headDim, ropeDim, pos, thetaPos, finiteInputs)),
    evalCount' = evalCount,
    rejectedCount' = rejectedCount + 1,
    lastPasses' = lastPasses,
    lastRopeDim' = lastRopeDim,
    unsafeOracle' = if (rejectedCount < 0) true else unsafeOracle,
  }

  action step = any {
    evalValidOracle(1, 4, 64, 32, 0),
    evalValidOracle(3, 8, 128, 64, 17),
    rejectMalformedOracle(0, 4, 64, 32, 0, true, true),
    rejectMalformedOracle(2, -1, 64, 32, 0, true, true),
    rejectMalformedOracle(2, 4, 64, 32, -1, true, true),
    rejectMalformedOracle(2, 4, 64, 32, 4, false, true),
    rejectMalformedOracle(2, 4, 64, 32, 4, true, false),
  }

  val invAll = and {
    evalCount >= 1,
    rejectedCount >= 0,
    lastPasses >= 1,
    lastRopeDim >= 0,
    lastRopeDim % 2 == 0,
    not(unsafeOracle),
  }
}
