// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module compiler_contract_decoder_types_safety_spec {
  var modeCode: int
  var accepted: bool
  var tokensGenerated: int
  var tokensWasted: int
  var wastePct: int
  var zeroLeak: bool
  var unsafeObserved: bool

  action init = all {
    modeCode' = 0,
    accepted' = false,
    tokensGenerated' = 16,
    tokensWasted' = 4,
    wastePct' = 75,
    zeroLeak' = true,
    unsafeObserved' = false,
  }

  action recordMode(mc: int, acc: bool, gen: int, wst: int, pct: int, zl: bool): bool = all {
    mc >= 0,
    mc <= 1,
    gen >= 1,
    wst >= 0,
    wst <= gen,
    pct >= 0,
    pct <= 100,
    modeCode' = mc,
    accepted' = acc,
    tokensGenerated' = gen,
    tokensWasted' = wst,
    wastePct' = pct,
    zeroLeak' = zl,
    unsafeObserved' = if (mc < 0 or mc > 1 or wst > gen or pct < 0 or pct > 100) true else unsafeObserved,
  }

  action step = any {
    recordMode(0, true, 32, 4, 87, true),
    recordMode(0, true, 24, 2, 91, true),
    recordMode(1, false, 40, 40, 0, true),
    recordMode(1, true, 48, 12, 75, true),
  }

  val invClosedMode = modeCode >= 0 and modeCode <= 1
  val invTokenConservation = tokensGenerated >= 0 and tokensWasted >= 0 and tokensWasted <= tokensGenerated
  val invBoundedWastePct = wastePct >= 0 and wastePct <= 100
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invClosedMode and invTokenConservation and invBoundedWastePct and invNoUnsafe
}
