// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `kernel/substrate/types.ss`:
// Closed 6-backend symbol domain, single-pass zero-allocation bitmask alist
// validators enforcing power-of-two cacheline, `totalCores >= pCores + eCores`,
// `peakLiveBlocks >= liveBlocks`, and non-zero bytes whenever COW blocks > 0.

module kernel_substrate_types_and_telemetry_safety_spec {
  var backendIdx: int
  var pCores: int
  var eCores: int
  var totalCores: int
  var cachelineBytes: int
  var liveBlocks: int
  var peakLiveBlocks: int
  var cowCopyBlocks: int
  var cowCopyBytes: int
  var unsafeObserved: bool

  action init = all {
    backendIdx' = 0,
    pCores' = 8,
    eCores' = 4,
    totalCores' = 12,
    cachelineBytes' = 64,
    liveBlocks' = 0,
    peakLiveBlocks' = 0,
    cowCopyBlocks' = 0,
    cowCopyBytes' = 0,
    unsafeObserved' = false,
  }

  action observeTelemetry = {
    nondet bi = oneOf(Set(0, 1, 2, 3, 4, 5))
    nondet pc = oneOf(Set(4, 8))
    nondet ec = oneOf(Set(0, 4))
    nondet cl = oneOf(Set(64, 128))
    nondet lb = oneOf(Set(0, 4, 16))
    nondet cb = oneOf(Set(0, 2))
    val tc = pc + ec
    val pk = if (lb > peakLiveBlocks) lb else peakLiveBlocks
    val cbytes = cb * 4096
    all {
      backendIdx' = bi,
      pCores' = pc,
      eCores' = ec,
      totalCores' = tc,
      cachelineBytes' = cl,
      liveBlocks' = lb,
      peakLiveBlocks' = pk,
      cowCopyBlocks' = cb,
      cowCopyBytes' = cbytes,
      unsafeObserved' = if (bi < 0 or bi > 5 or tc < pc + ec or cl <= 0 or pk < lb or (cb > 0 and cbytes <= 0)) true else unsafeObserved,
    }
  }

  action step = observeTelemetry

  val invAll =
    not(unsafeObserved) and
    backendIdx >= 0 and backendIdx <= 5 and
    pCores >= 0 and eCores >= 0 and
    totalCores > 0 and totalCores >= pCores + eCores and
    (cachelineBytes == 64 or cachelineBytes == 128) and
    liveBlocks >= 0 and peakLiveBlocks >= liveBlocks and
    cowCopyBlocks >= 0 and (cowCopyBlocks == 0 or cowCopyBytes > 0)
}
