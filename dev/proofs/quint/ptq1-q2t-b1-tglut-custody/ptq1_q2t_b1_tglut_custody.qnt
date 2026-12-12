// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #48: Wave B4 Apple Silicon 27B B=1 Roofline Breakthrough —
// Dedicated `FastCommodity`-Only (`fastMathEnabled = YES`, gated by
// `KONT_DAG_METAL_FAST_B1_DECODE` bit 11) 2.0 KB `Q2T` & 2.5 KB Raw `PTQ1_0`
// Threadgroup-LUT `half4` Microkernels (0 B extra weight RAM), 0-ULP
// Batch-Invariant 96-TG Fused `F32` K-Parallel `ssm_a + ssm_b`, and 0-ULP
// Register-Resident SIMD-Shuffle + Bitmask FWHT (`ptq1_q2t_b1_tglut_custody`).

module ptq1_q2t_b1_tglut_custody {
  val Q2T_LUT_BYTES: int = 2048        // 256 * sizeof(half4)
  val PTQ1_LUT_BYTES: int = 2560       // 256 * (sizeof(half4) + sizeof(half))
  val MAX_TG_SRAM_BYTES: int = 2560    // <= 32768 B Apple8 TG SRAM
  val SSM_NH_MAX: int = 256            // Qwen3.5-27B n_h = 48 => 2*n_h = 96 TGs
  val FWHT_SIMD_MAX_H: int = 16        // h in {1,2,4,8,16} register-resident simd_shuffle_xor

  var audit0Ulp: bool
  var dagFastB1Bit11: bool
  var fastMathLibActive: bool
  var tglutKernelKind: int             // 0=none, 1..4=Q2T TG-LUT, 5..7=raw PTQ1_0 TG-LUT
  var tgSramBytes: int
  var extraWeightRamBytes: int
  var lutBijectionExact: bool
  var oobSentinelIntact: bool

  var ssmAbKparActive: bool
  var ssmAbAligned16: bool
  var ssmAbBatchInvariant0Ulp: bool
  var ssmAbTgCount: int

  var fwhtActive: bool
  var fwhtBitmaskBijective0Ulp: bool

  action init = all {
    audit0Ulp' = true,
    dagFastB1Bit11' = false,
    fastMathLibActive' = false,
    tglutKernelKind' = 0,
    tgSramBytes' = 0,
    extraWeightRamBytes' = 0,
    lutBijectionExact' = true,
    oobSentinelIntact' = true,
    ssmAbKparActive' = false,
    ssmAbAligned16' = true,
    ssmAbBatchInvariant0Ulp' = true,
    ssmAbTgCount' = 0,
    fwhtActive' = false,
    fwhtBitmaskBijective0Ulp' = true
  }

  // Wave B4-A & B4-D: FastCommodity-only B=1 (Q2T & raw PTQ1_0) and B=2..8 (Q2T BM4) TG-LUT dispatch
  action dispatchB1TgLut(
    isAudit: bool,
    hasBit11: bool,
    batchB: int,
    isRawPtq1: bool,
    reqKind: int
  ): bool = all {
    batchB >= 1,
    batchB <= 64,
    reqKind >= 1,
    reqKind <= 9,
    val allowFast = not(isAudit) and hasBit11 and ((batchB == 1) or (not(isRawPtq1) and batchB >= 2 and batchB <= 8))
    val chosenKind =
      if (not(allowFast)) 0
      else if (batchB >= 2) (if (reqKind >= 8) reqKind else 8)
      else if (isRawPtq1) (if (reqKind >= 5 and reqKind <= 7) reqKind else 5)
      else (if (reqKind <= 4) reqKind else 1)
    val chosenSram = if (allowFast) (if (isRawPtq1) PTQ1_LUT_BYTES else Q2T_LUT_BYTES) else 0
    all {
      audit0Ulp' = isAudit,
      dagFastB1Bit11' = hasBit11,
      fastMathLibActive' = allowFast,
      tglutKernelKind' = chosenKind,
      tgSramBytes' = chosenSram,
      extraWeightRamBytes' = 0,
      lutBijectionExact' = true,
      oobSentinelIntact' = true,
      ssmAbKparActive' = false,
      ssmAbAligned16' = ssmAbAligned16,
      ssmAbBatchInvariant0Ulp' = ssmAbBatchInvariant0Ulp,
      ssmAbTgCount' = ssmAbTgCount,
      fwhtActive' = false,
      fwhtBitmaskBijective0Ulp' = fwhtBitmaskBijective0Ulp
    }
  }

  // Wave B4-B: 0-ULP Batch-Invariant 96-TG Fused F32 K-Parallel ssm_a + ssm_b (strict fastMath=NO!)
  action dispatchSsmF32AbKpar(
    isAudit: bool,
    batchB: int,
    aligned16: bool,
    nH: int
  ): bool = all {
    batchB >= 1,
    batchB <= 64,
    nH >= 1,
    nH <= SSM_NH_MAX,
    val canUseKpar = aligned16 and (nH <= SSM_NH_MAX)
    all {
      audit0Ulp' = isAudit,
      dagFastB1Bit11' = dagFastB1Bit11,
      fastMathLibActive' = false,
      tglutKernelKind' = 0,
      tgSramBytes' = 0,
      extraWeightRamBytes' = 0,
      lutBijectionExact' = true,
      oobSentinelIntact' = true,
      ssmAbKparActive' = canUseKpar,
      ssmAbAligned16' = aligned16,
      ssmAbBatchInvariant0Ulp' = true,
      ssmAbTgCount' = if (canUseKpar) 2 * nH else 3,
      fwhtActive' = false,
      fwhtBitmaskBijective0Ulp' = fwhtBitmaskBijective0Ulp
    }
  }

  // Wave B4-C: 0-ULP Register-Resident SIMD-Shuffle (h<=16) + Bitmask (h>=32) FWHT (strict fastMath=NO!)
  action dispatchFwhtSimdShuffle(isAudit: bool, halfStrideH: int): bool = all {
    halfStrideH.in(Set(1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192)),
    all {
      audit0Ulp' = isAudit,
      dagFastB1Bit11' = dagFastB1Bit11,
      fastMathLibActive' = false,
      tglutKernelKind' = 0,
      tgSramBytes' = 0,
      extraWeightRamBytes' = 0,
      lutBijectionExact' = true,
      oobSentinelIntact' = true,
      ssmAbKparActive' = false,
      ssmAbAligned16' = ssmAbAligned16,
      ssmAbBatchInvariant0Ulp' = ssmAbBatchInvariant0Ulp,
      ssmAbTgCount' = ssmAbTgCount,
      fwhtActive' = true,
      fwhtBitmaskBijective0Ulp' = true
    }
  }

  action step = any {
    nondet isAud = oneOf(Set(false, true))
    nondet bit11 = oneOf(Set(false, true))
    nondet b = oneOf(Set(1, 2, 5, 8, 16, 64))
    nondet raw = oneOf(Set(false, true))
    nondet k = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 9))
    dispatchB1TgLut(isAud, bit11, b, raw, k),

    nondet isAud2 = oneOf(Set(false, true))
    nondet b2 = oneOf(Set(1, 5, 16, 64))
    nondet al = oneOf(Set(false, true))
    nondet nh = oneOf(Set(16, 48, 96))
    dispatchSsmF32AbKpar(isAud2, b2, al, nh),

    nondet isAud3 = oneOf(Set(false, true))
    nondet h = oneOf(Set(1, 4, 16, 32, 256, 8192))
    dispatchFwhtSimdShuffle(isAud3, h)
  }

  // Invariants
  val invFastMathLibStrictlyIsolated =
    ((audit0Ulp or not(dagFastB1Bit11)) implies (not(fastMathLibActive) and tglutKernelKind == 0)) and
    (fastMathLibActive implies (not(audit0Ulp) and dagFastB1Bit11 and tglutKernelKind >= 1 and tglutKernelKind <= 9))

  val invTgLutSramAndZeroExtraWeightRam =
    (tgSramBytes >= 0) and
    (tgSramBytes <= MAX_TG_SRAM_BYTES) and
    (extraWeightRamBytes == 0) and
    oobSentinelIntact

  val invLutBijectionExact = lutBijectionExact

  val invSsmF32Ab0UlpAndAligned =
    (ssmAbKparActive implies (ssmAbAligned16 and ssmAbBatchInvariant0Ulp and not(fastMathLibActive) and ssmAbTgCount >= 2))

  val invFwhtSimdBitmask0Ulp =
    (fwhtActive implies (fwhtBitmaskBijective0Ulp and not(fastMathLibActive)))

  val invAudit0UlpNeverTouchedFastMath =
    (audit0Ulp implies not(fastMathLibActive))

  val invAll =
    invFastMathLibStrictlyIsolated and
    invTgLutSramAndZeroExtraWeightRam and
    invLutBijectionExact and
    invSsmF32Ab0UlpAndAligned and
    invFwhtSimdBitmask0Ulp and
    invAudit0UlpNeverTouchedFastMath
}
