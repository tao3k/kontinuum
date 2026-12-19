// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Affine Tile Layout & Cooperative Copy Partition
// Algebra (`kernel/tile-lang/geometry-layout.ss`).

module tile_geometry_layout_safety_spec {
  var rows : int
  var cols : int
  var pad : int
  var elemBytes : int
  var threads : int
  var vecElems : int
  var threadsPerRow : int
  var rowsPerPass : int
  var numPasses : int
  var activeThreads : int
  var roundTripMismatches : int
  var invalidPlanRejects : int
  var lastAction : str

  action init = all {
    rows' = 16,
    cols' = 64,
    pad' = 4,
    elemBytes' = 2,
    threads' = 128,
    vecElems' = 4,
    threadsPerRow' = 16,
    rowsPerPass' = 8,
    numPasses' = 2,
    activeThreads' = 128,
    roundTripMismatches' = 0,
    invalidPlanRejects' = 0,
    lastAction' = "init",
  }

  action configurePlan(r: int, c: int, p: int, th: int, ve: int): bool = {
    val tr = c / ve
    val rp = th / tr
    val np = if (r <= rp) 1 else r / rp
    val act = if (r < rp) r * tr else th
    all {
      rows' = r,
      cols' = c,
      pad' = p,
      elemBytes' = 2,
      threads' = th,
      vecElems' = ve,
      threadsPerRow' = tr,
      rowsPerPass' = rp,
      numPasses' = np,
      activeThreads' = act,
      roundTripMismatches' = if (tr * ve != c) roundTripMismatches + 1 else roundTripMismatches,
      invalidPlanRejects' = invalidPlanRejects,
      lastAction' = "configure_plan",
    }
  }

  action rejectNonPow2OrZeroPlan: bool = all {
    rows' = rows,
    cols' = cols,
    pad' = pad,
    elemBytes' = elemBytes,
    threads' = threads,
    vecElems' = vecElems,
    threadsPerRow' = threadsPerRow,
    rowsPerPass' = rowsPerPass,
    numPasses' = numPasses,
    activeThreads' = activeThreads,
    roundTripMismatches' = roundTripMismatches,
    invalidPlanRejects' = invalidPlanRejects + 1,
    lastAction' = "reject_non_pow2_or_zero_plan",
  }

  action step = any {
    configurePlan(8, 32, 4, 128, 2),
    configurePlan(16, 64, 4, 128, 4),
    configurePlan(32, 64, 4, 256, 4),
    configurePlan(64, 64, 4, 256, 4),
    configurePlan(8, 128, 4, 128, 8),
    rejectNonPow2OrZeroPlan,
  }

  val invBijectivePartition : bool =
    threadsPerRow * vecElems == cols and
    threadsPerRow * rowsPerPass == threads and
    activeThreads > 0 and activeThreads <= threads and
    numPasses >= 1

  val invHalfBankConflictFree : bool =
    ((cols + pad) * elemBytes) % 8 == 0 and
    ((cols + pad) * elemBytes) % 128 != 0

  val invZeroRoundTripMismatch : bool =
    roundTripMismatches == 0

  val invAll : bool =
    invBijectivePartition and invHalfBankConflictFree and invZeroRoundTripMismatch
}
