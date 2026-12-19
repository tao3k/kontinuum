// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial fault-injection suite for Quint Spec #48 (`ptq1_q2t_b1_tglut_custody`).
// Every mutant MUST falsify `invAll`.

module ptq1_q2t_b1_tglut_custody_adversarial {
  import ptq1_q2t_b1_tglut_custody.* from "./ptq1_q2t_b1_tglut_custody"

  // Mutant 1: Dispatch FastCommodity TG-LUT under Audit0ULP (even if DAG bit 11 is force-injected!)
  action stepTgLutUnderAudit0Ulp: bool = all {
    audit0Ulp' = true,
    dagFastB1Bit11' = true,
    fastMathLibActive' = true,
    tglutKernelKind' = 1,
    tgSramBytes' = Q2T_LUT_BYTES,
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

  // Mutant 2: Dispatch B=1 TG-LUT without Scheme-owned DAG bit 11 (`KONT_DAG_METAL_FAST_B1_DECODE`)
  action stepTgLutWithoutDagBit11: bool = all {
    audit0Ulp' = false,
    dagFastB1Bit11' = false,
    fastMathLibActive' = true,
    tglutKernelKind' = 5,
    tgSramBytes' = PTQ1_LUT_BYTES,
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

  // Mutant 3: Corrupt 5th trit entry in PTQ1_0 2.5 KB TG-LUT (breaks MSB base-3 bijection)
  action stepCorruptPtq15thTritLut: bool = all {
    audit0Ulp' = false,
    dagFastB1Bit11' = true,
    fastMathLibActive' = true,
    tglutKernelKind' = 5,
    tgSramBytes' = PTQ1_LUT_BYTES,
    extraWeightRamBytes' = 0,
    lutBijectionExact' = false,
    oobSentinelIntact' = true,
    ssmAbKparActive' = false,
    ssmAbAligned16' = ssmAbAligned16,
    ssmAbBatchInvariant0Ulp' = ssmAbBatchInvariant0Ulp,
    ssmAbTgCount' = ssmAbTgCount,
    fwhtActive' = false,
    fwhtBitmaskBijective0Ulp' = fwhtBitmaskBijective0Ulp
  }

  // Mutant 4: Dispatch 96-TG F32 float4 ssm_a+b K-parallel kernel on misaligned byte offset
  action stepUnalignedSsmAbFloat4: bool = all {
    audit0Ulp' = true,
    dagFastB1Bit11' = false,
    fastMathLibActive' = false,
    tglutKernelKind' = 0,
    tgSramBytes' = 0,
    extraWeightRamBytes' = 0,
    lutBijectionExact' = true,
    oobSentinelIntact' = true,
    ssmAbKparActive' = true,
    ssmAbAligned16' = false,
    ssmAbBatchInvariant0Ulp' = true,
    ssmAbTgCount' = 96,
    fwhtActive' = false,
    fwhtBitmaskBijective0Ulp' = fwhtBitmaskBijective0Ulp
  }

  // Mutant 5: Bitmask FWHT indexing bug colliding butterfly pairs
  action stepFwhtBitmaskCollision: bool = all {
    audit0Ulp' = true,
    dagFastB1Bit11' = false,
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
    fwhtBitmaskBijective0Ulp' = false
  }

  run m1TgLutUnderAudit0UlpTest =
    init.then(stepTgLutUnderAudit0Ulp).expect(not(invFastMathLibStrictlyIsolated) and not(invAudit0UlpNeverTouchedFastMath))

  run m2TgLutWithoutDagBit11Test =
    init.then(stepTgLutWithoutDagBit11).expect(not(invFastMathLibStrictlyIsolated))

  run m3CorruptPtq15thTritLutTest =
    init.then(stepCorruptPtq15thTritLut).expect(not(invLutBijectionExact))

  run m4UnalignedSsmAbFloat4Test =
    init.then(stepUnalignedSsmAbFloat4).expect(not(invSsmF32Ab0UlpAndAligned))

  run m5FwhtBitmaskCollisionTest =
    init.then(stepFwhtBitmaskCollision).expect(not(invFwhtSimdBitmask0Ulp))

  run validWaveB4CustodyTest =
    init
      .then(dispatchB1TgLut(true, true, 1, false, 1))   // Audit0ULP rejects even with bit 11!
      .then(dispatchB1TgLut(false, false, 1, true, 5))  // Missing bit 11 rejects!
      .then(dispatchB1TgLut(false, true, 1, false, 3))  // FastCommodity Q2T SwiGLU 4SG NR4 (2 KB)
      .then(dispatchB1TgLut(false, true, 1, true, 6))   // FastCommodity PTQ1_0 SwiGLU 4SG NR2 (2.5 KB)
      .then(dispatchSsmF32AbKpar(true, 1, true, 48))    // 0-ULP 96-TG F32 ssm_a+b under Audit0ULP!
      .then(dispatchSsmF32AbKpar(false, 16, true, 48))  // 0-ULP 96-TG F32 ssm_a+b at B=16!
      .then(dispatchFwhtSimdShuffle(true, 16))          // 0-ULP register-resident SIMD-shuffle FWHT
      .then(dispatchFwhtSimdShuffle(true, 256))         // 0-ULP bitmask FWHT
      .expect(invAll and extraWeightRamBytes == 0 and ssmAbTgCount == 96)
}
