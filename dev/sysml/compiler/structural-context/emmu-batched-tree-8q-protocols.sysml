// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuBatchedTree8qProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0108: 8-Query SMMLA Shared-KV Speculative Tree GQA & Multi-Request
  //           Batched Q8_0 I8MM 8x2 GDN (`Runtime.emmu +batched-tree-emmu`)
  // ===========================================================================

  requirement def <'REQ-EMMUBT8-1'> SharedKv8QuerySmmlaReuseReq {
    doc /* 8-query SMMLA shared-KV GQA MUST load each kept Q8_0/Q4_0 K token-pair
           and V token once across 8 simultaneous queries (4x KV traffic cut vs
           2-query sweeps) with |dot_i32| < 2^24 for 0-ULP SMMLA == SDOT == Scalar. */
  }

  requirement def <'REQ-EMMUBT8-2'> BatchedMultiRequestGdnBijectionReq {
    doc /* Multi-request Q8_0 I8MM GDN MUST linearize B_req x n_heads items via
           exact (item / n_heads, item % n_heads) bijection under fail-closed
           per-request tenant domain checks and zero Scheme FFI per-request loops. */
  }

  requirement def <'REQ-EMMUBT8-3'> FailClosedPinnedTierSeqlockReq {
    doc /* Hoisted Plane-A Super32 pruning MUST fail closed on pinned sink/local
           Q4 downgrade (RT-1), skip dirty odd Seqlock blocks (RT-2), and reject
           zero or cross-tenant request domains (RT-3). */
  }

  calc def BatchedTreeGqaAdmissible {
    in B : Integer;
    in blkTokens : Integer;
    in hd : Integer;
    in waveDom : Integer;
    in reqDom : Integer;
    in sinkTier : Integer;
    return ok : Boolean =
      (B >= 1) and (B <= 64) and
      (blkTokens > 0) and ((blkTokens % 2) == 0) and
      (hd >= 16) and (hd <= 256) and ((hd % 16) == 0) and
      (waveDom > 0) and (reqDom == waveDom) and (sinkTier == 0);
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = BatchedTreeGqaAdmissible(64, 32, 128, 42, 42, 0);
    attribute p2 : Boolean = BatchedTreeGqaAdmissible(64, 32, 256, 7, 7, 0);
    attribute p3 : Boolean = (4 * (64 / 8) == 64 / 2);                // exact 4x fewer KV sweeps
    attribute p4 : Boolean = (256 * 127 * 127 < 16777216);            // Q8 exact FP32
    attribute p5 : Boolean = (256 * 127 * 7 < 16777216);              // Q4 exact FP32
    attribute p6 : Boolean = ((8 * 32) / 8 == 32);                    // 256 GDN items / 8P exact

    // Negative / Red-Team adversarial witnesses (6)
    attribute n1 : Boolean = not BatchedTreeGqaAdmissible(64, 32, 128, 42, 42, 1); // RT-1 sink Q4 downgrade
    attribute n2 : Boolean = not BatchedTreeGqaAdmissible(64, 32, 128, 42, 99, 0); // RT-3 cross-tenant
    attribute n3 : Boolean = not BatchedTreeGqaAdmissible(64, 32, 128, 0, 0, 0);   // RT-3 zero domain
    attribute n4 : Boolean = not BatchedTreeGqaAdmissible(65, 32, 128, 42, 42, 0); // B > 64 overflow
    attribute n5 : Boolean = not BatchedTreeGqaAdmissible(64, 31, 128, 42, 42, 0); // odd blk_tokens
    attribute n6 : Boolean = not BatchedTreeGqaAdmissible(64, 32, 272, 42, 42, 0); // hd > 256

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
