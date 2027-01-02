// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuInt8I8mmKvProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0102: EMMU Plane-B Q8_0 INT8 KV + ARM64 I8MM (SMMLA vmmlaq_s32) 2D
  //           512x Compound DRAM Reduction & Runtime.emmu `+int8-i8mm-kv` DI
  // ===========================================================================

  requirement def <'REQ-EMMUI8-1'> Int8PlaneB512xCompoundDramReq {
    doc /* Symmetric Q8_0 INT8 Plane-B KV storage (1 B/elem) combined with 2D
           (4-batch x 2-qhead) register sharing and Plane-A Super32 16x interval
           skip MUST achieve 512x compound KV DRAM reduction vs naive FP32 dense. */
  }

  requirement def <'REQ-EMMUI8-2'> SmmlaExactFp32BackendInvarianceReq {
    doc /* INT8 head_dim MUST satisfy 16-byte alignment and head_dim <= 256 so
           |dot_i32| <= 4,129,024 < 2^24, guaranteeing zero int32 overflow, lossless
           int32->FP32 conversion, and 0-ULP invariance across SMMLA, SDOT, and scalar. */
  }

  requirement def <'REQ-EMMUI8-3'> Int8PlaneBRedTeamPoisonIsolationReq {
    doc /* Pruned, hidden, cross-tenant, or dirty-Seqlock blocks MUST perform zero
           Plane-B INT8/scale reads (verified via +nan.0 scale poison traps), and
           negative/non-finite scales MUST fail closed. */
  }

  calc def HeadDimExactFp32Valid {
    in hd : Integer;
    in aligned16 : Boolean;
    return ok : Boolean =
      (hd > 0) and aligned16 and (hd <= 256) and (hd * 127 * 127 < 16777216);
  }

  calc def Int8PlaneBReadSafe {
    in blkDom : Integer;
    in waveDom : Integer;
    in seqClean : Boolean;
    in visAny : Boolean;
    in scaleValid : Boolean;
    in accumFp32 : Boolean;
    return ok : Boolean =
      (waveDom > 0) and (blkDom == waveDom) and seqClean and visAny and scaleValid and accumFp32;
  }

  calc def CompoundDram512xExact {
    in int8Factor : Integer;
    in batchReuse : Integer;
    in qpairReuse : Integer;
    in super32Skip : Integer;
    return factor : Integer = int8Factor * batchReuse * qpairReuse * super32Skip;
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = HeadDimExactFp32Valid(128, true);                  // Qwen4-35B-A3B
    attribute p2 : Boolean = HeadDimExactFp32Valid(256, true);                  // Gemma-4-26B/31B
    attribute p3 : Boolean = Int8PlaneBReadSafe(7, 7, true, true, true, true);
    attribute p4 : Boolean = (CompoundDram512xExact(4, 4, 2, 16) == 512);
    attribute p5 : Boolean = (4 * 2 * 32 == 256);                               // 256 MACs / 2 K-loads
    attribute p6 : Boolean = (256 * 127 * 127 == 4129024);                      // < 2^24 exact FP32

    // Negative / Red-Team adversarial witnesses (6)
    attribute n1 : Boolean = not HeadDimExactFp32Valid(512, true);              // > 256 rejected
    attribute n2 : Boolean = not HeadDimExactFp32Valid(120, false);             // unaligned 16B rejected
    attribute n3 : Boolean = not Int8PlaneBReadSafe(8, 7, true, true, true, true);  // cross-tenant
    attribute n4 : Boolean = not Int8PlaneBReadSafe(7, 7, false, true, true, true); // dirty Seqlock
    attribute n5 : Boolean = not Int8PlaneBReadSafe(7, 7, true, false, true, true); // hidden block
    attribute n6 : Boolean = not Int8PlaneBReadSafe(7, 7, true, true, false, true); // NaN/neg scale

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
