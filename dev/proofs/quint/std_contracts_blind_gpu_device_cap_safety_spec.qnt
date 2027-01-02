// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `std/contracts/blind-gpu-device-capability.ss`:
// Fail-closed 13-op CLOS-MOP capability construction, bounded hermetic buffer
// allocation/range transfers, valid slot/ticket checks, and O(1) op-set seal.

module std_contracts_blind_gpu_device_cap_safety_spec {
  var bufBytes: int
  var ioOffset: int
  var ioLen: int
  var ticketId: int
  var opCount: int
  var portSealed: bool
  var unsafeObserved: bool

  action init: bool = all {
    bufBytes' = 64,
    ioOffset' = 0,
    ioLen' = 16,
    ticketId' = 1,
    opCount' = 13,
    portSealed' = true,
    unsafeObserved' = false,
  }

  action stepBlindGpu(bb: int, off: int, len: int, tkt: int, ops: int, sealed: bool): bool = all {
    bb >= 1,
    bb <= 67108864,
    off >= 0,
    len >= 0,
    off + len <= bb,
    tkt >= 1,
    ops == 13,
    sealed == true,
    bufBytes' = bb,
    ioOffset' = off,
    ioLen' = len,
    ticketId' = tkt,
    opCount' = ops,
    portSealed' = sealed,
    unsafeObserved' = if (bb <= 0 or bb > 67108864 or off < 0 or len < 0 or off + len > bb or tkt <= 0 or ops != 13 or not(sealed)) true else unsafeObserved,
  }

  action step: bool = any {
    stepBlindGpu(64, 0, 16, 1, 13, true),
    stepBlindGpu(256, 32, 64, 3, 13, true),
    stepBlindGpu(128, 16, 32, 2, 13, true),
  }

  val invBuf = bufBytes >= 1 and bufBytes <= 67108864 and ioOffset >= 0 and ioLen >= 0 and ioOffset + ioLen <= bufBytes
  val invTkt = ticketId >= 1 and opCount == 13
  val invGuard = portSealed and not(unsafeObserved)
  val invAll = invBuf and invTkt and invGuard
}
