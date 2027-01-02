// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SMH-4: Over-RAM Closed-Set Shortlist Bounded-KL Spine Collapse &
//        Bidirectional KV-Regime Baseline Recalibration (`invAll`).
//
// 1-to-1 with:
//   - LeanPoo: `dev/proofs/lean/ShannonEntropyBpat/OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw.lean`
//   - Scheme:  `fastpath-and-overram-policy.ss`, `pre-wired-overram-and-fastpath.ss`,
//              `std/decoding/objects.ss`, `device-driver-state-and-guards.ss`, `tree-grammar-driver.ss`

module overram_shortlist_spine_bounded_kl_and_kv_regime_recal_spec {

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def overramFusedSpineCompactAdmissible(
    overRam: bool, fused: bool, batch: int, spRow: int,
    floorQ16: int, stageCap: int, evictColdMmap: bool
  ): bool =
    overRam and fused and
    batch >= 2 and spRow + 1 == batch and
    floorQ16 >= 39322 and floorQ16 < 65536 and
    stageCap > 0 and evictColdMmap

  pure def overramFusedShortlistSpineBoundedKlAdmissible(
    overRam: bool, fused: bool, batch: int, spRow: int,
    floorQ16: int, stageCap: int, evictColdMmap: bool,
    shortlistBufValid: bool, shortlistLen: int
  ): bool =
    overramFusedSpineCompactAdmissible(
      overRam, fused, batch, spRow, floorQ16, stageCap, evictColdMmap
    ) and shortlistBufValid and shortlistLen > 0 and shortlistLen <= 1024

  pure def overramShortlistColdCap(
    baseCcap: int, stageCap: int, batch: int, kMin: int, spUsed: int
  ): int =
    val scLim = min2(max2(0, baseCcap), max2(0, stageCap))
    val bLim  = max2(max2(1, kMin), (max2(1, batch) + 3) / 4)
    val spRes = max2(0, spUsed) + 1
    min2(scLim, max2(bLim, spRes))

  pure def kvRegimeB1RecalRequired(calValid: bool, calPos: int, curPos: int): bool =
    val hi = max2(calPos, curPos)
    val lo = max2(1, min2(calPos, curPos))
    calValid and hi >= 512 and hi >= 2 * lo

  pure def mtpRoiAdmitWithRecal(
    b1Cal: bool, mtpAligned: bool, recalPending: bool, skipRem: int
  ): bool =
    (not(recalPending)) and (b1Cal or mtpAligned) and skipRem == 0

  var overRam: bool
  var b1Cal: bool
  var b1CalPos: int
  var b1RecalPending: bool
  var curPos: int
  var baseB1Us: int
  var skipRem: int
  var falseLockouts: int
  var shortlistViolations: int
  var multiWaveHops: int

  action init = all {
    overRam' = true,
    b1Cal' = false,
    b1CalPos' = 0,
    b1RecalPending' = false,
    curPos' = 40,
    baseB1Us' = 125000,
    skipRem' = 0,
    falseLockouts' = 0,
    shortlistViolations' = 0,
    multiWaveHops' = 0,
  }

  // SMH-4a: Execute an Over-RAM or In-RAM fused shortlist hop or open-vocab prefill.
  action stepShortlistOrPrefill = {
    nondet isOver = oneOf(Set(true, false))
    nondet isFused = oneOf(Set(true, false))
    nondet batch = oneOf(Set(2, 8, 12, 14, 16, 32))
    nondet spRow = oneOf(Set(0, 1, 7, 11, 13, 15, 31))
    nondet floorQ16 = oneOf(Set(39322, 45875, 65536))
    nondet stageCap = oneOf(Set(16, 32))
    nondet slBuf = oneOf(Set(true, false))
    nondet slLen = oneOf(Set(0, 32, 64, 1024, 32768))
    nondet spUsed = oneOf(Set(0, 1, 2, 3, 4))
    val baseCcap = min2(stageCap, max2(8, (batch + 1) / 2))
    val adm = overramFusedShortlistSpineBoundedKlAdmissible(
      isOver, isFused, batch, spRow, floorQ16, stageCap, true, slBuf, slLen
    )
    val cap = overramShortlistColdCap(baseCcap, stageCap, batch, 3, spUsed)
    val badAdm = adm and (
      (not(isOver)) or floorQ16 >= 65536 or slLen == 0 or slLen > 1024 or spRow + 1 != batch
    )
    val badCap = adm and (cap > stageCap or cap > baseCcap or (spUsed + 1 <= min2(baseCcap, stageCap) and cap < spUsed + 1))
    all {
      overRam' = overRam,
      b1Cal' = b1Cal,
      b1CalPos' = b1CalPos,
      b1RecalPending' = b1RecalPending,
      curPos' = curPos,
      baseB1Us' = baseB1Us,
      skipRem' = skipRem,
      falseLockouts' = falseLockouts,
      shortlistViolations' = shortlistViolations + (if (badAdm or badCap) 1 else 0),
      multiWaveHops' = multiWaveHops + (if (adm and cap > stageCap) 1 else 0),
    }
  }

  // SMH-4b: Begin a new turn across short/4K/8K KV buckets (expansion or contraction).
  action stepBeginTurn = {
    nondet nextPos = oneOf(Set(27, 41, 180, 1024, 3864, 8192))
    val needRecal = kvRegimeB1RecalRequired(b1Cal, b1CalPos, nextPos)
    all {
      overRam' = overRam,
      curPos' = nextPos,
      b1Cal' = if (needRecal) false else b1Cal,
      b1RecalPending' = if (needRecal) true else b1RecalPending,
      b1CalPos' = b1CalPos,
      baseB1Us' = baseB1Us,
      skipRem' = 0,
      falseLockouts' = falseLockouts,
      shortlistViolations' = shortlistViolations,
      multiWaveHops' = multiWaveHops,
    }
  }

  // SMH-4b: Execute either a B=1 calibration wave (possibly with cold handoff) or an MTP wave.
  action stepDecodeWave = {
    nondet coldHandoff = oneOf(Set(true, false))
    val trueB1 = if (curPos >= 2048) 165000 else if (curPos >= 512) 145000 else 125000
    val admitMtp = mtpRoiAdmitWithRecal(b1Cal, true, b1RecalPending, skipRem)
    if (not(admitMtp)) {
      // Execute B=1 wave; clean warm B=1 clears b1RecalPending in 1 wave!
      all {
        overRam' = overRam,
        curPos' = curPos + 1,
        b1Cal' = if (coldHandoff) b1Cal else true,
        b1RecalPending' = if (coldHandoff) b1RecalPending else false,
        b1CalPos' = if (coldHandoff) b1CalPos else curPos,
        baseB1Us' = if (coldHandoff) baseB1Us else trueB1,
        skipRem' = if (skipRem > 0) skipRem - 1 else 0,
        falseLockouts' = falseLockouts,
        shortlistViolations' = shortlistViolations,
        multiWaveHops' = multiWaveHops,
      }
    } else {
      // Execute MTP B=2 wave that genuinely beats trueB1 (1.60 * trueB1 for 2 toks = 0.80 * trueB1/tok)
      val waveUs = (trueB1 * 16) / 10
      val thrUs  = (baseB1Us * 102) / 100
      val tripFalse = b1Cal and (waveUs > 2 * thrUs)
      all {
        overRam' = overRam,
        curPos' = curPos + 2,
        b1Cal' = b1Cal,
        b1RecalPending' = b1RecalPending,
        b1CalPos' = b1CalPos,
        baseB1Us' = baseB1Us,
        skipRem' = if (tripFalse) 128 else skipRem,
        falseLockouts' = falseLockouts + (if (tripFalse) 1 else 0),
        shortlistViolations' = shortlistViolations,
        multiWaveHops' = multiWaveHops,
      }
    }
  }

  // SMH-4b: Direct warm B=1 wave (e.g. cold boot or high-entropy B=1) calibrates baseB1Us at curPos.
  action stepDirectB1Calibration = {
    val trueB1 = if (curPos >= 2048) 165000 else if (curPos >= 512) 145000 else 125000
    all {
      overRam' = overRam,
      curPos' = curPos + 1,
      b1Cal' = true,
      b1RecalPending' = false,
      b1CalPos' = curPos,
      baseB1Us' = trueB1,
      skipRem' = if (skipRem > 0) skipRem - 1 else 0,
      falseLockouts' = falseLockouts,
      shortlistViolations' = shortlistViolations,
      multiWaveHops' = multiWaveHops,
    }
  }

  action step = any {
    stepShortlistOrPrefill,
    stepBeginTurn,
    stepDirectB1Calibration,
    stepDecodeWave,
  }

  val invNoShortlistViolations = shortlistViolations == 0
  val invNoMultiWaveHops = multiWaveHops == 0
  val invNoFalseCrossBucketLockouts = falseLockouts == 0
  val invRecalAndCalMutuallyExclusive = not(b1Cal and b1RecalPending)

  val invAll =
    invNoShortlistViolations and
    invNoMultiWaveHops and
    invNoFalseCrossBucketLockouts and
    invRecalAndCalMutuallyExclusive
}
