// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Quint Helper Library for Proof-Carrying Cryptographic Lineage x Evidence
// Provenance Chain (Thm 60), Confounder-Free Ceteris-Paribus Factor Identifiability
// & Context-Scoped Supermodular Factor-Cone (Thm 61), and Pareto-Monotone Lyapunov
// Gain & Calibrated Physical x Causal-Cone Upper-Bound VOI (Thm 62 / Lab Thm 25).

module causal_lineage_and_factor_lib {

  pure def soundProofCarryingApexDischarge(
    gatesMet: bool, estoreOpen: bool, sealExists: bool, sealClean: bool,
    prodBound: bool, dagValid: bool, notHwQ: bool
  ): bool =
    gatesMet and estoreOpen and sealExists and sealClean and prodBound and dagValid and notHwQ

  pure def soundPromotionGenAdvances(prevGenCount: int, prevActiveGen: int): bool =
    (prevGenCount >= 1) and (prevActiveGen < prevGenCount) and ((prevGenCount + 1) > 1)

  pure def soundCeterisParibusCanTaboo(cp: bool, adm4: bool, candLat: int, bestLat: int): bool =
    cp and (not(adm4) or (candLat * 100 > bestLat * 105))

  pure def soundCanBeBestFactorVal(basicClean: bool, adm4: bool): bool =
    basicClean and adm4

  pure def soundContextScopedAxisMultBps(
    incCtxPair: bool, priorBps: int, incCtxGainBps: int, supermodBps: int
  ): int =
    val scaled = (incCtxGainBps * 108) / 100
    val floored = if (scaled > 11200) scaled else 11200
    val clamped = if (floored < priorBps) floored else priorBps
    val baseM = if (incCtxPair) clamped else 13000
    val sInt = if (supermodBps > 10000) supermodBps else 10000
    (baseM * sInt) / 10000

  pure def soundParetoLyapunovGainBps(pLat: int, pStr: int, nLat: int, nStr: int): int =
    if (nLat <= pLat) {
      val gLat = if (pLat > 0 and nLat < pLat) ((pLat - nLat) * 10000) / pLat else 0
      val gStr = if (pStr > 0 and nStr < pStr) ((pStr - nStr) * 10000) / pStr else 0
      if (gLat >= gStr) gLat else gStr
    } else 0

  pure def soundCalibratedVoiBps(
    allAdm: bool, nonLatMet: bool, fEmpty: bool, physBps: int, coneBps: int
  ): int =
    if (not(allAdm) or not(nonLatMet)) 10000
    else if (fEmpty) 0
    else {
      val lo = if (physBps <= coneBps) physBps else coneBps
      if (lo <= 10000) lo else 10000
    }
}
