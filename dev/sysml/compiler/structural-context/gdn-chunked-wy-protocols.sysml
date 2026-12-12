// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict executable SysML v2 protocol specification for ADR-0094:
//   Stateless Chunked-WY Gated DeltaNet (GDN) Microkernels with Zero-Rollback
//   Speculative Prefix Commit + Gerbil-Scheme Dynamic GDN Chunk-Wave Compiler.

package KontinuumGdnChunkedWyProtocols {
    private import ScalarValues::*;

    requirement <'REQ-GDNWY-1'> ChunkedWyStateSweepContract {
        doc /* Chunked-WY GDN evaluates T <= 32 tokens with 1 read-only state sweep
               and 1 write commit sweep (2T x fewer state sweeps than serial 4T)
               while C substrate maintains policy_bits == 0. */
    }

    requirement <'REQ-GDNWY-2'> ZeroRollbackPrefixCommitContract {
        doc /* Speculative GDN evaluation leaves S_0 immutable and commits only
               the accepted prefix commitLen in [0, T] in one write sweep,
               eliminating per-layer COW state snapshots. */
    }

    requirement <'REQ-GDNWY-3'> DisjointHeadWaveFanoutContract {
        doc /* Gerbil-Scheme compiles disjoint (chain, head) slices across Actor-Fanout
               Chase-Lev workers with L1-resident Gram matrices (<= 8 KiB) and
               1W == 8W 0-ULP bit-identity. */
    }

    calc def VerifyChunkedWyBounds {
        in chunkLen : Integer;
        in dk : Integer;
        in dv : Integer;
        in policyBits : Integer;
        return ok : Boolean =
            chunkLen >= 1 and chunkLen <= 32 and
            dk >= 16 and (dk % 16 == 0) and
            dv >= 16 and (dv % 16 == 0) and
            (2 * chunkLen * chunkLen * 4 <= 8192) and
            policyBits == 0;
    }

    calc def VerifyPrefixCommitSafety {
        in chunkLen : Integer;
        in commitLen : Integer;
        in nHeads : Integer;
        in stateBytesPerHead : Integer;
        in cowSavedBytes : Integer;
        return ok : Boolean =
            chunkLen >= 1 and chunkLen <= 32 and
            commitLen >= 0 and commitLen <= chunkLen and
            nHeads >= 1 and stateBytesPerHead >= 1024 and
            cowSavedBytes == nHeads * stateBytesPerHead;
    }

    calc def VerifySweepReduction {
        in chunkLen : Integer;
        in serialSweeps : Integer;
        in wySweeps : Integer;
        return ok : Boolean =
            chunkLen >= 1 and
            serialSweeps == 4 * chunkLen and
            wySweeps == 2 and
            wySweeps <= serialSweeps;
    }

    calc def Audit {
        // Positive witnesses (Qwen4-35B-A3B: 30 GDN layers, 32 heads, dk=dv=128 -> 64 KiB/head = 2 MiB/layer)
        attribute p1 : Boolean = VerifyChunkedWyBounds(16, 128, 128, 0);
        attribute p2 : Boolean = VerifyChunkedWyBounds(32, 128, 128, 0);
        attribute p3 : Boolean = VerifyChunkedWyBounds(8,  128, 128, 0);
        attribute p4 : Boolean = VerifyPrefixCommitSafety(16, 0,  32, 65536, 2097152);
        attribute p5 : Boolean = VerifyPrefixCommitSafety(16, 11, 32, 65536, 2097152);
        attribute p6 : Boolean = VerifySweepReduction(16, 64, 2);
        attribute p7 : Boolean = VerifySweepReduction(32, 128, 2);

        // Negative witnesses (must reject violations)
        attribute n1 : Boolean = not VerifyChunkedWyBounds(16, 128, 128, 1);
        attribute n2 : Boolean = not VerifyChunkedWyBounds(64, 128, 128, 0);
        attribute n3 : Boolean = not VerifyChunkedWyBounds(16, 120, 128, 0);
        attribute n4 : Boolean = not VerifyPrefixCommitSafety(16, 17, 32, 65536, 2097152);
        attribute n5 : Boolean = not VerifySweepReduction(16, 64, 100);

        return ok : Boolean =
            p1 and p2 and p3 and p4 and p5 and p6 and p7 and
            n1 and n2 and n3 and n4 and n5;
    }
}
