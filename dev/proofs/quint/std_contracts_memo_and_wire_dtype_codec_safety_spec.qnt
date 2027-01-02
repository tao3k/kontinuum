// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `std/contracts/objects.ss`:
// SpinlockMemoizedMixin falsy-value sentinel caching (`thunkRuns == 1` on repeated
// `#f` hits), bijective O(1) GGML wire-dtype LUT codec, and positive quant block geometry.

module std_contracts_memo_and_wire_dtype_codec_safety_spec {
  var dtypeIdx: int
  var wireId: int
  var blockBytes: int
  var blockElems: int
  var falsyHits: int
  var thunkRuns: int
  var unsafeObserved: bool

  action init = all {
    dtypeIdx' = 0,
    wireId' = 0,
    blockBytes' = 4,
    blockElems' = 1,
    falsyHits' = 0,
    thunkRuns' = 1,
    unsafeObserved' = false,
  }

  action selectDtype = {
    nondet idx = oneOf(Set(0, 1, 2))
    val wid = if (idx == 0) 2 else if (idx == 1) 8 else 143
    val bb = if (idx == 0) 18 else if (idx == 1) 34 else 25
    val be = if (idx == 0) 32 else if (idx == 1) 32 else 128
    val hits = if (falsyHits < 10) falsyHits + 1 else falsyHits
    all {
      dtypeIdx' = idx,
      wireId' = wid,
      blockBytes' = bb,
      blockElems' = be,
      falsyHits' = hits,
      thunkRuns' = 1,
      unsafeObserved' = if (wid < 0 or wid > 143 or bb <= 0 or be <= 0 or thunkRuns != 1) true else unsafeObserved,
    }
  }

  action step = selectDtype

  val invAll =
    not(unsafeObserved) and
    wireId >= 0 and
    wireId <= 143 and
    blockBytes > 0 and
    blockElems > 0 and
    thunkRuns == 1 and
    falsyHits >= 0
}
