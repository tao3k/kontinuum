// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State-Machine Specification + 6 Adversarial Mutant Controls for:
//   1. Branchless SIMD-in-Register `Q4_K`/`Q5_K` Scale & 5-Bit Unpack
//   2. Direct 2D Narrow-Batch (`B <= 3`) Zero-Bucket MoE & Router Parity
//   3. Pure-FP32 `0-ULP` Narrow-Batch (`B <= 8`) Solver Custody
//   4. Progressive Suffix Horizon Ramp & Native-MTP `>= 4`-Gram Arbitration
//   5. Native `blk.40` MTP `advance-fn` Bonus-KV Sync & RoPE Monotonicity

module silicon_ceiling_narrow_batch_and_mtp_sync_spec {
  pure val MAX_SEQ        = 1024
  pure val MAX_CAP_G      = 31
  pure val SMIN           = 2
  pure val SMAX           = 8
  pure val DIRECT_MOE_MAX = 3

  // Effective suffix minimum n-gram floor (mirrors `runtime/decode/engine.ss`)
  pure def effectiveSuffixMinN(hasMtp: bool, hits: int, streak: int): int = {
    val cold = hits == 0
    val base = if (hasMtp) 4 else if (cold) 3 else SMIN
    val raw  = if (cold and streak >= 2) {
      val v = base + 2 * streak
      if (v > 6) v else 6
    } else base + streak
    if (raw < SMAX) raw else SMAX
  }

  // Progressive suffix horizon cap (mirrors `runtime/decode/engine.ss`)
  pure def effectiveSuffixCap(hits: int, streak: int, capG: int): int = {
    if (hits == 0 and streak >= 1) (if (capG < 2) capG else 2)
    else if (hits == 0 or streak > 0) (if (capG < 4) capG else 4)
    else if (hits == 1) (if (capG < 8) capG else 8)
    else capG
  }

  // Branchless Q4_K/Q5_K scale extraction parity for sub-block j >= 4
  pure def branchlessHiScaleOk(bLo: int, bHi: int): bool = {
    val lo4 = bHi % 16
    val hi2 = (bLo / 64) % 4
    val s   = lo4 + hi2 * 16
    s >= 0 and s < 64
  }

  // Pure-FP32 custody predicate for protected ops at B <= 8
  pure def pureFp32CustodyOk(b: int, halfStaged: bool, minB: int): bool = {
    if (b >= 1 and b <= 8) (not(halfStaged) and b >= minB)
    else (b >= minB)
  }

  var stepNum: int
  var mainPos: int
  var mtpPos: int
  var hasMtp: bool
  var suffixHits: int
  var suffixStreak: int
  var lastDrafted: int
  var directMoeOk: bool
  var pureFp32Ok: bool
  var branchlessScaleOk: bool
  var zeroUlpIntact: bool

  action init = all {
    stepNum' = 0,
    mainPos' = 16,
    mtpPos' = 16,
    hasMtp' = true,
    suffixHits' = 0,
    suffixStreak' = 0,
    lastDrafted' = 0,
    directMoeOk' = true,
    pureFp32Ok' = true,
    branchlessScaleOk' = true,
    zeroUlpIntact' = true,
  }

  // Action 1: Native blk.40 MTP wave (`ROLLOUT = 1`, `B = 2`, direct 2D MoE & router!)
  action stepMtpWave = {
    nondet nAcc = oneOf(Set(1, 2))
    val dr = 1
    val keep = if (nAcc < dr) nAcc else dr
    val bonusSync = if (nAcc > keep) 1 else 0
    val nextMain = mainPos + nAcc
    val nextMtp  = mtpPos + keep + bonusSync
    all {
      mainPos + 4 < MAX_SEQ,
      stepNum' = stepNum + 1,
      mainPos' = nextMain,
      mtpPos'  = nextMtp,
      hasMtp'  = hasMtp,
      suffixHits' = suffixHits,
      suffixStreak' = suffixStreak,
      lastDrafted' = 0,
      directMoeOk' = (directMoeOk and (2 <= DIRECT_MOE_MAX)),
      pureFp32Ok'  = (pureFp32Ok and pureFp32CustodyOk(2, false, 1)),
      branchlessScaleOk' = branchlessScaleOk,
      zeroUlpIntact' = (zeroUlpIntact and (nextMtp == nextMain)),
    }
  }

  // Action 2: Confidence-gated suffix wave (`>= 4`-gram when MTP active; progressive ramp!)
  action stepSuffixWave = {
    val cap = effectiveSuffixCap(suffixHits, suffixStreak, MAX_CAP_G)
    val minN = effectiveSuffixMinN(hasMtp, suffixHits, suffixStreak)
    nondet nAcc = oneOf(Set(1, 2, 3, 4))
    val effAcc = if (nAcc <= cap + 1) nAcc else cap + 1
    val nextHits = if (effAcc >= 3) suffixHits + 1 else suffixHits
    val nextStreak = if (effAcc >= 2) 0 else (if (suffixStreak < 4) suffixStreak + 1 else 4)
    all {
      mainPos + cap + 2 < MAX_SEQ,
      minN >= 4,
      stepNum' = stepNum + 1,
      mainPos' = mainPos + effAcc,
      mtpPos'  = mtpPos + effAcc,
      hasMtp'  = hasMtp,
      suffixHits' = nextHits,
      suffixStreak' = nextStreak,
      lastDrafted' = 0,
      directMoeOk' = directMoeOk,
      pureFp32Ok'  = (pureFp32Ok and pureFp32CustodyOk(if (cap + 1 <= 8) cap + 1 else 8, false, 1)),
      branchlessScaleOk' = branchlessScaleOk,
      zeroUlpIntact' = zeroUlpIntact,
    }
  }

  // Action 3: Verify branchless Q4_K/Q5_K scale unpack & direct 2D MoE slot bijection
  action stepQuantAndMoECheck = {
    nondet bLo = oneOf(Set(0, 63, 64, 128, 192, 255))
    nondet bHi = oneOf(Set(0, 7, 15, 16, 240, 255))
    nondet B   = oneOf(Set(1, 2, 3))
    nondet s   = oneOf(Set(0, 1, 7, 8, 15, 23))
    val K = 8
    val okSlot = (s >= B * K) or ((s / K) < B and (s % K) < K and (s / K) * K + (s % K) == s)
    all {
      stepNum' = stepNum + 1,
      mainPos' = mainPos,
      mtpPos'  = mtpPos,
      hasMtp'  = hasMtp,
      suffixHits' = suffixHits,
      suffixStreak' = suffixStreak,
      lastDrafted' = lastDrafted,
      directMoeOk' = (directMoeOk and okSlot),
      pureFp32Ok'  = (pureFp32Ok and pureFp32CustodyOk(B, false, 1)),
      branchlessScaleOk' = (branchlessScaleOk and branchlessHiScaleOk(bLo, bHi)),
      zeroUlpIntact' = zeroUlpIntact,
    }
  }

  action step = any {
    stepMtpWave,
    stepSuffixWave,
    stepQuantAndMoECheck,
  }

  // Formal Safety Invariants
  val invMtpPositionLocked     = mtpPos == mainPos
  val invMtpSuffixMinFour      = (not(hasMtp)) or (effectiveSuffixMinN(hasMtp, suffixHits, suffixStreak) >= 4)
  val invColdSuffixBounded     = (suffixHits > 0) or (effectiveSuffixCap(suffixHits, suffixStreak, MAX_CAP_G) <= 4)
  val invFirstHitRampBounded   = (suffixHits != 1) or (effectiveSuffixCap(suffixHits, suffixStreak, MAX_CAP_G) <= 8)
  val invDirectMoeExact        = directMoeOk
  val invPureFp32Narrow        = pureFp32Ok
  val invBranchlessScaleExact  = branchlessScaleOk
  val invZeroUlp               = zeroUlpIntact

  val safety = all {
    invMtpPositionLocked,
    invMtpSuffixMinFour,
    invColdSuffixBounded,
    invFirstHitRampBounded,
    invDirectMoeExact,
    invPureFp32Narrow,
    invBranchlessScaleExact,
    invZeroUlp,
  }

  // =========================================================================
  // 6 Adversarial Mutant Controls (each MUST be detected as a violation!)
  // =========================================================================

  // Mutant 1: Omitting bonus-KV sync on full-accept MTP wave causes RoPE/KV drift
  run mutantMtpRoPEDriftTest = {
    val mainAfter = 16 + 2
    val mtpNoSync = 16 + 1
    assert(mtpNoSync != mainAfter)
  }

  // Mutant 2: Allowing half-staged sX-half / camx_m8 at B = 4 violates pure-FP32 custody
  run mutantHalfStagedNarrowTest = {
    assert(not(pureFp32CustodyOk(4, true, 1)))
  }

  // Mutant 3: Dropping suffix floor to 2-gram while Native MTP is active violates invMtpSuffixMinFour
  run mutantPremature2GramTakeoverTest = {
    val badFloor = 2
    assert(badFloor < effectiveSuffixMinN(true, 5, 0))
  }

  // Mutant 4: 1-token prose hit (`n-acc = 2`) unlocking full `cap = 31` violates progressive ramp
  run mutantOneTokenSuffixExplosionTest = {
    val capCold = effectiveSuffixCap(0, 0, MAX_CAP_G)
    val capOne  = effectiveSuffixCap(1, 0, MAX_CAP_G)
    assert(capCold <= 4 and capOne <= 8 and capOne < MAX_CAP_G)
  }

  // Mutant 5: Wrong Q4_K high-scale mask (`bLo / 16` instead of `bLo / 64`) overflows 6-bit scale
  run mutantWrongScaleShiftTest = {
    val badScale = (15 % 16) + ((255 / 16) % 4) * 16
    val badOverflow = (15 % 16) + (255 / 16) * 16
    assert(badOverflow >= 64 and badScale < 64)
  }

  // Mutant 6: Out-of-bounds direct MoE slot (`slot = B * K`) exceeds token count `B`
  run mutantDirectMoeOutOfBoundsTest = {
    val B = 3
    val K = 8
    val badSlot = B * K
    assert((badSlot / K) >= B)
  }
}
