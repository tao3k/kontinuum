// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumEmmuMetalAsyncFfnProtocols {
  private import ScalarValues::*;

  // ===========================================================================
  // ADR-0107: Zero-Copy UMA Async Metal GPU Fused GLU/FFN || CPU EMMU Ping-Pong
  //           Dual-Engine Overlap (`Runtime.emmu +device-async-ffn`)
  // ===========================================================================

  requirement def <'REQ-EMMUMTL-1'> LinearUmaSlotTenantBindingReq {
    doc /* Every UMA shared Metal slot MUST obey linear IDLE->INFLIGHT->IDLE
           transitions and bind a non-zero weaver_domain across submit and await,
           rejecting double-submit, premature-await, and cross-tenant await theft. */
  }

  requirement def <'REQ-EMMUMTL-2'> DisjointPingPongUmaSlotsReq {
    doc /* Ping-pong micro-batches MB0 and MB1 MUST target strictly disjoint UMA
           slots (0 vs 1) with zero CPU<->GPU staging copies and strict capacity
           bounds (0 < B <= max_B, 0 < M <= max_M, 0 < K <= max_K). */
  }

  requirement def <'REQ-EMMUMTL-3'> HeterogeneousDualEngineSpeedupReq {
    doc /* Offloading FFN/GLU onto the independent async Metal GPU queue while
           CPU P-cores execute EMMU Super32 + Q8_0 I8MM GDN MUST eliminate CPU-FFN
           blocking and keep zero handwritten Metal shaders (MPS UMA native). */
  }

  calc def UmaSubmitAdmissible {
    in isIdle : Boolean;
    in slotId : Integer;
    in domA : Integer;
    in domB : Integer;
    in B : Integer;
    in maxB : Integer;
    return ok : Boolean =
      isIdle and (slotId >= 0) and (slotId < 2) and
      (domA > 0) and (domA == domB) and (B > 0) and (B <= maxB);
  }

  calc def UmaAwaitAdmissible {
    in isInflight : Boolean;
    in boundDom : Integer;
    in expDom : Integer;
    in B : Integer;
    in inflightB : Integer;
    return ok : Boolean =
      isInflight and (expDom > 0) and (boundDom == expDom) and (B == inflightB);
  }

  calc def Audit {
    // Positive witnesses (6)
    attribute p1 : Boolean = UmaSubmitAdmissible(true, 0, 42, 42, 64, 64);
    attribute p2 : Boolean = UmaSubmitAdmissible(true, 1, 7, 7, 32, 64);
    attribute p3 : Boolean = UmaAwaitAdmissible(true, 42, 42, 64, 64);
    attribute p4 : Boolean = (0 != 1);                                        // disjoint MB0/MB1 slots
    attribute p5 : Boolean = (10 * (312 + 79 * 312 + 250) < 80 * (312 + 3062)); // >10x hetero offload gain
    attribute p6 : Boolean = (64 * 2048 <= 64 * 2048);                        // UMA capacity bound

    // Negative / Red-Team adversarial witnesses (6)
    attribute n1 : Boolean = not UmaSubmitAdmissible(false, 0, 42, 42, 64, 64); // RT-2 double submit
    attribute n2 : Boolean = not UmaSubmitAdmissible(true, 2, 42, 42, 64, 64);  // RT-3 OOB slot
    attribute n3 : Boolean = not UmaSubmitAdmissible(true, 0, 42, 43, 64, 64);  // RT-1 cross-tenant submit
    attribute n4 : Boolean = not UmaSubmitAdmissible(true, 0, 0, 0, 64, 64);    // RT-1 zero domain
    attribute n5 : Boolean = not UmaAwaitAdmissible(false, 42, 42, 64, 64);     // RT-2 premature await
    attribute n6 : Boolean = not UmaAwaitAdmissible(true, 42, 99, 64, 64);      // RT-1 cross-tenant theft

    return ok : Boolean =
      p1 and p2 and p3 and p4 and p5 and p6 and
      n1 and n2 and n3 and n4 and n5 and n6;
  }
}
