// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict executable SysML v2 protocol specification for ADR-0093:
//   Stateless Fused RMSNorm->Q8_0 & Zero-Logit-DRAM Streaming / Sparse-Candidate
//   ARM64 I8MM Vocab-Head + Gerbil-Scheme Dynamic Vocab-Wave Compiler.

package KontinuumVocabHeadStreamingProtocols {
    private import ScalarValues::*;

    requirement <'REQ-VOCABWAVE-1'> FusedRmsNormQ8Contract {
        doc /* Fused RMSNorm->Q8_0 eliminates intermediate [B, K] FP32 DRAM traffic
               with disjoint batch-slice writes and C-layer policy_bits == 0. */
    }

    requirement <'REQ-VOCABWAVE-2'> StreamingTopkZeroLogitDramContract {
        doc /* Streaming vocab-head Top-K eliminates full [B, V] logits DRAM write-back
               and defers strictly monotone softcap to the K_top <= 64 epilogue. */
    }

    requirement <'REQ-VOCABWAVE-3'> SparseCandidateVocabWaveContract {
        doc /* Sparse candidate-row I8MM executes strictly in-bounds unique sorted rows
               with canonical tie-breaking shard merge preserving 1W == 8W exactness. */
    }

    calc def VerifyFusedRmsNormQ8 {
        in bRows : Integer;
        in hiddenDim : Integer;
        in policyBits : Integer;
        return ok : Boolean =
            bRows >= 1 and hiddenDim >= 32 and (hiddenDim % 32 == 0) and policyBits == 0;
    }

    calc def VerifyStreamingTopkSavings {
        in bRows : Integer;
        in vocabSize : Integer;
        in kTop : Integer;
        in softcapEpilogueOnly : Boolean;
        in fullLogitsDramBytes : Integer;
        in shardTopkBytes : Integer;
        return ok : Boolean =
            bRows >= 1 and vocabSize >= 64 and kTop >= 1 and kTop <= 64 and
            softcapEpilogueOnly and
            fullLogitsDramBytes == bRows * vocabSize * 4 and
            shardTopkBytes == bRows * kTop * 8 and
            shardTopkBytes < fullLogitsDramBytes;
    }

    calc def VerifySparseCandidateWave {
        in vocabSize : Integer;
        in candCount : Integer;
        in maxCandId : Integer;
        in shardCount : Integer;
        in canonicalTieBreak : Boolean;
        return ok : Boolean =
            vocabSize >= 64 and candCount >= 1 and candCount <= vocabSize and
            maxCandId >= 0 and maxCandId < vocabSize and
            shardCount >= 1 and canonicalTieBreak;
    }

    calc def Audit {
        // Positive witnesses (Qwen4-35B-A3B V=151665, H=2048 & Gemma-4-26B/31B V=262144, H=3840/5376)
        attribute p1 : Boolean = VerifyFusedRmsNormQ8(16, 2048, 0);
        attribute p2 : Boolean = VerifyFusedRmsNormQ8(16, 3840, 0);
        attribute p3 : Boolean = VerifyFusedRmsNormQ8(64, 5376, 0);
        attribute p4 : Boolean = VerifyStreamingTopkSavings(16, 151665, 16, true, 9706560, 2048);
        attribute p5 : Boolean = VerifyStreamingTopkSavings(64, 262144, 16, true, 67108864, 8192);
        attribute p6 : Boolean = VerifySparseCandidateWave(151665, 256, 151664, 8, true);
        attribute p7 : Boolean = VerifySparseCandidateWave(262144, 1024, 262143, 8, true);

        // Negative witnesses (must reject violations)
        attribute n1 : Boolean = not VerifyFusedRmsNormQ8(16, 2048, 1);
        attribute n2 : Boolean = not VerifyFusedRmsNormQ8(16, 2040, 0);
        attribute n3 : Boolean = not VerifyStreamingTopkSavings(16, 151665, 128, true, 9706560, 16384);
        attribute n4 : Boolean = not VerifyStreamingTopkSavings(16, 151665, 16, false, 9706560, 2048);
        attribute n5 : Boolean = not VerifySparseCandidateWave(262144, 1024, 262144, 8, true);

        return ok : Boolean =
            p1 and p2 and p3 and p4 and p5 and p6 and p7 and
            n1 and n2 and n3 and n4 and n5;
    }
}
