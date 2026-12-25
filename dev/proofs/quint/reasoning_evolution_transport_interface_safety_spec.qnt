// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module reasoning_evolution_transport_interface_safety_spec {
  var streamId: int
  var blockIdx: int
  var spanOff: int
  var spanLen: int
  var bufLen: int
  var unsafeObserved: bool

  action init = all {
    streamId' = 0,
    blockIdx' = 0,
    spanOff' = 0,
    spanLen' = 16,
    bufLen' = 64,
    unsafeObserved' = false,
  }

  action stepSlab(sid: int, blk: int, off: int, len: int, blen: int): bool = all {
    streamId' = sid,
    blockIdx' = blk,
    spanOff' = off,
    spanLen' = len,
    bufLen' = blen,
    unsafeObserved' = if (sid < 0 or blk < 0 or off < 0 or len < 0 or blen < 0 or off > blen or len > blen - off) true else unsafeObserved,
  }

  action step = any {
    stepSlab(1, 0, 8, 24, 64),
    stepSlab(3, 7, 16, 48, 64),
    stepSlab(0, 2, 0, 0, 32),
  }

  val invIds = streamId >= 0 and blockIdx >= 0
  val invSpan = spanOff >= 0 and spanLen >= 0 and bufLen >= 0 and spanOff <= bufLen and spanLen <= bufLen - spanOff
  val invAll = invIds and invSpan and not(unsafeObserved)
}
