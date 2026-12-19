// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module reasoning_decision_head_profiles_safety_spec {
  var backendTag: int
  var maxOptions: int
  var maxHeadDim: int
  var alignBytes: int
  var namesClean: bool
  var unsafeObserved: bool

  action init: bool = all {
    backendTag' = 1,
    maxOptions' = 32,
    maxHeadDim' = 256,
    alignBytes' = 256,
    namesClean' = true,
    unsafeObserved' = false,
  }

  action stepValid(bt: int, mo: int, mhd: int, ab: int, nc: bool): bool = all {
    bt >= 1,
    bt <= 3,
    mo >= 2,
    mo <= 4096,
    mhd >= 1,
    mhd <= 4096,
    (ab == 16 or ab == 64 or ab == 256 or ab == 4096),
    nc == true,
    backendTag' = bt,
    maxOptions' = mo,
    maxHeadDim' = mhd,
    alignBytes' = ab,
    namesClean' = nc,
    unsafeObserved' = if (bt < 1 or bt > 3 or mo < 2 or mo > 4096 or mhd < 1 or mhd > 4096 or ab < 16 or not(nc)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(1, 32, 256, 256, true),
    stepValid(2, 64, 512, 64, true),
    stepValid(3, 16, 128, 16, true),
    stepValid(1, 128, 1024, 4096, true),
  }

  val invAll: bool =
    backendTag >= 1 and backendTag <= 3 and
    maxOptions >= 2 and maxOptions <= 4096 and
    maxHeadDim >= 1 and maxHeadDim <= 4096 and
    alignBytes >= 16 and alignBytes <= 4096 and
    namesClean and
    not(unsafeObserved)
}
