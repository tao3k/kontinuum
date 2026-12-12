// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuMixedKv1024xProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0103: EMMU Plane-B Dual-Tier Mixed-Precision KV (`Q8_0` Hot Sink/Local
  //           + Split-8 Nibble `Q4_0` Warm Interior) 1,024x DRAM Reduction &
  //           Runtime.emmu `+mixed-kv-tier` Explicit DI Feature
  // ===========================================================================

  requirement def <'REQ-EMMUMIX-1'> DualTier1024xCompoundDramReq {
    doc /* Warm interior Super32 blocks stored in Split-8 Nibble Q4_0 (0.5 B/elem)
           combined with 2D (4-batch x 2-qhead) register sharing and Plane-A 16x
           interval skip MUST achieve 1,024x compound KV DRAM reduction vs FP32 dense. */
  }

  requirement def <'REQ-EMMUMIX-2'> SinkLocalNoDowngradeAndExactDotReq {
    doc /* Sink and local blocks MUST strictly remain Q8_0 Hot (tier == 0); unknown
           tiers MUST fail closed; and Q8xQ4 dot products for head_dim <= 256 MUST
           satisfy |dot_i32| <= 227,584 < 2^18 << 2^24 (0-ULP SMMLA/SDOT/Scalar). */
  }

  requirement def <'REQ-EMMUMIX-3'> CrossSlabZeroPoisonIsolationReq {
    doc /* A block tagged Q8_HOT MUST never read the Q4_WARM slab and a block tagged
           Q4_WARM MUST never read the Q8_HOT slab; pruned, cross-tenant, and dirty
           Seqlock blocks MUST perform zero Plane-B reads on either slab. */
  }

  calc def TierPolicyValid {
    in tier : Integer;
    in blk : Integer;
    in nBlk : Integer;
    in nSink : Integer;
    in nLocal : Integer;
    return ok : Boolean =
      (nBlk > 0) and (blk >= 0) and (blk < nBlk) and (tier >= 0) and (tier <= 1) and
      (not (((blk < nSink) or (blk + nLocal >= nBlk)) and (tier != 0)));
  }

  calc def CrossSlabReadAllowed {
    in blkDom : Integer;
    in waveDom : Integer;
    in seqClean : Boolean;
    in visAny : Boolean;
    in blkTier : Integer;
    in targetTier : Integer;
    return ok : Boolean =
      (waveDom > 0) and (blkDom == waveDom) and seqClean and visAny and (blkTier == targetTier);
  }

  calc def CompoundDram1024xExact {
    in q4Factor : Integer;
    in batchReuse : Integer;
    in qpairReuse : Integer;
    in super32Skip : Integer;
    return factor : Integer = q4Factor * batchReuse * qpairReuse * super32Skip;
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = TierPolicyValid(0, 0, 256, 2, 2);                  // sink on Q8_HOT
    attribute p2 : Boolean = TierPolicyValid(0, 255, 256, 2, 2);                // local on Q8_HOT
    attribute p3 : Boolean = TierPolicyValid(1, 100, 256, 2, 2);                // interior on Q4_WARM
    attribute p4 : Boolean = CrossSlabReadAllowed(7, 7, true, true, 1, 1);      // matched Q4 slab
    attribute p5 : Boolean = (CompoundDram1024xExact(8, 4, 2, 16) == 1024);     // 1,024x compound cut!
    attribute p6 : Boolean = (256 * 127 * 7 == 227584);                         // < 2^18 exact FP32

    // Negative / Red-Team adversarial witnesses (6)
    attribute n1 : Boolean = not TierPolicyValid(1, 0, 256, 2, 2);              // RT-1: Q4 on sink rejected
    attribute n2 : Boolean = not TierPolicyValid(1, 254, 256, 2, 2);            // RT-1: Q4 on local rejected
    attribute n3 : Boolean = not TierPolicyValid(2, 100, 256, 2, 2);            // RT-2: unknown tier rejected
    attribute n4 : Boolean = not CrossSlabReadAllowed(7, 7, true, true, 0, 1);  // RT-4: Q8->Q4 cross-slab
    attribute n5 : Boolean = not CrossSlabReadAllowed(7, 7, true, true, 1, 0);  // RT-4: Q4->Q8 cross-slab
    attribute n6 : Boolean = not CrossSlabReadAllowed(8, 7, true, true, 1, 1);  // RT-3: cross-tenant rejected

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
