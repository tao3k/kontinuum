// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuFp16KvProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0101: Native FP16 Plane-B KV 2D (4-Batch x 2-QHead) Register-Shared
  //           Fused EMMU Super32 Attention & Runtime.emmu `+fp16-kv` Feature
  // ===========================================================================

  requirement def <'REQ-EMMUFP16-1'> Fp16PlaneBHalvesBandwidthReq {
    doc /* Native FP16 Plane-B KV storage MUST halve KV DRAM traffic (2 B/elem vs
           4 B/elem FP32) while preserving strict FP32 softmax & accumulator precision. */
  }

  requirement def <'REQ-EMMUFP16-2'> EvenGqaPairDisjointSharingReq {
    doc /* 2D (4-batch x 2-qhead) register-shared execution MUST enforce even GQA
           ratio >= 2 and disjoint pair slices [pLo, pHi) <= nQ/2 so every pair shares
           one kv_head with zero cross-worker write races (1W == 8W 0-ULP). */
  }

  requirement def <'REQ-EMMUFP16-3'> Fp16PlaneBRedTeamZeroPoisonLeakReq {
    doc /* Pruned, hidden, cross-tenant, or dirty-Seqlock Plane-B blocks MUST perform
           zero FP16 halfword reads (verified via FP16 qNaN 0x7E00 poison traps). */
  }

  calc def PairSliceValid {
    in pLo : Integer;
    in pHi : Integer;
    in nQ : Integer;
    in nKv : Integer;
    in gqaRatio : Integer;
    in gqaEven : Boolean;
    return ok : Boolean =
      (nKv > 0) and (nQ > 0) and (gqaRatio * nKv == nQ) and
      (gqaRatio >= 2) and gqaEven and (pLo >= 0) and (pLo <= pHi) and (pHi * 2 <= nQ);
  }

  calc def Fp16PlaneBReadSafe {
    in blkDom : Integer;
    in waveDom : Integer;
    in seqClean : Boolean;
    in visAny : Boolean;
    in accumFp32 : Boolean;
    return ok : Boolean =
      (waveDom > 0) and (blkDom == waveDom) and seqClean and visAny and accumFp32;
  }

  calc def CompoundDramReductionExact {
    in fp16Factor : Integer;
    in batchReuse : Integer;
    in qpairReuse : Integer;
    in super32Skip : Integer;
    return factor : Integer = fp16Factor * batchReuse * qpairReuse * super32Skip;
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = PairSliceValid(0, 8, 16, 2, 8, true);
    attribute p2 : Boolean = PairSliceValid(0, 8, 16, 8, 2, true);
    attribute p3 : Boolean = PairSliceValid(4, 8, 16, 2, 8, true);
    attribute p4 : Boolean = Fp16PlaneBReadSafe(42, 42, true, true, true);
    attribute p5 : Boolean = CompoundDramReductionExact(2, 4, 2, 16) == 256;
    attribute p6 : Boolean = CompoundDramReductionExact(2, 4, 2, 8) == 128;

    // Negative / Red-Team witnesses (6)
    attribute n1 : Boolean = not PairSliceValid(0, 3, 6, 2, 3, false);
    attribute n2 : Boolean = not PairSliceValid(0, 9, 16, 2, 8, true);
    attribute n3 : Boolean = not Fp16PlaneBReadSafe(99, 42, true, true, true);
    attribute n4 : Boolean = not Fp16PlaneBReadSafe(42, 42, false, true, true);
    attribute n5 : Boolean = not Fp16PlaneBReadSafe(42, 42, true, false, true);
    attribute n6 : Boolean = not Fp16PlaneBReadSafe(42, 42, true, true, false);

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
