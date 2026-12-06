// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Specification for Single-Host Hot-Path Kernels
// (`docs/adrs/adr-0077-waitfree-seqlock-lineage-and-neon-spsc-batch-sampling.org`,
//  `docs/adrs/adr-0078-sparse-delta-neon-sampler-and-zero-waste-logprobs-gate.org`,
//  `docs/adrs/adr-0079-first-byte-csr-dfa-and-neon-fp64-exp-logprobs.org`):
//   - REQ-SHHK-1: M12 Wait-Free Boehm C11 Seqlock Lineage Pool & Tenant Isolation
//   - REQ-SHHK-2: M12 Lazy-Epoch LRU Zero-Write Read Path & 128B Sharded Hits
//   - REQ-SHHK-3: M13 Exact 0-ULP 16-Wide SIMD Finite Block-Skip Argmax & Filter
//   - REQ-SHHK-4: M13 Wait-Free M7 SPSC Batch Logits Disjoint-Row Execution
//   - REQ-SHHK-5: M14a O(H+B) Sparse-Interval NEON Partition & FP64->FP32 Floor Skip
//   - REQ-SHHK-6: M14b/M14c/M14d Explicit `top_n < 0` Gate, SPSC Batch & Top-K Heap Raise
//   - REQ-SHHK-7: M15a/M15c First-Byte CSR + 16B Inline-Suffix Byte-DFA & SPSC Compile
//   - REQ-SHHK-8: M15b Exact Vectorized FP64 NEON Cody-Waite Exp & `-52.0` Tail Skip
//
// Strictly < 800L; 44 executable witnesses (16 admitted + 28 rejected).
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

    requirement <'REQ-SHHK-5'> sparseDeltaNeonExactPartition : 'KontinuumInvariant' {
        doc /* Penalized & logit-biased sampling (`M14a`, `csrc/core/sampler.c`)
             * MUST merge sorted `bias` (<=64) and `hist` (<=512) into <=576
             * stack-allocated ascending boundaries, run 16-wide NEON strictly
             * over untouched intervals `[cur, nextTouched)` with zero binary
             * searches, and require `floorF32 <= maxAdj` before block-skipping. */
    }

    requirement <'REQ-SHHK-6'> zeroWasteLogprobsGateAndPenalizedSpsc : 'KontinuumInvariant' {
        doc /* Explicit `top_n < 0` (`M14b`) MUST skip Pass-2 full-vocab `exp()`
             * (`needLogprobs = false, effTopN = 0`), while `top_n >= 0` MUST
             * preserve legacy logprobs (`effTopN in [0, 20]`). Wait-free SPSC
             * penalized batch dispatch (`M14c`) shares exact `0-ULP` semantics. */
    }

    requirement <'REQ-SHHK-7'> firstByteCsrDfaAndSpscCompile : 'KontinuumInvariant' {
        doc /* Byte-DFA mask compilation (`M15a`, `csrc/core/dfa.c`) MUST skip
             * dead first-byte buckets (`row0[b] < 0`), bound inline suffixes to
             * `<= 7` bytes inside 16-byte cacheline-aligned entries, clip
             * `tokId < lim`, verify tokenizer metadata freshness, and enforce
             * fail-closed state bounds in SPSC batch compilation (`M15c`). */
    }

    requirement <'REQ-SHHK-8'> neonFp64VectorExpAndTailSkip : 'KontinuumInvariant' {
        doc /* Pass-2 log-sum-exp (`M15b`, `csrc/include/kont_sampler_neon_exp.h`)
             * MUST skip 16-lane blocks ONLY when all lanes are finite and strictly
             * below `maxAdj - 52.0`, and keep Cody-Waite `k in [-76, 0]` so
             * `1023 + k` stays strictly normal IEEE-754 binary64. */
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

    part def SparseDeltaLogprobsGateContract {
        attribute topNArg : Integer;
        attribute needLogprobs : Boolean;
        attribute effTopN : Integer;
        attribute intervalExcludesTouched : Boolean;
        attribute tailReachesVocab : Boolean;
        attribute mergeCombinesTie : Boolean;
        attribute mergeStrictlyAscending : Boolean;
        attribute skipF32LeMaxAdj : Boolean;
        attribute skippedSparseBlock : Boolean;
        attribute touchedCount : Integer;
        attribute heapFull : Boolean;
        attribute svGtRoot : Boolean;
        attribute admittedToTopK : Boolean;
        attribute raisedThresh : Boolean;
    }

    calc def SparseDeltaLogprobsGateAdmitted {
        in s : SparseDeltaLogprobsGateContract;
        return ok : Boolean =
            ((s.topNArg < 0) implies ((not s.needLogprobs) and (s.effTopN == 0))) and
            ((s.topNArg >= 0) implies s.needLogprobs) and
            (s.effTopN >= 0) and
            (s.effTopN <= 20) and
            s.intervalExcludesTouched and
            s.tailReachesVocab and
            s.mergeCombinesTie and
            s.mergeStrictlyAscending and
            (s.skippedSparseBlock implies s.skipF32LeMaxAdj) and
            (s.touchedCount >= 0) and
            (s.touchedCount <= 576) and
            ((s.heapFull and (not s.svGtRoot)) implies (not s.admittedToTopK)) and
            (s.raisedThresh implies s.heapFull);
    }

    part def CsrDfaAndVectorExpContract {
        attribute bucketNextState : Integer;
        attribute scannedBucket : Boolean;
        attribute sufLen : Integer;
        attribute usedInlineSuf : Boolean;
        attribute tokId : Integer;
        attribute vocabLim : Integer;
        attribute csrFresh : Boolean;
        attribute pass2AllFinite : Boolean;
        attribute pass2LtCutoff : Boolean;
        attribute skippedPass2Block : Boolean;
        attribute expK : Integer;
        attribute dfaState : Integer;
        attribute dfaNumStates : Integer;
    }

    calc def CsrDfaAndVectorExpAdmitted {
        in s : CsrDfaAndVectorExpContract;
        return ok : Boolean =
            (s.scannedBucket implies (s.bucketNextState >= 0)) and
            (s.usedInlineSuf implies (s.sufLen <= 7)) and
            (s.tokId >= 0) and
            (s.tokId < s.vocabLim) and
            s.csrFresh and
            (s.skippedPass2Block implies (s.pass2AllFinite and s.pass2LtCutoff)) and
            (s.expK >= -76) and
            (s.expK <= 0) and
            (s.dfaState >= 0) and
            (s.dfaState < s.dfaNumStates);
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

    part admittedM14NoLogprobsSparseNeonQwen4 : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part admittedM14LegacyChosenLogprobGemma4 : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = 0; attribute :>> needLogprobs = true; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 576;
        attribute :>> heapFull = false; attribute :>> svGtRoot = false; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = false;
    }

    part admittedM14Top5LogprobsClamped : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = 5; attribute :>> needLogprobs = true; attribute :>> effTopN = 5;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = false;
        attribute :>> touchedCount = 64;
        attribute :>> heapFull = true; attribute :>> svGtRoot = false; attribute :>> admittedToTopK = false; attribute :>> raisedThresh = true;
    }

    part admittedM14SubUlpNoSkipGuard : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = false; attribute :>> skippedSparseBlock = false;
        attribute :>> touchedCount = 1;
        attribute :>> heapFull = true; attribute :>> svGtRoot = false; attribute :>> admittedToTopK = false; attribute :>> raisedThresh = false;
    }

    part admittedM14dFullHeapDynamicThreshRaise : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part admittedM14dPartialHeapWarmup : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = false; attribute :>> svGtRoot = false; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = false;
    }

    part admittedM15aInlineBucketQwen4 : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 4; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 5; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 151664; attribute :>> vocabLim = 151665; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true;
        attribute :>> expK = -32; attribute :>> dfaState = 12; attribute :>> dfaNumStates = 64;
    }

    part admittedM15aExtSuffixGemma4 : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 9; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 14; attribute :>> usedInlineSuf = false;
        attribute :>> tokId = 262143; attribute :>> vocabLim = 262144; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = false; attribute :>> skippedPass2Block = false;
        attribute :>> expK = -75; attribute :>> dfaState = 0; attribute :>> dfaNumStates = 128;
    }

    part admittedM15aDeadBucketSkipped : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = -1; attribute :>> scannedBucket = false;
        attribute :>> sufLen = 0; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 0; attribute :>> vocabLim = 262144; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true;
        attribute :>> expK = 0; attribute :>> dfaState = 63; attribute :>> dfaNumStates = 64;
    }

    part admittedM15bNonFiniteNoSkip : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 2; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 7; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 1024; attribute :>> vocabLim = 151665; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = false; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = false;
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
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

    part rejectedM14ForceLogprobsOnNegTopN : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = true; attribute :>> effTopN = 0; // MUTANT_M14_FORCE_LOGPROBS_ON_NEG_TOPN
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14DropLogprobsOnZeroTopN : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = 0; attribute :>> needLogprobs = false; attribute :>> effTopN = 0; // MUTANT_M14_DROP_LOGPROBS_ON_ZERO_TOPN
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14TopNUnclampedOverflow : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = 32; attribute :>> needLogprobs = true; attribute :>> effTopN = 32; // MUTANT_M14_TOPN_UNCLAMPED
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = false;
        attribute :>> touchedCount = 16;
        attribute :>> heapFull = false; attribute :>> svGtRoot = false; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = false;
    }

    part rejectedM14IntervalIncludesTouched : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = false; // MUTANT_M14_INTERVAL_INCLUDE_TOUCHED
        attribute :>> tailReachesVocab = true; attribute :>> mergeCombinesTie = true;
        attribute :>> mergeStrictlyAscending = true; attribute :>> skipF32LeMaxAdj = true;
        attribute :>> skippedSparseBlock = true; attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14IntervalDropsTail : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = false; // MUTANT_M14_INTERVAL_DROP_TAIL
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14MergeDropsBiasOnTie : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = false; // MUTANT_M14_MERGE_DROP_BIAS_ON_TIE
        attribute :>> mergeStrictlyAscending = true; attribute :>> skipF32LeMaxAdj = true;
        attribute :>> skippedSparseBlock = true; attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14MergeWrongOrder : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = false; // MUTANT_M14_MERGE_WRONG_ORDER
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14SkipUnsafeFp32Roundup : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = false; attribute :>> skippedSparseBlock = true; // MUTANT_M14_SKIP_UNSAFE_ROUNDUP
        attribute :>> touchedCount = 1;
        attribute :>> heapFull = true; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true; attribute :>> raisedThresh = true;
    }

    part rejectedM14dTopKAdmitTieOrLess : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = true; attribute :>> svGtRoot = false; attribute :>> admittedToTopK = true; // MUTANT_M14_TOPK_ADMIT_TIE_OR_LESS
        attribute :>> raisedThresh = true;
    }

    part rejectedM14dRaiseThreshBeforeFull : SparseDeltaLogprobsGateContract {
        attribute :>> topNArg = -1; attribute :>> needLogprobs = false; attribute :>> effTopN = 0;
        attribute :>> intervalExcludesTouched = true; attribute :>> tailReachesVocab = true;
        attribute :>> mergeCombinesTie = true; attribute :>> mergeStrictlyAscending = true;
        attribute :>> skipF32LeMaxAdj = true; attribute :>> skippedSparseBlock = true;
        attribute :>> touchedCount = 272;
        attribute :>> heapFull = false; attribute :>> svGtRoot = true; attribute :>> admittedToTopK = true;
        attribute :>> raisedThresh = true; // MUTANT_M14_RAISE_THRESH_BEFORE_FULL
    }

    part rejectedM15aScanDeadBucket : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = -1; attribute :>> scannedBucket = true; // MUTANT_M15_SCAN_DEAD_BUCKET
        attribute :>> sufLen = 3; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 10; attribute :>> vocabLim = 151665; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true;
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15aInlineOverflow8B : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 8; attribute :>> usedInlineSuf = true; // MUTANT_M15_INLINE_OVERFLOW_8B
        attribute :>> tokId = 10; attribute :>> vocabLim = 151665; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true;
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15aOobTokId : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 4; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 151665; attribute :>> vocabLim = 151665; // MUTANT_M15_ALLOW_OOB_TOK_ID
        attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true;
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15aStaleCsr : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 4; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 10; attribute :>> vocabLim = 151665; attribute :>> csrFresh = false; // MUTANT_M15_ACCEPT_STALE_CSR
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true;
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15bPass2SkipNonFinite : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 4; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 10; attribute :>> vocabLim = 262144; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = false; attribute :>> pass2LtCutoff = true; attribute :>> skippedPass2Block = true; // MUTANT_M15_PASS2_SKIP_NONFINITE
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15bPass2SkipActiveBlock : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 4; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 10; attribute :>> vocabLim = 262144; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = false; attribute :>> skippedPass2Block = true; // MUTANT_M15_PASS2_SKIP_ACTIVE_BLOCK
        attribute :>> expK = -10; attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15bExpSubnormalK : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 4; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 10; attribute :>> vocabLim = 262144; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = false; attribute :>> skippedPass2Block = false;
        attribute :>> expK = -1050; // MUTANT_M15_EXP_ALLOW_SUBNORMAL_K
        attribute :>> dfaState = 1; attribute :>> dfaNumStates = 32;
    }

    part rejectedM15cOobDfaState : CsrDfaAndVectorExpContract {
        attribute :>> bucketNextState = 3; attribute :>> scannedBucket = true;
        attribute :>> sufLen = 4; attribute :>> usedInlineSuf = true;
        attribute :>> tokId = 10; attribute :>> vocabLim = 262144; attribute :>> csrFresh = true;
        attribute :>> pass2AllFinite = true; attribute :>> pass2LtCutoff = false; attribute :>> skippedPass2Block = false;
        attribute :>> expK = -10; attribute :>> dfaState = 32; attribute :>> dfaNumStates = 32; // MUTANT_M15_ALLOW_OOB_DFA_STATE
    }

    calc def Audit {
        return ok : Boolean =
            SeqlockLineageAdmitted(admittedM12SteadySeqlockRead) and
            SeqlockLineageAdmitted(admittedM12LazyLruCatchupOnce) and
            SimdSamplerSpscAdmitted(admittedM13SkipFiniteSubBestQwen4) and
            SimdSamplerSpscAdmitted(admittedM13ScanExceedingBlockGemma4) and
            SimdSamplerSpscAdmitted(admittedM13ScanNonFiniteBlockSafe) and
            SimdSamplerSpscAdmitted(admittedM13SingleRowInlineSample) and
            SparseDeltaLogprobsGateAdmitted(admittedM14NoLogprobsSparseNeonQwen4) and
            SparseDeltaLogprobsGateAdmitted(admittedM14LegacyChosenLogprobGemma4) and
            SparseDeltaLogprobsGateAdmitted(admittedM14Top5LogprobsClamped) and
            SparseDeltaLogprobsGateAdmitted(admittedM14SubUlpNoSkipGuard) and
            SparseDeltaLogprobsGateAdmitted(admittedM14dFullHeapDynamicThreshRaise) and
            SparseDeltaLogprobsGateAdmitted(admittedM14dPartialHeapWarmup) and
            CsrDfaAndVectorExpAdmitted(admittedM15aInlineBucketQwen4) and
            CsrDfaAndVectorExpAdmitted(admittedM15aExtSuffixGemma4) and
            CsrDfaAndVectorExpAdmitted(admittedM15aDeadBucketSkipped) and
            CsrDfaAndVectorExpAdmitted(admittedM15bNonFiniteNoSkip) and
            not SeqlockLineageAdmitted(rejectedM12OddSeqlockRead) and
            not SeqlockLineageAdmitted(rejectedM12TornSeqlockRead) and
            not SeqlockLineageAdmitted(rejectedM12SteadyLruBounce) and
            not SeqlockLineageAdmitted(rejectedM12KeyZeroIsolationLeak) and
            not SeqlockLineageAdmitted(rejectedM12CrossTenantLeak) and
            not SeqlockLineageAdmitted(rejectedM12FalseShare64BStripe) and
            not SimdSamplerSpscAdmitted(rejectedM13SkipNonFiniteBlock) and
            not SimdSamplerSpscAdmitted(rejectedM13SkipExceedingBlock) and
            not SimdSamplerSpscAdmitted(rejectedM13SkipAboveThreshold) and
            not SimdSamplerSpscAdmitted(rejectedM13BreakTieToLargerId) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14ForceLogprobsOnNegTopN) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14DropLogprobsOnZeroTopN) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14TopNUnclampedOverflow) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14IntervalIncludesTouched) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14IntervalDropsTail) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14MergeDropsBiasOnTie) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14MergeWrongOrder) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14SkipUnsafeFp32Roundup) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14dTopKAdmitTieOrLess) and
            not SparseDeltaLogprobsGateAdmitted(rejectedM14dRaiseThreshBeforeFull) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15aScanDeadBucket) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15aInlineOverflow8B) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15aOobTokId) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15aStaleCsr) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15bPass2SkipNonFinite) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15bPass2SkipActiveBlock) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15bExpSubnormalK) and
            not CsrDfaAndVectorExpAdmitted(rejectedM15cOobDfaState);
    }
}
