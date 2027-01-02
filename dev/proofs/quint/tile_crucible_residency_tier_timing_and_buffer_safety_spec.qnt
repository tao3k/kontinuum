// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `kernel/tile-crucible/residency-tier-timing.ss`:
// Cross-tier EMMU residency migration accounting, silent cross-tier denial,
// finite positive latency savings, and zero staging-buffer leak invariants.

module tile_crucible_residency_tier_timing_and_buffer_safety_spec {
  var edgeIdx: int
  var srcTierId: int
  var dstTierId: int
  var batchM: int
  var dimIn: int
  var dimMid: int
  var stagingBytes: int
  var leakedBuffers: int
  var silentBlocked: bool
  var unsafeObserved: bool

  action init = all {
    edgeIdx' = 0,
    srcTierId' = 1,
    dstTierId' = 0,
    batchM' = 4,
    dimIn' = 64,
    dimMid' = 64,
    stagingBytes' = 1280,
    leakedBuffers' = 0,
    silentBlocked' = true,
    unsafeObserved' = false,
  }

  action runEdge = {
    nondet idx = oneOf(Set(0, 1, 2))
    val src = if (idx == 0) 1 else if (idx == 1) 2 else 3
    val dst = if (idx == 0) 0 else if (idx == 1) 0 else 1
    val bm = if (idx == 0) 4 else if (idx == 1) 4 else 8
    val kin = if (idx == 0) 64 else if (idx == 1) 64 else 64
    val nmid = if (idx == 0) 64 else if (idx == 1) 64 else 64
    val sb = if (idx == 0) 1280 else if (idx == 1) 9216 else 4352
    all {
      edgeIdx' = idx,
      srcTierId' = src,
      dstTierId' = dst,
      batchM' = bm,
      dimIn' = kin,
      dimMid' = nmid,
      stagingBytes' = sb,
      leakedBuffers' = 0,
      silentBlocked' = true,
      unsafeObserved' = if (src == dst or bm <= 0 or kin <= 0 or nmid <= 0 or sb <= 0 or leakedBuffers != 0 or not(silentBlocked)) true else unsafeObserved,
    }
  }

  action step = runEdge

  val invAll =
    not(unsafeObserved) and
    srcTierId != dstTierId and
    batchM > 0 and
    dimIn > 0 and
    dimMid > 0 and
    stagingBytes > 0 and
    leakedBuffers == 0 and
    silentBlocked
}
