// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Specification for Single-Host NEON Activations,
// 4-Head Register-Tiled QSA Scoring, and Parallel Pass-3 Wave Verification
// (`docs/adrs/adr-0084-neon-activations-qsa-tile-and-parallel-pass3-wave.org`):
//   - REQ-SHAP-1: 16-Wide NEON Exact Estrin Activations (Softcap, GeGLU, SwiGLU)
//   - REQ-SHAP-2: 4-Head x 16-Wide Register-Tiled QSA Compressed-Key Indexer
//   - REQ-SHAP-3: Disjoint Parallel Pass-3 Multi-Request Wave Verification
//
// Strictly < 800L; 12 executable witnesses (4 admitted + 8 rejected).
// Validated via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumSingleHostNeonActivationsQsaParWaveProtocols::Audit()' \
//     project.sysml dev/sysml

package KontinuumSingleHostNeonActivationsQsaParWaveProtocols {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-SHAP-1'> neonExactActivationsAndSoftcap : 'KontinuumInvariant' {
        doc /* 16-wide NEON Gemma-4 softcap, GeGLU, and SwiGLU (`kont_activation_neon.h`,
             * `prim_attn_geglu.c`) MUST enforce exact binary32 tanh saturation (`>= 9010` milli),
             * fail-closed bypass on `cap <= 0`, positive symmetric SiLU denominator, and
             * identical lane-0 tail evaluation for 0-ULP `B=1 == B=4` invariance. */
    }

    requirement <'REQ-SHAP-2'> registerTiledQsaIndexer : 'KontinuumInvariant' {
        doc /* 4-head x 16-wide NEON QSA compressed-key scoring (`kont_qwen4_qsa_neon.h`,
             * `prim_hc_ple_qsa.c`) MUST cover all `nHeads` including `nHeads % 4` remainder
             * heads and clamp negative dot products to zero (`ReLU`). */
    }

    requirement <'REQ-SHAP-3'> parallelPass3WaveSampling : 'KontinuumInvariant' {
        doc /* Parallel Pass-3 wave verification (`spec_frontier_wave.c`) MUST partition
             * `[0, numReqs)` into strictly disjoint contiguous worker slices and stay
             * inline whenever `nHostSamp < 2`. */
    }

    part def NeonActQsaParWaveContract {
        attribute tanhSatMilli : Integer;
        attribute capMilli : Integer;
        attribute softcapApplied : Boolean;
        attribute siluDenomMilli : Integer;
        attribute actAdmitted : Boolean;
        attribute nHeads : Integer;
        attribute headsCovered : Integer;
        attribute dotScore : Integer;
        attribute reluOut : Integer;
        attribute qsaAdmitted : Boolean;
        attribute sliceLo : Integer;
        attribute sliceHi : Integer;
        attribute nextLo : Integer;
        attribute numReqs : Integer;
        attribute nHostSamp : Integer;
        attribute parallelUsed : Boolean;
        attribute pass3Admitted : Boolean;
    }

    calc def NeonActQsaParWaveAdmitted {
        in c : NeonActQsaParWaveContract;
        return ok : Boolean =
            ((not c.actAdmitted) or (c.tanhSatMilli >= 9010 and ((not c.softcapApplied) or c.capMilli > 0) and c.siluDenomMilli >= 1000)) and
            ((not c.qsaAdmitted) or (c.headsCovered == c.nHeads and c.reluOut >= 0 and ((c.dotScore > 0 and c.reluOut == c.dotScore) or (c.dotScore <= 0 and c.reluOut == 0)))) and
            ((not c.pass3Admitted) or (c.sliceLo >= 0 and c.sliceLo <= c.sliceHi and c.sliceHi <= c.numReqs and c.sliceHi == c.nextLo and ((not c.parallelUsed) or c.nHostSamp >= 2)));
    }

    // 4 Admitted Witnesses
    part wAdmitGemma4Softcap : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1368; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 32; attribute :>> headsCovered = 32;
        attribute :>> dotScore = 42; attribute :>> reluOut = 42; attribute :>> qsaAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 4; attribute :>> nextLo = 4;
        attribute :>> numReqs = 16; attribute :>> nHostSamp = 16; attribute :>> parallelUsed = true; attribute :>> pass3Admitted = true;
    }

    part wAdmitSoftcapDisabled : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 0;
        attribute :>> softcapApplied = false; attribute :>> siluDenomMilli = 1000; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 7; attribute :>> headsCovered = 7;
        attribute :>> dotScore = -15; attribute :>> reluOut = 0; attribute :>> qsaAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 1; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = true;
    }

    part wAdmitQsaRemainderHeads : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9500; attribute :>> capMilli = 50000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 2000; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 13; attribute :>> headsCovered = 13;
        attribute :>> dotScore = 0; attribute :>> reluOut = 0; attribute :>> qsaAdmitted = true;
        attribute :>> sliceLo = 4; attribute :>> sliceHi = 8; attribute :>> nextLo = 8;
        attribute :>> numReqs = 8; attribute :>> nHostSamp = 2; attribute :>> parallelUsed = true; attribute :>> pass3Admitted = true;
    }

    part wAdmitInlineGreedyWave : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 16; attribute :>> headsCovered = 16;
        attribute :>> dotScore = 9; attribute :>> reluOut = 9; attribute :>> qsaAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 8; attribute :>> nextLo = 8;
        attribute :>> numReqs = 8; attribute :>> nHostSamp = 0; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = true;
    }

    // 8 Rejected Red-Team Witnesses (mirroring CBMC negative mutants)
    part wRejectTanhSatTooLow : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 4000; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 4; attribute :>> headsCovered = 4;
        attribute :>> dotScore = 1; attribute :>> reluOut = 1; attribute :>> qsaAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 0; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = false;
    }

    part wRejectSoftcapZeroCap : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 0;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 4; attribute :>> headsCovered = 4;
        attribute :>> dotScore = 1; attribute :>> reluOut = 1; attribute :>> qsaAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 0; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = false;
    }

    part wRejectSiluDenomZero : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 0; attribute :>> actAdmitted = true;
        attribute :>> nHeads = 4; attribute :>> headsCovered = 4;
        attribute :>> dotScore = 1; attribute :>> reluOut = 1; attribute :>> qsaAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 0; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = false;
    }

    part wRejectQsaDropRemHeads : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = false;
        attribute :>> nHeads = 13; attribute :>> headsCovered = 12;
        attribute :>> dotScore = 5; attribute :>> reluOut = 5; attribute :>> qsaAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 0; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = false;
    }

    part wRejectQsaAllowNegRelu : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = false;
        attribute :>> nHeads = 8; attribute :>> headsCovered = 8;
        attribute :>> dotScore = -7; attribute :>> reluOut = -7; attribute :>> qsaAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 0; attribute :>> parallelUsed = false; attribute :>> pass3Admitted = false;
    }

    part wRejectPass3SliceOverlap : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = false;
        attribute :>> nHeads = 8; attribute :>> headsCovered = 8;
        attribute :>> dotScore = 1; attribute :>> reluOut = 1; attribute :>> qsaAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 5; attribute :>> nextLo = 4;
        attribute :>> numReqs = 8; attribute :>> nHostSamp = 8; attribute :>> parallelUsed = true; attribute :>> pass3Admitted = true;
    }

    part wRejectPass3SliceGap : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = false;
        attribute :>> nHeads = 8; attribute :>> headsCovered = 8;
        attribute :>> dotScore = 1; attribute :>> reluOut = 1; attribute :>> qsaAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 3; attribute :>> nextLo = 4;
        attribute :>> numReqs = 8; attribute :>> nHostSamp = 8; attribute :>> parallelUsed = true; attribute :>> pass3Admitted = true;
    }

    part wRejectPass3ParSingleReq : NeonActQsaParWaveContract {
        attribute :>> tanhSatMilli = 9010; attribute :>> capMilli = 30000;
        attribute :>> softcapApplied = true; attribute :>> siluDenomMilli = 1500; attribute :>> actAdmitted = false;
        attribute :>> nHeads = 8; attribute :>> headsCovered = 8;
        attribute :>> dotScore = 1; attribute :>> reluOut = 1; attribute :>> qsaAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> numReqs = 1; attribute :>> nHostSamp = 1; attribute :>> parallelUsed = true; attribute :>> pass3Admitted = true;
    }

    calc def Audit {
        return ok : Boolean =
            NeonActQsaParWaveAdmitted(wAdmitGemma4Softcap) and
            NeonActQsaParWaveAdmitted(wAdmitSoftcapDisabled) and
            NeonActQsaParWaveAdmitted(wAdmitQsaRemainderHeads) and
            NeonActQsaParWaveAdmitted(wAdmitInlineGreedyWave) and
            (not NeonActQsaParWaveAdmitted(wRejectTanhSatTooLow)) and
            (not NeonActQsaParWaveAdmitted(wRejectSoftcapZeroCap)) and
            (not NeonActQsaParWaveAdmitted(wRejectSiluDenomZero)) and
            (not NeonActQsaParWaveAdmitted(wRejectQsaDropRemHeads)) and
            (not NeonActQsaParWaveAdmitted(wRejectQsaAllowNegRelu)) and
            (not NeonActQsaParWaveAdmitted(wRejectPass3SliceOverlap)) and
            (not NeonActQsaParWaveAdmitted(wRejectPass3SliceGap)) and
            (not NeonActQsaParWaveAdmitted(wRejectPass3ParSingleReq));
    }
}
