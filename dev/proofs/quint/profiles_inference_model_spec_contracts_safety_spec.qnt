// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module profiles_inference_model_spec_contracts_safety_spec {
  var nHeads: int
  var nKvHeads: int
  var nRoutedExperts: int
  var nExpertsPerTok: int
  var isMoe: bool
  var defaultWin: int
  var maxWin: int
  var maxW: int
  var uniqueBindings: int
  var unsafeObserved: bool

  action init = all {
    nHeads' = 8,
    nKvHeads' = 2,
    nRoutedExperts' = 0,
    nExpertsPerTok' = 1,
    isMoe' = false,
    defaultWin' = 4,
    maxWin' = 4,
    maxW' = 4,
    uniqueBindings' = 2,
    unsafeObserved' = false,
  }

  action selectSpec(nh: int, nkv: int, nre: int, nept: int, moe: bool, dw: int, xw: int, mw: int, ub: int): bool = all {
    nh > 0,
    nkv > 0,
    nkv <= nh,
    nh % nkv == 0,
    nept > 0,
    if (moe) (nre > 0 and nept <= nre) else (nre == 0),
    dw > 0,
    dw <= xw,
    xw <= mw,
    ub >= 1,
    nHeads' = nh,
    nKvHeads' = nkv,
    nRoutedExperts' = nre,
    nExpertsPerTok' = nept,
    isMoe' = moe,
    defaultWin' = dw,
    maxWin' = xw,
    maxW' = mw,
    uniqueBindings' = ub,
    unsafeObserved' = if (nh % nkv != 0 or dw > xw or xw > mw or (moe and (nre <= 0 or nept > nre))) true else unsafeObserved,
  }

  action step = any {
    selectSpec(16, 8, 128, 8, true, 6, 6, 6, 3),
    selectSpec(32, 8, 0, 1, false, 4, 4, 6, 2),
    selectSpec(64, 8, 256, 8, true, 4, 6, 8, 4),
  }

  val invGqaDivisible = nHeads > 0 and nKvHeads > 0 and nKvHeads <= nHeads and nHeads % nKvHeads == 0
  val invMoeCoherent = if (isMoe) (nRoutedExperts > 0 and nExpertsPerTok >= 1 and nExpertsPerTok <= nRoutedExperts) else (nRoutedExperts == 0)
  val invSpecWindowOrder = defaultWin > 0 and defaultWin <= maxWin and maxWin <= maxW
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invGqaDivisible and invMoeCoherent and invSpecWindowOrder and invNoUnsafe
}
