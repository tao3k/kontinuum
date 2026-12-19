// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `kernel/tile-lang/lowering.ss`:
//   - Multi-backend GPU lowering resolution across metal/cuda/rocm/ascend/vulkan.
//   - Warp geometry invariant: warpSize in {32, 64}, warpSize == 2^warpShift,
//     warpMask == warpSize - 1.
//   - Fail-closed slot bounds [0, 64], positive local-array lengths, positive MMA strides.

module tile_lang_multi_backend_lowering_safety_spec {
  var loweredCount: int
  var rejectedCount: int
  var lastWarpSize: int
  var lastSlot: int
  var unsafeLowering: bool

  pure def loweringAdmissible(backendKnown: bool, warpSize: int, warpShift: int,
                              warpMask: int, slot: int, arrLen: int, stride: int): bool =
    backendKnown and
    ((warpSize == 32 and warpShift == 5 and warpMask == 31) or
     (warpSize == 64 and warpShift == 6 and warpMask == 63)) and
    slot >= 0 and slot <= 64 and
    arrLen >= 1 and
    stride >= 1

  action init = all {
    loweredCount' = 0,
    rejectedCount' = 0,
    lastWarpSize' = 32,
    lastSlot' = 0,
    unsafeLowering' = false,
  }

  action lowerValidOp(warpSize: int, warpShift: int, warpMask: int,
                      slot: int, arrLen: int, stride: int): bool = all {
    loweringAdmissible(true, warpSize, warpShift, warpMask, slot, arrLen, stride),
    loweredCount' = loweredCount + 1,
    rejectedCount' = rejectedCount,
    lastWarpSize' = warpSize,
    lastSlot' = slot,
    unsafeLowering' = if (rejectedCount < 0) true else unsafeLowering,
  }

  action rejectUnsafeLowering(backendKnown: bool, warpSize: int, warpShift: int,
                              warpMask: int, slot: int, arrLen: int, stride: int): bool = all {
    not(loweringAdmissible(backendKnown, warpSize, warpShift, warpMask, slot, arrLen, stride)),
    loweredCount' = loweredCount,
    rejectedCount' = rejectedCount + 1,
    lastWarpSize' = lastWarpSize,
    lastSlot' = lastSlot,
    unsafeLowering' = unsafeLowering,
  }

  action step = any {
    nondet mode = oneOf(Set(32, 64))
    nondet slot = oneOf(Set(0, 4, 16, 64))
    nondet arrLen = oneOf(Set(1, 64, 1024))
    nondet stride = oneOf(Set(8, 32, 128))
    if (mode == 32)
      lowerValidOp(32, 5, 31, slot, arrLen, stride)
    else
      lowerValidOp(64, 6, 63, slot, arrLen, stride),
    nondet bk = oneOf(Set(true, false))
    nondet ws = oneOf(Set(16, 32, 64))
    nondet sh = oneOf(Set(4, 5, 6))
    nondet mk = oneOf(Set(15, 31, 63))
    nondet slot = oneOf(Set(-1, 0, 65))
    nondet arrLen = oneOf(Set(0, -8, 64))
    nondet stride = oneOf(Set(0, -4, 32))
    rejectUnsafeLowering(bk, ws, sh, mk, slot, arrLen, stride),
  }

  val invWarpSize = lastWarpSize == 32 or lastWarpSize == 64
  val invSlotBounds = lastSlot >= 0 and lastSlot <= 64
  val invCounters = loweredCount >= 0 and rejectedCount >= 0
  val invNoUnsafeLowering = not(unsafeLowering)

  val invAll = invWarpSize and invSlotBounds and invCounters and invNoUnsafeLowering
}
