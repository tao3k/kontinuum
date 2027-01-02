// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module profiles_inference_types_contract_safety_spec {
  var softPct: int
  var hardPct: int
  var critPct: int
  var matrixRows: int
  var slotsBijective: bool
  var uniqueDtypes: bool
  var unsafeObserved: bool

  action init: bool = all {
    softPct' = 65,
    hardPct' = 80,
    critPct' = 92,
    matrixRows' = 2,
    slotsBijective' = true,
    uniqueDtypes' = true,
    unsafeObserved' = false,
  }

  action stepValid(sp: int, hp: int, cp: int, nr: int, bij: bool, uniq: bool): bool = all {
    sp >= 50,
    sp < hp,
    hp < cp,
    cp <= 100,
    nr >= 1,
    bij == true,
    uniq == true,
    softPct' = sp,
    hardPct' = hp,
    critPct' = cp,
    matrixRows' = nr,
    slotsBijective' = bij,
    uniqueDtypes' = uniq,
    unsafeObserved' = if (sp < 50 or sp >= hp or hp >= cp or cp > 100 or nr < 1 or not(bij) or not(uniq)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(50, 75, 100, 1, true, true),
    stepValid(65, 80, 92, 2, true, true),
    stepValid(70, 85, 95, 4, true, true),
  }

  val invAll: bool =
    softPct >= 50 and
    softPct < hardPct and
    hardPct < critPct and
    critPct <= 100 and
    matrixRows >= 1 and
    slotsBijective and
    uniqueDtypes and
    not(unsafeObserved)
}
