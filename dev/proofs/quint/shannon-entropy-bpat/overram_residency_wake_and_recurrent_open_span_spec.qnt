// -*- quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SMH-2: Over-RAM Live-hot0 Premount, Single-Shot Mid-Turn Residency Canary Wake,
//        Recurrent SG-9 Open-Span 0-ULP Rewind & Tight-Residency Adaptive Row Floor.

module overram_residency_wake_and_recurrent_open_span_spec {
  pure val N_EXP = 256
  pure val RESERVE = 16
  pure val FL_EFF = 49152
  pure val FL_SPEC_BASE = 39322

  // State variables
  var cap: int
  var turnStartHot0: int
  var liveHot0: int
  var skipRem: int
  var wakeUsed: bool
  var wakeCountThisTurn: int

  // Open-span recurrent GDN state model
  var hasRec: bool
  var wPos0: int
  var pos: int
  var gdnPos: int
  var inputsSaved: bool
  var waveB: int
  var lastAction: str

  pure def premountDeficit(hot0: int, c: int, e: int, tgtPct: int, res: int): int = {
    val targetHot = (e * tgtPct + 99) / 100
    val maxHot = if (c > res) c - res else 0
    val goalHot = if (maxHot < targetHot) maxHot else targetHot
    if (goalHot > hot0) goalHot - hot0 else 0
  }

  pure def isWarm(hot0: int, c: int, e: int): bool =
    e > 0 and c > 0 and hot0 * 100 >= e * 30 and hot0 * 100 >= c * 50

  pure def canMidturnWake(tsHot: int, curHot: int, c: int, e: int, sr: int, used: bool): bool =
    sr > 0 and not(used) and isWarm(curHot, c, e) and
    (not(isWarm(tsHot, c, e)) or (curHot >= tsHot and (curHot - tsHot) * 100 >= e * 10))

  pure def rewindAction(rec: bool, wp0: int, p1: int, rtgt: int, saved: bool, wb: int): str =
    if (rtgt > p1) "fail-closed"
    else if (rtgt == p1) "none"
    else if (not(rec)) "kv-only"
    else if (rtgt < wp0) "fail-closed"
    else if (rtgt - wp0 == 0) "recur-restore-zero"
    else if (saved and (rtgt - wp0) < wb) "recur-restore-replay"
    else "fail-closed"

  pure def adaptiveSpecFloor(b: int, rowIdx: int, flEff: int, rawFl: int): int =
    if (rawFl >= 65536) 65536
    else if (b <= 1 or rowIdx == 0) flEff
    else if (flEff < FL_SPEC_BASE) flEff else FL_SPEC_BASE

  action init = all {
    cap' = 151,
    turnStartHot0' = 22,
    liveHot0' = 22,
    skipRem' = 0,
    wakeUsed' = false,
    wakeCountThisTurn' = 0,
    hasRec' = true,
    wPos0' = 64,
    pos' = 64,
    gdnPos' = 64,
    inputsSaved' = false,
    waveB' = 1,
    lastAction' = "none",
  }

  action silenceWarmPremount = {
    val add = premountDeficit(liveHot0, cap, N_EXP, 40, RESERVE)
    val nh = liveHot0 + add
    all {
      cap' = cap,
      turnStartHot0' = nh,
      liveHot0' = nh,
      skipRem' = skipRem,
      wakeUsed' = wakeUsed,
      wakeCountThisTurn' = wakeCountThisTurn,
      hasRec' = hasRec,
      wPos0' = wPos0,
      pos' = pos,
      gdnPos' = gdnPos,
      inputsSaved' = inputsSaved,
      waveB' = waveB,
      lastAction' = lastAction,
    }
  }

  action beginNewTurn = {
    nondet c = oneOf(Set(84, 151))
    nondet h0 = oneOf(Set(22, 48, 96, 120))
    val effH = if (h0 + RESERVE <= c) h0 else c - RESERVE
    all {
      cap' = c,
      turnStartHot0' = effH,
      liveHot0' = effH,
      skipRem' = 0,
      wakeUsed' = false,
      wakeCountThisTurn' = 0,
      hasRec' = hasRec,
      wPos0' = pos,
      pos' = pos,
      gdnPos' = gdnPos,
      inputsSaved' = false,
      waveB' = 1,
      lastAction' = "none",
    }
  }

  action enterCooldown = all {
    skipRem == 0,
    cap' = cap,
    turnStartHot0' = turnStartHot0,
    liveHot0' = liveHot0,
    skipRem' = 16,
    wakeUsed' = wakeUsed,
    wakeCountThisTurn' = wakeCountThisTurn,
    hasRec' = hasRec,
    wPos0' = wPos0,
    pos' = pos,
    gdnPos' = gdnPos,
    inputsSaved' = inputsSaved,
    waveB' = waveB,
    lastAction' = lastAction,
  }

  action b1FreeFillAndMaybeWake = {
    val maxFill = cap - RESERVE
    val nh = if (liveHot0 + 8 <= maxFill) liveHot0 + 8 else maxFill
    val sr1 = if (skipRem > 0) skipRem - 1 else 0
    val fire = canMidturnWake(turnStartHot0, nh, cap, N_EXP, sr1, wakeUsed)
    all {
      cap' = cap,
      turnStartHot0' = turnStartHot0,
      liveHot0' = nh,
      skipRem' = if (fire) 0 else sr1,
      wakeUsed' = if (fire) true else wakeUsed,
      wakeCountThisTurn' = if (fire) wakeCountThisTurn + 1 else wakeCountThisTurn,
      hasRec' = hasRec,
      wPos0' = wPos0,
      pos' = pos,
      gdnPos' = gdnPos,
      inputsSaved' = inputsSaved,
      waveB' = waveB,
      lastAction' = lastAction,
    }
  }

  action runOpenSpanWaveAndRewind = {
    nondet wb = oneOf(Set(1, 2, 3, 4))
    nondet nAcc = oneOf(Set(1, 2, 3, 4))
    val effAcc = if (nAcc <= wb) nAcc else wb
    val wp0 = pos
    val p1 = pos + effAcc
    val saved = wb >= 2
    nondet keepOff = oneOf(Set(0, 1, 2, 3, 4))
    val rtgt = if (keepOff <= effAcc) wp0 + keepOff else p1
    val act = rewindAction(hasRec, wp0, p1, rtgt, saved, wb)
    all {
      cap' = cap,
      turnStartHot0' = turnStartHot0,
      liveHot0' = liveHot0,
      skipRem' = skipRem,
      wakeUsed' = wakeUsed,
      wakeCountThisTurn' = wakeCountThisTurn,
      hasRec' = hasRec,
      wPos0' = wp0,
      pos' = if (act == "fail-closed") p1 else rtgt,
      gdnPos' = if (act == "fail-closed") p1 else rtgt,
      inputsSaved' = saved,
      waveB' = wb,
      lastAction' = act,
    }
  }

  action step = any {
    silenceWarmPremount,
    beginNewTurn,
    enterCooldown,
    b1FreeFillAndMaybeWake,
    runOpenSpanWaveAndRewind,
  }

  val invDynamicReservePreserved =
    liveHot0 + RESERVE <= cap

  val invMidturnWakeAtMostOnce =
    wakeCountThisTurn <= 1 and (wakeCountThisTurn == 0 or wakeUsed)

  val invRecurrentStateExactZeroUlp =
    gdnPos == pos

  val invRecurrentNeverKvOnly =
    not(hasRec and lastAction == "kv-only")

  val invSpecFloorBoundedForOverram1cb =
    adaptiveSpecFloor(4, 1, FL_EFF, FL_EFF) <= FL_SPEC_BASE and
    adaptiveSpecFloor(4, 0, FL_EFF, FL_EFF) == FL_EFF

  val invAll =
    invDynamicReservePreserved and
    invMidturnWakeAtMostOnce and
    invRecurrentStateExactZeroUlp and
    invRecurrentNeverKvOnly and
    invSpecFloorBoundedForOverram1cb
}
