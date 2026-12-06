// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Specification for Single-Host Live Decode Cascade Protocols
// (`docs/adrs/adr-0082-live-decode-wave-chaining-neon-ngram-and-o1-stop-tail.org`):
//   - REQ-SHDC-1: Live DFA-Forced + Seqlock Memo-Tree + CopySpec Wave Chaining
//   - REQ-SHDC-2: Single-Pass 16-Wide NEON Rightmost-First Exact N-Gram Suffix Scanner
//   - REQ-SHDC-3: O(1) Tail-Window Zero-Allocation Stop-Sequence Matcher
//
// Strictly < 800L; 12 executable witnesses (4 admitted + 8 rejected).
// Validated via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumSingleHostDecodeCascadeProtocols::Audit()' \
//     project.sysml dev/sysml

package KontinuumSingleHostDecodeCascadeProtocols {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement <'REQ-SHDC-1'> liveDecodeWaveChainingAndMemoFeed : 'KontinuumInvariant' {
        doc /* Live coalesced speculative waves (`server/spec-wave-cascade.ss`,
             * `server/spec-batch.ss`) MUST chain wait-free seqlock memo-tree and
             * CopySpec continuation drafts directly after DFA-forced spans
             * without exceeding `maxW` (`forcedLen + contLen <= maxW`, zero underflow). */
    }

    requirement <'REQ-SHDC-2'> singlePassNeonRightmostExactNgram : 'KontinuumInvariant' {
        doc /* Single-pass 16-wide NEON suffix proposing (`kont_spec_ngram_neon.h`)
             * MUST enforce `1 <= minN <= maxN < histLen`, preserve first/rightmost
             * hit precedence without overwriting, and early-exit ONLY when `matchLen >= maxN`. */
    }

    requirement <'REQ-SHDC-3'> o1TailWindowExactStopSeqMatcher : 'KontinuumInvariant' {
        doc /* Live decode stop-sequence checks (`server/http-json.ss`,
             * `server/spec-batch.ss`, `server/scheduler-admission.ss`) MUST cover at
             * least `(maxStopBytes - 1) + newestPieceBytes + 3` decoded tail bytes
             * with zero full-history reversal or per-index substring allocation. */
    }

    part def DecodeCascadeContract {
        attribute histLen : Integer;
        attribute minN : Integer;
        attribute maxN : Integer;
        attribute windowAdmitted : Boolean;
        attribute curBestEnd : Integer;
        attribute candEnd : Integer;
        attribute recordedHit : Boolean;
        attribute matchLen : Integer;
        attribute exitedEarly : Boolean;
        attribute forcedLen : Integer;
        attribute contLen : Integer;
        attribute maxW : Integer;
        attribute chainAdmitted : Boolean;
        attribute maxStopBytes : Integer;
        attribute newestPieceBytes : Integer;
        attribute decodedTailBytes : Integer;
        attribute tailAdmitted : Boolean;
    }

    calc def DecodeCascadeAdmitted {
        in c : DecodeCascadeContract;
        return ok : Boolean =
            ((not c.windowAdmitted) or (c.histLen >= 4 and c.minN >= 1 and c.minN <= c.maxN and c.maxN < c.histLen)) and
            ((not c.recordedHit) or (c.curBestEnd < 0 and c.candEnd >= 0)) and
            ((not c.exitedEarly) or (c.matchLen >= c.maxN)) and
            ((not c.chainAdmitted) or (c.forcedLen >= 0 and c.contLen >= 0 and c.forcedLen <= c.maxW and c.contLen <= c.maxW - c.forcedLen)) and
            ((not c.tailAdmitted) or (c.maxStopBytes == 0 or c.decodedTailBytes >= (c.maxStopBytes - 1) + c.newestPieceBytes + 3));
    }

    part admittedChainedForcedPlusMemo : DecodeCascadeContract {
        attribute :>> histLen = 4096; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 3900; attribute :>> recordedHit = true;
        attribute :>> matchLen = 8; attribute :>> exitedEarly = true;
        attribute :>> forcedLen = 5; attribute :>> contLen = 16; attribute :>> maxW = 63; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 12; attribute :>> newestPieceBytes = 6; attribute :>> decodedTailBytes = 20; attribute :>> tailAdmitted = true;
    }

    part admittedExactPartialNgram : DecodeCascadeContract {
        attribute :>> histLen = 16384; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = 15000; attribute :>> candEnd = 12000; attribute :>> recordedHit = false;
        attribute :>> matchLen = 5; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 0; attribute :>> contLen = 32; attribute :>> maxW = 63; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 0; attribute :>> newestPieceBytes = 4; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true;
    }

    part admittedFullForcedZeroCont : DecodeCascadeContract {
        attribute :>> histLen = 128; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 64; attribute :>> recordedHit = true;
        attribute :>> matchLen = 8; attribute :>> exitedEarly = true;
        attribute :>> forcedLen = 63; attribute :>> contLen = 0; attribute :>> maxW = 63; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 8; attribute :>> newestPieceBytes = 4; attribute :>> decodedTailBytes = 14; attribute :>> tailAdmitted = true;
    }

    part admittedExactSlackStopTail : DecodeCascadeContract {
        attribute :>> histLen = 512; attribute :>> minN = 2; attribute :>> maxN = 6; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 200; attribute :>> recordedHit = true;
        attribute :>> matchLen = 6; attribute :>> exitedEarly = true;
        attribute :>> forcedLen = 2; attribute :>> contLen = 10; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 16; attribute :>> newestPieceBytes = 8; attribute :>> decodedTailBytes = 26; attribute :>> tailAdmitted = true;
    }

    part rejectedMaxNGeHist : DecodeCascadeContract {
        attribute :>> histLen = 8; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true; // MUTANT_SPEC_NGRAM_ALLOW_MAX_N_GE_HIST
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 4; attribute :>> recordedHit = false;
        attribute :>> matchLen = 0; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 0; attribute :>> contLen = 0; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 0; attribute :>> newestPieceBytes = 0; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true;
    }

    part rejectedOverwriteRightmost : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = 50; attribute :>> candEnd = 30; attribute :>> recordedHit = true; // MUTANT_SPEC_NGRAM_OVERWRITE_RIGHTMOST
        attribute :>> matchLen = 4; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 0; attribute :>> contLen = 0; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 0; attribute :>> newestPieceBytes = 0; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true;
    }

    part rejectedEarlyExitBelowMaxN : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 50; attribute :>> recordedHit = true;
        attribute :>> matchLen = 7; attribute :>> exitedEarly = true; // MUTANT_SPEC_NGRAM_EARLY_EXIT_BELOW_MAX_N
        attribute :>> forcedLen = 0; attribute :>> contLen = 0; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 0; attribute :>> newestPieceBytes = 0; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true;
    }

    part rejectedChainUnderflow : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 50; attribute :>> recordedHit = false;
        attribute :>> matchLen = 0; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 70; attribute :>> contLen = 0; attribute :>> maxW = 63; attribute :>> chainAdmitted = true; // MUTANT_SPEC_CHAIN_UNDERFLOW_REM
        attribute :>> maxStopBytes = 0; attribute :>> newestPieceBytes = 0; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true;
    }

    part rejectedChainOverflow : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 50; attribute :>> recordedHit = false;
        attribute :>> matchLen = 0; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 40; attribute :>> contLen = 30; attribute :>> maxW = 63; attribute :>> chainAdmitted = true; // MUTANT_SPEC_CHAIN_ALLOW_OVERFLOW
        attribute :>> maxStopBytes = 0; attribute :>> newestPieceBytes = 0; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true;
    }

    part rejectedDropNewestPieceBytes : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 50; attribute :>> recordedHit = false;
        attribute :>> matchLen = 0; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 0; attribute :>> contLen = 0; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 16; attribute :>> newestPieceBytes = 8; attribute :>> decodedTailBytes = 16; attribute :>> tailAdmitted = true; // MUTANT_STOP_TAIL_DROP_NEWEST_PIECE
    }

    part rejectedUndercountStopPrefix : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 50; attribute :>> recordedHit = false;
        attribute :>> matchLen = 0; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 0; attribute :>> contLen = 0; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 16; attribute :>> newestPieceBytes = 8; attribute :>> decodedTailBytes = 8; attribute :>> tailAdmitted = true; // MUTANT_STOP_TAIL_UNDERCOUNT_PREFIX
    }

    part rejectedSkipStopTailCheck : DecodeCascadeContract {
        attribute :>> histLen = 64; attribute :>> minN = 2; attribute :>> maxN = 8; attribute :>> windowAdmitted = true;
        attribute :>> curBestEnd = -1; attribute :>> candEnd = 50; attribute :>> recordedHit = false;
        attribute :>> matchLen = 0; attribute :>> exitedEarly = false;
        attribute :>> forcedLen = 0; attribute :>> contLen = 0; attribute :>> maxW = 16; attribute :>> chainAdmitted = true;
        attribute :>> maxStopBytes = 16; attribute :>> newestPieceBytes = 8; attribute :>> decodedTailBytes = 0; attribute :>> tailAdmitted = true; // MUTANT_STOP_TAIL_SKIP_CHECK
    }

    calc def Audit {
        return ok : Boolean =
            DecodeCascadeAdmitted(admittedChainedForcedPlusMemo) and
            DecodeCascadeAdmitted(admittedExactPartialNgram) and
            DecodeCascadeAdmitted(admittedFullForcedZeroCont) and
            DecodeCascadeAdmitted(admittedExactSlackStopTail) and
            not DecodeCascadeAdmitted(rejectedMaxNGeHist) and
            not DecodeCascadeAdmitted(rejectedOverwriteRightmost) and
            not DecodeCascadeAdmitted(rejectedEarlyExitBelowMaxN) and
            not DecodeCascadeAdmitted(rejectedChainUnderflow) and
            not DecodeCascadeAdmitted(rejectedChainOverflow) and
            not DecodeCascadeAdmitted(rejectedDropNewestPieceBytes) and
            not DecodeCascadeAdmitted(rejectedUndercountStopPrefix) and
            not DecodeCascadeAdmitted(rejectedSkipStopTailCheck);
    }
}
