// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for:
//   1. Strict Entropy-Monotone ZeroUlpExact Relaxation & Asymmetric Fast 2->1 Recovery,
//   2. Certificate-Consistent Shortlist B=1 `t1-ms-ewma` Calibration,
//   3. Shortlist-Aware Double-Monotone In-RAM Coalesced `tau(B)` Priors.

module monotone_cert_relax_shortlist_t1_and_tau_prior_spec {

  pure val RANK_BKL : int = 0
  pure val RANK_ARGMAX : int = 1
  pure val RANK_ZERO_ULP : int = 2

  pure val H_LO : int = 1000
  pure val H_HI : int = 3500
  pure val HYST : int = 250
  pure val MIN_MARGIN : int = 250
  pure val MIN_MARGIN_SPAN : int = 1000
  pure val BASE_MIN_DWELL : int = 2
  pure val QUANTUM_4TO8_MAX_BPS : int = 11800

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def clampRank(r: int): int = maxInt(0, minInt(2, r))

  pure def certRelaxDwellThreshold(asym: bool, c: int): int =
    if (asym and c == RANK_ZERO_ULP) 1 else BASE_MIN_DWELL

  pure def certRelaxHAdmissible(c: int, h: int): bool =
    if (c >= RANK_ZERO_ULP) (h + HYST <= H_HI) else (h + HYST <= H_LO)

  pure def monotoneCertNext(
      asym: bool, inSpan: bool, fresh: bool,
      curGov: int, floorR: int, spanR: int, dw: int, h: int, m: int): { gov: int, eff: int, dwell: int } =
    val c = clampRank(curGov)
    val f = clampRank(floorR)
    val g = clampRank(spanR)
    if (not(asym)) {
      if (inSpan) {
        val snap = maxInt(f, g)
        { gov: snap, eff: snap, dwell: 0 }
      } else if (not(fresh) or h < 0 or h > H_HI or m < MIN_MARGIN) {
        { gov: RANK_ZERO_ULP, eff: RANK_ZERO_ULP, dwell: 0 }
      } else if (h > H_LO) {
        if (c < RANK_ARGMAX) {
          { gov: RANK_ARGMAX, eff: maxInt(f, RANK_ARGMAX), dwell: 0 }
        } else if (c == RANK_ZERO_ULP and certRelaxHAdmissible(c, h)) {
          val req = certRelaxDwellThreshold(false, c)
          if (dw >= req) { gov: RANK_ARGMAX, eff: maxInt(f, RANK_ARGMAX), dwell: 0 }
          else { gov: RANK_ZERO_ULP, eff: RANK_ZERO_ULP, dwell: dw + 1 }
        } else {
          { gov: c, eff: maxInt(f, c), dwell: 0 }
        }
      } else {
        if (c == RANK_BKL) {
          { gov: RANK_BKL, eff: f, dwell: dw + 1 }
        } else if (certRelaxHAdmissible(c, h)) {
          val req = certRelaxDwellThreshold(false, c)
          if (dw >= req) {
            val nxt = c - 1
            { gov: nxt, eff: maxInt(f, nxt), dwell: 0 }
          } else {
            { gov: c, eff: maxInt(f, c), dwell: dw + 1 }
          }
        } else {
          { gov: c, eff: maxInt(f, c), dwell: 0 }
        }
      }
    } else if (not(inSpan)) {
      if (not(fresh) or h < 0 or h > H_HI) {
        { gov: RANK_ZERO_ULP, eff: RANK_ZERO_ULP, dwell: 0 }
      } else if (m < MIN_MARGIN) {
        val tgt = maxInt(f, RANK_ARGMAX)
        { gov: tgt, eff: tgt, dwell: 0 }
      } else if (h > H_LO) {
        if (c < RANK_ARGMAX) {
          val tgt = maxInt(f, RANK_ARGMAX)
          { gov: tgt, eff: tgt, dwell: 0 }
        } else if (c == RANK_ZERO_ULP and certRelaxHAdmissible(c, h)) {
          val req = certRelaxDwellThreshold(true, c)
          if (dw >= req) {
            val tgt = maxInt(f, RANK_ARGMAX)
            { gov: tgt, eff: tgt, dwell: 0 }
          } else {
            { gov: RANK_ZERO_ULP, eff: RANK_ZERO_ULP, dwell: dw + 1 }
          }
        } else {
          val tgt = maxInt(f, c)
          { gov: tgt, eff: tgt, dwell: 0 }
        }
      } else {
        if (c <= f) {
          { gov: f, eff: f, dwell: dw + 1 }
        } else if (certRelaxHAdmissible(c, h)) {
          val req = certRelaxDwellThreshold(true, c)
          if (dw >= req) {
            val nxt = maxInt(f, c - 1)
            { gov: nxt, eff: nxt, dwell: 0 }
          } else {
            { gov: c, eff: maxInt(f, c), dwell: dw + 1 }
          }
        } else {
          { gov: c, eff: maxInt(f, c), dwell: 0 }
        }
      }
    } else {
      val sf = maxInt(f, RANK_ARGMAX)
      if (not(fresh) or h < 0 or h > H_HI) {
        val snap = maxInt(f, g)
        { gov: snap, eff: snap, dwell: 0 }
      } else if (m < MIN_MARGIN_SPAN) {
        { gov: sf, eff: sf, dwell: 0 }
      } else if (h > H_LO) {
        if (c < RANK_ARGMAX) {
          { gov: RANK_ARGMAX, eff: sf, dwell: 0 }
        } else if (c == RANK_ZERO_ULP and certRelaxHAdmissible(c, h)) {
          val req = certRelaxDwellThreshold(true, c)
          if (dw >= req) { gov: RANK_ARGMAX, eff: sf, dwell: 0 }
          else { gov: RANK_ZERO_ULP, eff: RANK_ZERO_ULP, dwell: dw + 1 }
        } else {
          { gov: maxInt(RANK_ARGMAX, c), eff: maxInt(sf, c), dwell: 0 }
        }
      } else {
        if (c <= RANK_ARGMAX) {
          { gov: RANK_ARGMAX, eff: sf, dwell: dw + 1 }
        } else if (certRelaxHAdmissible(c, h)) {
          val req = certRelaxDwellThreshold(true, c)
          if (dw >= req) {
            val nxt = maxInt(RANK_ARGMAX, c - 1)
            { gov: nxt, eff: maxInt(sf, nxt), dwell: 0 }
          } else {
            { gov: c, eff: maxInt(sf, c), dwell: dw + 1 }
          }
        } else {
          { gov: c, eff: maxInt(sf, c), dwell: 0 }
        }
      }
    }

  pure def b1T1CalMode(cold: bool, slCap: bool, dfSl: bool, slCal: bool, obs: int): str =
    if (cold) "skip"
    else if (slCap and dfSl and not(slCal)) "seed"
    else if (slCap and not(dfSl) and obs > 0) "skip"
    else if (obs == 0) "seed"
    else "ewma"

  pure def inramCoalInitTauMilli(sl: bool, lane: int, w: int): int =
    if (sl) {
      if (w <= 2) { if (lane == 0) 1500 else if (lane == 1) 1550 else 1650 }
      else if (w <= 4) { if (lane == 0) 2250 else if (lane == 1) 2350 else 2550 }
      else if (w <= 8) { if (lane == 0) 2550 else if (lane == 1) 2700 else 3200 }
      else { if (lane == 0) 3550 else if (lane == 1) 3750 else 4200 }
    } else {
      if (w <= 2) { if (lane == 0) 1400 else if (lane == 1) 1450 else 1500 }
      else if (w <= 4) { if (lane == 0) 1550 else if (lane == 1) 1680 else 1850 }
      else if (w <= 8) { if (lane == 0) 1650 else if (lane == 1) 1900 else 2200 }
      else { if (lane == 0) 3400 else if (lane == 1) 3650 else 3950 }
    }

  var asymMode : bool
  var slCapable : bool
  var callerFloor : int
  var spanGuard : int
  var inSpan : bool
  var govRank : int
  var effRank : int
  var calmDwell : int
  var t1Ms : int
  var t1Obs : int
  var slCalibrated : bool
  var zeroulpPolluted : bool
  var deadZoneTrapped : bool

  action init = all {
    nondet am = oneOf(Set(true, false))
    nondet sc = oneOf(Set(true, false))
    nondet cf = oneOf(Set(0, 1, 2))
    all {
      asymMode' = am,
      slCapable' = sc,
      callerFloor' = cf,
      spanGuard' = 2,
      inSpan' = false,
      govRank' = 2,
      effRank' = 2,
      calmDwell' = 0,
      t1Ms' = 22500,
      t1Obs' = 0,
      slCalibrated' = false,
      zeroulpPolluted' = false,
      deadZoneTrapped' = false,
    }
  }

  action stepCertWave = all {
    nondet sp = oneOf(Set(true, false))
    nondet fr = oneOf(Set(true, false))
    nondet h  = oneOf(Set(400, 750, 850, 950, 1000, 1500, 3250, 3600))
    nondet m  = oneOf(Set(100, 500, 1200))
    val nxt = monotoneCertNext(asymMode, sp, fr, govRank, callerFloor, spanGuard, calmDwell, h, m)
    // Detect any dead-zone dwell wipe when c=2, fresh, calm h in (750, 1000], safe margin
    val safeM = if (sp and asymMode) (m >= MIN_MARGIN_SPAN) else (m >= MIN_MARGIN)
    val shouldAdvance = (govRank == 2) and fr and (h >= 0) and (h <= H_LO) and safeM and (asymMode or not(sp)) and (callerFloor < 2)
    val dzBug = shouldAdvance and (nxt.eff == 2) and (nxt.dwell == 0)
    all {
      inSpan' = sp,
      govRank' = nxt.gov,
      effRank' = nxt.eff,
      calmDwell' = nxt.dwell,
      deadZoneTrapped' = (deadZoneTrapped or dzBug),
      asymMode' = asymMode,
      slCapable' = slCapable,
      callerFloor' = callerFloor,
      spanGuard' = spanGuard,
      t1Ms' = t1Ms,
      t1Obs' = t1Obs,
      slCalibrated' = slCalibrated,
      zeroulpPolluted' = zeroulpPolluted,
    }
  }

  action stepB1Wave = all {
    nondet cold = oneOf(Set(true, false))
    val dfSl = slCapable and (effRank < 2)
    val wms  = if (cold) 95000 else if (dfSl) 16500 else 24600
    val mode = b1T1CalMode(cold, slCapable, dfSl, slCalibrated, t1Obs)
    val nxtT1 =
      if (mode == "skip") t1Ms
      else if (mode == "seed") wms
      else (t1Ms * 4 + wms) / 5
    val nxtObs = if (mode == "skip") t1Obs else t1Obs + 1
    val nxtSlCal = slCalibrated or (slCapable and dfSl and (mode != "skip"))
    val polBug = slCalibrated and slCapable and not(dfSl) and (nxtT1 > t1Ms)
    all {
      t1Ms' = nxtT1,
      t1Obs' = nxtObs,
      slCalibrated' = nxtSlCal,
      zeroulpPolluted' = (zeroulpPolluted or polBug),
      asymMode' = asymMode,
      slCapable' = slCapable,
      callerFloor' = callerFloor,
      spanGuard' = spanGuard,
      inSpan' = inSpan,
      govRank' = govRank,
      effRank' = effRank,
      calmDwell' = calmDwell,
      deadZoneTrapped' = deadZoneTrapped,
    }
  }

  action step = any {
    stepCertWave,
    stepB1Wave,
  }

  val invCallerFloorRespected : bool = effRank >= callerFloor
  val invNoDeadZoneTrap : bool = not(deadZoneTrapped)
  val invNoZeroUlpT1Pollution : bool = not(zeroulpPolluted)
  val invShortlistT1BoundedOnceCalibrated : bool =
    not(slCalibrated) or (t1Ms == 16500)
  val invTauDoubleMonotoneAndQuantumAdmitted : bool =
    Set(false, true).forall(sl =>
      Set(0, 1, 2).forall(l =>
        inramCoalInitTauMilli(sl, l, 2) <= inramCoalInitTauMilli(sl, l, 4) and
        inramCoalInitTauMilli(sl, l, 4) <= inramCoalInitTauMilli(sl, l, 8) and
        inramCoalInitTauMilli(sl, l, 8) <= inramCoalInitTauMilli(sl, l, 16)
      ) and
      Set(2, 4, 8, 16).forall(w =>
        inramCoalInitTauMilli(sl, 0, w) <= inramCoalInitTauMilli(sl, 1, w) and
        inramCoalInitTauMilli(sl, 1, w) <= inramCoalInitTauMilli(sl, 2, w)
      )
    ) and
    (inramCoalInitTauMilli(true, 0, 8) * 10000 <= inramCoalInitTauMilli(true, 0, 4) * QUANTUM_4TO8_MAX_BPS) and
    (inramCoalInitTauMilli(true, 1, 8) * 10000 <= inramCoalInitTauMilli(true, 1, 4) * QUANTUM_4TO8_MAX_BPS)

  val allInvariants : bool =
    invCallerFloorRespected and
    invNoDeadZoneTrap and
    invNoZeroUlpT1Pollution and
    invShortlistT1BoundedOnceCalibrated and
    invTauDoubleMonotoneAndQuantumAdmitted
}
