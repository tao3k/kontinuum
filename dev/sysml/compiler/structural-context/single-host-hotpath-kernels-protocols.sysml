// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Specification for Single-Host Hot-Path Kernels
// (`docs/adr-0077-waitfree-seqlock-lineage-and-neon-spsc-batch-sampling.org`):
//   - REQ-SHHK-1: M12 Wait-Free Boehm C11 Seqlock Lineage Pool & Tenant Isolation
//   - REQ-SHHK-2: M12 Lazy-Epoch LRU Zero-Write Read Path & 128B Sharded Hits
//   - REQ-SHHK-3: M13 Exact 0-ULP 16-Wide SIMD Finite Block-Skip Argmax & Filter
//   - REQ-SHHK-4: M13 Wait-Free M7 SPSC Batch Logits Disjoint-Row Execution
//
// Strictly < 800L; 16 executable witnesses (6 admitted + 10 rejected).
// Validated via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumSingleHostHotpathKernelsProtocols::Audit()' \
//     project.sysml dev/sysml

package KontinuumSingleHostHotpathKernelsProtocols {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-SHHK-1'> waitFreeSeqlockLineageAndIsolation : 'KontinuumInvariant' {
        doc /* Live speculative lineage pool (`M12`, `csrc/core/lineage_pool.c`)
             * MUST read under a Boehm C11 optimistic seqlock (`s0` even and
             * `s0 == s1`), reject `lineageKey == 0`, and deny cross-tenant reads. */
    }

    requirement <'REQ-SHHK-2'> lazyEpochLruAndShardedLineageHits : 'KontinuumInvariant' {
        doc /* Steady-state lineage readers (`slotLru == poolClock`) MUST incur
             * zero shared LRU writes and record hit counters strictly in
             * `128 B` cacheline-padded thread-local stripes (`>= 16` stripes). */
    }

    requirement <'REQ-SHHK-3'> simdExact0UlpBlockSkipSampler : 'KontinuumInvariant' {
        doc /* 16-wide SIMD logits scanning (`M13`, `csrc/core/sampler.c`) MUST
             * skip a block ONLY when all 16 lanes are IEEE-754 finite and
             * `blockMax <= curBest` (Pass 1) or `blockMax < safeF32Thresh`
             * (Pass 3), preserving exact smallest-token-ID tie-breaking. */
    }

    requirement <'REQ-SHHK-4'> spscParallelBatchLogitsDisjointRows : 'KontinuumInvariant' {
        doc /* Wait-free `M7` SPSC parallel batch sampling (`M13`) MUST map
             * distinct requests onto disjoint `[r * V .. (r + 1) * V)` rows
             * with `activeW in [1 .. maxWorkers]` and zero Gambit GC heap bytes. */
    }

    part def SeqlockLineageContract {
        attribute s0Even : Boolean;
        attribute s0EqualsS1 : Boolean;
        attribute queryKey : Integer;
        attribute slotKey : Integer;
        attribute slotLru : Integer;
        attribute poolClock : Integer;
        attribute readerTouchedLru : Boolean;
        attribute stripeBytes : Integer;
        attribute nStripes : Integer;
    }

    calc def SeqlockLineageAdmitted {
        in s : SeqlockLineageContract;
        return ok : Boolean =
            s.s0Even and
            s.s0EqualsS1 and
            (s.queryKey > 0) and
            (s.slotKey == s.queryKey) and
            ((s.slotLru >= s.poolClock) implies (not s.readerTouchedLru)) and
            (s.stripeBytes >= 128) and
            (s.nStripes >= 16);
    }

    part def SimdSamplerSpscContract {
        attribute allFinite : Boolean;
        attribute hasBest : Boolean;
        attribute blockMaxGtBest : Boolean;
        attribute skippedArgmaxBlock : Boolean;
        attribute blockMaxLtThresh : Boolean;
        attribute skippedThreshBlock : Boolean;
        attribute tieReplacedWinner : Boolean;
        attribute vocabSize : Integer;
        attribute activeW : Integer;
        attribute maxWorkers : Integer;
    }

    calc def SimdSamplerSpscAdmitted {
        in s : SimdSamplerSpscContract;
        return ok : Boolean =
            (s.skippedArgmaxBlock implies (s.allFinite and s.hasBest and (not s.blockMaxGtBest))) and
            (s.skippedThreshBlock implies (s.allFinite and s.blockMaxLtThresh)) and
            (not s.tieReplacedWinner) and
            (s.vocabSize >= 1) and
            (s.activeW >= 1) and
            (s.activeW <= s.maxWorkers);
    }

    // --- Admitted Witnesses (6) ---

    part admittedM12SteadySeqlockRead : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> queryKey = 101; attribute :>> slotKey = 101;
        attribute :>> slotLru = 7; attribute :>> poolClock = 7;
        attribute :>> readerTouchedLru = false;
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part admittedM12LazyLruCatchupOnce : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> queryKey = 202; attribute :>> slotKey = 202;
        attribute :>> slotLru = 5; attribute :>> poolClock = 8;
        attribute :>> readerTouchedLru = true;
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part admittedM13SkipFiniteSubBestQwen4 : SimdSamplerSpscContract {
        attribute :>> allFinite = true; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = false; attribute :>> skippedArgmaxBlock = true;
        attribute :>> blockMaxLtThresh = true; attribute :>> skippedThreshBlock = true;
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 151665; attribute :>> activeW = 8; attribute :>> maxWorkers = 8;
    }

    part admittedM13ScanExceedingBlockGemma4 : SimdSamplerSpscContract {
        attribute :>> allFinite = true; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = true; attribute :>> skippedArgmaxBlock = false;
        attribute :>> blockMaxLtThresh = false; attribute :>> skippedThreshBlock = false;
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 262144; attribute :>> activeW = 8; attribute :>> maxWorkers = 8;
    }

    part admittedM13ScanNonFiniteBlockSafe : SimdSamplerSpscContract {
        attribute :>> allFinite = false; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = false; attribute :>> skippedArgmaxBlock = false;
        attribute :>> blockMaxLtThresh = true; attribute :>> skippedThreshBlock = false;
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 262144; attribute :>> activeW = 4; attribute :>> maxWorkers = 8;
    }

    part admittedM13SingleRowInlineSample : SimdSamplerSpscContract {
        attribute :>> allFinite = true; attribute :>> hasBest = false;
        attribute :>> blockMaxGtBest = false; attribute :>> skippedArgmaxBlock = false;
        attribute :>> blockMaxLtThresh = false; attribute :>> skippedThreshBlock = false;
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 151665; attribute :>> activeW = 1; attribute :>> maxWorkers = 8;
    }

    // --- Rejected Witnesses (10, mapped to CBMC/Lean negative mutants) ---

    part rejectedM12OddSeqlockRead : SeqlockLineageContract {
        attribute :>> s0Even = false; // MUTANT_M12_ACCEPT_ODD_SEQ
        attribute :>> s0EqualsS1 = true; attribute :>> queryKey = 101; attribute :>> slotKey = 101;
        attribute :>> slotLru = 7; attribute :>> poolClock = 7; attribute :>> readerTouchedLru = false;
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part rejectedM12TornSeqlockRead : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = false; // MUTANT_M12_ACCEPT_TORN_SEQ
        attribute :>> queryKey = 101; attribute :>> slotKey = 101;
        attribute :>> slotLru = 7; attribute :>> poolClock = 7; attribute :>> readerTouchedLru = false;
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part rejectedM12SteadyLruBounce : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> queryKey = 101; attribute :>> slotKey = 101;
        attribute :>> slotLru = 7; attribute :>> poolClock = 7;
        attribute :>> readerTouchedLru = true; // MUTANT_M12_ALWAYS_WRITE_LRU
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part rejectedM12KeyZeroIsolationLeak : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> queryKey = 0; attribute :>> slotKey = 0; // MUTANT_M12_ALLOW_KEY_ZERO
        attribute :>> slotLru = 7; attribute :>> poolClock = 7; attribute :>> readerTouchedLru = false;
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part rejectedM12CrossTenantLeak : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> queryKey = 101; attribute :>> slotKey = 202;
        attribute :>> slotLru = 7; attribute :>> poolClock = 7; attribute :>> readerTouchedLru = false;
        attribute :>> stripeBytes = 128; attribute :>> nStripes = 16;
    }

    part rejectedM12FalseShare64BStripe : SeqlockLineageContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> queryKey = 101; attribute :>> slotKey = 101;
        attribute :>> slotLru = 7; attribute :>> poolClock = 7; attribute :>> readerTouchedLru = false;
        attribute :>> stripeBytes = 64; attribute :>> nStripes = 16;
    }

    part rejectedM13SkipNonFiniteBlock : SimdSamplerSpscContract {
        attribute :>> allFinite = false; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = false; attribute :>> skippedArgmaxBlock = true; // MUTANT_M13_SKIP_NONFINITE_BLOCK
        attribute :>> blockMaxLtThresh = false; attribute :>> skippedThreshBlock = false;
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 151665; attribute :>> activeW = 8; attribute :>> maxWorkers = 8;
    }

    part rejectedM13SkipExceedingBlock : SimdSamplerSpscContract {
        attribute :>> allFinite = true; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = true; attribute :>> skippedArgmaxBlock = true; // MUTANT_M13_SKIP_WHEN_BLOCK_EXCEEDS_BEST
        attribute :>> blockMaxLtThresh = false; attribute :>> skippedThreshBlock = false;
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 262144; attribute :>> activeW = 8; attribute :>> maxWorkers = 8;
    }

    part rejectedM13SkipAboveThreshold : SimdSamplerSpscContract {
        attribute :>> allFinite = true; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = false; attribute :>> skippedArgmaxBlock = false;
        attribute :>> blockMaxLtThresh = false; attribute :>> skippedThreshBlock = true; // MUTANT_M13_SKIP_ABOVE_THRESH
        attribute :>> tieReplacedWinner = false;
        attribute :>> vocabSize = 262144; attribute :>> activeW = 8; attribute :>> maxWorkers = 8;
    }

    part rejectedM13BreakTieToLargerId : SimdSamplerSpscContract {
        attribute :>> allFinite = true; attribute :>> hasBest = true;
        attribute :>> blockMaxGtBest = false; attribute :>> skippedArgmaxBlock = false;
        attribute :>> blockMaxLtThresh = false; attribute :>> skippedThreshBlock = false;
        attribute :>> tieReplacedWinner = true; // MUTANT_M13_BREAK_TIE_TO_LARGEST
        attribute :>> vocabSize = 151665; attribute :>> activeW = 8; attribute :>> maxWorkers = 8;
    }

    calc def Audit {
        return ok : Boolean =
            SeqlockLineageAdmitted(admittedM12SteadySeqlockRead) and
            SeqlockLineageAdmitted(admittedM12LazyLruCatchupOnce) and
            SimdSamplerSpscAdmitted(admittedM13SkipFiniteSubBestQwen4) and
            SimdSamplerSpscAdmitted(admittedM13ScanExceedingBlockGemma4) and
            SimdSamplerSpscAdmitted(admittedM13ScanNonFiniteBlockSafe) and
            SimdSamplerSpscAdmitted(admittedM13SingleRowInlineSample) and
            not SeqlockLineageAdmitted(rejectedM12OddSeqlockRead) and
            not SeqlockLineageAdmitted(rejectedM12TornSeqlockRead) and
            not SeqlockLineageAdmitted(rejectedM12SteadyLruBounce) and
            not SeqlockLineageAdmitted(rejectedM12KeyZeroIsolationLeak) and
            not SeqlockLineageAdmitted(rejectedM12CrossTenantLeak) and
            not SeqlockLineageAdmitted(rejectedM12FalseShare64BStripe) and
            not SimdSamplerSpscAdmitted(rejectedM13SkipNonFiniteBlock) and
            not SimdSamplerSpscAdmitted(rejectedM13SkipExceedingBlock) and
            not SimdSamplerSpscAdmitted(rejectedM13SkipAboveThreshold) and
            not SimdSamplerSpscAdmitted(rejectedM13BreakTieToLargerId);
    }
}
