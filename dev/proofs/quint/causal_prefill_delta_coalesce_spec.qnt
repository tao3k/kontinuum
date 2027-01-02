// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint state-machine model for Non-Recurrent Single-Pass Anchor
// Coalescing and Silicon-Pareto Causal-Padded Delta-Prefill Decomposition.
// Verified 1-to-1 with:
//   `dev/proofs/lean/NeuralDrafterDominanceForceCloseParityAndPrefillClosureLaw.lean`

module causal_prefill_delta_coalesce_spec {

  var hasRecurrent: bool
  var inram: bool
  var effCap: int
  var kvPos: int
  var dfPos: int
  var startPos: int
  var targetPos: int
  var effAnchor: int
  var wavesRun: int
  var maxWaveExecB: int
  var lastExecB: int
  var lastRealCb: int
  var allPrewarmed: bool
  var anchorSplitCount: int

  pure def prewarmedWidth(w: int): bool =
    w == 1 or w == 2 or w == 4 or w == 8 or w == 16 or w == 32 or w == 64 or
    w == 128 or w == 256 or w == 512

  pure def causalPadWidth(rec: bool, inr: bool, n: int): int =
    if (rec or not(inr)) n
    else if (n == 3) 4
    else if (n >= 5 and n <= 7) 8
    else if (n >= 9 and n <= 15) 16
    else if (n >= 25 and n <= 31) 32
    else n

  pure def floorPow2(x: int): int =
    if (x >= 512) 512
    else if (x >= 256) 256
    else if (x >= 128) 128
    else if (x >= 64) 64
    else if (x >= 32) 32
    else if (x >= 16) 16
    else if (x >= 8) 8
    else if (x >= 4) 4
    else if (x >= 2) 2
    else 1

  pure def effectiveAnchor(rec: bool, tot: int, reqAnc: int): int =
    if (rec) (if (reqAnc <= tot) reqAnc else tot)
    else tot

  pure def nextChunk(rec: bool, inr: bool, rem: int, cap: int): int =
    val pw = causalPadWidth(rec, inr, rem)
    if (inr and pw > rem and pw <= cap) rem
    else floorPow2(if (rem <= cap) rem else cap)

  pure def tapRows(realCb: int, execB: int): int =
    if (realCb <= execB) realCb else execB

  action init = {
    nondet rec = oneOf(Set(false, false, false, true))
    nondet inr = oneOf(Set(true, true, true, false))
    nondet cap = oneOf(Set(32, 64, 256, 512))
    nondet st = oneOf(Set(0, 64, 300))
    nondet delta = oneOf(Set(3, 6, 14, 22, 24, 27, 35, 79))
    val tot = st + delta
    val reqAnc = if (delta > 3) tot - 3 else tot
    val eAnc = effectiveAnchor(rec, tot, reqAnc)
    all {
      hasRecurrent' = rec,
      inram' = inr,
      effCap' = cap,
      kvPos' = st,
      dfPos' = st,
      startPos' = st,
      targetPos' = tot,
      effAnchor' = eAnc,
      wavesRun' = 0,
      maxWaveExecB' = 0,
      lastExecB' = 0,
      lastRealCb' = 0,
      allPrewarmed' = true,
      anchorSplitCount' = if (eAnc < tot and eAnc > st) 1 else 0,
    }
  }

  action runNextChunk = {
    val segEnd = if (kvPos < effAnchor) effAnchor else targetPos
    val rem = segEnd - kvPos
    val cb = if (rem <= 0) 0 else if (not(inram)) rem else nextChunk(hasRecurrent, inram, rem, effCap)
    val padW = causalPadWidth(hasRecurrent, inram, cb)
    val execB = if (padW > cb and padW <= effCap) padW else cb
    val tRows = tapRows(cb, execB)
    val nextKv = kvPos + cb
    val nextDf = dfPos + tRows
    val nextMaxB = if (execB > maxWaveExecB) execB else maxWaveExecB
    all {
      rem > 0,
      hasRecurrent' = hasRecurrent,
      inram' = inram,
      effCap' = effCap,
      kvPos' = nextKv,
      dfPos' = nextDf,
      startPos' = startPos,
      targetPos' = targetPos,
      effAnchor' = effAnchor,
      wavesRun' = wavesRun + 1,
      maxWaveExecB' = nextMaxB,
      lastExecB' = execB,
      lastRealCb' = cb,
      allPrewarmed' = (allPrewarmed and (not(inram) or prewarmedWidth(execB))),
      anchorSplitCount' = anchorSplitCount,
    }
  }

  action startNewTurn = {
    nondet delta = oneOf(Set(3, 6, 14, 22, 24, 27, 35))
    val st = kvPos
    val tot = st + delta
    val reqAnc = if (delta > 3) tot - 3 else tot
    val eAnc = effectiveAnchor(hasRecurrent, tot, reqAnc)
    all {
      kvPos == targetPos,
      kvPos < 600,
      hasRecurrent' = hasRecurrent,
      inram' = inram,
      effCap' = effCap,
      kvPos' = st,
      dfPos' = dfPos,
      startPos' = st,
      targetPos' = tot,
      effAnchor' = eAnc,
      wavesRun' = 0,
      maxWaveExecB' = 0,
      lastExecB' = 0,
      lastRealCb' = 0,
      allPrewarmed' = true,
      anchorSplitCount' = if (eAnc < tot and eAnc > st) 1 else 0,
    }
  }

  action step = any {
    runNextChunk,
    startNewTurn,
  }

  val inv_exact_kv_dflash_parity: bool =
    kvPos == dfPos and kvPos <= targetPos

  val inv_non_recurrent_never_splits_anchor: bool =
    not(hasRecurrent) implies (anchorSplitCount == 0 and effAnchor == targetPos)

  val inv_recurrent_never_pads: bool =
    hasRecurrent implies (lastExecB == lastRealCb)

  val inv_inram_exec_bounded_and_prewarmed: bool =
    inram implies (maxWaveExecB <= effCap and allPrewarmed)

  val inv_small_delta_wave_bound: bool =
    val d = targetPos - startPos
    val singleWaveTarget =
      d == 3 or (d >= 5 and d <= 7) or (d >= 9 and d <= 15) or (d >= 25 and d <= 31)
    ((not(hasRecurrent) and inram and d <= 31 and kvPos == targetPos)
      implies (wavesRun <= 2)) and
    ((not(hasRecurrent) and inram and singleWaveTarget and kvPos == targetPos)
      implies (wavesRun == 1))

  val inv_no_dummy_tap_contamination: bool =
    lastRealCb <= lastExecB and (dfPos <= targetPos)

  val all_invariants: bool =
    inv_exact_kv_dflash_parity and
    inv_non_recurrent_never_splits_anchor and
    inv_recurrent_never_pads and
    inv_inram_exec_bounded_and_prewarmed and
    inv_small_delta_wave_bound and
    inv_no_dummy_tap_contamination
}
