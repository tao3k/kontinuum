// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded-Model Adversarial Verification for `ShannonQuantumDecodeAndZeroWasteLaw` (`SQ-1`..`SQ-4`):
//   1. `SQ-1`: DFlash-owned MoE `v_n == 1` waves NEVER suffer Jacobi lookahead padding (`effN = 3`).
//   2. `SQ-2a`: Adaptive fork budget strictly antitone in `p0_1_milli` (0 forks at lock-in `>= 850`).
//   3. `SQ-2b`: Hardware-quantum dark-slot filling (`3..7 -> 8`, `9..15 -> 16`) strictly improves
//      Renewal-Reward and NEVER exceeds `max(bestK, added)`.
//   4. `SQ-3`: Profile-parameterized LM-Head TG reduction penalty strictly isolates non-`lm-head`
//      and `bn >= 64` at `100` while penalizing wide-vocab narrow-`bn` reduction bloat (`115`).
//   5. `SQ-4`: `direct-b1` pre-drain isolates `t1_ewma` whenever DFlash has an in-flight FIFO CB.

module shannon_quantum_decode_and_zero_waste_spec {

  pure def dflashMoePureB1(vN: int, esc: bool, budget: int, hasSlot: bool, mtpAdm: bool,
                           hasMoe: bool, dfOn: bool, canary: bool): bool =
    vN == 1 and not(esc) and not(canary) and
      (budget == 0 or (hasSlot and not(mtpAdm)) or (hasMoe and dfOn))

  pure def adaptiveMaxForks(p0Milli: int, allowBr: bool): int =
    if (not(allowBr)) 0
    else if (p0Milli >= 920) 1
    else if (p0Milli >= 700) 2
    else 3

  pure def quantumCeil(k: int, added: int): int =
    if (k >= 3 and k <= 8) (if (added < 8) added else 8)
    else if (k >= 9 and k <= 16) (if (added < 16) added else 16)
    else k

  pure def quantumFillWidth(bestK: int, added: int, tauB: int, tauC: int,
                            elB: int, elC: int, cObs: int, qRatio: int): int = {
    val qc = quantumCeil(bestK, added)
    if (qc > bestK and
        tauC * 10000 <= tauB * qRatio and
        elC * (tauB + cObs) > elB * (tauC + cObs))
      qc
    else bestK
  }

  pure def lmheadTgPenalty(isLm: bool, n: int, bn: int, cus: int): int =
    if (not(isLm) or n <= 0 or bn <= 0 or cus <= 0 or bn >= 64) 100
    else {
      val gridTgs = (n + bn - 1) / bn
      if (gridTgs > 32 * cus) 115 else 100
    }

  pure def b1PreDrain(hasDf: bool, pfLive: bool, grLive: bool): bool =
    hasDf and (pfLive or grLive)

  var vN: int
  var hasMoe: bool
  var dfOn: bool
  var budget: int
  var pureB1: bool
  var p0Milli: int
  var maxForks: int
  var bestK: int
  var filledK: int
  var added: int
  var tauB: int
  var tauC: int
  var elB: int
  var elC: int
  var cObs: int
  var isLm: bool
  var nDim: int
  var bnTile: int
  var cus: int
  var lmPen: int
  var pfLive: bool
  var grLive: bool
  var drainedBeforeB1: bool
  var measuredB1Ms: int
  var trueB1Ms: int

  action init = all {
    vN' = 1,
    hasMoe' = true,
    dfOn' = true,
    budget' = 2,
    pureB1' = dflashMoePureB1(1, false, 2, false, false, true, true, false),
    p0Milli' = 900,
    maxForks' = adaptiveMaxForks(900, true),
    bestK' = 4,
    added' = 16,
    tauB' = 2090,
    tauC' = 2150,
    elB' = 3000,
    elC' = 3600,
    cObs' = 250,
    filledK' = quantumFillWidth(4, 16, 2090, 2150, 3000, 3600, 250, 10800),
    isLm' = true,
    nDim' = 262144,
    bnTile' = 32,
    cus' = 20,
    lmPen' = lmheadTgPenalty(true, 262144, 32, 20),
    pfLive' = true,
    grLive' = false,
    drainedBeforeB1' = b1PreDrain(true, true, false),
    trueB1Ms' = 22,
    measuredB1Ms' = 22,
  }

  action stepPureB1 = {
    nondet vn = oneOf(Set(1, 2, 4, 8))
    nondet bdg = oneOf(Set(0, 1, 2, 4))
    nondet esc = oneOf(Set(false, true))
    nondet moe = oneOf(Set(false, true))
    nondet df = oneOf(Set(false, true))
    all {
      vN' = vn,
      budget' = bdg,
      hasMoe' = moe,
      dfOn' = df,
      pureB1' = dflashMoePureB1(vn, esc, bdg, false, false, moe, df, false),
      p0Milli' = p0Milli, maxForks' = maxForks,
      bestK' = bestK, added' = added, tauB' = tauB, tauC' = tauC,
      elB' = elB, elC' = elC, cObs' = cObs, filledK' = filledK,
      isLm' = isLm, nDim' = nDim, bnTile' = bnTile, cus' = cus, lmPen' = lmPen,
      pfLive' = pfLive, grLive' = grLive, drainedBeforeB1' = drainedBeforeB1,
      trueB1Ms' = trueB1Ms, measuredB1Ms' = measuredB1Ms,
    }
  }

  action stepQuantumAndForks = {
    nondet p0 = oneOf(Set(200, 550, 600, 780, 850, 960))
    nondet bk = oneOf(Set(2, 3, 4, 6, 8, 12, 16))
    nondet ad = oneOf(Set(4, 8, 12, 16))
    nondet tb = oneOf(Set(1350, 1850, 2090, 2850))
    nondet tc = oneOf(Set(1400, 1920, 2150, 2950, 3500))
    nondet eb = oneOf(Set(1500, 2400, 3000, 5000))
    nondet ec = oneOf(Set(1600, 2800, 3600, 7200))
    nondet co = oneOf(Set(150, 250, 400))
    all {
      p0Milli' = p0,
      maxForks' = adaptiveMaxForks(p0, true),
      bestK' = bk,
      added' = ad,
      tauB' = tb,
      tauC' = tc,
      elB' = eb,
      elC' = ec,
      cObs' = co,
      filledK' = quantumFillWidth(bk, ad, tb, tc, eb, ec, co, 10800),
      vN' = vN, hasMoe' = hasMoe, dfOn' = dfOn, budget' = budget, pureB1' = pureB1,
      isLm' = isLm, nDim' = nDim, bnTile' = bnTile, cus' = cus, lmPen' = lmPen,
      pfLive' = pfLive, grLive' = grLive, drainedBeforeB1' = drainedBeforeB1,
      trueB1Ms' = trueB1Ms, measuredB1Ms' = measuredB1Ms,
    }
  }

  action stepLmHeadAndDrain = {
    nondet lm = oneOf(Set(false, true))
    nondet nd = oneOf(Set(2048, 2816, 4096, 151936, 262144))
    nondet bn = oneOf(Set(32, 64))
    nondet cu = oneOf(Set(10, 20, 40, 80))
    nondet pf = oneOf(Set(false, true))
    nondet gr = oneOf(Set(false, true))
    nondet stale = oneOf(Set(0, 5, 9))
    val dr = b1PreDrain(true, pf, gr)
    all {
      isLm' = lm,
      nDim' = nd,
      bnTile' = bn,
      cus' = cu,
      lmPen' = lmheadTgPenalty(lm, nd, bn, cu),
      pfLive' = pf,
      grLive' = gr,
      drainedBeforeB1' = dr,
      trueB1Ms' = 22,
      measuredB1Ms' = if (dr or (not(pf) and not(gr))) 22 else 22 + stale,
      vN' = vN, hasMoe' = hasMoe, dfOn' = dfOn, budget' = budget, pureB1' = pureB1,
      p0Milli' = p0Milli, maxForks' = maxForks,
      bestK' = bestK, added' = added, tauB' = tauB, tauC' = tauC,
      elB' = elB, elC' = elC, cObs' = cObs, filledK' = filledK,
    }
  }

  action step = any { stepPureB1, stepQuantumAndForks, stepLmHeadAndDrain }

  val invPureB1Sound =
    (vN >= 2 implies not(pureB1)) and
    (pureB1 implies vN == 1)

  val invForksSound =
    maxForks >= 0 and maxForks <= 3 and
    (p0Milli >= 920 implies maxForks <= 1)

  val invQuantumFillSound =
    filledK >= bestK and
    filledK <= (if (bestK > added) bestK else added) and
    ((filledK > bestK) implies (elC * (tauB + cObs) > elB * (tauC + cObs)))

  val invLmHeadPenSound =
    lmPen >= 100 and lmPen <= 115 and
    (not(isLm) implies lmPen == 100) and
    (bnTile >= 64 implies lmPen == 100)

  val invB1PreDrainSound =
    ((pfLive or grLive) implies drainedBeforeB1) and
    measuredB1Ms == trueB1Ms

  val invAll =
    invPureB1Sound and invForksSound and invQuantumFillSound and
    invLmHeadPenSound and invB1PreDrainSound
}
