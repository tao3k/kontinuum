// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum IDWR Structural Context — Feature Namespace: 5D Precision Bit-Plane
// 16 KiB Physical OS Page Split (`.kbp`) + Strict Bilinear Zero-Recompute
// Residual Upgrade (`REQ-IDWR-68`).

package KontinuumIdwrBitplanePager {
    private import ScalarValues::*;

    requirement <'REQ-IDWR-68'> Bitplane5dContractRequirement {
        doc /* 5D Precision Bit-Plane 16 KiB OS Page Split (`.kbp`) MUST split
             * GGML Q4_0 weights losslessly (`10B + 8B = 18B`, 0% storage bloat)
             * across strictly 16 KiB OS-page-aligned disjoint segments (`0 B MAP_ANON`),
             * keep Plane-1 completely unmapped (`0` bytes) during Plane-0 coarse
             * screening (`>= 40%` physical page savings, cosine >= 0.850 vs Q4_0),
             * and upgrade CEGAR dirty slots via strict algebraic bilinearity
             * `W*x = W0*x + dW1*x` with `0` Plane-0 recomputation and `<= 5 ppm`
             * BIT-EXACT parity vs monolithic Q4_0 with `0 NaN/Inf`. */
    }

    part def Bitplane5dContract {
        attribute anonSlabBytes : Integer;
        attribute osPageAligned16k : Integer;
        attribute losslessSizeExact : Integer;
        attribute plane1MappedInCoarse : Integer;
        attribute plane0PageSavingPct : Integer;
        attribute plane0RecomputeOps : Integer;
        attribute plane0CosineMilli : Integer;
        attribute upgradedParityPpm : Integer;
        attribute cegarDirtySlots : Integer;
        attribute fullWaveTokens : Integer;
        attribute totalNanInf : Integer;
    }

    calc def Bitplane5dAdmitted {
        in c : Bitplane5dContract;
        return ok : Boolean =
            c.anonSlabBytes == 0 and
            c.osPageAligned16k == 1 and
            c.losslessSizeExact == 1 and
            c.plane1MappedInCoarse == 0 and
            c.plane0PageSavingPct >= 40 and
            c.plane0RecomputeOps == 0 and
            c.fullWaveTokens >= 1 and
            c.cegarDirtySlots >= 1 and
            c.cegarDirtySlots < c.fullWaveTokens and
            c.plane0CosineMilli >= 850 and
            c.upgradedParityPpm <= 5 and
            c.totalNanInf == 0;
    }

    part admittedGemma26bBitplane : Bitplane5dContract {
        attribute :>> anonSlabBytes = 0; attribute :>> osPageAligned16k = 1;
        attribute :>> losslessSizeExact = 1; attribute :>> plane1MappedInCoarse = 0;
        attribute :>> plane0PageSavingPct = 44; attribute :>> plane0RecomputeOps = 0;
        attribute :>> plane0CosineMilli = 950; attribute :>> upgradedParityPpm = 0;
        attribute :>> cegarDirtySlots = 4; attribute :>> fullWaveTokens = 32;
        attribute :>> totalNanInf = 0;
    }

    part rejectedBpSkipPageSplit : Bitplane5dContract {
        attribute :>> anonSlabBytes = 128; attribute :>> osPageAligned16k = 0;
        attribute :>> losslessSizeExact = 0; attribute :>> plane1MappedInCoarse = 121;
        attribute :>> plane0PageSavingPct = 0; attribute :>> plane0RecomputeOps = 0;
        attribute :>> plane0CosineMilli = 950; attribute :>> upgradedParityPpm = 0;
        attribute :>> cegarDirtySlots = 4; attribute :>> fullWaveTokens = 32;
        attribute :>> totalNanInf = 0;
    }

    part rejectedBpSkipZeroRecompute : Bitplane5dContract {
        attribute :>> anonSlabBytes = 0; attribute :>> osPageAligned16k = 1;
        attribute :>> losslessSizeExact = 1; attribute :>> plane1MappedInCoarse = 0;
        attribute :>> plane0PageSavingPct = 44; attribute :>> plane0RecomputeOps = 1024;
        attribute :>> plane0CosineMilli = 950; attribute :>> upgradedParityPpm = 0;
        attribute :>> cegarDirtySlots = 32; attribute :>> fullWaveTokens = 32;
        attribute :>> totalNanInf = 0;
    }

    part rejectedBpSkipBilinearParity : Bitplane5dContract {
        attribute :>> anonSlabBytes = 0; attribute :>> osPageAligned16k = 1;
        attribute :>> losslessSizeExact = 1; attribute :>> plane1MappedInCoarse = 0;
        attribute :>> plane0PageSavingPct = 44; attribute :>> plane0RecomputeOps = 0;
        attribute :>> plane0CosineMilli = 400; attribute :>> upgradedParityPpm = 500;
        attribute :>> cegarDirtySlots = 4; attribute :>> fullWaveTokens = 32;
        attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            Bitplane5dAdmitted(admittedGemma26bBitplane) and
            (not Bitplane5dAdmitted(rejectedBpSkipPageSplit)) and
            (not Bitplane5dAdmitted(rejectedBpSkipZeroRecompute)) and
            (not Bitplane5dAdmitted(rejectedBpSkipBilinearParity));
    }
}
