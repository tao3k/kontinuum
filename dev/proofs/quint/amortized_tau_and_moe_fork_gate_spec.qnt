// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model for:
//   1. Quantum-Amortized Pre-Draft & Prefetch Effective Tau Law,
//   2. Sparse-MoE Expert-Union-Aware Speculative Tree Fork Admission,
//   3. Pressure-Gated In-RAM Grouped-GEMM Silence-Warm Prime Batch Law.

module amortized_tau_and_moe_fork_gate_spec {
  pure val TAU2_LO_MILLI : int = 1350
  pure val TAU2_HI_MILLI : int = 1500
  pure val H_CALM_MBITS  : int = 2100
  pure val H_STEEP_MBITS : int = 1750
  pure val PREFETCH_STATIC_CAP_MBITS : int = 1950
  pure val MIN_WIDE_BLOCK : int = 8
  pure val WIDE_AMORT_NUM_PCT : int = 55
  pure val GG_PRIME_TARGET : int = 20

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def predraftHCapMbits(tauEff: int): int =
    if (tauEff <= TAU2_LO_MILLI) H_CALM_MBITS
    else if (tauEff >= TAU2_HI_MILLI) H_STEEP_MBITS
    else H_CALM_MBITS - ((tauEff - TAU2_LO_MILLI) * (H_CALM_MBITS - H_STEEP_MBITS)) / (TAU2_HI_MILLI - TAU2_LO_MILLI)

  pure def prefetchHCapMbits(tauEff: int): int =
    minInt(PREFETCH_STATIC_CAP_MBITS, predraftHCapMbits(tauEff))

  pure def effectivePredraftTauMilli(tau2: int, tau8: int, blk: int): int =
    if (blk >= MIN_WIDE_BLOCK and tau8 > 0)
      minInt(tau2, (tau8 * WIDE_AMORT_NUM_PCT) / 100)
    else
      tau2

  pure def denseForkFloorMilli(p0: int, allowBranch: bool): int =
    if (not(allowBranch)) 1010
    else if (p0 >= 920) 160
    else if (p0 >= 700) 120
    else 100

  pure def denseMaxForks(p0: int, allowBranch: bool): int =
    if (not(allowBranch)) 0
    else if (p0 >= 920) 1
    else if (p0 >= 700) 2
    else 3

  pure def moeAwareForkFloorMilli(p0: int, allowBranch: bool, isMoe: bool): int =
    if (not(allowBranch)) 1010
    else if (not(isMoe)) denseForkFloorMilli(p0, true)
    else if (p0 >= 920) 320
    else if (p0 >= 700) 280
    else 260

  pure def moeAwareMaxForks(p0: int, allowBranch: bool, isMoe: bool): int =
    if (not(allowBranch)) 0
    else if (not(isMoe)) denseMaxForks(p0, true)
    else if (p0 >= 920) 0
    else 1

  pure def effectiveInramPrimeBatch(planPb: int, prs: int, ooppPw: bool, capPb: int): int =
    val pb = maxInt(1, planPb)
    val cap = maxInt(8, capPb)
    if (ooppPw or prs >= 1) minInt(pb, cap) else pb

  pure def groupedGemmPrimeBatch(planPb: int, prs: int, ooppPw: bool, inram: bool, ggCap: int): int =
    if (inram and prs == 0 and ggCap >= GG_PRIME_TARGET) GG_PRIME_TARGET
    else effectiveInramPrimeBatch(planPb, prs, ooppPw, 8)

  var tau2Milli: int
  var tau8Milli: int
  var blockSize: int
  var p0Milli: int
  var allowBranch: bool
  var isMoe: bool
  var planPb: int
  var pressureLvl: int
  var ooppPrewarmed: bool
  var inramStrided: bool
  var ggCap: int
  var stepCount: int

  action init = all {
    tau2Milli' = 1866,
    tau8Milli' = 2270,
    blockSize' = 8,
    p0Milli' = 650,
    allowBranch' = true,
    isMoe' = true,
    planPb' = 320,
    pressureLvl' = 0,
    ooppPrewarmed' = true,
    inramStrided' = true,
    ggCap' = 512,
    stepCount' = 0,
  }

  action step = {
    nondet t2 = oneOf(Set(1050, 1200, 1350, 1450, 1500, 1866, 2200))
    nondet t8 = oneOf(Set(0, 1600, 2000, 2270, 2500, 2728, 3600))
    nondet blk = oneOf(Set(2, 4, 8, 16))
    nondet p0 = oneOf(Set(150, 500, 699, 700, 850, 919, 920, 980))
    nondet br = oneOf(Set(false, true))
    nondet moe = oneOf(Set(false, true))
    nondet ppb = oneOf(Set(8, 16, 64, 320))
    nondet prs = oneOf(Set(0, 1, 2))
    nondet opw = oneOf(Set(false, true))
    nondet ir = oneOf(Set(false, true))
    nondet gc = oneOf(Set(8, 16, 20, 64, 512))
    all {
      tau2Milli' = t2,
      tau8Milli' = t8,
      blockSize' = blk,
      p0Milli' = p0,
      allowBranch' = br,
      isMoe' = moe,
      planPb' = ppb,
      pressureLvl' = prs,
      ooppPrewarmed' = opw,
      inramStrided' = ir,
      ggCap' = gc,
      stepCount' = stepCount + 1,
    }
  }

  // Inv 1: Effective tau is bounded by tau2, preserves narrow blocks, and fails closed on steep tau8.
  val invEffectiveTauSound : bool = {
    val eff = effectivePredraftTauMilli(tau2Milli, tau8Milli, blockSize)
    val narrowOk = (blockSize < 8) implies (eff == tau2Milli)
    val boundOk = eff <= tau2Milli
    val steepOk = (tau2Milli >= 1500 and tau8Milli >= 2728) implies (predraftHCapMbits(eff) == H_STEEP_MBITS)
    val cohOk = prefetchHCapMbits(eff) <= predraftHCapMbits(eff) and prefetchHCapMbits(eff) <= PREFETCH_STATIC_CAP_MBITS
    narrowOk and boundOk and steepOk and cohOk
  }

  // Inv 2: Effective tau monotonicity in tau2 and tau8 (positive tau8).
  val invEffectiveTauMonotone : bool =
    (tau8Milli > 0) implies (
      effectivePredraftTauMilli(tau2Milli, tau8Milli, blockSize) <=
        effectivePredraftTauMilli(tau2Milli + 100, tau8Milli + 100, blockSize)
    )

  // Inv 3: Sparse-MoE fork gate is strictly more selective than dense and preserves B=8 spine >= 7.
  val invMoeForkSelectivityAndSpine : bool = {
    val flMoe = moeAwareForkFloorMilli(p0Milli, allowBranch, true)
    val flDen = moeAwareForkFloorMilli(p0Milli, allowBranch, false)
    val mfMoe = moeAwareMaxForks(p0Milli, allowBranch, true)
    val mfDen = moeAwareMaxForks(p0Milli, allowBranch, false)
    val disOk = (not(allowBranch)) implies (flMoe == 1010 and mfMoe == 0)
    val selOk = flMoe >= flDen and mfMoe <= mfDen
    val spOk  = mfMoe <= 1 and (8 - mfMoe) >= 7
    disOk and selOk and spOk
  }

  // Inv 4: Fork gate monotonicity in p0.
  val invMoeForkMonotone : bool = {
    val pHi = minInt(1000, p0Milli + 150)
    moeAwareForkFloorMilli(p0Milli, allowBranch, isMoe) <= moeAwareForkFloorMilli(pHi, allowBranch, isMoe) and
    moeAwareMaxForks(pHi, allowBranch, isMoe) <= moeAwareMaxForks(p0Milli, allowBranch, isMoe)
  }

  // Inv 5: Pressure-gated Grouped-GEMM warm-prime enters GG under nominal In-RAM and clamps <= 8 under pressure.
  val invGroupedGemmPrimeSound : bool = {
    val pb = groupedGemmPrimeBatch(planPb, pressureLvl, ooppPrewarmed, inramStrided, ggCap)
    val nomOk = (inramStrided and pressureLvl == 0 and ggCap >= 20) implies (pb == 20 and pb >= 17 and pb <= ggCap)
    val prsOk = (pressureLvl >= 1) implies (pb <= 8)
    val ovrOk = (not(inramStrided)) implies (pb == effectiveInramPrimeBatch(planPb, pressureLvl, ooppPrewarmed, 8))
    nomOk and prsOk and ovrOk
  }

  val invAll : bool = all {
    invEffectiveTauSound,
    invEffectiveTauMonotone,
    invMoeForkSelectivityAndSpine,
    invMoeForkMonotone,
    invGroupedGemmPrimeSound,
  }
}
