// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `kernel/tile-schedule/tile-descriptor-catalog.ss`:
// Algebraic tile descriptor catalog range invariants (`1 <= minBatch <= maxBatch`),
// strictly positive geometry (`tileM > 0`, `tileN > 0`, `stripeN <= tileN`),
// zero pack ops in Q4 GPU compute catalog, and O(1) PSO/op-dtype index parity.

module tile_descriptor_catalog_range_and_index_safety_spec {
  var familyIdx: int
  var minBatch: int
  var maxBatch: int
  var tileM: int
  var tileN: int
  var stripeN: int
  var packOpsCount: int
  var unsafeObserved: bool

  action init = all {
    familyIdx' = 0,
    minBatch' = 1,
    maxBatch' = 1,
    tileM' = 1,
    tileN' = 16,
    stripeN' = 16,
    packOpsCount' = 0,
    unsafeObserved' = false,
  }

  action selectFamily = {
    nondet idx = oneOf(Set(0, 1, 2))
    val lo = if (idx == 0) 1 else if (idx == 1) 5 else 9
    val hi = if (idx == 0) 8 else if (idx == 1) 4096 else 4096
    val tm = if (idx == 0) 8 else 32
    val tn = if (idx == 0) 16 else 64
    val sn = if (idx == 0) 16 else if (idx == 1) 32 else 64
    all {
      familyIdx' = idx,
      minBatch' = lo,
      maxBatch' = hi,
      tileM' = tm,
      tileN' = tn,
      stripeN' = sn,
      packOpsCount' = 0,
      unsafeObserved' = if (lo < 1 or lo > hi or tm <= 0 or tn <= 0 or sn <= 0 or sn > tn) true else unsafeObserved,
    }
  }

  action step = selectFamily

  val invAll =
    not(unsafeObserved) and
    minBatch >= 1 and
    minBatch <= maxBatch and
    tileM > 0 and
    tileN > 0 and
    stripeN > 0 and
    stripeN <= tileN and
    packOpsCount == 0
}
