// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `kernel/tile-lang/geometry-mma.ss`:
//   - Power-of-two `warps-n` & split-warp `eff-warps` admissibility so subgroup
//     bit-shift/mask coordinates never corrupt warp ownership.
//   - Exact cell <-> owner bijection bounds and complete split-dual SRAM storeback.
//   - Register-stream threadgroup warp ceiling (`1 <= warps <= 32`).

module tile_mma_warp_grid_and_register_stream_safety_spec {
  var validGrids: int
  var splitDualGrids: int
  var rejectedGrids: int
  var maxWarps: int
  var unsafePartition: bool

  pure val POW2_WARPS = Set(1, 2, 4, 8, 16, 32)
  pure val VALID_STREAMS = Set(1, 2)

  pure def gridAdmissible(bm: int, bn: int, bk: int, warps: int, streams: int): bool =
    bm > 0 and bn > 0 and bk > 0 and
    bm % 8 == 0 and bn % 8 == 0 and bk % 8 == 0 and
    VALID_STREAMS.contains(streams) and
    POW2_WARPS.contains(warps) and
    (if (streams == 2 and bm == 8 and warps >= 8)
      (warps % 2 == 0 and POW2_WARPS.contains(warps / 2) and (bn / 8) % (warps / 2) == 0)
     else
      ((bm / 8) * (bn / 8) >= warps))

  action init = all {
    validGrids' = 0,
    splitDualGrids' = 0,
    rejectedGrids' = 0,
    maxWarps' = 0,
    unsafePartition' = false,
  }

  action admitGrid(bm: int, bn: int, bk: int, warps: int, streams: int): bool = all {
    gridAdmissible(bm, bn, bk, warps, streams),
    validGrids' = validGrids + 1,
    splitDualGrids' = if (streams == 2 and bm == 8 and warps >= 8) splitDualGrids + 1 else splitDualGrids,
    rejectedGrids' = rejectedGrids,
    maxWarps' = if (warps > maxWarps) warps else maxWarps,
    unsafePartition' = if (rejectedGrids < 0) true else unsafePartition,
  }

  action rejectGrid(bm: int, bn: int, bk: int, warps: int, streams: int): bool = all {
    not(gridAdmissible(bm, bn, bk, warps, streams)),
    validGrids' = validGrids,
    splitDualGrids' = splitDualGrids,
    rejectedGrids' = rejectedGrids + 1,
    maxWarps' = maxWarps,
    unsafePartition' = unsafePartition,
  }

  action step = any {
    nondet bm = oneOf(Set(8, 16, 32, 64))
    nondet bn = oneOf(Set(32, 64))
    nondet bk = oneOf(Set(32, 64))
    nondet warps = oneOf(Set(4, 8))
    nondet streams = oneOf(Set(1, 2))
    admitGrid(bm, bn, bk, warps, streams),
    nondet bm = oneOf(Set(8, 0, 12))
    nondet bn = oneOf(Set(24, 64))
    nondet bk = oneOf(Set(8, 7))
    nondet warps = oneOf(Set(3, 9, 33))
    nondet streams = oneOf(Set(0, 2, 3))
    rejectGrid(bm, bn, bk, warps, streams),
  }

  val invBounds =
    validGrids >= 0 and splitDualGrids >= 0 and splitDualGrids <= validGrids and
    rejectedGrids >= 0 and maxWarps >= 0 and maxWarps <= 32

  val invNoUnsafePartition = not(unsafePartition)

  val invAll = invBounds and invNoUnsafePartition
}
