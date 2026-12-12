// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum IDWR Structural Context — Feature Namespace: Fused ARM64 NEON
// Wavefront-Amortized 16 MiB Zero-Copy Tiled LM-Head & Epistemic Shortlist Gate
// (`REQ-IDWR-64`).

package KontinuumIdwrNeonWavefrontLmHead {
    private import ScalarValues::*;

    requirement <'REQ-IDWR-64'> NeonWavefrontLmHeadContractRequirement {
        doc /* Fused ARM64 NEON `vdotq_s32` Wavefront-Amortized 16 MiB Zero-Copy Tiled
             * LM-Head MUST maintain 0 B MAP_ANON weight slabs, peak mapped tile <= 24 MiB,
             * and active hardware NEON (`neonUsed == 1`). Across full 248K/262K vocabularies,
             * 32-token wavefront amortization MUST achieve >= 20x per-token speedup over
             * scalar 1-token dequant while preserving exact argmax match against FP32 scalar
             * reference. Epistemic `V_short` speculative shortlist MUST complete in <= 50 ms
             * with exact argmax match under active_big <= 1 and 0 NaN/Inf. */
    }

    part def NeonWavefrontLmHeadContract {
        attribute anonSlabBytes : Integer;
        attribute peakTileMb : Integer;
        attribute neonUsed : Integer;
        attribute fullVocabArgmaxExactMatch : Integer;
        attribute wavefrontSpeedupX : Integer;
        attribute shortlistWallMs : Integer;
        attribute shortlistArgmaxExactMatch : Integer;
        attribute maxActiveBigModels : Integer;
        attribute totalNanInf : Integer;
    }

    calc def NeonWavefrontLmHeadAdmitted {
        in c : NeonWavefrontLmHeadContract;
        return ok : Boolean =
            c.anonSlabBytes == 0 and
            c.peakTileMb >= 1 and
            c.peakTileMb <= 24 and
            c.neonUsed == 1 and
            c.fullVocabArgmaxExactMatch == 1 and
            c.wavefrontSpeedupX >= 20 and
            c.shortlistWallMs >= 1 and
            c.shortlistWallMs <= 50 and
            c.shortlistArgmaxExactMatch == 1 and
            c.maxActiveBigModels <= 1 and
            c.totalNanInf == 0;
    }

    part admittedNeonLmHeadQwen35b : NeonWavefrontLmHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> peakTileMb = 17;
        attribute :>> neonUsed = 1; attribute :>> fullVocabArgmaxExactMatch = 1;
        attribute :>> wavefrontSpeedupX = 120; attribute :>> shortlistWallMs = 2;
        attribute :>> shortlistArgmaxExactMatch = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part admittedNeonLmHeadGemma26b : NeonWavefrontLmHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> peakTileMb = 17;
        attribute :>> neonUsed = 1; attribute :>> fullVocabArgmaxExactMatch = 1;
        attribute :>> wavefrontSpeedupX = 110; attribute :>> shortlistWallMs = 3;
        attribute :>> shortlistArgmaxExactMatch = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part rejectedNwlSkipZeroCopyNeon : NeonWavefrontLmHeadContract {
        attribute :>> anonSlabBytes = 512; attribute :>> peakTileMb = 512;
        attribute :>> neonUsed = 0; attribute :>> fullVocabArgmaxExactMatch = 1;
        attribute :>> wavefrontSpeedupX = 120; attribute :>> shortlistWallMs = 2;
        attribute :>> shortlistArgmaxExactMatch = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part rejectedNwlSkipWaveSpeedupExact : NeonWavefrontLmHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> peakTileMb = 17;
        attribute :>> neonUsed = 1; attribute :>> fullVocabArgmaxExactMatch = 0;
        attribute :>> wavefrontSpeedupX = 2; attribute :>> shortlistWallMs = 2;
        attribute :>> shortlistArgmaxExactMatch = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    part rejectedNwlSkipShortlistGate : NeonWavefrontLmHeadContract {
        attribute :>> anonSlabBytes = 0; attribute :>> peakTileMb = 17;
        attribute :>> neonUsed = 1; attribute :>> fullVocabArgmaxExactMatch = 1;
        attribute :>> wavefrontSpeedupX = 120; attribute :>> shortlistWallMs = 600;
        attribute :>> shortlistArgmaxExactMatch = 0; attribute :>> maxActiveBigModels = 1;
        attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            NeonWavefrontLmHeadAdmitted(c = admittedNeonLmHeadQwen35b) and
            NeonWavefrontLmHeadAdmitted(c = admittedNeonLmHeadGemma26b) and
            not NeonWavefrontLmHeadAdmitted(c = rejectedNwlSkipZeroCopyNeon) and
            not NeonWavefrontLmHeadAdmitted(c = rejectedNwlSkipWaveSpeedupExact) and
            not NeonWavefrontLmHeadAdmitted(c = rejectedNwlSkipShortlistGate);
    }
}
