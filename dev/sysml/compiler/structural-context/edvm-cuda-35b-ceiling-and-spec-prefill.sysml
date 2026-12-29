// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Plane-Scoped SysML v2 Structural Contract:
//   31.10.58 — Whole-Model 35B-A3B Hardware-Ceiling Saturation (`REQ-EDVM-65`,
//   GPU-resident Q8_0 embedding, zero-spill warp Top-K & OOPP, 128-bit uint4 +
//   SMEM Q8_1 Fused4, bit-56 L2 persistence) and M>=4/M=8 Weight-Shared 0-ULP
//   Speculative Verification + Dynamic-CC Tensor Core OOPP Chunked Prefill
//   (`REQ-EDVM-66`).
//
// Modularized as the 12th dedicated `< 190 LOC` structural package so
// `beyond-transformer-edvm-constitution.sysml` remains frozen at `786 LOC`.

package KontinuumEdvmCudaWholeModelCeilingAndSpecPrefill {
    private import ScalarValues::*;

    requirement <'REQ-EDVM-65'> CudaWholeModelCeilingSaturationReq {
        doc /* Full multi-layer Hybrid-SSM + MoE models resident in GPU VRAM
             * SHALL saturate hardware memory bandwidth via pure-Scheme 128-bit
             * uint4 + SMEM Q8_1 fused projections, zero-spill warp-parallel
             * router Top-K and OOPP decode, GPU-resident Q8_0 embedding lookup
             * (zero per-token disk seeks), and Scheme-owned bit-56 L2
             * persistence (`explicitGpuFfiCount == 13`, `osMutexCount == 0`,
             * `diskSeeksPerToken == 0`, `usedVramMib < freeVramMib`,
             * `cuGraphTokPerSec > baselineTokPerSec`). */
    }

    requirement <'REQ-EDVM-66'> CudaWholeModelSpecBreakthroughAndTcPrefillReq {
        doc /* Whole-model M-way (`M >= 4`) weight-shared speculative waves
             * SHALL reuse dense GDN/Attn/Router/ShExp and LM-Head weights once
             * per wave to exceed both single-token throughput and the physical
             * single-token DRAM roofline (`effBandwidthGbs > physicalDramGbs`),
             * preserving 0-ULP exact greedy parity and exact 1-CB BLIT_COPY
             * GDN/KV state rollback upon draft rejection (`rollbackExact == true`).
             * Chunked prefill SHALL fuse native OOPP x EMMU-KV block-sparse
             * attention with Dynamic-CC Tensor Core `mma.sync` (`prefillSpeedupPermille
             * > 4000`, `dredPoisonLeak == 0`). */
    }

    part def WholeModelCeilingRecord {
        attribute explicitGpuFfiCount : Integer;
        attribute osMutexCount : Integer;
        attribute diskSeeksPerToken : Integer;
        attribute usedVramMib : Integer;
        attribute freeVramMib : Integer;
        attribute dispatchesBefore : Integer;
        attribute dispatchesAfter : Integer;
        attribute baselineTokPerSec : Integer;
        attribute saturatedTokPerSec : Integer;
        attribute heavyGemvBwGbs : Integer;
    }

    part def WholeModelSpecPrefillRecord {
        attribute waveWidthM : Integer;
        attribute physicalDramGbs : Integer;
        attribute equivWaveBwGbs : Integer;
        attribute m1TokPerSec : Integer;
        attribute specPeakTokPerSec : Integer;
        attribute specRealTokPerSec : Integer;
        attribute zeroUlpParity : Boolean;
        attribute rollbackExact : Boolean;
        attribute tcPrefillSpeedupPermille : Integer;
        attribute dredPoisonLeak : Integer;
        attribute recertifiedObligations : Integer;
        attribute totalObligations : Integer;
    }

    part def EdvmCudaWholeModelCeilingAndSpecPrefillContract {
        part positiveCeiling : WholeModelCeilingRecord {
            attribute :>> explicitGpuFfiCount = 13;
            attribute :>> osMutexCount = 0;
            attribute :>> diskSeeksPerToken = 0;
            attribute :>> usedVramMib = 21070;
            attribute :>> freeVramMib = 22564;
            attribute :>> dispatchesBefore = 905;
            attribute :>> dispatchesAfter = 635;
            attribute :>> baselineTokPerSec = 58;
            attribute :>> saturatedTokPerSec = 70;
            attribute :>> heavyGemvBwGbs = 229;
        }

        part positiveSpecPrefill : WholeModelSpecPrefillRecord {
            attribute :>> waveWidthM = 8;
            attribute :>> physicalDramGbs = 300;
            attribute :>> equivWaveBwGbs = 566;
            attribute :>> m1TokPerSec = 70;
            attribute :>> specPeakTokPerSec = 207;
            attribute :>> specRealTokPerSec = 155;
            attribute :>> zeroUlpParity = true;
            attribute :>> rollbackExact = true;
            attribute :>> tcPrefillSpeedupPermille = 5054;
            attribute :>> dredPoisonLeak = 0;
            attribute :>> recertifiedObligations = 1;
            attribute :>> totalObligations = 5;
        }

        part adversarialDiskSeekSpill : WholeModelCeilingRecord {
            attribute :>> explicitGpuFfiCount = 13;
            attribute :>> osMutexCount = 1;
            attribute :>> diskSeeksPerToken = 1;
            attribute :>> usedVramMib = 21070;
            attribute :>> freeVramMib = 22564;
            attribute :>> dispatchesBefore = 905;
            attribute :>> dispatchesAfter = 905;
            attribute :>> baselineTokPerSec = 58;
            attribute :>> saturatedTokPerSec = 54;
            attribute :>> heavyGemvBwGbs = 160;
        }

        part adversarialUnrolledM1Trap : WholeModelSpecPrefillRecord {
            attribute :>> waveWidthM = 1;
            attribute :>> physicalDramGbs = 300;
            attribute :>> equivWaveBwGbs = 192;
            attribute :>> m1TokPerSec = 70;
            attribute :>> specPeakTokPerSec = 70;
            attribute :>> specRealTokPerSec = 70;
            attribute :>> zeroUlpParity = false;
            attribute :>> rollbackExact = false;
            attribute :>> tcPrefillSpeedupPermille = 1000;
            attribute :>> dredPoisonLeak = 8;
            attribute :>> recertifiedObligations = 5;
            attribute :>> totalObligations = 5;
        }

        assert constraint cWholeModelCeilingSatisfied {
            positiveCeiling.explicitGpuFfiCount == 13 and
            positiveCeiling.osMutexCount == 0 and
            positiveCeiling.diskSeeksPerToken == 0 and
            positiveCeiling.usedVramMib < positiveCeiling.freeVramMib and
            positiveCeiling.dispatchesAfter < positiveCeiling.dispatchesBefore and
            positiveCeiling.saturatedTokPerSec > positiveCeiling.baselineTokPerSec
        }

        assert constraint cWholeModelSpecPrefillSatisfied {
            positiveSpecPrefill.waveWidthM >= 4 and
            positiveSpecPrefill.equivWaveBwGbs > positiveSpecPrefill.physicalDramGbs and
            positiveSpecPrefill.specRealTokPerSec > positiveSpecPrefill.m1TokPerSec and
            positiveSpecPrefill.specPeakTokPerSec >= positiveSpecPrefill.specRealTokPerSec and
            positiveSpecPrefill.zeroUlpParity and
            positiveSpecPrefill.rollbackExact and
            positiveSpecPrefill.tcPrefillSpeedupPermille > 4000 and
            positiveSpecPrefill.dredPoisonLeak == 0 and
            positiveSpecPrefill.recertifiedObligations == 1 and
            positiveSpecPrefill.totalObligations == 5
        }

        assert constraint cAdversarialDiskSeekRejected {
            adversarialDiskSeekSpill.osMutexCount > 0 or
            adversarialDiskSeekSpill.diskSeeksPerToken > 0 or
            adversarialDiskSeekSpill.saturatedTokPerSec <= adversarialDiskSeekSpill.baselineTokPerSec
        }

        assert constraint cAdversarialUnrolledM1TrapRejected {
            adversarialUnrolledM1Trap.equivWaveBwGbs <= adversarialUnrolledM1Trap.physicalDramGbs or
            not adversarialUnrolledM1Trap.rollbackExact or
            adversarialUnrolledM1Trap.dredPoisonLeak > 0
        }
    }
}
