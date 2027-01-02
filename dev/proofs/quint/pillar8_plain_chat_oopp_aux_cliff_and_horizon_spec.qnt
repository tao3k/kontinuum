// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Stateful Specification for Pillar 8 Laws:
//   1. Plain-Chat vs Structural-Org Six-Law OOPP Separation
//   2. Universal Aux M-Tile Cliff Cap & Prefetch-Preserving Preemption
//   3. Dead-Token Horizon Conservation

module pillar8_plain_chat_oopp_aux_cliff_and_horizon_spec {
  pure val ORG_UNIFORM_CAP = 8192
  pure val PLAIN_UNIFORM_CAP = 1024
  pure val M_TILE = 8

  pure def orgUniformGuard(ooppOn: bool, isSplice: bool, nPids: int): bool =
    not(ooppOn and isSplice and nPids > ORG_UNIFORM_CAP)

  pure def turnUniformGuard(hasOrg: bool, ooppOn: bool, isSplice: bool, nPids: int): bool =
    if (hasOrg) orgUniformGuard(ooppOn, isSplice, nPids)
    else (not(ooppOn) or nPids <= PLAIN_UNIFORM_CAP)

  pure def auxCliffCap(auxN: int, rawCap: int, rBps: int, tau8: int, tau16: int): int = {
    val effN = if (auxN < rawCap) auxN else rawCap
    if (effN <= M_TILE or tau16 <= tau8) effN
    else {
      val baseW = M_TILE * 10000
      val extraGain = (effN - M_TILE) * rBps
      if ((baseW + extraGain) * tau8 > baseW * tau16) effN else M_TILE
    }
  }

  pure def auxPreemptPrefetchAware(
    auxN: int, minLen: int, dfOn: bool, dfReady: bool,
    dfPfHit: bool, tjPre: bool, baseElig: bool
  ): bool =
    if (not(baseElig) or auxN <= 1) false
    else if (not(dfOn) or not(dfReady)) true
    else if (dfPfHit) (tjPre and auxN >= minLen)
    else (tjPre or auxN >= minLen)

  pure def canonicalBucket(x: int): int =
    if (x >= 16) 16 else if (x >= 8) 8 else 4

  pure def deadTokenHorizonCap(cfgBlk: int, maxVerifyCap: int): int = {
    val raw = if (maxVerifyCap > 0 and maxVerifyCap < cfgBlk) maxVerifyCap else cfgBlk
    canonicalBucket(raw)
  }

  pure def adaptiveDiffBlk(
    cfgBlk: int, curBlk: int, maxNeedK: int,
    obsWaves: int, satStreak: int, maxVerifyCap: int
  ): int = {
    val top = deadTokenHorizonCap(cfgBlk, maxVerifyCap)
    val curB = canonicalBucket(curBlk)
    val cur = if (curB < top) curB else top
    if (top <= 8) top
    else if (obsWaves < 4) cur
    else if (cur <= 8) (if (satStreak >= 3) 16 else 8)
    else if (maxNeedK <= 6) 8
    else 16
  }

  var hasOrg: bool
  var ooppOn: bool
  var isSplice: bool
  var nPids: int
  var uniformGuard: bool

  var auxN: int
  var rawCap: int
  var rBps: int
  var tau8: int
  var tau16: int
  var effAuxWidth: int

  var dfOn: bool
  var dfReady: bool
  var dfPfHit: bool
  var tjPre: bool
  var baseElig: bool
  var preempted: bool
  var wastedPfDiscards: int

  var cfgBlk: int
  var curBlk: int
  var maxVerifyCap: int
  var obsWaves: int
  var satStreak: int

  action init = all {
    hasOrg' = false,
    ooppOn' = true,
    isSplice' = false,
    nPids' = 52,
    uniformGuard' = true,
    auxN' = 4,
    rawCap' = 16,
    rBps' = 4500,
    tau8' = 2600,
    tau16' = 4500,
    effAuxWidth' = 4,
    dfOn' = true,
    dfReady' = true,
    dfPfHit' = false,
    tjPre' = false,
    baseElig' = true,
    preempted' = false,
    wastedPfDiscards' = 0,
    cfgBlk' = 16,
    curBlk' = 8,
    maxVerifyCap' = 8,
    obsWaves' = 0,
    satStreak' = 0,
  }

  action stepTurnPrefill = {
    nondet ho = oneOf(Set(false, true))
    nondet oo = oneOf(Set(false, true))
    nondet sp = oneOf(Set(false, true))
    nondet np = oneOf(Set(52, 512, 1024, 2677, 8192, 12000))
    all {
      hasOrg' = ho,
      ooppOn' = oo,
      isSplice' = sp,
      nPids' = np,
      uniformGuard' = turnUniformGuard(ho, oo, sp, np),
      auxN' = auxN, rawCap' = rawCap, rBps' = rBps, tau8' = tau8, tau16' = tau16,
      effAuxWidth' = effAuxWidth,
      dfOn' = dfOn, dfReady' = dfReady, dfPfHit' = dfPfHit, tjPre' = tjPre,
      baseElig' = baseElig, preempted' = preempted, wastedPfDiscards' = wastedPfDiscards,
      cfgBlk' = cfgBlk, curBlk' = curBlk, maxVerifyCap' = maxVerifyCap,
      obsWaves' = obsWaves, satStreak' = satStreak,
    }
  }

  action stepAuxArbitrate = {
    nondet an = oneOf(Set(1, 4, 8, 12, 16))
    nondet rc = oneOf(Set(8, 16))
    nondet rb = oneOf(Set(4500, 9000))
    nondet t8 = oneOf(Set(2400, 2600))
    nondet t16 = oneOf(Set(2400, 3200, 4500))
    nondet don = oneOf(Set(false, true))
    nondet drd = oneOf(Set(false, true))
    nondet dpf = oneOf(Set(false, true))
    nondet tjp = oneOf(Set(false, true))
    nondet bel = oneOf(Set(false, true))
    val pre = auxPreemptPrefetchAware(an, 6, don, drd, dpf, tjp, bel)
    val ew = auxCliffCap(an, rc, rb, t8, t16)
    val wasted = if (pre and don and drd and dpf and not(tjp)) 1 else 0
    all {
      hasOrg' = hasOrg, ooppOn' = ooppOn, isSplice' = isSplice,
      nPids' = nPids, uniformGuard' = uniformGuard,
      auxN' = an, rawCap' = rc, rBps' = rb, tau8' = t8, tau16' = t16,
      effAuxWidth' = ew,
      dfOn' = don, dfReady' = drd, dfPfHit' = dpf, tjPre' = tjp,
      baseElig' = bel, preempted' = pre,
      wastedPfDiscards' = wastedPfDiscards + wasted,
      cfgBlk' = cfgBlk, curBlk' = curBlk, maxVerifyCap' = maxVerifyCap,
      obsWaves' = obsWaves, satStreak' = satStreak,
    }
  }

  action stepDiffusionHorizon = {
    nondet cb = oneOf(Set(8, 16))
    nondet vc = oneOf(Set(4, 8, 16))
    nondet nk = oneOf(Set(2, 6, 8, 12))
    val nobs = obsWaves + 1
    val nsat = if (nk >= curBlk) satStreak + 1 else 0
    val nb = adaptiveDiffBlk(cb, curBlk, nk, nobs, nsat, vc)
    all {
      hasOrg' = hasOrg, ooppOn' = ooppOn, isSplice' = isSplice,
      nPids' = nPids, uniformGuard' = uniformGuard,
      auxN' = auxN, rawCap' = rawCap, rBps' = rBps, tau8' = tau8, tau16' = tau16,
      effAuxWidth' = effAuxWidth,
      dfOn' = dfOn, dfReady' = dfReady, dfPfHit' = dfPfHit, tjPre' = tjPre,
      baseElig' = baseElig, preempted' = preempted, wastedPfDiscards' = wastedPfDiscards,
      cfgBlk' = cb, curBlk' = nb, maxVerifyCap' = vc,
      obsWaves' = nobs, satStreak' = if (nb == curBlk) nsat else 0,
    }
  }

  action step = any {
    stepTurnPrefill,
    stepAuxArbitrate,
    stepDiffusionHorizon,
  }

  val inv_org_oopp_preserved =
    hasOrg implies (uniformGuard == orgUniformGuard(ooppOn, isSplice, nPids))

  val inv_plain_chat_long_unlocks_oopp =
    (not(hasOrg) and ooppOn and nPids > PLAIN_UNIFORM_CAP) implies (not(uniformGuard))

  val inv_plain_chat_short_stays_uniform =
    (not(hasOrg) and nPids <= PLAIN_UNIFORM_CAP) implies uniformGuard

  val inv_aux_cliff_bounded =
    effAuxWidth <= (if (auxN < rawCap) auxN else rawCap) and
    ((rBps == 4500 and tau8 == 2600 and tau16 == 4500) implies effAuxWidth <= M_TILE)

  val inv_zero_wasted_prefetch_discards =
    wastedPfDiscards == 0

  val inv_zero_dead_diffused_tokens =
    curBlk <= deadTokenHorizonCap(cfgBlk, maxVerifyCap) and
    curBlk <= maxVerifyCap

  val all_invariants = and {
    inv_org_oopp_preserved,
    inv_plain_chat_long_unlocks_oopp,
    inv_plain_chat_short_stays_uniform,
    inv_aux_cliff_bounded,
    inv_zero_wasted_prefetch_discards,
    inv_zero_dead_diffused_tokens,
  }
}
