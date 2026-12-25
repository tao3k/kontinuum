// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State-Machine Model Checking for Zero-Cross-Weight Lexicographic
// POO × Schmitt-Trigger Hysteresis × Multi-Engine Consensus × Empirical-Bayes
// Beta-KL Risk-LCB (`LexicographicLcbExpertTieringLaw.lean`).

module lexicographic_lcb_expert_tiering_spec {

  var capConservationViolations : int
  var schmittHysteresisViolations : int
  var consensusInvarianceViolations : int
  var empiricalBayesViolations : int
  var cbfDredQsbrViolations : int
  var dusaIsolationViolations : int

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def schmittCore(wasRes: bool, lcbBp: int, tauEnter: int, tauExit: int): bool =
    if (wasRes) (lcbBp >= tauExit) else (lcbBp >= tauEnter)

  pure def intraStratumRiskLcb(defeated: bool, klSensBp: int, lcbBp: int, isRes: bool, coldTaxBp: int): int =
    if (defeated) 0
    else (klSensBp * lcbBp) / (if (isRes) 10000 else 10000 + coldTaxBp)

  pure def cbfPreemptsLease(isFloor: bool, cbfDeficit: int, leaseRem: int): bool =
    if (isFloor) false
    else if (cbfDeficit > 0) true
    else leaseRem == 0

  pure def dredQsbrSafe(defeatEp: int, cpuEp: int, gpuEp: int, parkEp: int): bool =
    defeatEp <= cpuEp and defeatEp <= gpuEp and defeatEp <= parkEp

  pure def assignStratum(
    isFloor: bool, cbfDeficit: int, defeated: bool,
    isLiftedMultiWorld: bool, scoutOk: bool,
    isHardCausal: bool, s1Used: int, s1Cap: int,
    linCore: bool, tmpCore: bool, linLeads: bool,
    riskLcb: int
  ): str =
    if (isFloor) "s0FloorSpine"
    else if (cbfDeficit > 0) "evictCbf"
    else if (defeated) "evictDredQsbr"
    else if (isLiftedMultiWorld) (if (scoutOk) "s3DusaScoutOrHalo" else "tier3Ssd")
    else if (isHardCausal and s1Used < s1Cap) "s1HardCausal"
    else if (linCore and tmpCore) "s2aConsensusCore"
    else if (linLeads) (
      if (linCore) "s2bLeadCore"
      else if (tmpCore) "s2cSecondaryCore"
      else if (riskLcb > 0 and scoutOk) "s3DusaScoutOrHalo"
      else "tier3Ssd"
    ) else (
      if (tmpCore) "s2bLeadCore"
      else if (linCore) "s2cSecondaryCore"
      else if (riskLcb > 0 and scoutOk) "s3DusaScoutOrHalo"
      else "tier3Ssd"
    )

  action init = all {
    capConservationViolations' = 0,
    schmittHysteresisViolations' = 0,
    consensusInvarianceViolations' = 0,
    empiricalBayesViolations' = 0,
    cbfDredQsbrViolations' = 0,
    dusaIsolationViolations' = 0,
  }

  action stepDimensionlessCaps = {
    nondet cap = oneOf(Set(4, 8, 12, 16, 26, 32, 64, 128, 256))
    nondet flrReq = oneOf(Set(0, 2, 4, 8, 32))
    nondet p1 = oneOf(Set(0, 8192, 16384, 32768))
    nondet p3 = oneOf(Set(0, 8192, 16384, 24576))
    val f = minInt(cap, flrReq)
    val dyn = cap - f
    val s1 = minInt(dyn, (dyn * p1) / 65536)
    val rem1 = dyn - s1
    val s3 = minInt(rem1, (dyn * p3) / 65536)
    val s2 = rem1 - s3
    val ok = (f + s1 + s2 + s3 == cap) and (f + s1 <= cap) and (s2 >= 0) and (s3 >= 0)
    all {
      capConservationViolations' = capConservationViolations + (if (ok) 0 else 1),
      schmittHysteresisViolations' = schmittHysteresisViolations,
      consensusInvarianceViolations' = consensusInvarianceViolations,
      empiricalBayesViolations' = empiricalBayesViolations,
      cbfDredQsbrViolations' = cbfDredQsbrViolations,
      dusaIsolationViolations' = dusaIsolationViolations,
    }
  }

  action stepSchmittAndConsensus = {
    nondet tauExit = oneOf(Set(3500, 4000, 4500))
    nondet gap = oneOf(Set(500, 1000, 1500))
    val tauEnter = tauExit + gap
    val midLcb = tauExit + (gap / 2)
    val schOk =
      (schmittCore(true, midLcb, tauEnter, tauExit) == true) and
      (schmittCore(false, midLcb, tauEnter, tauExit) == false)
    val cT = assignStratum(false, 0, false, false, false, false, 0, 4, true, true, true, 5000)
    val cF = assignStratum(false, 0, false, false, false, false, 0, 4, true, true, false, 5000)
    val consOk = (cT == "s2aConsensusCore") and (cF == "s2aConsensusCore")
    val coldChurnRefuted =
      intraStratumRiskLcb(false, 5000, 7100, false, 5000) <
      intraStratumRiskLcb(false, 5000, 7000, true, 5000)
    val syntaxFreqRefuted =
      intraStratumRiskLcb(false, 1000, 9900, true, 5000) <
      intraStratumRiskLcb(false, 9000, 4000, true, 5000)
    val ebOk = coldChurnRefuted and syntaxFreqRefuted
    all {
      capConservationViolations' = capConservationViolations,
      schmittHysteresisViolations' = schmittHysteresisViolations + (if (schOk) 0 else 1),
      consensusInvarianceViolations' = consensusInvarianceViolations + (if (consOk) 0 else 1),
      empiricalBayesViolations' = empiricalBayesViolations + (if (ebOk) 0 else 1),
      cbfDredQsbrViolations' = cbfDredQsbrViolations,
      dusaIsolationViolations' = dusaIsolationViolations,
    }
  }

  action stepCbfDredAndDusa = {
    nondet cbfDef = oneOf(Set(0, 1, 512))
    nondet lease = oneOf(Set(0, 2, 8))
    nondet defeatEp = oneOf(Set(5, 10))
    nondet cpuEp = oneOf(Set(4, 5, 10, 12))
    nondet gpuEp = oneOf(Set(4, 5, 10, 12))
    nondet parkEp = oneOf(Set(4, 5, 10, 12))
    nondet scoutOk = oneOf(Set(true, false))
    val cbfOk =
      (cbfPreemptsLease(true, cbfDef, lease) == false) and
      (if (cbfDef > 0) cbfPreemptsLease(false, cbfDef, lease) == true else true)
    val lag = (cpuEp < defeatEp) or (gpuEp < defeatEp) or (parkEp < defeatEp)
    val qsbrOk =
      (intraStratumRiskLcb(true, 10000, 10000, true, 5000) == 0) and
      (assignStratum(false, 0, true, false, true, true, 0, 4, true, true, true, 99999) == "evictDredQsbr") and
      (dredQsbrSafe(defeatEp, cpuEp, gpuEp, parkEp) == (not(lag)))
    val tDusa = assignStratum(false, 0, false, true, scoutOk, true, 0, 8, true, true, true, 99999)
    val dusaOk = (tDusa == "s3DusaScoutOrHalo" or tDusa == "tier3Ssd")
    all {
      capConservationViolations' = capConservationViolations,
      schmittHysteresisViolations' = schmittHysteresisViolations,
      consensusInvarianceViolations' = consensusInvarianceViolations,
      empiricalBayesViolations' = empiricalBayesViolations,
      cbfDredQsbrViolations' = cbfDredQsbrViolations + (if (cbfOk and qsbrOk) 0 else 1),
      dusaIsolationViolations' = dusaIsolationViolations + (if (dusaOk) 0 else 1),
    }
  }

  action step = any {
    stepDimensionlessCaps,
    stepSchmittAndConsensus,
    stepCbfDredAndDusa,
  }

  val invAll =
    capConservationViolations == 0 and
    schmittHysteresisViolations == 0 and
    consensusInvarianceViolations == 0 and
    empiricalBayesViolations == 0 and
    cbfDredQsbrViolations == 0 and
    dusaIsolationViolations == 0
}
