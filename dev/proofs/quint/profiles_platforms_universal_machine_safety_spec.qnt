// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module profiles_platforms_universal_machine_safety_spec {
  var archCount: int
  var opCount: int
  var coreSramBytes: int
  var forcedReady: bool
  var unsafeObserved: bool

  action init: bool = all {
    archCount' = 5,
    opCount' = 4,
    coreSramBytes' = 32768,
    forcedReady' = true,
    unsafeObserved' = false,
  }

  action stepValid(ac: int, oc: int, sram: int, fr: bool): bool = all {
    ac >= 5,
    oc >= 1,
    sram > 0,
    fr == true,
    archCount' = ac,
    opCount' = oc,
    coreSramBytes' = sram,
    forcedReady' = fr,
    unsafeObserved' = if (ac < 5 or oc < 1 or sram <= 0 or not(fr)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(5, 4, 32768, true),
    stepValid(5, 8, 32768, true),
    stepValid(6, 12, 49152, true),
  }

  val invAll: bool =
    archCount >= 5 and
    opCount >= 1 and
    coreSramBytes > 0 and
    forcedReady and
    not(unsafeObserved)
}
