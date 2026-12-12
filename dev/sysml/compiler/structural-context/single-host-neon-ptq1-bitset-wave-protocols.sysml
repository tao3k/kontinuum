// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Specification for Single-Host NEON PTQ1_0 Ternary Unpack,
// Exact Bitset Argmax, and Zero-Alloc Speculative Wave Protocols
// (`docs/adrs/adr-0083-neon-ptq1-exact-bitset-argmax-and-zero-alloc-wave.org`):
//   - REQ-SHNP-1: Register-Only Branchless NEON PTQ1_0 Ternary Unpack (0-ULP)
//   - REQ-SHNP-2: 16-Wide NEON Finite-Guarded Lowest-Index Argmax & Fused Bitset Ops
//   - REQ-SHNP-3: Zero-Alloc Speculative Wave Bitset Slab & O(1) Step-History Prepend
//
// Strictly < 800L; 12 executable witnesses (4 admitted + 8 rejected).
// Validated via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumSingleHostNeonPtq1BitsetWaveProtocols::Audit()' \
//     project.sysml dev/sysml

package KontinuumSingleHostNeonPtq1BitsetWaveProtocols {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-SHNP-1'> registerOnlyNeonPtq1TernaryUnpack : 'KontinuumInvariant' {
        doc /* Register-only NEON PTQ1_0 ternary dequantization (`cpu_simd_ptq1.h`)
             * MUST enforce exact threshold boundaries `(lowThresh == 86, highThresh == 171)`
             * and exact 128-weight 8x16 group coverage (`memcmp == 0` vs reference). */
    }

    requirement <'REQ-SHNP-2'> neonFiniteLowestIndexBitsetArgmax : 'KontinuumInvariant' {
        doc /* 16-wide NEON bitset argmax and fused intersection (`arena_bitset.c`,
             * `kont_bitset_neon.h`) MUST reject non-finite candidates, strictly preserve
             * lowest-index tie-breaking, and scan every word in fused non-empty checks. */
    }

    requirement <'REQ-SHNP-3'> zeroAllocWaveSlabAndO1StepHist : 'KontinuumInvariant' {
        doc /* Speculative wave Pass-1/Pass-3 (`spec_frontier_wave.c`) MUST bound reusable
             * bitset slab allocations strictly by `slabUsed < slabCap`, place newest
             * step-history tokens at `maxW - stepI`, and cap effective history at `histCap`. */
    }

    part def NeonPtq1BitsetWaveContract {
        attribute lowThresh : Integer;
        attribute highThresh : Integer;
        attribute groupCount : Integer;
        attribute groupWidth : Integer;
        attribute ptq1Admitted : Boolean;
        attribute candFinite : Boolean;
        attribute tieEqual : Boolean;
        attribute candIdx : Integer;
        attribute curIdx : Integer;
        attribute replacedCur : Boolean;
        attribute wordsScanned : Integer;
        attribute totalWords : Integer;
        attribute bitsetChecked : Boolean;
        attribute slabUsed : Integer;
        attribute slabCap : Integer;
        attribute slabAdmitted : Boolean;
        attribute maxW : Integer;
        attribute stepI : Integer;
        attribute startOff : Integer;
        attribute effHistLen : Integer;
        attribute histCap : Integer;
        attribute histAdmitted : Boolean;
    }

    calc def NeonPtq1BitsetWaveAdmitted {
        in c : NeonPtq1BitsetWaveContract;
        return ok : Boolean =
            ((not c.ptq1Admitted) or (c.lowThresh == 86 and c.highThresh == 171 and c.groupCount * c.groupWidth == 128)) and
            ((not c.replacedCur) or (c.candFinite and ((not c.tieEqual) or (c.candIdx < c.curIdx)))) and
            ((not c.bitsetChecked) or (c.wordsScanned == c.totalWords and c.totalWords >= 1)) and
            ((not c.slabAdmitted) or (c.slabUsed >= 0 and c.slabUsed < c.slabCap)) and
            ((not c.histAdmitted) or (c.stepI >= 0 and c.stepI <= c.maxW and c.startOff == c.maxW - c.stepI and c.effHistLen >= 0 and c.effHistLen <= c.histCap));
    }

    // 4 Admitted Witnesses
    part wAdmitPtq1Exact : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = true;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 4; attribute :>> curIdx = 12; attribute :>> replacedCur = true;
        attribute :>> wordsScanned = 4096; attribute :>> totalWords = 4096; attribute :>> bitsetChecked = true;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 64; attribute :>> slabAdmitted = true;
        attribute :>> maxW = 63; attribute :>> stepI = 0; attribute :>> startOff = 63;
        attribute :>> effHistLen = 512; attribute :>> histCap = 512; attribute :>> histAdmitted = true;
    }

    part wAdmitArgmaxTieLower : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = true;
        attribute :>> candFinite = true; attribute :>> tieEqual = true;
        attribute :>> candIdx = 7; attribute :>> curIdx = 19; attribute :>> replacedCur = true;
        attribute :>> wordsScanned = 2374; attribute :>> totalWords = 2374; attribute :>> bitsetChecked = true;
        attribute :>> slabUsed = 31; attribute :>> slabCap = 64; attribute :>> slabAdmitted = true;
        attribute :>> maxW = 16; attribute :>> stepI = 8; attribute :>> startOff = 8;
        attribute :>> effHistLen = 128; attribute :>> histCap = 512; attribute :>> histAdmitted = true;
    }

    part wAdmitStepHistMaxW : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = true;
        attribute :>> candFinite = false; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4096; attribute :>> totalWords = 4096; attribute :>> bitsetChecked = true;
        attribute :>> slabUsed = 63; attribute :>> slabCap = 64; attribute :>> slabAdmitted = true;
        attribute :>> maxW = 63; attribute :>> stepI = 63; attribute :>> startOff = 0;
        attribute :>> effHistLen = 512; attribute :>> histCap = 512; attribute :>> histAdmitted = true;
    }

    part wAdmitNoReplaceTieHigher : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = true;
        attribute :>> candFinite = true; attribute :>> tieEqual = true;
        attribute :>> candIdx = 99; attribute :>> curIdx = 10; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 1; attribute :>> totalWords = 1; attribute :>> bitsetChecked = true;
        attribute :>> slabUsed = 1; attribute :>> slabCap = 2; attribute :>> slabAdmitted = true;
        attribute :>> maxW = 8; attribute :>> stepI = 3; attribute :>> startOff = 5;
        attribute :>> effHistLen = 12; attribute :>> histCap = 512; attribute :>> histAdmitted = true;
    }

    // 8 Rejected Red-Team Witnesses (mirroring CBMC negative mutants)
    part wRejectLowThreshOff : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 85; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = true;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 0; attribute :>> startOff = 8;
        attribute :>> effHistLen = 0; attribute :>> histCap = 512; attribute :>> histAdmitted = false;
    }

    part wRejectHighThreshOff : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 170;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = true;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 0; attribute :>> startOff = 8;
        attribute :>> effHistLen = 0; attribute :>> histCap = 512; attribute :>> histAdmitted = false;
    }

    part wRejectArgmaxTieHigherWins : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = false;
        attribute :>> candFinite = true; attribute :>> tieEqual = true;
        attribute :>> candIdx = 12; attribute :>> curIdx = 5; attribute :>> replacedCur = true;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 0; attribute :>> startOff = 8;
        attribute :>> effHistLen = 0; attribute :>> histCap = 512; attribute :>> histAdmitted = false;
    }

    part wRejectArgmaxNonFinite : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = false;
        attribute :>> candFinite = false; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 5; attribute :>> replacedCur = true;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 0; attribute :>> startOff = 8;
        attribute :>> effHistLen = 0; attribute :>> histCap = 512; attribute :>> histAdmitted = false;
    }

    part wRejectBitsetMissingTailWord : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = false;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4095; attribute :>> totalWords = 4096; attribute :>> bitsetChecked = true;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 0; attribute :>> startOff = 8;
        attribute :>> effHistLen = 0; attribute :>> histCap = 512; attribute :>> histAdmitted = false;
    }

    part wRejectWaveSlabOverflow : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = false;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 64; attribute :>> slabCap = 64; attribute :>> slabAdmitted = true;
        attribute :>> maxW = 8; attribute :>> stepI = 0; attribute :>> startOff = 8;
        attribute :>> effHistLen = 0; attribute :>> histCap = 512; attribute :>> histAdmitted = false;
    }

    part wRejectStepHistWrongOrder : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = false;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 3; attribute :>> startOff = 11;
        attribute :>> effHistLen = 10; attribute :>> histCap = 512; attribute :>> histAdmitted = true;
    }

    part wRejectStepHistLenOverflow : NeonPtq1BitsetWaveContract {
        attribute :>> lowThresh = 86; attribute :>> highThresh = 171;
        attribute :>> groupCount = 8; attribute :>> groupWidth = 16; attribute :>> ptq1Admitted = false;
        attribute :>> candFinite = true; attribute :>> tieEqual = false;
        attribute :>> candIdx = 1; attribute :>> curIdx = 2; attribute :>> replacedCur = false;
        attribute :>> wordsScanned = 4; attribute :>> totalWords = 4; attribute :>> bitsetChecked = false;
        attribute :>> slabUsed = 0; attribute :>> slabCap = 4; attribute :>> slabAdmitted = false;
        attribute :>> maxW = 8; attribute :>> stepI = 4; attribute :>> startOff = 4;
        attribute :>> effHistLen = 516; attribute :>> histCap = 512; attribute :>> histAdmitted = true;
    }

    calc def Audit {
        return ok : Boolean =
            NeonPtq1BitsetWaveAdmitted(wAdmitPtq1Exact) and
            NeonPtq1BitsetWaveAdmitted(wAdmitArgmaxTieLower) and
            NeonPtq1BitsetWaveAdmitted(wAdmitStepHistMaxW) and
            NeonPtq1BitsetWaveAdmitted(wAdmitNoReplaceTieHigher) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectLowThreshOff)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectHighThreshOff)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectArgmaxTieHigherWins)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectArgmaxNonFinite)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectBitsetMissingTailWord)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectWaveSlabOverflow)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectStepHistWrongOrder)) and
            (not NeonPtq1BitsetWaveAdmitted(wRejectStepHistLenOverflow));
    }
}
