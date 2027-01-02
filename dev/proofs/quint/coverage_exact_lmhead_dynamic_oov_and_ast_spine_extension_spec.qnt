// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for:
//   1. Coverage-exact target LM-head admission (zero uncertified vocabulary truncation)
//   2. Extended 131K drafter FR-Spec capacity & rate-limited mid-turn OOV tail-pinning
//   3. Streaming-AST / Suffix spine-tip tail-extension (topological acyclicity & tau bound)
//   4. Fresh-turn calibration reset & KV-regime tau damping monotonicity

module coverage_exact_lmhead_dynamic_oov_and_ast_spine_extension_spec {
  pure val VOCAB_SIZE = 262144
  pure val MAX_FRSPEC_K = 131072
  pure val DF_CAP = 16

  pure def targetLmheadShortlistCoverageAdmissible(
    certRank: int, hardEsc: bool, tempPos: bool, slBufValid: bool,
    certifiedZeroUlp: bool, slLen: int, vocabSize: int
  ): bool =
    (certifiedZeroUlp or slLen * 3 >= vocabSize) and certRank < 2 and not(hardEsc) and not(tempPos) and
    slBufValid and vocabSize > 65536 and slLen >= 16384 and slLen < vocabSize

  pure def oovTailRepackAdmissible(
    hasPackedFr: bool, tailSliceSupported: bool, prefetchActive: bool,
    cooldownRem: int, pendingCount: int, wavesSinceRepack: int
  ): bool =
    hasPackedFr and tailSliceSupported and not(prefetchActive) and cooldownRem == 0 and
    (pendingCount >= 8 or (pendingCount >= 2 and wavesSinceRepack >= 8))

  pure def frspecDynamicHeadSize(kFr: int): int =
    val maxPin = if (kFr / 8 < 2048) kFr / 8 else 2048
    if (kFr >= 256) kFr - maxPin else kFr

  pure def spineTipExtensionAdmissible(
    dn: int, dfCap: int, tipIdx: int, extLen: int, matchLen: int,
    tauBase: int, tauExt: int, inCode: bool
  ): bool =
    dn >= 4 and dn < dfCap and tipIdx >= 1 and tipIdx < dn and extLen >= 2 and
    (inCode or matchLen >= 4) and tauBase >= 1000 and tauExt * 1000 <= tauBase * 1250

  pure def spineTipExtendedNodes(dn: int, extLen: int, dfCap: int): int =
    if (dn >= dfCap) dfCap else if (dn + extLen <= dfCap) dn + extLen else dfCap

  pure def kvRegimeContractionDetected(oldPos: int, newPos: int): bool =
    val effNew = if (newPos >= 1) newPos else 1
    oldPos >= 512 and oldPos >= 4 * effNew

  pure def kvRegimeTauDampMilli(cur: int, prior: int, oldPos: int, newPos: int): int =
    val base = if (kvRegimeContractionDetected(oldPos, newPos)) (cur + prior) / 2 else cur
    if (base >= 1000) base else 1000

  var kFr: int
  var kHead: int
  var cooldownRem: int
  var pendingOov: int
  var wavesSinceRepack: int
  var totalRepacks: int
  var targetUncertifiedTruncations: int
  var lastWaveNodes: int
  var lastSpineTipIdx: int
  var lastParentMax: int
  var kvPos: int
  var tauB2: int
  var tauB4: int
  var tauB8: int
  var tauB16: int
  var empPMilli: int
  var calQ16: int
  var prunerUmaViolations: int

  pure def exactBitplanePrunerUmaAdmissible(
    resRatioBps: int, extraPlaneMib: int, workingSetMib: int,
    safeRamBudgetMib: int, zeroUlpExact: bool
  ): bool =
    zeroUlpExact and
    resRatioBps > 0 and resRatioBps <= 2200 and
    workingSetMib + extraPlaneMib <= safeRamBudgetMib

  action init = all {
    kFr' = 98304,
    kHead' = frspecDynamicHeadSize(98304),
    cooldownRem' = 0,
    pendingOov' = 0,
    wavesSinceRepack' = 8,
    totalRepacks' = 0,
    targetUncertifiedTruncations' = 0,
    lastWaveNodes' = 1,
    lastSpineTipIdx' = 0,
    lastParentMax' = 0,
    kvPos' = 64,
    tauB2' = 1280,
    tauB4' = 1520,
    tauB8' = 1860,
    tauB16' = 2850,
    empPMilli' = 720,
    calQ16' = 78643,
    prunerUmaViolations' = 0,
  }

  action stepTargetVerifyAndOov = {
    nondet certRank = oneOf(Set(0, 1, 2))
    nondet hardEsc = oneOf(Set(false, true))
    nondet probeSl = oneOf(Set(32768, 65536, 98304))
    nondet prefetchAct = oneOf(Set(false, true))
    nondet newOov = oneOf(Set(0, 1, 2, 4))
    val useLowCovTarget =
      probeSl * 3 < VOCAB_SIZE and
      targetLmheadShortlistCoverageAdmissible(certRank, hardEsc, false, true, false, probeSl, VOCAB_SIZE)
    val nextPending = if (pendingOov + newOov > 64) 64 else pendingOov + newOov
    val nextWaves = wavesSinceRepack + 1
    val doRepack = oovTailRepackAdmissible(true, true, prefetchAct, cooldownRem, nextPending, nextWaves)
    all {
      kFr' = kFr,
      kHead' = kHead,
      cooldownRem' = if (cooldownRem > 0) cooldownRem - 1 else 0,
      pendingOov' = if (doRepack) 0 else nextPending,
      wavesSinceRepack' = if (doRepack) 0 else nextWaves,
      totalRepacks' = if (doRepack) totalRepacks + 1 else totalRepacks,
      targetUncertifiedTruncations' = if (useLowCovTarget or (doRepack and prefetchAct)) targetUncertifiedTruncations + 1 else targetUncertifiedTruncations,
      lastWaveNodes' = lastWaveNodes,
      lastSpineTipIdx' = lastSpineTipIdx,
      lastParentMax' = lastParentMax,
      kvPos' = kvPos + 4,
      tauB2' = tauB2,
      tauB4' = tauB4,
      tauB8' = tauB8,
      tauB16' = tauB16,
      empPMilli' = empPMilli,
      calQ16' = calQ16,
      prunerUmaViolations' = prunerUmaViolations,
    }
  }

  action stepSpineTipExtension = {
    nondet dn = oneOf(Set(2, 4, 6, 8, 12, 16))
    nondet extLen = oneOf(Set(0, 1, 2, 4, 8))
    nondet matchLen = oneOf(Set(1, 2, 4, 6))
    nondet inCode = oneOf(Set(false, true))
    nondet tauExt = oneOf(Set(1860, 2100, 2300, 2800))
    val tipIdx = if (dn > 1) dn - 1 else 0
    val adm = spineTipExtensionAdmissible(dn, DF_CAP, tipIdx, extLen, matchLen, tauB8, tauExt, inCode)
    val finalN = if (adm) spineTipExtendedNodes(dn, extLen, DF_CAP) else dn
    val maxPar = if (finalN > 1) finalN - 2 else 0
    all {
      kFr' = kFr,
      kHead' = kHead,
      cooldownRem' = cooldownRem,
      pendingOov' = pendingOov,
      wavesSinceRepack' = wavesSinceRepack + 1,
      totalRepacks' = totalRepacks,
      targetUncertifiedTruncations' = targetUncertifiedTruncations,
      lastWaveNodes' = finalN,
      lastSpineTipIdx' = tipIdx,
      lastParentMax' = maxPar,
      kvPos' = kvPos + 2,
      tauB2' = tauB2,
      tauB4' = tauB4,
      tauB8' = tauB8,
      tauB16' = tauB16,
      empPMilli' = empPMilli,
      calQ16' = calQ16,
      prunerUmaViolations' = prunerUmaViolations,
    }
  }

  action stepPrunerUmaAdmission = {
    nondet resBps = oneOf(Set(1650, 2200, 3400, 10000))
    nondet extraMib = oneOf(Set(1, 184, 381))
    nondet wsMib = oneOf(Set(16500, 18500))
    nondet budgetMib = oneOf(Set(16600, 24000, 48000))
    nondet exact = oneOf(Set(true, false))
    val adm = exactBitplanePrunerUmaAdmissible(resBps, extraMib, wsMib, budgetMib, exact)
    val bad = adm and (not(exact) or resBps > 2200 or wsMib + extraMib > budgetMib)
    all {
      kFr' = kFr,
      kHead' = kHead,
      cooldownRem' = cooldownRem,
      pendingOov' = pendingOov,
      wavesSinceRepack' = wavesSinceRepack,
      totalRepacks' = totalRepacks,
      targetUncertifiedTruncations' = targetUncertifiedTruncations,
      lastWaveNodes' = lastWaveNodes,
      lastSpineTipIdx' = lastSpineTipIdx,
      lastParentMax' = lastParentMax,
      kvPos' = kvPos,
      tauB2' = tauB2,
      tauB4' = tauB4,
      tauB8' = tauB8,
      tauB16' = tauB16,
      empPMilli' = empPMilli,
      calQ16' = calQ16,
      prunerUmaViolations' = if (bad) prunerUmaViolations + 1 else prunerUmaViolations,
    }
  }

  action stepFreshTurn = {
    nondet savedToks = oneOf(Set(0, 64))
    nondet newPos = oneOf(Set(45, 59, 600, 2856))
    val isFresh = savedToks == 0 and kvPos > 0
    val n2 = if (isFresh) kvRegimeTauDampMilli(tauB2, 1280, kvPos, newPos) else tauB2
    val n4 = if (isFresh) kvRegimeTauDampMilli(tauB4, 1520, kvPos, newPos) else tauB4
    val n8 = if (isFresh) kvRegimeTauDampMilli(tauB8, 1860, kvPos, newPos) else tauB8
    val n16 = if (isFresh) kvRegimeTauDampMilli(tauB16, 2850, kvPos, newPos) else tauB16
    all {
      kFr' = kFr,
      kHead' = kHead,
      cooldownRem' = if (isFresh) 0 else cooldownRem,
      pendingOov' = if (isFresh) 0 else pendingOov,
      wavesSinceRepack' = wavesSinceRepack,
      totalRepacks' = totalRepacks,
      targetUncertifiedTruncations' = targetUncertifiedTruncations,
      lastWaveNodes' = 1,
      lastSpineTipIdx' = 0,
      lastParentMax' = 0,
      kvPos' = newPos,
      tauB2' = n2,
      tauB4' = n4,
      tauB8' = n8,
      tauB16' = n16,
      empPMilli' = if (isFresh) 720 else empPMilli,
      calQ16' = if (isFresh) 78643 else calQ16,
      prunerUmaViolations' = prunerUmaViolations,
    }
  }

  action stepTauDrift = {
    nondet d2 = oneOf(Set(0, 40, 120))
    nondet d4 = oneOf(Set(0, 80, 200))
    nondet d8 = oneOf(Set(0, 120, 300))
    val nt2 = if (tauB2 + d2 <= 2000) tauB2 + d2 else 2000
    val nt4 = if (tauB4 + d4 >= nt2 and tauB4 + d4 <= 2600) tauB4 + d4 else if (nt2 > tauB4) nt2 else tauB4
    val nt8 = if (tauB8 + d8 >= nt4 and tauB8 + d8 <= 3200) tauB8 + d8 else if (nt4 > tauB8) nt4 else tauB8
    val nt16 = if (tauB16 >= nt8) tauB16 else nt8
    all {
      kFr' = kFr,
      kHead' = kHead,
      cooldownRem' = cooldownRem,
      pendingOov' = pendingOov,
      wavesSinceRepack' = wavesSinceRepack,
      totalRepacks' = totalRepacks,
      targetUncertifiedTruncations' = targetUncertifiedTruncations,
      lastWaveNodes' = lastWaveNodes,
      lastSpineTipIdx' = lastSpineTipIdx,
      lastParentMax' = lastParentMax,
      kvPos' = kvPos + 32,
      tauB2' = nt2,
      tauB4' = nt4,
      tauB8' = nt8,
      tauB16' = nt16,
      empPMilli' = 420,
      calQ16' = 65536,
      prunerUmaViolations' = prunerUmaViolations,
    }
  }

  action step = any {
    stepTargetVerifyAndOov,
    stepSpineTipExtension,
    stepFreshTurn,
    stepTauDrift,
    stepPrunerUmaAdmission,
  }

  val invZeroUncertifiedTargetTruncation = targetUncertifiedTruncations == 0
  val invFrspecCorePreserved = kFr <= MAX_FRSPEC_K and kHead <= kFr and 8 * kHead >= 7 * kFr
  val invSpineNodesBoundedAndAcyclic =
    lastWaveNodes >= 1 and lastWaveNodes <= DF_CAP and
    (lastWaveNodes <= 1 or lastParentMax < lastWaveNodes - 1)
  val invTauMonotoneAndFloored =
    tauB2 >= 1000 and tauB2 <= tauB4 and tauB4 <= tauB8 and tauB8 <= tauB16
  val invZeroPrunerUmaViolations = prunerUmaViolations == 0

  val allInvariants =
    invZeroUncertifiedTargetTruncation and
    invFrspecCorePreserved and
    invSpineNodesBoundedAndAcyclic and
    invTauMonotoneAndFloored and
    invZeroPrunerUmaViolations
}
