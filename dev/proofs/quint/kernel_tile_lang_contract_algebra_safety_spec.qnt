// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module kernel_tile_lang_contract_algebra_safety_spec {
  var tileM: int
  var tileN: int
  var stripeN: int
  var tileK: int
  var bankPad: int
  var warpsPerTg: int
  var sramBytes: int
  var liveAcc: int
  var unsafeObserved: bool

  action init: bool = all {
    tileM' = 16,
    tileN' = 32,
    stripeN' = 32,
    tileK' = 32,
    bankPad' = 4,
    warpsPerTg' = 4,
    sramBytes' = 3456,
    liveAcc' = 2,
    unsafeObserved' = false,
  }

  action stepValid(tm: int, tn: int, sn: int, tk: int, pad: int, wpt: int): bool = all {
    tm > 0,
    tn > 0,
    sn > 0,
    sn <= tn,
    tk > 0,
    pad >= 0,
    wpt > 0,
    tileM' = tm,
    tileN' = tn,
    stripeN' = sn,
    tileK' = tk,
    bankPad' = pad,
    warpsPerTg' = wpt,
    sramBytes' = (tm + sn) * (tk + pad) * 2,
    liveAcc' = ((tm / 8) * (sn / 8) + wpt - 1) / wpt,
    unsafeObserved' = if (tm <= 0 or tn <= 0 or sn <= 0 or sn > tn or tk <= 0 or pad < 0 or wpt <= 0) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(16, 32, 32, 32, 4, 4),
    stepValid(32, 32, 32, 32, 4, 4),
    stepValid(32, 64, 32, 32, 8, 4),
  }

  val invAll: bool =
    tileM > 0 and
    tileN > 0 and
    stripeN > 0 and
    stripeN <= tileN and
    tileK > 0 and
    bankPad >= 0 and
    warpsPerTg > 0 and
    sramBytes > 0 and
    liveAcc >= 1 and
    not(unsafeObserved)
}
