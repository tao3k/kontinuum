// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/substrate/objects.ss` (ADR-0002, ADR-0005).

module substrate_arena_ring_and_model_boundary_safety_spec {
  var maxBlocks : int       // > 0
  var bytesPerBlock : int   // > 0
  var liveBlocks : int      // 0 <= liveBlocks <= maxBlocks
  var ringCapacity : int    // > 0
  var ringEpoch : int       // >= 0
  var nHeads : int          // > 0
  var nKvHeads : int        // > 0, divides nHeads
  var hiddenDim : int       // > 0, divisible by nHeads
  var benchOps : int        // > 0
  var unsafeObserved : bool

  pure def validGeometry(hd: int, nh: int, nkv: int): bool =
    hd > 0 and nh > 0 and nkv > 0 and nh % nkv == 0 and hd % nh == 0

  val invAll : bool =
    and {
      maxBlocks > 0,
      bytesPerBlock > 0,
      liveBlocks >= 0,
      liveBlocks <= maxBlocks,
      ringCapacity > 0,
      ringEpoch >= 0,
      validGeometry(hiddenDim, nHeads, nKvHeads),
      benchOps > 0,
      not(unsafeObserved),
    }

  action init = all {
    maxBlocks' = 32,
    bytesPerBlock' = 256,
    liveBlocks' = 0,
    ringCapacity' = 64,
    ringEpoch' = 0,
    nHeads' = 4,
    nKvHeads' = 2,
    hiddenDim' = 64,
    benchOps' = 100,
    unsafeObserved' = false,
  }

  action allocBlockStep: bool = all {
    liveBlocks < maxBlocks,
    liveBlocks' = liveBlocks + 1,
    maxBlocks' = maxBlocks,
    bytesPerBlock' = bytesPerBlock,
    ringCapacity' = ringCapacity,
    ringEpoch' = ringEpoch,
    nHeads' = nHeads,
    nKvHeads' = nKvHeads,
    hiddenDim' = hiddenDim,
    benchOps' = benchOps,
    unsafeObserved' = false,
  }

  action releaseBlockStep: bool = all {
    liveBlocks > 0,
    liveBlocks' = liveBlocks - 1,
    maxBlocks' = maxBlocks,
    bytesPerBlock' = bytesPerBlock,
    ringCapacity' = ringCapacity,
    ringEpoch' = ringEpoch,
    nHeads' = nHeads,
    nKvHeads' = nKvHeads,
    hiddenDim' = hiddenDim,
    benchOps' = benchOps,
    unsafeObserved' = false,
  }

  action fenceRingStep: bool = all {
    ringEpoch' = ringEpoch + 1,
    maxBlocks' = maxBlocks,
    bytesPerBlock' = bytesPerBlock,
    liveBlocks' = liveBlocks,
    ringCapacity' = ringCapacity,
    nHeads' = nHeads,
    nKvHeads' = nKvHeads,
    hiddenDim' = hiddenDim,
    benchOps' = benchOps,
    unsafeObserved' = if (ringCapacity < 0) true else unsafeObserved,
  }

  action reconfigureModelStep(hd: int, nh: int, nkv: int, ops: int): bool = all {
    validGeometry(hd, nh, nkv),
    ops > 0,
    hiddenDim' = hd,
    nHeads' = nh,
    nKvHeads' = nkv,
    benchOps' = ops,
    maxBlocks' = maxBlocks,
    bytesPerBlock' = bytesPerBlock,
    liveBlocks' = liveBlocks,
    ringCapacity' = ringCapacity,
    ringEpoch' = ringEpoch,
    unsafeObserved' = false,
  }

  action step = any {
    allocBlockStep,
    releaseBlockStep,
    fenceRingStep,
    nondet hd = oneOf(Set(64, 128))
    nondet nh = oneOf(Set(4, 8))
    nondet nkv = oneOf(Set(2, 4))
    nondet ops = oneOf(Set(10, 100))
    reconfigureModelStep(hd, nh, nkv, ops),
  }
}
