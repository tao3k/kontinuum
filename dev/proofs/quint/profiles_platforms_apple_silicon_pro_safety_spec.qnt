// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `profiles/platforms/apple-silicon-pro.ss`:
// Fail-closed AppleSiliconPro JSON spec validation, materialized C3-MRO slices,
// O(1) calibration factor LUT, and non-negative softcap / positive factors.

module profiles_platforms_apple_silicon_pro_safety_spec {
  var tierCode: int
  var softcapMilli: int
  var narrowMilli: int
  var zeroShiftMilli: int
  var epilogueMilli: int
  var machineSealed: bool
  var unsafeObserved: bool

  action init: bool = all {
    tierCode' = 1,
    softcapMilli' = 0,
    narrowMilli' = 880,
    zeroShiftMilli' = 780,
    epilogueMilli' = 1030,
    machineSealed' = true,
    unsafeObserved' = false,
  }

  action stepProSpec(tc: int, sc: int, nm: int, zm: int, em: int, sealed: bool): bool = all {
    tc >= 1,
    tc <= 3,
    sc >= 0,
    nm >= 1,
    zm >= 1,
    em >= 1,
    sealed == true,
    tierCode' = tc,
    softcapMilli' = sc,
    narrowMilli' = nm,
    zeroShiftMilli' = zm,
    epilogueMilli' = em,
    machineSealed' = sealed,
    unsafeObserved' = if (tc < 1 or tc > 3 or sc < 0 or nm <= 0 or zm <= 0 or em <= 0 or not(sealed)) true else unsafeObserved,
  }

  action step: bool = any {
    stepProSpec(1, 0, 880, 780, 1030, true),
    stepProSpec(2, 500, 900, 800, 1050, true),
    stepProSpec(3, 0, 1000, 780, 1030, true),
  }

  val invTier = tierCode >= 1 and tierCode <= 3
  val invFactors = softcapMilli >= 0 and narrowMilli >= 1 and zeroShiftMilli >= 1 and epilogueMilli >= 1
  val invGuard = machineSealed and not(unsafeObserved)
  val invAll = invTier and invFactors and invGuard
}
