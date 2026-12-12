// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuSpecTreeGdnProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0106: EMMU-Native Multi-Token Speculative Tree Verification &
  //           Q8_0 ARM64 I8MM (SMMLA) GDN Recurrent State Compression
  //           (`Runtime.emmu +spec-tree-verify`)
  // ===========================================================================

  requirement def <'REQ-EMMUSPEC-1'> CausalSpeculativeTreeDagReq {
    doc /* Every speculative verification tree MUST enforce strict topological DAG
           ordering (parent[i] < i) and exact recursive ancestor bitmasks so zero
           future tokens leak into earlier positions and cycles are rejected fail-closed. */
  }

  requirement def <'REQ-EMMUSPEC-2'> ZeroRollbackPrefixCommitReq {
    doc /* Multi-token speculative verification MUST commit recurrent GDN Q8_0 state
           strictly along the verified accepted prefix path [0, accept_len); rejected
           tree branches MUST perform zero state mutations without requiring rollback. */
  }

  requirement def <'REQ-EMMUSPEC-3'> ExactI8mmQ8GdnStateCutReq {
    doc /* Symmetric per-row Q8_0 GDN recurrent states MUST achieve exact 4x DRAM
           reduction (fitting 30-layer 32-head 128x128 states under 16 MiB SLC) while
           bounding INT8 dot accumulation strictly below 2^24 for 0-ULP SMMLA == SDOT == Scalar. */
  }

  calc def SpecTreeAdmissible {
    in K : Integer;
    in parentIdx : Integer;
    in nodeIdx : Integer;
    in domA : Integer;
    in domB : Integer;
    in commitLen : Integer;
    return ok : Boolean =
      (K >= 1) and (K <= 16) and
      (if nodeIdx > 0 ? (parentIdx < nodeIdx) else (parentIdx == 0)) and
      (domA > 0) and (domA == domB) and
      (commitLen <= K);
  }

  calc def GdnQ8DotExact {
    in dk : Integer;
    return ok : Boolean =
      (dk >= 8) and (dk <= 256) and ((dk * 127 * 127) < 16777216);
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = SpecTreeAdmissible(8, 0, 1, 7, 7, 5);
    attribute p2 : Boolean = SpecTreeAdmissible(16, 14, 15, 42, 42, 0);
    attribute p3 : Boolean = GdnQ8DotExact(128);
    attribute p4 : Boolean = GdnQ8DotExact(256);
    attribute p5 : Boolean = (30 * 32 * 128 * 128 <= 16 * 1024 * 1024);     // 15 MiB <= 16 MiB SLC
    attribute p6 : Boolean = (4 * (30 * 32 * 128 * 128) == 62914560);       // exact 4x cut from 60 MiB

    // Negative / Red-Team adversarial witnesses (6)
    attribute n1 : Boolean = not SpecTreeAdmissible(8, 3, 2, 7, 7, 1);      // RT-1 forward parent / cycle
    attribute n2 : Boolean = not SpecTreeAdmissible(8, 2, 2, 7, 7, 1);      // RT-1 self loop
    attribute n3 : Boolean = not SpecTreeAdmissible(8, 0, 1, 7, 8, 1);      // RT-3 cross-tenant
    attribute n4 : Boolean = not SpecTreeAdmissible(8, 0, 1, 0, 0, 1);      // RT-3 zero tenant
    attribute n5 : Boolean = not SpecTreeAdmissible(8, 0, 1, 7, 7, 9);      // RT-2 commit_len > K
    attribute n6 : Boolean = not SpecTreeAdmissible(17, 0, 1, 7, 7, 1);     // K > 16 overflow

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
