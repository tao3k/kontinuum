// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module macos_apple_silicon_profile_and_family_safety_spec {
  var tileM: int
  var tileN: int
  var tileK: int
  var maxBatch: int
  var sramBytes: int
  var sramCapBytes: int
  var hwMaxSram: int
  var qosTierCode: int       // 1=efficiency-background, 2=balanced, 3=performance-foreground
  var unsafeObserved: bool

  action init = all {
    tileM' = 32,
    tileN' = 32,
    tileK' = 32,
    maxBatch' = 1024,
    sramBytes' = 0,
    sramCapBytes' = 16384,
    hwMaxSram' = 32768,
    qosTierCode' = 1,
    unsafeObserved' = false,
  }

  action specializeFamilyStep = {
    nondet tm = oneOf(Set(8, 16, 32, 64))
    nondet tn = oneOf(Set(32, 64))
    nondet tk = oneOf(Set(16, 32))
    nondet mb = oneOf(Set(64, 256, 1024))
    nondet sb = oneOf(Set(0, 8192, 16384, 32768))
    nondet sc = oneOf(Set(16384, 32768))
    nondet qt = oneOf(Set(1, 2, 3))
    all {
      mb >= tm,
      sb <= sc,
      tileM' = tm,
      tileN' = tn,
      tileK' = tk,
      maxBatch' = mb,
      sramBytes' = sb,
      sramCapBytes' = sc,
      hwMaxSram' = 32768,
      qosTierCode' = qt,
      unsafeObserved' = if (tm <= 0 or tn <= 0 or tk <= 0 or mb < tm or sb < 0 or sc <= 0 or sb > sc or sc > 32768 or qt < 1 or qt > 3) true else unsafeObserved,
    }
  }

  action step = specializeFamilyStep

  val invAll =
    not(unsafeObserved) and
    tileM > 0 and tileN > 0 and tileK > 0 and
    maxBatch >= tileM and
    sramBytes >= 0 and sramCapBytes > 0 and
    sramBytes <= sramCapBytes and sramCapBytes <= hwMaxSram and
    qosTierCode >= 1 and qosTierCode <= 3
}
