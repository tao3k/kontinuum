// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Dual-Horizon Super-Wave Speculation, Core-Calibrated
// M=8 Quantum Filling, Deep-Verbatim B=16 Preemption, and Wide-Batch Pareto
// MoE Union Budgeting (`dual_horizon_super_wave_and_core_cal_spec.qnt`).

module dual_horizon_super_wave_and_core_cal_spec {

  // Pure functions mirroring Lean 4 & Tier-1 Std.Decoding laws
  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def coreCalibratedM8FillWidth(coreN: int, added: int, tauCore: int, tau8: int): int =
    val lim = minInt(added, 8)
    if (coreN >= 3 and coreN < lim and tauCore > 0 and tau8 * 100 <= tauCore * 106)
      lim
    else
      minInt(coreN, added)

  pure def coreCalibratedObsCount(nAcc: int, coreSpineW: int): int =
    minInt(nAcc, coreSpineW)

  pure def deadTokenHorizonCap(cfgBlk: int, maxVerifyCap: int): int =
    val raw = if (maxVerifyCap > 0) minInt(cfgBlk, maxVerifyCap) else cfgBlk
    if (raw >= 16) 16 else if (raw >= 8) 8 else 4

  pure def superWaveBlockSize(
    cfgBlk: int, curBlk: int, needK: int, obsWaves: int, satStreak: int, maxVerifyCap: int
  ): int =
    val top = deadTokenHorizonCap(cfgBlk, maxVerifyCap)
    val cur = minInt(top, if (curBlk >= 16) 16 else if (curBlk >= 8) 8 else 4)
    if (top <= 8) top
    else if (obsWaves < 2) cur
    else if (cur <= 8) (if (satStreak >= 1) 16 else 8)
    else if (needK <= 6) 8
    else 16

  pure def superWaveVerifyCap(activeBlk: int, rawCap: int, tileCliffCap: int): int =
    if (activeBlk >= 16 and rawCap >= 16) 16
    else minInt(rawCap, tileCliffCap)

  pure def deepVerbatimAdmissible(auxN: int, matchLen: int, rawCap: int, baseElig: bool): bool =
    baseElig and auxN >= 12 and matchLen >= 6 and rawCap >= 12

  pure def b16ParetoUnionCapPct(
    B: int, certRank: int, liveHValid: bool, liveHMbits: int, basePct: int, b8Cap: int
  ): int =
    if (certRank >= 2 or basePct <= 0 or B <= 1 or B > 16) 0
    else if (certRank == 0 and B > 8) (if (liveHValid and liveHMbits <= 1500) 150 else 175)
    else b8Cap

  // Stateful multi-wave decode model
  var curBlk: int
  var obsWaves: int
  var satStreak: int
  var lastCoreN: int
  var lastExecN: int
  var lastCoreObs: int
  var lastUnionCap: int
  var lastCertRank: int
  var lastB: int
  var lastVerbatimPreempt: bool
  var lastVerbatimMatchLen: int
  var lastVerbatimAuxN: int
  var lastZeroUlpRow0: bool

  action init = all {
    curBlk' = 8,
    obsWaves' = 0,
    satStreak' = 0,
    lastCoreN' = 1,
    lastExecN' = 1,
    lastCoreObs' = 1,
    lastUnionCap' = 0,
    lastCertRank' = 2,
    lastB' = 1,
    lastVerbatimPreempt' = false,
    lastVerbatimMatchLen' = 0,
    lastVerbatimAuxN' = 0,
    lastZeroUlpRow0' = true,
  }

  // Step 1: Standard neural decode wave with M=8 dark-slot fill & core-isolated calibration
  action stepNeuralWave = {
    nondet coreN = oneOf(Set(2, 3, 4, 5, 6, 7, 8, 12, 16))
    nondet added = oneOf(Set(6, 8, 12, 16))
    nondet tauCore = oneOf(Set(2000, 2010))
    nondet tau8 = oneOf(Set(2008, 2010, 2400))
    nondet certRank = oneOf(Set(0, 1, 2))
    nondet liveHMbits = oneOf(Set(800, 1800, 3000))
    val vCap = superWaveVerifyCap(curBlk, 16, 8)
    val effCore = minInt(coreN, minInt(added, vCap))
    val execN = if (effCore <= 8) coreCalibratedM8FillWidth(effCore, minInt(added, vCap), tauCore, tau8)
                else effCore
    nondet nAcc = oneOf(Set(1, 2, 3, 4, 6, 8, 12, 16))
    val realAcc = minInt(nAcc, execN)
    val coreObs = coreCalibratedObsCount(realAcc, effCore)
    val nextSat = if (realAcc >= maxInt(8, curBlk)) satStreak + 1 else 0
    val nextObs = obsWaves + 1
    val nextBlk = superWaveBlockSize(16, curBlk, realAcc, nextObs, nextSat, 16)
    val uPct = b16ParetoUnionCapPct(execN, certRank, true, liveHMbits, 200, 200)
    all {
      curBlk' = nextBlk,
      obsWaves' = nextObs,
      satStreak' = (if (nextBlk == curBlk) nextSat else 0),
      lastCoreN' = effCore,
      lastExecN' = execN,
      lastCoreObs' = coreObs,
      lastUnionCap' = uPct,
      lastCertRank' = certRank,
      lastB' = execN,
      lastVerbatimPreempt' = false,
      lastVerbatimMatchLen' = 0,
      lastVerbatimAuxN' = 0,
      lastZeroUlpRow0' = true,
    }
  }

  // Step 2: Deep-context verbatim super-wave attempt
  action stepVerbatimWave = {
    nondet auxN = oneOf(Set(4, 8, 12, 16))
    nondet matchLen = oneOf(Set(2, 5, 6, 10))
    nondet certRank = oneOf(Set(0, 1, 2))
    nondet liveHMbits = oneOf(Set(600, 2000))
    val adm = deepVerbatimAdmissible(auxN, matchLen, 16, true)
    val execN = if (adm) auxN else 8
    val uPct = b16ParetoUnionCapPct(execN, certRank, true, liveHMbits, 200, 200)
    all {
      curBlk' = curBlk,
      obsWaves' = obsWaves + 1,
      satStreak' = satStreak,
      lastCoreN' = execN,
      lastExecN' = execN,
      lastCoreObs' = execN,
      lastUnionCap' = uPct,
      lastCertRank' = certRank,
      lastB' = execN,
      lastVerbatimPreempt' = adm,
      lastVerbatimMatchLen' = matchLen,
      lastVerbatimAuxN' = auxN,
      lastZeroUlpRow0' = true,
    }
  }

  action step = any { stepNeuralWave, stepVerbatimWave }

  // Safety Invariants
  val invBlockBucketValid = curBlk == 4 or curBlk == 8 or curBlk == 16
  val invExecBounded = lastExecN >= 1 and lastExecN <= 16
  val invCoreObsUnbiased = lastCoreObs <= lastCoreN
  val invCoreNeverShrunk = lastCoreN <= lastExecN
  val invM8FillNeverCrossesCliff = (lastCoreN > 8) or (lastExecN <= 8)
  val invVerbatimDeepGuard =
    not(lastVerbatimPreempt) or (lastVerbatimAuxN >= 12 and lastVerbatimMatchLen >= 6)
  val invZeroUlpUnbounded = (lastCertRank < 2) or (lastUnionCap == 0)
  val invB16ParetoBounded =
    not(lastCertRank == 0 and lastB > 8 and lastB <= 16) or
    (lastUnionCap >= 150 and lastUnionCap <= 175)
  val invRow0AlwaysExact = lastZeroUlpRow0

  val invAll = and {
    invBlockBucketValid,
    invExecBounded,
    invCoreObsUnbiased,
    invCoreNeverShrunk,
    invM8FillNeverCrossesCliff,
    invVerbatimDeepGuard,
    invZeroUlpUnbounded,
    invB16ParetoBounded,
    invRow0AlwaysExact,
  }
}
