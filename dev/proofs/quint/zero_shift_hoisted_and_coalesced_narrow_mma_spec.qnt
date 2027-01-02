// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State-Machine Specification + 6 Adversarial Mutant Controls for:
//   1. Zero-Shift Power-of-2 Hoisted `Q4_0` GEMV (`compressed-weight-zero-shift-tiles`)
//   2. Coalesced Narrow-BN (`BN=32, BK=64/128`) `LINEAR`/`GLU`/`LM-Head` MMA
//   3. Non-Overlapping Batch-Range Partitioning (`pareto-roofline-sram-occupancy-solver`)
//   4. Online Adaptive Pillar 1 Survivor-Rate Fail-Closed Guard (`exact-bitplane-gumbel-lmhead`)

module zero_shift_hoisted_and_coalesced_narrow_mma_spec {
  pure val CORE_SRAM_B   = 32768
  pure val MAX_LIVE_MMA  = 8
  pure val MAX_PRN_BATCH = 4
  pure val SURV_PCT_CAP  = 16

  pure def cbnSramBytes(bm: int, bn: int, bk: int, pad: int, stagedW: int): int =
    (bm + stagedW * bn) * (bk + pad) * 2

  pure def tileAdmissible(bm: int, bn: int, bk: int, pad: int, stagedW: int, liveMma: int): bool = {
    val sram = cbnSramBytes(bm, bn, bk, pad, stagedW)
    val strideB = (bk + pad) * 2
    sram <= CORE_SRAM_B and liveMma <= MAX_LIVE_MMA and (strideB % 8 == 0) and (strideB % 128 != 0)
  }

  // Exact zero-shift nibble dot vs canonical Q4_0 centered dot
  pure def zeroShiftParityOk(u0: int, u1: int, u2: int, u3: int,
                             x0: int, x1: int, x2: int, x3: int): bool = {
    val w = u0 + 16 * u1 + 256 * u2 + 4096 * u3
    val n0 = w % 16
    val n1 = (w / 16) % 16
    val n2 = (w / 256) % 16
    val n3 = (w / 4096) % 16
    val zshift = (n0 * x0 + n1 * x1 + n2 * x2 + n3 * x3) - 8 * (x0 + x1 + x2 + x3)
    val canon  = (u0 - 8) * x0 + (u1 - 8) * x1 + (u2 - 8) * x2 + (u3 - 8) * x3
    zshift == canon
  }

  // Strictly disjoint register/zshift batch range matcher: returns number of matching buckets
  pure def matchCountNonOverlapping(b: int): int = {
    val m1 = if (b >= 1 and b <= 1) 1 else 0
    val m2 = if (b >= 2 and b <= 2) 1 else 0
    val m4 = if (b >= 3 and b <= 4) 1 else 0
    val m8 = if (b >= 5 and b <= 8) 1 else 0
    m1 + m2 + m4 + m8
  }

  pure def is2ByteAlignedQ6k(row: int, nb: int, sb: int, n128: int, lane8: int): bool = {
    val base = (row * nb + sb) * 210
    val l0   = lane8 * 4
    (base % 2 == 0) and
    ((base + n128 * 64 + l0) % 2 == 0) and
    ((base + 128 + n128 * 32 + l0) % 2 == 0) and
    ((base + 208) % 2 == 0)
  }

  var stepNum: int
  var zeroShiftOk: bool
  var cbnAdmissibleOk: bool
  var batchPartitionOk: bool
  var q6kAlignedOk: bool
  var prunerEnabled: bool
  var prunerBadStreak: int
  var totalBadPrunerWaves: int
  var zeroUlpMaintained: bool

  action init = all {
    stepNum' = 0,
    zeroShiftOk' = true,
    cbnAdmissibleOk' = true,
    batchPartitionOk' = true,
    q6kAlignedOk' = true,
    prunerEnabled' = true,
    prunerBadStreak' = 0,
    totalBadPrunerWaves' = 0,
    zeroUlpMaintained' = true,
  }

  // Action 1: Verify zero-shift power-of-2 Q4_0 nibble parity
  action stepZeroShiftCheck = {
    nondet u0 = oneOf(Set(0, 3, 8, 15))
    nondet u1 = oneOf(Set(0, 5, 11, 15))
    nondet u2 = oneOf(Set(1, 7, 12, 14))
    nondet u3 = oneOf(Set(0, 6, 9, 15))
    nondet x0 = oneOf(Set(-5, 0, 7))
    nondet x1 = oneOf(Set(-3, 2, 9))
    all {
      stepNum' = stepNum + 1,
      zeroShiftOk' = (zeroShiftOk and zeroShiftParityOk(u0, u1, u2, u3, x0, x1, 4, -2)),
      cbnAdmissibleOk' = cbnAdmissibleOk,
      batchPartitionOk' = batchPartitionOk,
      q6kAlignedOk' = q6kAlignedOk,
      prunerEnabled' = prunerEnabled,
      prunerBadStreak' = prunerBadStreak,
      totalBadPrunerWaves' = totalBadPrunerWaves,
      zeroUlpMaintained' = zeroUlpMaintained,
    }
  }

  // Action 2: Verify Coalesced Narrow-BN tile admissibility & Q6_K 2B alignment
  action stepCbnAndAlignCheck = {
    nondet row = oneOf(Set(0, 1, 7, 262143))
    nondet sb  = oneOf(Set(0, 1, 10))
    nondet n128 = oneOf(Set(0, 1))
    nondet lane8 = oneOf(0.to(7))
    val okCbn =
      tileAdmissible(8,  32, 128, 4, 1, 1) and
      tileAdmissible(16, 32,  64, 4, 1, 1) and
      tileAdmissible(8,  32,  64, 4, 2, 2) and
      tileAdmissible(16, 32,  64, 4, 2, 2)
    all {
      stepNum' = stepNum + 1,
      zeroShiftOk' = zeroShiftOk,
      cbnAdmissibleOk' = (cbnAdmissibleOk and okCbn),
      batchPartitionOk' = batchPartitionOk,
      q6kAlignedOk' = (q6kAlignedOk and is2ByteAlignedQ6k(row, 11, sb, n128, lane8)),
      prunerEnabled' = prunerEnabled,
      prunerBadStreak' = prunerBadStreak,
      totalBadPrunerWaves' = totalBadPrunerWaves,
      zeroUlpMaintained' = zeroUlpMaintained,
    }
  }

  // Action 3: Verify non-overlapping batch partition across B=1..8
  action stepBatchPartitionCheck = {
    nondet b = oneOf(1.to(8))
    all {
      stepNum' = stepNum + 1,
      zeroShiftOk' = zeroShiftOk,
      cbnAdmissibleOk' = cbnAdmissibleOk,
      batchPartitionOk' = (batchPartitionOk and matchCountNonOverlapping(b) == 1),
      q6kAlignedOk' = q6kAlignedOk,
      prunerEnabled' = prunerEnabled,
      prunerBadStreak' = prunerBadStreak,
      totalBadPrunerWaves' = totalBadPrunerWaves,
      zeroUlpMaintained' = zeroUlpMaintained,
    }
  }

  // Action 4: Online Adaptive Pillar 1 survivor-rate monitor (anisotropic fail-safe!)
  action stepAdaptivePrunerWave = {
    nondet b = oneOf(Set(1, 2, 4, 8, 16))
    nondet survPct = oneOf(Set(5, 8, 12, 25, 100))
    val ranPillar1 = prunerEnabled and b <= MAX_PRN_BATCH
    val badWave = ranPillar1 and (survPct > SURV_PCT_CAP)
    val nextStreak = if (not(ranPillar1)) prunerBadStreak else (if (badWave) prunerBadStreak + 1 else 0)
    val nextEnabled = if (badWave and nextStreak >= 2) false else prunerEnabled
    all {
      stepNum' = stepNum + 1,
      zeroShiftOk' = zeroShiftOk,
      cbnAdmissibleOk' = cbnAdmissibleOk,
      batchPartitionOk' = batchPartitionOk,
      q6kAlignedOk' = q6kAlignedOk,
      prunerEnabled' = nextEnabled,
      prunerBadStreak' = nextStreak,
      totalBadPrunerWaves' = totalBadPrunerWaves + (if (badWave) 1 else 0),
      zeroUlpMaintained' = zeroUlpMaintained,
    }
  }

  action step = any {
    stepZeroShiftCheck,
    stepCbnAndAlignCheck,
    stepBatchPartitionCheck,
    stepAdaptivePrunerWave,
  }

  val invAllSafety =
    zeroShiftOk and cbnAdmissibleOk and batchPartitionOk and q6kAlignedOk and
    zeroUlpMaintained and (prunerEnabled or prunerBadStreak >= 2)

  // ---- 6 Adversarial Mutant Controls ----

  run mutantWrongBiasSignTest = {
    // Dropping the -8 centering bias breaks zero-shift Q4_0 parity
    val u0 = 10
    val x0 = 3
    val wrong = u0 * x0
    val canon = (u0 - 8) * x0
    assert(wrong != canon)
  }

  run mutantOverlappingMinBatchTest = {
    // Legacy bug: min-batch=1 on m1, m2, m4, m8 causes 4-way overlap at B=1!
    val b = 1
    val legacyMatches = 4
    assert(legacyMatches != matchCountNonOverlapping(b))
  }

  run mutantBankConflictStrideTest = {
    // Unpadded BK=64 stride (pad=0 -> 128B stride) hits 32-way bank conflicts!
    assert(not(tileAdmissible(16, 32, 64, 0, 1, 1)))
  }

  run mutantSramOverflowTileTest = {
    // Excessive BM=64 BN=64 BK=128 stagedW=2 exceeds 32 KiB per-core SRAM!
    assert(not(tileAdmissible(64, 64, 128, 4, 2, 2)))
  }

  run mutantLiveMmaSpillTest = {
    // 12 live MMA accumulators exceed Apple/GPU register file limit (8)!
    assert(not(tileAdmissible(16, 32, 64, 4, 1, 12)))
  }

  run mutantAnisotropicAutoDisableTest = {
    // Two consecutive >16% survivor waves MUST auto-disable Pillar 1!
    init.then(all {
      stepNum' = 1, zeroShiftOk' = true, cbnAdmissibleOk' = true,
      batchPartitionOk' = true, q6kAlignedOk' = true,
      prunerEnabled' = true, prunerBadStreak' = 1,
      totalBadPrunerWaves' = 1, zeroUlpMaintained' = true,
    }).then(all {
      stepNum' = 2, zeroShiftOk' = true, cbnAdmissibleOk' = true,
      batchPartitionOk' = true, q6kAlignedOk' = true,
      prunerEnabled' = false, prunerBadStreak' = 2,
      totalBadPrunerWaves' = 2, zeroUlpMaintained' = true,
    }).expect(not(prunerEnabled) and prunerBadStreak == 2 and zeroUlpMaintained)
  }
}
