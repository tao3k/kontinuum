// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module kernel_tile_lang_types_safety_spec {
  var backendIdx: int
  var rows: int
  var cols: int
  var pad: int
  var stride: int
  var warps: int
  var oAccRegs: int
  var staticSram: int
  var unsafeObserved: bool

  action init = all {
    backendIdx' = 0,
    rows' = 8,
    cols' = 32,
    pad' = 0,
    stride' = 32,
    warps' = 4,
    oAccRegs' = 8,
    staticSram' = 0,
    unsafeObserved' = false,
  }

  action selectPlan(bi: int, r: int, c: int, p: int, w: int, regs: int): bool = all {
    bi >= 0,
    bi <= 5,
    r > 0,
    c > 0,
    p >= 0,
    w >= 1,
    w <= 32,
    regs >= 1,
    regs <= 32,
    val st = c + p
    all {
      backendIdx' = bi,
      rows' = r,
      cols' = c,
      pad' = p,
      stride' = st,
      warps' = w,
      oAccRegs' = regs,
      staticSram' = 0,
      unsafeObserved' = if (bi < 0 or bi > 5 or st != c + p or regs > 32 or w > 32) true else unsafeObserved,
    }
  }

  action step = any {
    selectPlan(1, 8, 64, 8, 8, 16),
    selectPlan(2, 16, 64, 8, 8, 16),
    selectPlan(3, 8, 128, 8, 4, 32),
    selectPlan(4, 16, 32, 0, 4, 8),
    selectPlan(5, 8, 64, 0, 8, 16),
  }

  val invClosedBackend = backendIdx >= 0 and backendIdx <= 5
  val invStrideConservation = rows > 0 and cols > 0 and pad >= 0 and stride == cols + pad
  val invRegCapAndZeroSram = warps >= 1 and warps <= 32 and oAccRegs >= 1 and oAccRegs <= 32 and staticSram == 0
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invClosedBackend and invStrideConservation and invRegCapAndZeroSram and invNoUnsafe
}
