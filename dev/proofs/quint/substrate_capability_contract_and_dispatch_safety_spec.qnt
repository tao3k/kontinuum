// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module substrate_capability_contract_and_dispatch_safety_spec {
  var activeSlices: int      // 0..5
  var maxBlocks: int         // >= 1
  var ringCapacity: int      // >= 1
  var nHeads: int            // >= 1
  var nKvHeads: int          // >= 1, divides nHeads
  var decodePos: int         // >= 0
  var tokenId: int           // >= 0
  var plasBudget: int        // >= 1
  var unsafeObserved: bool

  action init = all {
    activeSlices' = 5,
    maxBlocks' = 64,
    ringCapacity' = 32,
    nHeads' = 8,
    nKvHeads' = 4,
    decodePos' = 0,
    tokenId' = 1,
    plasBudget' = 16,
    unsafeObserved' = false,
  }

  action dispatchSubstrateStep = {
    nondet sl = oneOf(Set(1, 3, 5))
    nondet mb = oneOf(Set(16, 64, 256))
    nondet rc = oneOf(Set(8, 32, 128))
    nondet nh = oneOf(Set(4, 8, 16))
    nondet nk = oneOf(Set(1, 2, 4))
    nondet dp = oneOf(Set(0, 7, 64))
    nondet tk = oneOf(Set(0, 42, 1024))
    nondet pb = oneOf(Set(1, 16, 64))
    all {
      nh % nk == 0,
      activeSlices' = sl,
      maxBlocks' = mb,
      ringCapacity' = rc,
      nHeads' = nh,
      nKvHeads' = nk,
      decodePos' = dp,
      tokenId' = tk,
      plasBudget' = pb,
      unsafeObserved' = if (sl < 0 or sl > 5 or mb <= 0 or rc <= 0 or nh <= 0 or nk <= 0 or (nh % nk != 0) or dp < 0 or tk < 0 or pb <= 0) true else unsafeObserved,
    }
  }

  action step = dispatchSubstrateStep

  val invAll =
    not(unsafeObserved) and
    activeSlices >= 0 and activeSlices <= 5 and
    maxBlocks > 0 and ringCapacity > 0 and
    nHeads > 0 and nKvHeads > 0 and (nHeads % nKvHeads == 0) and
    decodePos >= 0 and tokenId >= 0 and plasBudget > 0
}
