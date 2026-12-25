// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Decoupled Dual-Regime Diffusion Calibration,
// Bimodal In-RAM ROI Gate & Outlier-Clamped Tau, and Asymmetric Root-Exact
// Protected-Span Margin Certification.
// Bound 1-to-1 with `DecoupledCalibrationBimodalRoiAndAsymSpanLaw.lean`.

module decoupled_calibration_bimodal_roi_and_asym_span_spec {
  pure val CAL_MIN = 65536
  pure val CAL_B2_INIT = 98304
  pure val CAL_FR_INIT = 78643
  pure val CAL_FR_MAX = 88474
  pure val CAL_RC_MAX = 147456
  pure val CAL_RC_STEP = 8192
  pure val CAL_OBS_FLOOR = 55705

  pure val TAU_MIN = 850
  pure val TAU_MAX = 6000
  pure val H_LO = 1000
  pure val H_HI = 3500
  pure val H_HYST = 250
  pure val MARGIN_ASYM_SPAN = 1000
  pure val MIN_DWELL = 2

  var calB2: int
  var calFr: int
  var tauB2: int
  var tauB4: int
  var tauB8: int
  var roiProbeWaves: int
  var roiObsCnt: int
  var roiSkipRem: int
  var certGov: int
  var certEff: int
  var certFloor: int
  var certSpanGuard: int
  var certDwell: int
  var lastFresh: bool
  var lastH: int
  var lastMargin: int
  var lastEarlyBimodalLockout: bool
  var lastNarrowCliff: bool

  pure def clampInt(lo: int, hi: int, x: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def rcCalStep(prevQ16: int, realAcc: int, rawElM: int, propW: int, maxCap: int): int = {
    val pq = clampInt(CAL_MIN, maxCap, prevQ16)
    val dR = if (realAcc > 1) (realAcc - 1) * 1000 else 0
    val d0 = if (rawElM > 1000) rawElM - 1000 else 0
    val obs = ((dR + 250) * 65536) / (d0 + 250)
    val oc = clampInt(CAL_OBS_FLOOR, maxCap, obs)
    val ewma = (3 * pq + oc) / 4
    val nxt =
      if (propW >= 2 and realAcc >= propW)
        maxInt(ewma, pq + CAL_RC_STEP)
      else ewma
    clampInt(CAL_MIN, maxCap, nxt)
  }

  pure def outlierClampedTau(curM: int, obsM: int): int = {
    val c = clampInt(TAU_MIN, TAU_MAX, curM)
    val hiStep = (c * 135) / 100
    val oCap = if (obsM > hiStep) hiStep else obsM
    val cl = clampInt(TAU_MIN, TAU_MAX, oCap)
    clampInt(TAU_MIN, TAU_MAX, (4 * c + cl) / 5)
  }

  pure def bimodalCatastrophicFastExit(pw: int, obsCnt: int, minObs: int, timeM: int, toksM: int, thrM: int): bool = {
    val effToks = maxInt(1000, toksM)
    pw <= 2 and obsCnt >= 2 and obsCnt < minObs and (timeM * 4000 > 7 * thrM * effToks)
  }

  pure def oracleImpossibleFastExit(obsCnt: int, minObs: int, rawTM: int, toksM: int, thrM: int, propW: int): bool = {
    val effW = maxInt(2, propW) * 1000
    val nBound = maxInt(effW, maxInt(1000, toksM))
    obsCnt == 1 and obsCnt < minObs and (rawTM * 1000 > nBound * thrM)
  }

  pure def adaptiveRatioBps(bestK: int, ceilK: int): int =
    if (bestK == 4 and ceilK == 8) 11800 else 10800

  action init = all {
    calB2' = CAL_B2_INIT,
    calFr' = CAL_FR_INIT,
    tauB2' = 1200,
    tauB4' = 1450,
    tauB8' = 1650,
    roiProbeWaves' = 4,
    roiObsCnt' = 0,
    roiSkipRem' = 0,
    certGov' = 1,
    certEff' = 1,
    certFloor' = 0,
    certSpanGuard' = 2,
    certDwell' = 0,
    lastFresh' = true,
    lastH' = 600,
    lastMargin' = 1200,
    lastEarlyBimodalLockout' = false,
    lastNarrowCliff' = false,
  }

  action stepB2Wave(realAcc: int, p1M: int): bool = {
    val rawB2 = 1000 + p1M
    val accB2 = if (realAcc >= 2) 2 else 1
    all {
      calB2' = rcCalStep(calB2, accB2, rawB2, 2, CAL_RC_MAX),
      calFr' = calFr,
      tauB2' = tauB2,
      tauB4' = tauB4,
      tauB8' = tauB8,
      roiProbeWaves' = roiProbeWaves,
      roiObsCnt' = roiObsCnt,
      roiSkipRem' = roiSkipRem,
      certGov' = certGov,
      certEff' = certEff,
      certFloor' = certFloor,
      certSpanGuard' = certSpanGuard,
      certDwell' = certDwell,
      lastFresh' = lastFresh,
      lastH' = lastH,
      lastMargin' = lastMargin,
      lastEarlyBimodalLockout' = false,
      lastNarrowCliff' = false,
    }
  }

  action stepFrechetWave(propW: int, realAcc: int, p1M: int, rawElM: int, obsTauM: int): bool = {
    val accB2 = if (realAcc >= 2) 2 else 1
    val rawB2 = 1000 + p1M
    val nextB2 = rcCalStep(calB2, accB2, rawB2, 2, CAL_RC_MAX)
    val nextFr = rcCalStep(calFr, realAcc, rawElM, propW, CAL_FR_MAX)
    val rawT8 = if (propW >= 5) outlierClampedTau(tauB8, obsTauM) else tauB8
    val rawT4 = if (propW >= 3 and propW <= 4) outlierClampedTau(tauB4, obsTauM) else tauB4
    val m8 = maxInt(1000, rawT8)
    val m4 = if (rawT4 > m8) m8 else maxInt(1000, rawT4)
    val m2 = if (tauB2 > m4) m4 else maxInt(1000, tauB2)
    all {
      calB2' = nextB2,
      calFr' = nextFr,
      tauB2' = m2,
      tauB4' = m4,
      tauB8' = m8,
      roiProbeWaves' = roiProbeWaves,
      roiObsCnt' = roiObsCnt,
      roiSkipRem' = roiSkipRem,
      certGov' = certGov,
      certEff' = certEff,
      certFloor' = certFloor,
      certSpanGuard' = certSpanGuard,
      certDwell' = certDwell,
      lastFresh' = lastFresh,
      lastH' = lastH,
      lastMargin' = lastMargin,
      lastEarlyBimodalLockout' = false,
      lastNarrowCliff' = false,
    }
  }

  action stepBimodalRoi(rawTM: int, nAcc: int, thrM: int, propW: int): bool = {
    val nextCnt = roiObsCnt + 1
    val toksM = maxInt(1, nAcc) * 1000
    val ora = oracleImpossibleFastExit(nextCnt, 8, rawTM, toksM, thrM, propW)
    val cat = bimodalCatastrophicFastExit(roiProbeWaves, nextCnt, 8, rawTM, toksM, thrM)
    val tripped = ora or cat
    all {
      calB2' = calB2,
      calFr' = calFr,
      tauB2' = tauB2,
      tauB4' = tauB4,
      tauB8' = tauB8,
      roiProbeWaves' = roiProbeWaves,
      roiObsCnt' = if (nextCnt >= 8) 0 else nextCnt,
      roiSkipRem' = if (tripped) 8 else 0,
      certGov' = certGov,
      certEff' = certEff,
      certFloor' = certFloor,
      certSpanGuard' = certSpanGuard,
      certDwell' = certDwell,
      lastFresh' = lastFresh,
      lastH' = lastH,
      lastMargin' = lastMargin,
      lastEarlyBimodalLockout' = (roiProbeWaves >= 3 and not(ora) and tripped),
      lastNarrowCliff' = false,
    }
  }

  action stepAsymSpanCert(fresh: bool, hMbits: int, marginMilli: int): bool = {
    val sf = maxInt(certFloor, 1)
    val snap = maxInt(certFloor, certSpanGuard)
    val nextGov =
      if (not(fresh) or hMbits > H_HI) snap
      else if (marginMilli < MARGIN_ASYM_SPAN) sf
      else if (hMbits > H_LO)
        if (certGov < 1) 1
        else if (certGov == 2 and hMbits + H_HYST <= H_HI)
          if (certDwell >= MIN_DWELL) 1 else 2
        else maxInt(1, certGov)
      else
        if (certGov <= 1) 1
        else if (hMbits + H_HYST <= H_LO and certDwell >= MIN_DWELL) maxInt(1, certGov - 1)
        else certGov
    val nextEff =
      if (not(fresh) or hMbits > H_HI) snap
      else if (marginMilli < MARGIN_ASYM_SPAN) sf
      else maxInt(sf, nextGov)
    val nextDwell =
      if (not(fresh) or hMbits > H_HI or marginMilli < MARGIN_ASYM_SPAN) 0
      else if (hMbits > H_LO)
        if (certGov == 2 and hMbits + H_HYST <= H_HI and certDwell < MIN_DWELL) certDwell + 1 else 0
      else
        if (certGov <= 1) certDwell + 1
        else if (hMbits + H_HYST <= H_LO and certDwell < MIN_DWELL) certDwell + 1
        else 0
    all {
      calB2' = calB2,
      calFr' = calFr,
      tauB2' = tauB2,
      tauB4' = tauB4,
      tauB8' = tauB8,
      roiProbeWaves' = roiProbeWaves,
      roiObsCnt' = roiObsCnt,
      roiSkipRem' = roiSkipRem,
      certGov' = nextGov,
      certEff' = nextEff,
      certFloor' = certFloor,
      certSpanGuard' = certSpanGuard,
      certDwell' = nextDwell,
      lastFresh' = fresh,
      lastH' = hMbits,
      lastMargin' = marginMilli,
      lastEarlyBimodalLockout' = false,
      lastNarrowCliff' = (fresh and hMbits <= H_HI and certFloor <= 1 and marginMilli < MARGIN_ASYM_SPAN and nextEff > 1),
    }
  }

  action step = any {
    {
      nondet acc = oneOf(Set(1, 2))
      nondet p1 = oneOf(Set(350, 550, 800))
      stepB2Wave(acc, p1)
    },
    {
      nondet pw = oneOf(Set(4, 8))
      nondet acc = oneOf(Set(1, 2, 4, 8))
      nondet p1 = oneOf(Set(400, 700, 900))
      nondet rel = oneOf(Set(1800, 2600, 3500))
      nondet ot = oneOf(Set(1500, 2100, 4500))
      stepFrechetWave(pw, acc, p1, rel, ot)
    },
    {
      nondet rt = oneOf(Set(45000, 62000, 260000))
      nondet acc = oneOf(Set(1, 2, 4))
      nondet pw = oneOf(Set(4, 8))
      stepBimodalRoi(rt, acc, 25000, pw)
    },
    {
      nondet fr = oneOf(Set(true, false))
      nondet hm = oneOf(Set(400, 1200, 2800, 4200))
      nondet mg = oneOf(Set(120, 400, 1500))
      stepAsymSpanCert(fr, hm, mg)
    },
  }

  val invCalBounds =
    calB2 >= CAL_MIN and calB2 <= CAL_RC_MAX and
    calFr >= CAL_MIN and calFr <= CAL_FR_MAX

  val invTauMonotoneAndBounded =
    tauB2 >= 1000 and tauB2 <= tauB4 and tauB4 <= tauB8 and tauB8 <= TAU_MAX

  val invNoEarlyBimodalLockout = not(lastEarlyBimodalLockout)

  val invAsymSpanFailClosedAndNoCliff =
    ((not(lastFresh) or lastH > H_HI) implies (certEff == maxInt(certFloor, certSpanGuard))) and
    not(lastNarrowCliff) and
    certEff >= maxInt(certFloor, 1)

  val invPriorRatioAligned =
    1650 * 10000 <= 1450 * adaptiveRatioBps(4, 8) and
    not(2500 * 10000 <= 2000 * adaptiveRatioBps(4, 8))

  val allInvariants =
    invCalBounds and
    invTauMonotoneAndBounded and
    invNoEarlyBimodalLockout and
    invAsymSpanFailClosedAndNoCliff and
    invPriorRatioAligned
}
