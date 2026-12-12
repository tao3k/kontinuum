// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Specification for Hardware-Pairwise NEON RMSNorm,
// 16-Wide Estrin Attention Softmax, and Multi-Core Parallel QSA Indexer
// (`docs/adrs/adr-0085-neon-pairwise-rmsnorm-softmax-and-parallel-qsa.org`):
//   - REQ-SHRS-1: Hardware-Pairwise NEON `vpaddq_f32` 0-ULP RMSNorm
//   - REQ-SHRS-2: 16-Wide NEON Max-Shifted Estrin Attention Softmax
//   - REQ-SHRS-3: Disjoint Multi-Core Parallel QSA Block Scoring
//
// Strictly < 800L; 12 executable witnesses (4 admitted + 8 rejected).
// Validated via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumSingleHostNeonRmsnormSoftmaxParQsaProtocols::Audit()' \
//     project.sysml dev/sysml

package KontinuumSingleHostNeonRmsnormSoftmaxParQsaProtocols {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-SHRS-1'> hardwarePairwiseNeonRmsnorm : 'KontinuumInvariant' {
        doc /* ARM64 NEON `vpaddq_f32` RMSNorm (`cpu_kernels.c`) MUST preserve exact
             * binary midpoint parenthesization (`0-ULP memcmp == 0` vs scalar tree)
             * and enforce strictly positive `eps > 0`. */
    }

    requirement <'REQ-SHRS-2'> neonMaxShiftedAttentionSoftmax : 'KontinuumInvariant' {
        doc /* 16-wide NEON attention softmax (`kont_activation_neon.h`, `cpu_kernels.c`)
             * MUST reject empty length `len == 0` and max-shift every logit to
             * `x - maxVal <= 0` before calling `kont_neon_expf_neg_f32x4`. */
    }

    requirement <'REQ-SHRS-3'> parallelQsaCompressedKeyScoring : 'KontinuumInvariant' {
        doc /* Multi-core parallel QSA scoring (`prim_hc_ple_qsa.c`) MUST partition
             * `[sinkEnd, localStart)` into disjoint contiguous slices, write strictly
             * to `g - sinkEnd < nMid`, and execute inline whenever `nMid < 2`. */
    }

    part def NeonRmsSoftmaxParQsaContract {
        attribute pairwiseBalanced : Boolean;
        attribute epsMilli : Integer;
        attribute rmsAdmitted : Boolean;
        attribute softmaxLen : Integer;
        attribute shiftedLogit : Integer;
        attribute softmaxAdmitted : Boolean;
        attribute sliceLo : Integer;
        attribute sliceHi : Integer;
        attribute nextLo : Integer;
        attribute nMid : Integer;
        attribute sinkEnd : Integer;
        attribute blkG : Integer;
        attribute scoreSlot : Integer;
        attribute parallelUsed : Boolean;
        attribute qsaParAdmitted : Boolean;
    }

    calc def NeonRmsSoftmaxParQsaAdmitted {
        in c : NeonRmsSoftmaxParQsaContract;
        return ok : Boolean =
            ((not c.rmsAdmitted) or (c.pairwiseBalanced and c.epsMilli > 0)) and
            ((not c.softmaxAdmitted) or (c.softmaxLen > 0 and c.shiftedLogit <= 0)) and
            ((not c.qsaParAdmitted) or (c.sliceLo >= 0 and c.sliceLo <= c.sliceHi and c.sliceHi <= c.nMid and c.sliceHi == c.nextLo and c.blkG >= c.sinkEnd and c.scoreSlot == c.blkG - c.sinkEnd and c.scoreSlot < c.nMid and ((not c.parallelUsed) or c.nMid >= 2)));
    }

    // 4 Admitted Witnesses
    part wAdmitGemma4RmsSoftmax : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = true;
        attribute :>> softmaxLen = 4096; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1024; attribute :>> nextLo = 1024;
        attribute :>> nMid = 8192; attribute :>> sinkEnd = 4; attribute :>> blkG = 4;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    part wAdmitQwen4Qsa128K : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 10; attribute :>> rmsAdmitted = true;
        attribute :>> softmaxLen = 32768; attribute :>> shiftedLogit = -512; attribute :>> softmaxAdmitted = true;
        attribute :>> sliceLo = 4096; attribute :>> sliceHi = 8192; attribute :>> nextLo = 8192;
        attribute :>> nMid = 32768; attribute :>> sinkEnd = 8; attribute :>> blkG = 1008;
        attribute :>> scoreSlot = 1000; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    part wAdmitShortCtxInline : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = true;
        attribute :>> softmaxLen = 1; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> nMid = 1; attribute :>> sinkEnd = 2; attribute :>> blkG = 2;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = false; attribute :>> qsaParAdmitted = true;
    }

    part wAdmitLastWorkerBoundary : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 5; attribute :>> rmsAdmitted = true;
        attribute :>> softmaxLen = 512; attribute :>> shiftedLogit = -3; attribute :>> softmaxAdmitted = true;
        attribute :>> sliceLo = 6144; attribute :>> sliceHi = 8192; attribute :>> nextLo = 8192;
        attribute :>> nMid = 8192; attribute :>> sinkEnd = 4; attribute :>> blkG = 8195;
        attribute :>> scoreSlot = 8191; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    // 8 Rejected Red-Team Witnesses (mirroring CBMC negative mutants)
    part wRejectRmsWrongAssoc : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = false; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = true;
        attribute :>> softmaxLen = 4; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> nMid = 2; attribute :>> sinkEnd = 0; attribute :>> blkG = 0;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = false; attribute :>> qsaParAdmitted = false;
    }

    part wRejectRmsZeroEps : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 0; attribute :>> rmsAdmitted = true;
        attribute :>> softmaxLen = 4; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> nMid = 2; attribute :>> sinkEnd = 0; attribute :>> blkG = 0;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = false; attribute :>> qsaParAdmitted = false;
    }

    part wRejectSoftmaxPositiveShift : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = false;
        attribute :>> softmaxLen = 16; attribute :>> shiftedLogit = 5; attribute :>> softmaxAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> nMid = 2; attribute :>> sinkEnd = 0; attribute :>> blkG = 0;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = false; attribute :>> qsaParAdmitted = false;
    }

    part wRejectSoftmaxZeroLen : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = false;
        attribute :>> softmaxLen = 0; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = true;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> nMid = 2; attribute :>> sinkEnd = 0; attribute :>> blkG = 0;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = false; attribute :>> qsaParAdmitted = false;
    }

    part wRejectQsaSliceOverlap : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = false;
        attribute :>> softmaxLen = 4; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1025; attribute :>> nextLo = 1024;
        attribute :>> nMid = 8192; attribute :>> sinkEnd = 4; attribute :>> blkG = 4;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    part wRejectQsaSliceGap : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = false;
        attribute :>> softmaxLen = 4; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1023; attribute :>> nextLo = 1024;
        attribute :>> nMid = 8192; attribute :>> sinkEnd = 4; attribute :>> blkG = 4;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    part wRejectQsaParSingleBlock : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = false;
        attribute :>> softmaxLen = 4; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 1; attribute :>> nextLo = 1;
        attribute :>> nMid = 1; attribute :>> sinkEnd = 4; attribute :>> blkG = 4;
        attribute :>> scoreSlot = 0; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    part wRejectQsaScoreIdxRawG : NeonRmsSoftmaxParQsaContract {
        attribute :>> pairwiseBalanced = true; attribute :>> epsMilli = 1; attribute :>> rmsAdmitted = false;
        attribute :>> softmaxLen = 4; attribute :>> shiftedLogit = 0; attribute :>> softmaxAdmitted = false;
        attribute :>> sliceLo = 0; attribute :>> sliceHi = 4; attribute :>> nextLo = 4;
        attribute :>> nMid = 8; attribute :>> sinkEnd = 4; attribute :>> blkG = 11;
        attribute :>> scoreSlot = 11; attribute :>> parallelUsed = true; attribute :>> qsaParAdmitted = true;
    }

    calc def Audit {
        return ok : Boolean =
            NeonRmsSoftmaxParQsaAdmitted(wAdmitGemma4RmsSoftmax) and
            NeonRmsSoftmaxParQsaAdmitted(wAdmitQwen4Qsa128K) and
            NeonRmsSoftmaxParQsaAdmitted(wAdmitShortCtxInline) and
            NeonRmsSoftmaxParQsaAdmitted(wAdmitLastWorkerBoundary) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectRmsWrongAssoc)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectRmsZeroEps)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectSoftmaxPositiveShift)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectSoftmaxZeroLen)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectQsaSliceOverlap)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectQsaSliceGap)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectQsaParSingleBlock)) and
            (not NeonRmsSoftmaxParQsaAdmitted(wRejectQsaScoreIdxRawG));
    }
}
